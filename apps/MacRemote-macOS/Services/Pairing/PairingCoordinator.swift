import Foundation
import MacRemoteProtocol

/// Gates pairing requests: one at a time, rate-limited, and always approved by
/// a person at the Mac.
@Observable
final class PairingCoordinator {
    struct Request: Identifiable, Equatable {
        let id = UUID()
        let deviceName: String
        let code: String
    }

    private static let maxAttemptsPerWindow = 5
    private static let window: TimeInterval = 60

    private(set) var pending: Request?

    var allowsNewPairings: Bool {
        didSet { UserDefaults.standard.set(allowsNewPairings, forKey: "allowsNewPairings") }
    }

    @ObservationIgnored private var attempts: [Date] = []
    @ObservationIgnored private var completion: ((Bool) -> Void)?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private lazy var panel = PairingApprovalPanel()

    init() {
        UserDefaults.standard.register(defaults: ["allowsNewPairings": true])
        allowsNewPairings = UserDefaults.standard.bool(forKey: "allowsNewPairings")
    }

    /// Called when a phone asks to pair. Returns a failure if the request should be refused.
    func admit() -> HandshakeFailure? {
        guard allowsNewPairings else {
            return HandshakeFailure(.pairingDisabled, "Pairing is turned off on this Mac.")
        }
        guard pending == nil else {
            return HandshakeFailure(.pairingBusy, "Another device is pairing.")
        }
        let cutoff = Date.now.addingTimeInterval(-Self.window)
        attempts.removeAll { $0 < cutoff }
        guard attempts.count < Self.maxAttemptsPerWindow else {
            return HandshakeFailure(.rateLimited, "Too many pairing attempts.")
        }
        attempts.append(.now)
        return nil
    }

    /// Shows the approval panel. `completion` receives the decision exactly once.
    func requestApproval(deviceName: String, code: String, completion: @escaping (Bool) -> Void) -> Request {
        let request = Request(deviceName: deviceName, code: code)
        pending = request
        self.completion = completion

        panel.show(deviceName: deviceName, code: code) { [weak self] approved in
            self?.resolve(request.id, approved: approved)
        }

        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.resolve(request.id, approved: false)
        }
        return request
    }

    /// Dismisses the panel when the phone disconnects mid-pairing.
    func cancel(_ requestID: UUID) {
        guard pending?.id == requestID else { return }
        timeoutTask?.cancel()
        pending = nil
        completion = nil
        panel.close()
    }

    private func resolve(_ requestID: UUID, approved: Bool) {
        guard pending?.id == requestID else { return }
        timeoutTask?.cancel()
        let completion = completion
        pending = nil
        self.completion = nil
        panel.close()
        completion?(approved)
    }
}
