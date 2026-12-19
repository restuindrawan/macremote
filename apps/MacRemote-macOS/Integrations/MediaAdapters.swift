import AppKit
import MacRemoteProtocol

/// Where media commands go. `NowPlayingService` picks it, so the iPhone always
/// controls the same app whose title it shows.
enum MediaTarget: Equatable, Sendable {
    /// A player controlled directly through its AppleScript commands.
    case player(bundleID: String)
    /// The frontmost browser, showing a media site.
    case browser(bundleID: String, site: MediaSite)
    /// Whatever macOS routes media keys to.
    case system
}

enum MediaSite: Equatable, Sendable {
    case youtube
    case other(name: String)
}

final class MediaController {
    private let input: InputController

    init(input: InputController) {
        self.input = input
    }

    func perform(_ action: MediaAction, target: MediaTarget) {
        switch target {
        case .player(let bundleID):
            if let script = Self.playerScript(action, bundleID: bundleID) {
                Task { _ = await AppleScriptRunner.run(script) }
                return
            }
        case .browser(let bundleID, .youtube)
            where NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID:
            // YouTube's own shortcuts reach the video in the frontmost tab even when
            // another app holds the system media keys. A browser in the background gets
            // media keys instead, since keystrokes go to the frontmost app.
            let (key, modifiers) = Self.youtubeShortcut(action)
            input.press(key, modifiers: modifiers)
            return
        case .browser, .system:
            break
        }
        performWithSystemKeys(action)
    }

    /// Media keys go to the system Now Playing app; arrow keys seek in most players.
    private func performWithSystemKeys(_ action: MediaAction) {
        switch action {
        case .playPause: input.press(.play)
        case .next: input.press(.next)
        case .previous: input.press(.previous)
        case .seekForward: input.press(.right)
        case .seekBackward: input.press(.left)
        }
    }

    private static func youtubeShortcut(_ action: MediaAction) -> (Key, [KeyModifier]) {
        switch action {
        case .playPause: (.k, [])
        case .next: (.n, [.shift])
        case .previous: (.p, [.shift])
        case .seekForward: (.l, [])
        case .seekBackward: (.j, [])
        }
    }

    /// The player's own command for an action, or `nil` to fall back to system keys.
    private static func playerScript(_ action: MediaAction, bundleID: String) -> String? {
        let verb: String?
        switch bundleID {
        case "com.apple.Music", "com.apple.TV":
            // "back track" restarts the current track first, like the Previous key.
            verb = switch action {
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "back track"
            case .seekForward, .seekBackward: nil
            }
        case "com.spotify.client":
            verb = switch action {
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "previous track"
            case .seekForward, .seekBackward: nil
            }
        case "org.videolan.vlc":
            verb = switch action {
            case .playPause: "play"
            case .next: "next"
            case .previous: "previous"
            case .seekForward, .seekBackward: nil
            }
        case "com.apple.QuickTimePlayerX":
            guard action == .playPause else { return nil }
            return """
                tell application id "com.apple.QuickTimePlayerX"
                    if (count of documents) is 0 then return
                    tell front document
                        if playing then
                            pause
                        else
                            play
                        end if
                    end tell
                end tell
                """
        default:
            verb = nil
        }
        guard let verb else { return nil }
        return "tell application id \"\(bundleID)\" to \(verb)"
    }
}
