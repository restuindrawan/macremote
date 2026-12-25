import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// What `CompanionServer`, `PairingCoordinator`, `PairedDeviceStore` and `CommandRouter` do in
/// the released companion, without a window, a keychain or a real keyboard.
@MainActor
final class StandInMac {
    struct Phone {
        let id: String
        let name: String
        let credential: Data
    }

    /// Something a Mac never does, to see how the phone takes it.
    enum Misbehavior: String {
        case confirmation, proof, id
    }

    let id = UUID().uuidString
    let name: String
    private(set) var phones: [Phone] = []
    private(set) var isSilent = false

    private let approvalTime: Duration
    private var listener: NWListener?
    private var sessions: [Session] = []
    private var misbehavior: Misbehavior?

    private var allowsNewPairings = true
    private var attempts: [ContinuousClock.Instant] = []
    private var question: (id: UUID, decided: (Bool) -> Void)?
    private var approvalTimeout: Task<Void, Never>?

    private var allowsInput = true
    private var canControlVolume = true
    private var volume = 0.5
    private var isMuted = false

    init(name: String, approvalTime: Duration) {
        self.name = name
        self.approvalTime = approvalTime
    }

    func start(port: UInt16) throws {
        // Only this computer can connect.
        let parameters = RemoteNetwork.makeParameters()
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                self?.listenerChanged(state)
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

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            print("id \(id)")
            print("ready \(listener?.port?.rawValue ?? 0)")
        case .failed(let error), .waiting(let error):
            quit("Can’t listen: \(error.localizedDescription)")
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard sessions.count < 8 else {
            connection.cancel()
            return
        }
        let session = Session(connection: connection, mac: self)
        sessions.append(session)
        session.start()
    }

    func closed(_ session: Session) {
        sessions.removeAll { $0 === session }
        print("closed")
        showPhones()
    }

    func showPhones() {
        let connected = Set(sessions.filter(\.isAuthenticated).compactMap(\.phoneID))
        let list = phones.map { $0.name + (connected.contains($0.id) ? " (connected)" : "") }
        print("phones: \(list.isEmpty ? "none" : list.joined(separator: ", "))")
    }

    func add(_ phone: Phone) {
        phones.removeAll { $0.id == phone.id }
        phones.append(phone)
        showPhones()
    }

    /// Whether to do this wrong now. Only once, so that the next try can work.
    func misbehaves(_ kind: Misbehavior) -> Bool {
        guard misbehavior == kind else { return false }
        misbehavior = nil
        return true
    }

    // MARK: - Pairing

    func admit() -> HandshakeFailure? {
        guard allowsNewPairings else {
            return HandshakeFailure(.pairingDisabled, "Pairing is turned off on this Mac.")
        }
        guard question == nil else {
            return HandshakeFailure(.pairingBusy, "Another device is pairing.")
        }
        attempts.removeAll { ContinuousClock.now - $0 > .seconds(60) }
        guard attempts.count < 5 else {
            return HandshakeFailure(.rateLimited, "Too many pairing attempts.")
        }
        attempts.append(.now)
        return nil
    }

    func ask(phone: String, code: String, decided: @escaping (Bool) -> Void) -> UUID {
        let id = UUID()
        question = (id, decided)
        print("pair \(code) \(phone)")
        approvalTimeout = Task { [approvalTime] in
            try? await Task.sleep(for: approvalTime)
            if !Task.isCancelled { decide(false) }
        }
        return id
    }

    func cancelQuestion(_ id: UUID) {
        if question?.id == id { closeQuestion() }
    }

    private func decide(_ approved: Bool) {
        let decided = question?.decided
        closeQuestion()
        decided?(approved)
    }

    private func closeQuestion() {
        approvalTimeout?.cancel()
        question = nil
        print("pair over")
    }

    // MARK: - Commands

    var status: MacStatus {
        MacStatus(
            macName: name,
            frontmostApp: "TV",
            frontmostBundleID: "com.apple.TV",
            volume: canControlVolume ? volume : nil,
            isMuted: isMuted,
            canControlVolume: canControlVolume,
            outputDevice: "Stand-in Speakers",
            inputPermissionGranted: allowsInput
        )
    }

    let apps = [
        // Its icon has slashes in base64, which Swift escapes.
        AppInfo(bundleID: "com.apple.TV", name: "TV", isRunning: true, icon: Data(repeating: 0xFF, count: 60))
    ]

