import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network
import SwiftUI

enum ConnectionPhase: Equatable {
    /// No Mac selected.
    case idle
    /// Waiting for the selected Mac to appear on the network.
    case searching
    case connecting
    /// Pairing in progress. `code` is shown once keys are exchanged.
    case pairing(code: String?)
    case connected
    /// Lost the connection; trying again automatically.
    case reconnecting
    /// Stopped. Needs the user to act.
    case failed(SessionFailure)
}

struct SessionFailure: Equatable {
    enum Kind: Equatable {
        case pairingDeclined
        case pairingUnavailable
        case unknownDevice
        case verificationFailed
        case incompatible
        case network
    }

    var kind: Kind
    var title: String
    var message: String
}

/// Owns the connection to the selected Mac: discovery lookup, pairing,
/// authentication, encrypted messaging, heartbeats, and reconnection.
@Observable
final class RemoteSession {
    private enum Request: Equatable {
        case pair(name: String, endpoint: NWEndpoint, manualHost: String?, manualPort: UInt16?)
        case paired(macID: String)
    }

    private enum Handshake {
        case idle
        case pairingRequested(PairingClient)
        case pairingCodeShown(PairingResult)
        case authenticating(AuthClient)
        case established
    }

    private(set) var phase: ConnectionPhase = .idle {
        didSet { updateRecovery(from: oldValue) }
    }
    /// True for a short grace period while reconnecting, so a quick reconnect after
    /// returning to the app doesn't flash disabled controls or a "Looking for…" screen.
    private(set) var isRecovering = false
    /// Name of the Mac being connected to or controlled.
    private(set) var macName: String?
    private(set) var status: MacStatus?
    private(set) var apps: [AppInfo] = []
    /// What's playing on the Mac, when it shares it.
    private(set) var nowPlaying: NowPlaying?
    /// Command failure waiting to be shown in an alert.
    var commandError: ErrorInfo?
    private(set) var roundTrip: Duration?
    private(set) var reconnectAttempts = 0

    let discovery = DiscoveryService()
    let store = PairedMacStore()
    let settings: AppSettings

    @ObservationIgnored private let deviceID = DeviceIdentity.loadOrCreateID()
    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var connection: FrameConnection?
    @ObservationIgnored private var handshake: Handshake = .idle
    @ObservationIgnored private var channel: SecureChannel?
    @ObservationIgnored private var lastReceived = ContinuousClock.now
    @ObservationIgnored private var pingsInFlight: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var isForeground = true
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var handshakeTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var lastErrorShown: (code: ErrorCode, time: ContinuousClock.Instant)?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    private static let recoveryGracePeriod: Duration = .seconds(2.5)

    init(settings: AppSettings) {
        self.settings = settings
        #if DEBUG
        if showPreviewIfRequested() { return }
        #endif
        discovery.onChange = { [weak self] in
            self?.discoveryChanged()
        }
        discovery.start()
        startPathMonitor()

        if let mac = store.selectedMac {
            connect(toPaired: mac.id)
        }
    }

    #if DEBUG
    /// Debug aid: launch with `-PreviewConnected YES` to show the connected interface
    /// with sample data and no network. Commands go nowhere.
    private func showPreviewIfRequested() -> Bool {
        guard UserDefaults.standard.bool(forKey: "PreviewConnected") else { return false }
        macName = "MacBook Air"
        status = MacStatus(
            macName: "MacBook Air",
            frontmostApp: "Music",
            frontmostBundleID: "com.apple.Music",
            volume: 0.45,
            canControlVolume: true,
            outputDevice: "MacBook Air Speakers",
            inputPermissionGranted: true
        )
        apps = [
            ("com.apple.TV", "TV", true), ("com.apple.Music", "Music", true), ("com.apple.podcasts", "Podcasts", false),
            ("com.apple.Safari", "Safari", true), ("org.videolan.vlc", "VLC", false), ("com.spotify.client", "Spotify", false),
        ].map { AppInfo(bundleID: $0.0, name: $0.1, isRunning: $0.2) }
        nowPlaying = NowPlaying(title: "Midnight City", subtitle: "M83", appName: "Music", bundleID: "com.apple.Music", isPlaying: true)
        phase = .connected
        return true
    }
    #endif

