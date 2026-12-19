import AppKit
import MacRemoteProtocol

/// Builds the status snapshot sent to phones and reports when it changes.
final class StatusProvider {
    var onChange: (() -> Void)?

    private let macName: String
    private let volume: VolumeController
    private let permissions: PermissionsService
    private var observer: NSObjectProtocol?
    private var pending: Task<Void, Never>?

    init(macName: String, volume: VolumeController, permissions: PermissionsService) {
        self.macName = macName
        self.volume = volume
        self.permissions = permissions

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleChange()
            }
        }
    }

    var current: MacStatus {
        let frontmost = NSWorkspace.shared.frontmostApplication
        return MacStatus(
            macName: macName,
            frontmostApp: frontmost?.localizedName,
            frontmostBundleID: frontmost?.bundleIdentifier,
            volume: volume.volume,
            isMuted: volume.isMuted,
            canControlVolume: volume.canSetVolume,
            outputDevice: volume.deviceName,
            inputPermissionGranted: permissions.allowsInput
        )
    }

    /// Coalesces bursts of changes, such as dragging the volume slider.
    func scheduleChange() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.onChange?()
        }
    }
}