    let nowPlaying = NowPlaying(title: "A Film", appName: "TV", bundleID: "com.apple.TV", isPlaying: true)

    func execute(_ command: Command) -> ErrorInfo? {
        print(command == .ping ? "ping" : "command \(command.line)")
        if command.requiresInputPermission, !allowsInput {
            return ErrorInfo(
                code: .permissionRequired,
                message: "On your Mac, allow MacRemote Companion in System Settings → Privacy & Security → Accessibility."
            )
        }
        switch command {
        case .volume(let action):
            guard canControlVolume else {
                return ErrorInfo(
                    code: .unsupported,
                    message: "The current output (Stand-in Speakers) doesn’t allow volume control from the Mac. "
                        + "Use your TV or speaker remote."
                )
            }
            change(action)
            sessions.forEach { $0.sendStatus() }
            return nil
        case .launchApp(let bundleID) where !apps.contains { $0.bundleID == bundleID }:
            return ErrorInfo(code: .unsupported, message: "That app isn’t available on this Mac.")
        default:
            return nil
        }
    }

    private func change(_ action: VolumeAction) {
        switch action {
        case .up: volume = min(volume + 1 / 16, 1)
        case .down: volume = max(volume - 1 / 16, 0)
        case .toggleMute: isMuted.toggle()
        case .set(let level):
            volume = level
            if level > 0 { isMuted = false }
        }
    }

    // MARK: - Instructions

    func follow(_ line: String) {
        let words = line.split(separator: " ").map(String.init)
        switch words {
        case ["y"]: decide(true)
        case ["n"], ["expire"]: decide(false)
        case ["pairing", "on"]: allowsNewPairings = true
        case ["pairing", "off"]: allowsNewPairings = false
        case ["drop"]: sessions.forEach { $0.close() }
        case ["silent"]: isSilent = true
        case ["talk"]: isSilent = false
        case ["repeat", "frame"]: sessions.forEach { $0.sendTwice() }
        case ["damaged", "frame"]: sessions.forEach { $0.sendDamaged() }
        case ["oversized", "frame"]: sessions.forEach { $0.sendOversized() }
        case ["large", "frame"]: sessions.forEach { $0.sendLarge() }
        case ["unknown", "event"]: sessions.forEach { $0.sendUnknown() }
        case ["permission", "on"]: allowsInput = true
        case ["permission", "off"]: allowsInput = false
        case ["volume", "adjustable"]: canControlVolume = true
        case ["volume", "fixed"]: canControlVolume = false
        default:
            if words.count == 2, words[0] == "wrong", let kind = Misbehavior(rawValue: words[1]) {
                misbehavior = kind
            } else if words.count == 2, words[0] == "remove", let number = Int(words[1]), phones.indices.contains(number - 1) {
                let phone = phones.remove(at: number - 1)
                sessions.filter { $0.phoneID == phone.id }.forEach { $0.close() }
                showPhones()
            } else {
                quit("Unknown instruction \(line)")
            }
        }
        if ["permission", "volume"].contains(words.first) {
            sessions.forEach { $0.sendStatus() }
        }
        print("done \(line)")
    }
}

extension Command {
    /// One line that says everything about the command. Text is in base64, as it can have line breaks.
    var line: String {
        switch self {
        case .navigation(let action): "navigation \(action.rawValue)"
        case .media(let action): "media \(action.rawValue)"
        case .volume(.up): "volume up"
        case .volume(.down): "volume down"
        case .volume(.toggleMute): "volume toggleMute"
        case .volume(.set(let level)): "volume set \(level)"
        case .pointerMove(let dx, let dy): "move \(dx) \(dy)"
        case .pointerClick(let button, let count): "click \(button.rawValue) \(count)"
        case .pointerButton(let button, let isPressed): "button \(button.rawValue) \(isPressed ? "down" : "up")"
        case .scroll(let dx, let dy): "scroll \(dx) \(dy)"
        case .text(let text): "text \(Data(text.utf8).base64EncodedString())"
        case .key(let key, let modifiers): (["key", key.rawValue] + modifiers.map(\.rawValue)).joined(separator: " ")
        case .launchApp(let bundleID): "launch \(bundleID)"
        case .system(let action): "system \(action.rawValue)"
        case .refreshStatus: "refresh"
        case .ping: "ping"
        }
    }
}