    // MARK: - State for the UI

    var isConnected: Bool { phase == .connected }

    /// Whether controls should look and respond normally: connected, or briefly reconnecting.
    var controlsEnabled: Bool { isConnected || isRecovering }

    var isPairing: Bool {
        if case .pairing = phase { return true }
        return false
    }

    var selectedMac: PairedMac? { store.selectedMac }

    /// Whether the session failed because the Mac no longer knows this iPhone.
    var needsRepair: Bool {
        if case .failed(let failure) = phase { return failure.kind == .unknownDevice }
        return false
    }

    // MARK: - User actions

    /// Starts pairing with a Mac found on the network.
    func pair(with mac: DiscoveredMac) {
        request = .pair(name: mac.name, endpoint: mac.endpoint, manualHost: nil, manualPort: nil)
        begin()
    }

    /// Connects to a Mac that's already paired.
    func connect(toPaired macID: String) {
        guard store.mac(id: macID) != nil else { return }
        store.selectedMacID = macID
        request = .paired(macID: macID)
        reconnectAttempts = 0
        begin()
    }

    /// Connects by IP address or host name when Bonjour isn't available.
    func connectManually(host: String, port: UInt16) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else { return }

        if let known = store.macs.first(where: { $0.manualHost == host && $0.manualPort == port }) {
            connect(toPaired: known.id)
            return
        }
        request = .pair(
            name: host,
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            manualHost: host,
            manualPort: port
        )
        begin()
    }

    /// Pairs again with the selected Mac after it forgot this iPhone.
    func repairSelectedMac() {
        guard let mac = store.selectedMac else { return }
        if let found = discovery.mac(withID: mac.id) {
            request = .pair(name: mac.name, endpoint: found.endpoint, manualHost: mac.manualHost, manualPort: mac.manualPort)
        } else if let host = mac.manualHost, let port = mac.manualPort, let nwPort = NWEndpoint.Port(rawValue: port) {
            request = .pair(name: mac.name, endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort), manualHost: host, manualPort: port)
        } else {
            phase = .failed(SessionFailure(
                kind: .network,
                title: "Can’t Find \(mac.name)",
                message: "Make sure MacRemote Companion is running and both devices are on the same Wi-Fi network."
            ))
            return
        }
        begin()
    }

    func cancelPairing() {
        guard isPairing || {
            if case .failed = phase { return true }
            return false
        }() else { return }

        teardownConnection()
        if let mac = store.selectedMac {
            connect(toPaired: mac.id)
        } else {
            request = nil
            macName = nil
            phase = .idle
        }
    }

    func retryNow() {
        reconnectAttempts = 0
        begin()
    }

    func forget(_ mac: PairedMac) {
        if case .paired(let macID) = request, macID == mac.id {
            request = nil
            teardownConnection()
            retryTask?.cancel()
            status = nil
            apps = []
            nowPlaying = nil
            macName = nil
            phase = .idle
        }
        store.forget(id: mac.id)
        if request == nil, let next = store.selectedMac {
            connect(toPaired: next.id)
        }
    }

    func scenePhaseChanged(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .active:
            guard !isForeground else { return }
            isForeground = true
            discovery.start()
            reconnectAttempts = 0
            if case .paired = request, !isConnected {
                beginRecovery()
            }
            if request != nil, !isConnected, !isPairing {
                begin()
            }
        case .background:
            isForeground = false
            retryTask?.cancel()
            let wasPairing = isPairing
            teardownConnection()
            discovery.stop()
            if wasPairing {
                phase = .failed(SessionFailure(
                    kind: .network,
                    title: "Pairing Interrupted",
                    message: "Pairing stopped when MacRemote moved to the background. Try again."
                ))
            } else if request != nil {
                phase = .connecting
            }
        default:
            break
        }
    }

    // MARK: - Commands

    enum Feedback {
        case none, tap, press, tick
    }

    /// Sends a command and plays matching haptic feedback.
    @discardableResult
    func perform(_ command: Command, feedback: Feedback = .tap) -> Bool {
        let sent = send(command)
        if sent, command == .media(.playPause), var item = nowPlaying, let isPlaying = item.isPlaying {
            // Show the new state now; the Mac confirms it shortly after.
            item.isPlaying = !isPlaying
            nowPlaying = item
        }
        if sent {
            switch feedback {
            case .none: break
            case .tap: Haptics.tap()
            case .press: Haptics.press()
            case .tick: Haptics.tick()
            }
        } else if !command.isStreaming, !isRecovering {
            // While briefly reconnecting, a missed tap isn't worth an error buzz.
            Haptics.error()
        }
        return sent
    }

    /// Encrypts and sends a command. Returns false when not connected.
    @discardableResult
    func send(_ command: Command) -> Bool {
        guard phase == .connected, let connection, channel != nil else { return false }
        let id = UUID().uuidString
        do {
            let plaintext = try MessageCodec.encode(.command(command, id: id))
            let frame = try channel!.seal(plaintext)
            connection.send(.binary(frame))
            if command == .ping {
                pingsInFlight[id] = .now
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Connection lifecycle

    private func begin() {
        teardownConnection()
        retryTask?.cancel()
        guard isForeground, let request else { return }

        let endpoint: NWEndpoint
        switch request {
        case .pair(let name, let pairEndpoint, _, _):
            macName = name
            endpoint = pairEndpoint
            handshake = .pairingRequested(PairingClient(deviceID: deviceID, deviceName: settings.deviceName))
            phase = .pairing(code: nil)

        case .paired(let macID):
            guard let mac = store.mac(id: macID) else {
                self.request = nil
                phase = .idle
                return
            }
            macName = mac.name
            guard let resolved = resolvedEndpoint(for: mac) else {
                phase = .searching
                return
            }
            endpoint = resolved
            handshake = .authenticating(AuthClient(deviceID: deviceID, expectedMacID: mac.id, credential: mac.credential))
            if phase != .reconnecting {
                phase = .connecting
            }
        }

        open(endpoint)
    }

    /// Prefers the live Bonjour result; alternates with a saved address on repeated failures.
    private func resolvedEndpoint(for mac: PairedMac) -> NWEndpoint? {
        // A Bonjour service endpoint resolves at connect time, so the remembered name works
        // right away when the app returns to the foreground, before discovery catches up.
        let remembered = mac.serviceName.map {
            NWEndpoint.service(name: $0, type: RemoteProtocol.serviceType, domain: "local.", interface: nil)
        }
        let bonjour = discovery.mac(withID: mac.id)?.endpoint ?? remembered
        var manual: NWEndpoint?
        if let host = mac.manualHost, let port = mac.manualPort, let nwPort = NWEndpoint.Port(rawValue: port) {
            manual = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        }
        if let bonjour, let manual {
            return reconnectAttempts.isMultiple(of: 2) ? bonjour : manual
        }
        return bonjour ?? manual
    }

    private func open(_ endpoint: NWEndpoint) {
        let connection = FrameConnection(endpoint: endpoint)
        self.connection = connection

        connection.onReady = { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection else { return }
            self.connectionReady()
        }
        connection.onFrame = { [weak self, weak connection] frame in
            guard let self, let connection, self.connection === connection else { return }
            self.receive(frame)
        }
        connection.onClose = { [weak self, weak connection] error in
            guard let self, let connection, self.connection === connection else { return }
            self.connectionClosed(error)
        }

        connection.start()
        startHandshakeTimeout(seconds: 10)
    }

    private func connectionReady() {
        lastReceived = .now
        switch handshake {
        case .pairingRequested(let client):
            sendHandshake(.pairRequest(client.makeRequest()))
        case .authenticating(let client):
            sendHandshake(.authHello(client.makeHello()))
        default:
            break
        }
    }

    private func connectionClosed(_ error: NWError?) {
        let wasPairing = isPairing
        teardownConnection()

        if wasPairing {
            fail(SessionFailure(
                kind: .network,
                title: "Pairing Didn’t Finish",
                message: "The connection to the Mac closed. Make sure MacRemote Companion is running, then try again."
            ))
            return
        }
        scheduleReconnect()
    }

    private func teardownConnection() {
        let old = connection
        connection = nil
        old?.cancel()
        channel = nil
        handshake = .idle
        heartbeatTask?.cancel()
        handshakeTimeoutTask?.cancel()
        pingsInFlight = [:]
    }

    private func fail(_ failure: SessionFailure) {
        teardownConnection()
        retryTask?.cancel()
        phase = .failed(failure)
        Haptics.error()
    }

    private func scheduleReconnect() {
        guard isForeground, case .paired = request else {
            if request == nil { phase = .idle }
            return
        }
        let delays: [Double] = [0.3, 1, 2, 4, 8]
        let delay = delays[min(reconnectAttempts, delays.count - 1)]
        reconnectAttempts += 1
        phase = .reconnecting

        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.begin()
        }
    }

    private func markConnected() {
        handshakeTimeoutTask?.cancel()
        let isFirstConnection = phase != .reconnecting && phase != .connected
        phase = .connected
        reconnectAttempts = 0
        startHeartbeat()
        if isFirstConnection {
            Haptics.success()
        }
    }

    // MARK: - Handshake

    private func sendHandshake(_ message: HandshakeMessage) {
        guard let data = try? MessageCodec.encode(message) else { return }
        connection?.send(.text(data))
    }

    private func receive(_ frame: Frame) {
        lastReceived = .now
        switch frame {
        case .text(let data):
            handleHandshake(data)
        case .binary(let data):
            handleSecureFrame(data)
        }
    }

    private func handleHandshake(_ data: Data) {
        let message: HandshakeMessage
        do {
            message = try MessageCodec.decodeHandshake(data)
        } catch {
            fail(incompatibleFailure(error.localizedDescription))
            return
        }

        if case .failure(let failure) = message {
            handleHandshakeFailure(failure)
            return
        }

        switch (handshake, message) {
        case (.pairingRequested(let client), .pairChallenge(let challenge)):
            do {
                let (reveal, result) = try client.handle(challenge)
                macName = result.peerName
                handshake = .pairingCodeShown(result)
                sendHandshake(.pairReveal(reveal))
                phase = .pairing(code: result.formattedCode)
                Haptics.press()
            } catch {
                fail(verificationFailure)
            }

        case (.pairingCodeShown, .pairAwaitingApproval):
            // Waiting for a person to confirm on the Mac.
            startHandshakeTimeout(seconds: 130)

        case (.pairingCodeShown(let result), .pairComplete(let completion)):
            guard PairingClient.verify(completion, for: result) else {
                fail(verificationFailure)
                return
            }
            completePairing(result)

        case (.authenticating(let client), .authChallenge(let challenge)):
            do {
                let (response, channel) = try client.handle(challenge)
                self.channel = channel
                handshake = .established
                sendHandshake(.authResponse(response))
                refreshStoredName(macID: client.expectedMacID, name: challenge.macName)
            } catch ProtocolError.unexpectedPeer {
                fail(SessionFailure(
                    kind: .verificationFailed,
                    title: "A Different Mac Answered",
                    message: "The Mac at this address isn’t the one you paired with. Choose your Mac again from the list."
                ))
            } catch {
                fail(verificationFailure)
            }

        default:
            fail(incompatibleFailure("The Mac sent an unexpected response."))
        }
    }

    private func completePairing(_ result: PairingResult) {
        var manualHost: String?
        var manualPort: UInt16?
        if case .pair(_, _, let host, let port) = request {
            manualHost = host
            manualPort = port
        }
        var serviceName: String?
        if case .pair(_, .service(let name, _, _, _), _, _) = request {
            serviceName = name
        }
        let existing = store.mac(id: result.peerID)
        let mac = PairedMac(
            id: result.peerID,
            name: result.peerName,
            credential: result.credential,
            pairedAt: .now,
            manualHost: manualHost ?? existing?.manualHost,
            manualPort: manualPort ?? existing?.manualPort,
            serviceName: serviceName ?? existing?.serviceName
        )
        store.save(mac)
        store.selectedMacID = mac.id
        request = .paired(macID: mac.id)
        macName = mac.name

        // Authenticate on the same connection with the new credential.
        let auth = AuthClient(deviceID: deviceID, expectedMacID: mac.id, credential: mac.credential)
        handshake = .authenticating(auth)
        phase = .connecting
        sendHandshake(.authHello(auth.makeHello()))
        startHandshakeTimeout(seconds: 10)
    }

    private func refreshStoredName(macID: String, name: String) {
        guard var mac = store.mac(id: macID) else { return }
        let trimmed = String(name.prefix(ProtocolLimits.maxNameLength))
        guard !trimmed.isEmpty, trimmed != mac.name else { return }
        mac.name = trimmed
        store.save(mac)
        macName = trimmed
    }

    private func handleHandshakeFailure(_ failure: HandshakeFailure) {
        let name = macName ?? "The Mac"
        switch failure.code {
        case .unknownDevice:
            fail(SessionFailure(
                kind: .unknownDevice,
                title: "Pair Again with \(name)",
                message: "\(name) no longer recognizes this iPhone. It may have been removed on the Mac."
            ))
        case .pairingRejected:
            fail(SessionFailure(kind: .pairingDeclined, title: "Pairing Declined", message: "Pairing was declined on the Mac."))
        case .pairingDisabled:
            fail(SessionFailure(
                kind: .pairingUnavailable,
                title: "Pairing Is Turned Off",
                message: "Turn on Allow New Pairings in the MacRemote menu on your Mac, then try again."
            ))
        case .pairingBusy:
            fail(SessionFailure(
                kind: .pairingUnavailable,
                title: "Mac Is Busy",
                message: "The Mac is already pairing with another device. Try again in a moment."
            ))
        case .rateLimited:
            fail(SessionFailure(
                kind: .pairingUnavailable,
                title: "Too Many Attempts",
                message: "Wait a minute before trying to pair again."
            ))
        case .timeout:
            fail(SessionFailure(kind: .network, title: "Pairing Timed Out", message: "Nobody confirmed the code on the Mac. Try again."))
        case .unsupportedVersion:
            fail(incompatibleFailure(failure.message))
        case .invalidProof, .malformed, .unknown:
            fail(verificationFailure)
        }
    }

    private var verificationFailure: SessionFailure {
        SessionFailure(
            kind: .verificationFailed,
            title: "Couldn’t Verify Your Mac",
            message: "The secure connection couldn’t be confirmed. Try again, and pair again if this keeps happening."
        )
    }

    private func incompatibleFailure(_ detail: String) -> SessionFailure {
        SessionFailure(
            kind: .incompatible,
            title: "Update Needed",
            message: "MacRemote and MacRemote Companion need matching versions. \(detail)"
        )
    }

    private func startHandshakeTimeout(seconds: Double) {
        handshakeTimeoutTask?.cancel()
        handshakeTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if self.isPairing {
                self.fail(SessionFailure(
                    kind: .network,
                    title: "No Response from Your Mac",
                    message: "The Mac didn’t respond. Make sure MacRemote Companion is running, then try again."
                ))
            } else if self.phase != .connected {
                self.teardownConnection()
                self.scheduleReconnect()
            }
        }
    }

    // MARK: - Encrypted session

    private func handleSecureFrame(_ data: Data) {
        guard channel != nil else { return }
        let plaintext: Data
        do {
            plaintext = try channel!.open(data)
        } catch {
            // A frame failed authentication; drop the connection and start fresh.
            teardownConnection()
            scheduleReconnect()
            return
        }

        if phase != .connected {
            markConnected()
        }

        do {
            handle(try MessageCodec.decodeEnvelope(plaintext))
        } catch ProtocolError.unknownEvent {
            // Newer companions may send events this build doesn't know about.
        } catch {
            // Ignore malformed messages from the Mac rather than tearing down control.
        }
    }

    private func handle(_ envelope: Envelope) {
        switch envelope.body {
        case .response(let response):
            if let sentAt = pingsInFlight.removeValue(forKey: response.id) {
                roundTrip = .now - sentAt
            }
            if let error = response.error {
                show(error)
            }
        case .event(.status(let newStatus)):
            status = newStatus
        case .event(.apps(let newApps)):
            apps = newApps
        case .event(.nowPlaying(let item)):
            nowPlaying = item
        case .command:
            break
        }
    }

    /// Shows a command error in an alert. Repeats of the same error shortly after only
    /// play haptics, so holding a key that keeps failing doesn't stack alerts.
    private func show(_ error: ErrorInfo) {
        Haptics.warning()
        let now = ContinuousClock.now
        if commandError != nil { return }
        if let last = lastErrorShown, last.code == error.code, now - last.time < .seconds(20) {
            return
        }
        lastErrorShown = (error.code, now)
        commandError = error
    }

    // MARK: - Health

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.heartbeat()
            }
        }
    }

    private func heartbeat() {
        guard phase == .connected else { return }
        if ContinuousClock.now - lastReceived > .seconds(9) {
            teardownConnection()
            scheduleReconnect()
            return
        }
        let cutoff = ContinuousClock.now - .seconds(10)
        pingsInFlight = pingsInFlight.filter { $0.value > cutoff }
        send(.ping)
    }

    private func discoveryChanged() {
        rememberServiceNames()
        switch phase {
        case .searching:
            begin()
        case .reconnecting where reconnectAttempts >= 2:
            // The Mac may have come back with a new address.
            if case .paired(let macID) = request, discovery.mac(withID: macID) != nil {
                begin()
            }
        default:
            break
        }
    }

    /// Keeps each paired Mac's Bonjour name current, for fast reconnects.
    private func rememberServiceNames() {
        for found in discovery.macs {
            guard let macID = found.macID,
                  var mac = store.mac(id: macID),
                  case .service(let name, _, _, _) = found.endpoint,
                  mac.serviceName != name else { continue }
            mac.serviceName = name
            store.save(mac)
        }
    }

    // MARK: - Recovery grace period

    private func updateRecovery(from oldPhase: ConnectionPhase) {
        switch phase {
        case .connected:
            endRecovery()
        case .connecting, .reconnecting, .searching:
            if oldPhase == .connected { beginRecovery() }
        case .idle, .pairing, .failed:
            endRecovery()
        }
    }

    private func beginRecovery() {
        isRecovering = true
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.recoveryGracePeriod)
            guard !Task.isCancelled else { return }
            self?.isRecovering = false
        }
    }

    private func endRecovery() {
        recoveryTask?.cancel()
        recoveryTask = nil
        if isRecovering { isRecovering = false }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            MainActor.assumeIsolated {
                self?.networkPathChanged(satisfied: satisfied)
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func networkPathChanged(satisfied: Bool) {
        guard satisfied, isForeground else { return }
        if phase == .reconnecting || phase == .searching {
            discovery.restart()
            reconnectAttempts = 0
            begin()
        }
    }
}
