import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// Everything a client session needs from the rest of the companion.
struct SessionEnvironment {
    let macID: String
    let macName: String
    let devices: PairedDeviceStore
    let pairing: PairingCoordinator
    let router: CommandRouter
    let status: StatusProvider
    let apps: AppCatalog
    let input: InputController
    let nowPlaying: NowPlayingService
}

/// One phone connection: runs pairing or authentication, then decrypts,
/// validates, and executes commands.
@Observable
final class ClientSession: Identifiable {
    enum Phase: Equatable {
        case handshaking, pairing, authenticated, closed
    }

    private enum Handshake {
        case awaitingHello
        case pairingChallenged(PairingServer)
        case awaitingApproval
        case authenticating(AuthServer)
        case established
        /// A failure was sent; ignore everything until the connection closes.
        case rejected
    }

    /// Generous ceiling for pointer streams; anything above is dropped.
    private static let maxFramesPerSecond = 400

    let id = UUID()
    private(set) var phase: Phase = .handshaking
    private(set) var deviceID: String?
    private(set) var deviceName: String?
    private(set) var connectedAt: Date?

    var isAuthenticated: Bool { phase == .authenticated }

    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored private let connection: FrameConnection
    @ObservationIgnored private let environment: SessionEnvironment
    @ObservationIgnored private var handshake: Handshake = .awaitingHello
    @ObservationIgnored private var channel: SecureChannel?
    @ObservationIgnored private var recentCommands = RecentCommandCache()
    @ObservationIgnored private var pendingApproval: UUID?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    @ObservationIgnored private var lastReceived = ContinuousClock.now
    @ObservationIgnored private var rateWindowStart = ContinuousClock.now
    @ObservationIgnored private var framesInWindow = 0

    init(connection: NWConnection, environment: SessionEnvironment) {
        self.connection = FrameConnection(connection: connection, maxIncomingFrameBytes: ProtocolLimits.maxCommandFrameBytes)
        self.environment = environment
    }

    func start() {
        connection.onFrame = { [weak self] frame in
            self?.receive(frame)
        }
        connection.onClose = { [weak self] _ in
            self?.close()
        }
        connection.start()
        startTimeout(seconds: 15)
    }

    func send(_ event: Event) {
        send(.event(event))
    }

    func sendStatus() {
        send(.status(environment.status.current))
    }

    func sendApps() {
        send(.apps(environment.apps.apps))
    }

    func close() {
        guard phase != .closed else { return }
        let wasAuthenticated = isAuthenticated
        phase = .closed
        if let pendingApproval {
            environment.pairing.cancel(pendingApproval)
        }
        if wasAuthenticated {
            environment.input.releaseAllButtons()
        }
        timeoutTask?.cancel()
        watchdogTask?.cancel()
        channel = nil
        connection.cancel()
        onClose?()
        onClose = nil
    }

    // MARK: - Frames

    private func receive(_ frame: Frame) {
        lastReceived = .now
        switch frame {
        case .text(let data):
            guard channel == nil else {
                // Plaintext after authentication is a protocol violation.
                close()
                return
            }
            handleHandshake(data)
        case .binary(let data):
            handleCommandFrame(data)
        }
    }

    // MARK: - Handshake

    private func handleHandshake(_ data: Data) {
        if case .rejected = handshake { return }
        let message: HandshakeMessage
        do {
            message = try MessageCodec.decodeHandshake(data)
        } catch ProtocolError.unsupportedVersion {
            reject(.unsupportedVersion, "This Mac speaks protocol version \(RemoteProtocol.version).")
            return
        } catch {
            reject(.malformed, "The message couldn’t be read.")
            return
        }

        switch (handshake, message) {
        case (.awaitingHello, .pairRequest(let request)):
            if let failure = environment.pairing.admit() {
                reject(failure)
                return
            }
            do {
                let server = try PairingServer(macID: environment.macID, macName: environment.macName, request: request)
                handshake = .pairingChallenged(server)
                phase = .pairing
                deviceName = server.deviceName
                sendHandshake(.pairChallenge(server.makeChallenge()))
            } catch {
                reject(.malformed, "Invalid pairing request.")
            }

        case (.pairingChallenged(let server), .pairReveal(let reveal)):
            do {
                let result = try server.handle(reveal)
                handshake = .awaitingApproval
                sendHandshake(.pairAwaitingApproval)
                // The coordinator owns the approval timeout from here.
                timeoutTask?.cancel()
                let request = environment.pairing.requestApproval(deviceName: server.deviceName, code: result.code) {
                    [weak self] approved in
                    self?.pairingDecided(approved: approved, server: server, result: result)
                }
                pendingApproval = request.id
            } catch {
                reject(.invalidProof, "The pairing exchange couldn’t be verified.")
            }

        case (.awaitingHello, .authHello(let hello)):
            guard let device = environment.devices.device(id: hello.deviceID) else {
                reject(.unknownDevice, "This iPhone isn’t paired with this Mac.")
                return
            }
            do {
                let auth = try AuthServer(
                    macID: environment.macID,
                    macName: environment.macName,
                    hello: hello,
                    credential: device.credential
                )
                handshake = .authenticating(auth)
                deviceID = device.id
                deviceName = device.name
                sendHandshake(.authChallenge(auth.makeChallenge()))
            } catch {
                reject(.malformed, "Invalid authentication request.")
            }

        case (.authenticating(let auth), .authResponse(let response)):
            do {
                channel = try auth.verify(response)
                handshake = .established
                phase = .authenticated
                connectedAt = .now
                timeoutTask?.cancel()
                environment.devices.markSeen(id: auth.deviceID)
                startWatchdog()
                sendStatus()
                sendApps()
                send(.nowPlaying(environment.nowPlaying.current))
            } catch {
                reject(.invalidProof, "Authentication failed.")
            }

        default:
            reject(.malformed, "Unexpected handshake step.")
        }
    }

