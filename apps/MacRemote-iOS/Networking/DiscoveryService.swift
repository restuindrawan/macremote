import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// A Mac companion found on the local network.
struct DiscoveredMac: Identifiable, Equatable {
    var id: String { macID ?? name }
    /// Stable identifier from the TXT record, used to match paired Macs even after a rename.
    var macID: String?
    var name: String
    var endpoint: NWEndpoint
}

/// Browses for Mac companions with Bonjour.
@Observable
final class DiscoveryService {
    enum State: Equatable {
        case idle
        case browsing
        case permissionDenied
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var macs: [DiscoveredMac] = []

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var restartTask: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: RemoteNetwork.bonjourBrowseDescriptor, using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                self?.handle(state)
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                self?.update(results)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        if state != .permissionDenied {
            state = .browsing
        }
    }

    func stop() {
        restartTask?.cancel()
        browser?.cancel()
        browser = nil
        if state == .browsing {
            state = .idle
        }
    }

    func restart() {
        stop()
        start()
    }

    func mac(withID macID: String) -> DiscoveredMac? {
        macs.first { $0.macID == macID }
    }

    private func handle(_ newState: NWBrowser.State) {
        switch newState {
        case .ready:
            state = .browsing
        case .waiting(let error):
            state = Self.isPolicyDenied(error) ? .permissionDenied : .failed(error.localizedDescription)
        case .failed(let error):
            state = Self.isPolicyDenied(error) ? .permissionDenied : .failed(error.localizedDescription)
            scheduleRestart()
        default:
            break
        }
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        macs = results.compactMap { result -> DiscoveredMac? in
            guard case .service(let name, _, _, _) = result.endpoint else { return nil }
            var macID: String?
            if case .bonjour(let txt) = result.metadata {
                macID = txt[RemoteProtocol.TXTKey.macID]
            }
            return DiscoveredMac(macID: macID, name: name, endpoint: result.endpoint)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if state == .permissionDenied {
            state = .browsing
        }
        onChange?()
    }

    private func scheduleRestart() {
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.restart()
        }
    }

    /// `kDNSServiceErr_PolicyDenied`: the user hasn't allowed local network access.
    private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error {
            return code == -65570
        }
        return false
    }
}
