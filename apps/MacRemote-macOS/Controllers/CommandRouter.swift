import AppKit
import MacRemoteProtocol

/// Executes validated commands using explicitly supported macOS mechanisms.
final class CommandRouter {
    private let input: InputController
    private let media: MediaController
    private let volume: VolumeController
    private let apps: AppCatalog
    private let permissions: PermissionsService
    private let nowPlaying: NowPlayingService

    init(input: InputController, volume: VolumeController, apps: AppCatalog, permissions: PermissionsService, nowPlaying: NowPlayingService) {
        self.input = input
        self.media = MediaController(input: input)
        self.volume = volume
        self.apps = apps
        self.permissions = permissions
        self.nowPlaying = nowPlaying
    }

    /// Returns nil on success, or the error to send back to the phone.
    func execute(_ command: Command) -> ErrorInfo? {
        if command.requiresInputPermission, !permissions.allowsInput {
            permissions.requestAccessIfNeeded()
            return ErrorInfo(
                code: .permissionRequired,
                message: "On your Mac, allow MacRemote Companion in System Settings → Privacy & Security → \(permissions.settingName)."
            )
        }

        do {
            switch command {
            case .navigation(let action):
                try navigate(action)
            case .media(let action):
                media.perform(action, target: nowPlaying.targetForCommand())
            case .volume(let action):
                try changeVolume(action)
            case .pointerMove(let dx, let dy):
                input.movePointer(dx: dx, dy: dy)
            case .pointerClick(let button, let count):
                input.click(button, count: count)
            case .pointerButton(let button, let isPressed):
                input.setButton(button, pressed: isPressed)
            case .scroll(let dx, let dy):
                input.scroll(dx: dx, dy: dy)
            case .text(let text):
                input.type(text)
            case .key(let key, let modifiers):
                input.press(key, modifiers: modifiers)
            case .launchApp(let bundleID):
                try launch(bundleID)
            case .system(.sleep):
                try SystemController.sleepMac()
            case .system(.displaySleep):
                try SystemController.sleepDisplay()
            case .refreshStatus, .ping:
                break
            }
            return nil
        } catch let error as ErrorInfo {
            return error
        } catch let error as VolumeError {
            if case .notSupported = error {
                return ErrorInfo(code: .unsupported, message: error.localizedDescription)
            }
            return ErrorInfo(code: .failed, message: error.localizedDescription)
        } catch {
            return ErrorInfo(code: .failed, message: error.localizedDescription)
        }
    }

    private func navigate(_ action: NavigationAction) throws {
        switch action {
        case .up: input.press(.up)
        case .down: input.press(.down)
        case .left: input.press(.left)
        case .right: input.press(.right)
        case .select: input.press(.returnKey)
        case .escape: input.press(.escape)
        // ⌘[ is Back in Safari, Chrome, Firefox, Finder, and most document-based apps.
        case .back: input.press(.leftBracket, modifiers: [.command])
        case .home: try openMissionControl()
        }
    }

    private func openMissionControl() throws {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ErrorInfo(code: .unsupported, message: "Mission Control isn’t available on this Mac.")
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func changeVolume(_ action: VolumeAction) throws {
        switch action {
        case .up, .down:
            guard volume.canSetVolume else {
                throw VolumeError.notSupported(volume.deviceName ?? "this device")
            }
            if permissions.canPostEvents {
                // Hardware volume keys also show the on-screen volume indicator, which helps on a TV.
                input.press(action == .up ? .soundUp : .soundDown)
            } else {
                try volume.step(up: action == .up)
            }
        case .toggleMute:
            if permissions.canPostEvents, volume.canSetVolume {
                input.press(.mute)
            } else {
                try volume.toggleMute()
            }
        case .set(let level):
            try volume.setVolume(level)
        }
    }

    private func launch(_ bundleID: String) throws {
        guard apps.contains(bundleID: bundleID), let url = apps.url(for: bundleID) else {
            throw ErrorInfo(code: .unsupported, message: "That app isn’t available on this Mac.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
    }
}