    private func pairingDecided(approved: Bool, server: PairingServer, result: PairingResult) {
        pendingApproval = nil
        guard phase != .closed else { return }
        guard approved else {
            reject(.pairingRejected, "Pairing was declined on the Mac.")
            return
        }
        environment.devices.add(id: server.deviceID, name: server.deviceName, credential: result.credential)
        handshake = .awaitingHello
        sendHandshake(.pairComplete(PairingServer.completion(for: result)))
        startTimeout(seconds: 15)
    }

    private func sendHandshake(_ message: HandshakeMessage) {
        guard let data = try? MessageCodec.encode(message) else { return }
        connection.send(.text(data))
    }

    private func reject(_ code: HandshakeFailureCode, _ message: String) {
        reject(HandshakeFailure(code, message))
    }

    private func reject(_ failure: HandshakeFailure) {
        sendHandshake(.failure(failure))
        handshake = .rejected
        // Give the failure frame a moment to flush before closing.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.close()
        }
    }

    private func startTimeout(seconds: Double) {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !self.isAuthenticated else { return }
            self.reject(.timeout, "The connection took too long to set up.")
        }
    }

    // MARK: - Commands

    private func handleCommandFrame(_ data: Data) {
        guard isAuthenticated, channel != nil else {
            close()
            return
        }

        let now = ContinuousClock.now
        if now - rateWindowStart > .seconds(1) {
            rateWindowStart = now
            framesInWindow = 0
        }
        framesInWindow += 1

        let plaintext: Data
        do {
            plaintext = try channel!.open(data)
        } catch {
            // Tampered, replayed, or out-of-order frame.
            close()
            return
        }
        guard framesInWindow <= Self.maxFramesPerSecond else { return }

        let envelope: Envelope
        do {
            envelope = try MessageCodec.decodeEnvelope(plaintext, maxBytes: ProtocolLimits.maxCommandFrameBytes)
        } catch let error as ProtocolError {
            if let id = MessageCodec.probeIdentifier(plaintext) {
                send(.response(id: id, error: ErrorInfo(error)))
            }
            return
        } catch {
            return
        }

        guard case .command(let id, let command) = envelope.body else { return }

        if let cached = recentCommands.response(for: id) {
            send(Envelope(.response(cached)))
            return
        }

        do {
            try CommandValidator.validate(command)
        } catch let error as ProtocolError {
            respond(id: id, error: ErrorInfo(error))
            return
        } catch {
            respond(id: id, error: ErrorInfo(code: .invalidParameters, message: error.localizedDescription))
            return
        }

        let error = environment.router.execute(command)
        if case .media = command, error == nil {
            environment.nowPlaying.refreshSoon()
        }
        if command == .refreshStatus {
            sendStatus()
            sendApps()
        }
        if command.isStreaming, error == nil {
            return
        }
        respond(id: id, error: error)
    }

    private func respond(id: String, error: ErrorInfo?) {
        let response = Response(id: id, error: error)
        recentCommands.record(response)
        send(Envelope(.response(response)))
    }

    private func send(_ envelope: Envelope) {
        guard channel != nil, phase == .authenticated else { return }
        do {
            let plaintext = try MessageCodec.encode(envelope)
            let frame = try channel!.seal(plaintext)
            connection.send(.binary(frame))
        } catch {
            close()
        }
    }

    /// Closes sessions that stop sending. Phones ping every few seconds.
    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled else { return }
                if ContinuousClock.now - self.lastReceived > .seconds(30) {
                    self.close()
                    return
                }
            }
        }
    }
}
