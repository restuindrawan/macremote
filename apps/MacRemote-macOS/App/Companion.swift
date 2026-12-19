import AppKit
import SystemConfiguration

/// Wires the companion's services together and keeps phones up to date.
@Observable
final class Companion {
    let macID: String
    let macName: String

    let devices = PairedDeviceStore()
    let pairing = PairingCoordinator()
    let permissions = PermissionsService()
    let launchAtLogin = LaunchAtLoginService()
    let nowPlaying = NowPlayingService()
    let server: CompanionServer

    @ObservationIgnored private let input = InputController()
    @ObservationIgnored private let volume = VolumeController()
    @ObservationIgnored private let apps = AppCatalog()
    @ObservationIgnored private let status: StatusProvider

    init() {
        macID = Self.loadOrCreateMacID()
        macName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? Host.current().localizedName ?? "Mac"

        status = StatusProvider(macName: macName, volume: volume, permissions: permissions)
        let router = CommandRouter(input: input, volume: volume, apps: apps, permissions: permissions, nowPlaying: nowPlaying)
        server = CompanionServer(environment: SessionEnvironment(
            macID: macID,
            macName: macName,
            devices: devices,
            pairing: pairing,
            router: router,
            status: status,
            apps: apps,
            input: input,
            nowPlaying: nowPlaying
        ))

        volume.onChange = { [weak self] in self?.status.scheduleChange() }
        permissions.onChange = { [weak self] in self?.status.scheduleChange() }
        status.onChange = { [weak self] in self?.server.broadcastStatus() }
        apps.onChange = { [weak self] in self?.server.broadcastApps() }
        devices.onRevoke = { [weak self] deviceID in self?.server.disconnect(deviceID: deviceID) }
        nowPlaying.shouldPoll = { [weak self] in !(self?.server.connectedSessions.isEmpty ?? true) }
        nowPlaying.onChange = { [weak self] in
            guard let self else { return }
            self.server.broadcast(.nowPlaying(self.nowPlaying.current))
        }
    }

    func start() {
        server.start()
    }

    var addresses: [String] {
        NetworkAddresses.localIPv4()
    }

    private static func loadOrCreateMacID() -> String {
        if let id = UserDefaults.standard.string(forKey: "macID") {
            return id
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "macID")
        return id
    }
}
