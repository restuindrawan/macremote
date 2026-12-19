import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// Advertises the companion over Bonjour and accepts phone connections.
@Observable
final class CompanionServer {
    enum State: Equatable {
        case stopped
        case starting
        case ready(port: UInt16)
        case failed(String)
    }

    private static let maxSessions = 8

    private(set) var state: State = .stopped
    private(set) var sessions: [ClientSession] = []
    private(set) var advertisedName: String?

    var connectedSessions: [ClientSession] {
        sessions.filter(\.isAuthenticated)
    }

    @ObservationIgnored private let environment: SessionEnvironment
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var useAnyPort = false
    @ObservationIgnored private var restartTask: Task<Void, Never>?

    init(environment: SessionEnvironment) {
        self.environment = environment
    }

    func start() {
        guard listener == nil else { return }
        state = .starting

        let port: NWEndpoint.Port = useAnyPort ? .any : NWEndpoint.Port(rawValue: RemoteProtocol.defaultPort) ?? .any
        let listener: NWListener
        do {
            listener = try NWListener(using: RemoteNetwork.makeParameters(), on: port)
        } catch {
            state = .failed(error.localizedDescription)
            useAnyPort = true
            scheduleRestart()
            return
        }

        listener.service = NWListener.Service(
            name: String(environment.macName.prefix(63)),
            type: RemoteProtocol.serviceType,
            domain: nil,
            txtRecord: RemoteNetwork.txtRecord(macID: environment.macID)
        )
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                self?.handle(state)
            }
        }
        listener.serviceRegistrationUpdateHandler = { [weak self] change in
            var name: String?
            if case .add(let endpoint) = change, case .service(let serviceName, _, _, _) = endpoint {
                name = serviceName
            }
            MainActor.assumeIsolated {
                if let name { self?.advertisedName = name }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                self?.accept(connection)
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        restartTask?.cancel()
        listener?.cancel()
        listener = nil
        sessions.forEach { $0.close() }
        state = .stopped
    }

    func broadcast(_ event: Event) {
        for session in connectedSessions {
            session.send(event)
        }
    }

    func broadcastStatus() {
        connectedSessions.forEach { $0.sendStatus() }
    }

    func broadcastApps() {
        connectedSessions.forEach { $0.sendApps() }
    }

    func disconnect(deviceID: String) {
        sessions.filter { $0.deviceID == deviceID }.forEach { $0.close() }
    }

    private func handle(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            state = .ready(port: listener?.port?.rawValue ?? 0)
        case .failed(let error):
            listener?.cancel()
            listener = nil
            if case .posix(.EADDRINUSE) = error, !useAnyPort {
                // Another app holds the preferred port; let the system pick one.
                useAnyPort = true
                start()
            } else {
                state = .failed(error.localizedDescription)
                scheduleRestart()
            }
        case .waiting(let error):
            state = .failed(error.localizedDescription)
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        sessions.removeAll { $0.phase == .closed }
        guard sessions.count < Self.maxSessions else {
            connection.cancel()
            return
        }

        let session = ClientSession(connection: connection, environment: environment)
        session.onClose = { [weak self, weak session] in
            guard let self, let session else { return }
            self.sessions.removeAll { $0.id == session.id }
        }
        sessions.append(session)
        session.start()
    }

    private func scheduleRestart() {
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.start()
        }
    }
}
