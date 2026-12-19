import MacRemoteProtocol
import SwiftUI

/// Whether the remote controls can be shown, or why not.
enum RemoteAvailability: Equatable {
    /// Controls are shown. They're disabled until the connection is ready.
    case available
    case noMac
    case searching(macName: String)
    case unreachable(macName: String)
    case pairing(macName: String)
    case failed(SessionFailure)

    /// Identity for transitions: changes when a different screen should replace the current one.
    var transitionID: String {
        switch self {
        case .available: "available"
        case .noMac: "noMac"
        case .searching: "searching"
        case .unreachable: "unreachable"
        case .pairing: "pairing"
        case .failed(let failure): "failed-\(failure.title)"
        }
    }
}

extension RemoteSession {
    /// Reconnect attempts before the controls give way to an explanation.
    private static let attemptsBeforeUnreachable = 4

    var availability: RemoteAvailability {
        let name = macName ?? selectedMac?.name ?? "Your Mac"
        if isRecovering, phase == .searching {
            return .available
        }
        switch phase {
        case .connected, .connecting:
            return .available
        case .reconnecting:
            return reconnectAttempts >= Self.attemptsBeforeUnreachable ? .unreachable(macName: name) : .available
        case .idle:
            return .noMac
        case .searching:
            return .searching(macName: name)
        case .pairing:
            return .pairing(macName: name)
        case .failed(let failure):
            return .failed(failure)
        }
    }

    /// Navigation title: the Mac being controlled.
    var navigationTitle: String {
        status?.macName ?? macName ?? selectedMac?.name ?? "MacRemote"
    }

    /// The app receiving input on the Mac, shown as an icon under the title.
    var controlledApp: AppInfo? {
        guard controlsEnabled,
              let bundleID = status?.frontmostBundleID,
              !bundleID.hasPrefix("dev.restubuilds.MacRemote") else { return nil }
        return apps.first { $0.bundleID == bundleID && $0.icon != nil }
    }

    /// Text under the title when there's no app icon to show: the connection status.
    var navigationSubtitle: String {
        if isRecovering, let app = status?.frontmostApp {
            // Keep showing the last app during a quick reconnect instead of flickering.
            return app
        }
        if phase == .connected,
           let app = status?.frontmostApp,
           status?.frontmostBundleID?.hasPrefix("dev.restubuilds.MacRemote") != true {
            return app
        }
        return statusDescription
    }

    /// Play/Pause symbol reflecting the playing state when the Mac shares it.
    var playPauseSymbol: String {
        guard let isPlaying = nowPlaying?.isPlaying else { return "playpause.fill" }
        return isPlaying ? "pause.fill" : "play.fill"
    }

    var playPauseLabel: String {
        guard let isPlaying = nowPlaying?.isPlaying else { return "Play or Pause" }
        return isPlaying ? "Pause" : "Play"
    }

    /// Short status used in lists.
    var statusDescription: String {
        switch phase {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .searching: "Looking for Mac…"
        case .pairing: "Pairing…"
        case .failed, .idle: "Not Connected"
        }
    }
}

/// Replaces the controls when they can't be used, with the standard empty-state layout.
struct RemoteUnavailableView: View {
    @Environment(RemoteSession.self) private var session
    var showDevices: () -> Void

    var body: some View {
        content
            .id(session.availability.transitionID)
            .transition(.blurReplace)
    }

    @ViewBuilder
    private var content: some View {
        switch session.availability {
        case .available:
            EmptyView()

        case .noMac:
            ContentUnavailableView {
                Label("No Mac Paired", systemImage: "macbook")
            } description: {
                Text("Open MacRemote Companion on your Mac to get started.")
            } actions: {
                Button("Pair a Mac", action: showDevices)
                    .buttonStyle(.borderedProminent)
            }

        case .searching(let name):
            ContentUnavailableView {
                Label {
                    Text("Looking for \(name)")
                } icon: {
                    Image(systemName: "macbook")
                        .symbolEffect(.pulse)
                }
            } description: {
                Text("Open MacRemote Companion on the same Wi‑Fi network.")
            } actions: {
                Button("Choose Another Mac", action: showDevices)
            }

        case .unreachable(let name):
            ContentUnavailableView {
                Label {
                    Text("Can’t Reach \(name)")
                } icon: {
                    // Waves keep cycling while MacRemote retries.
                    Image(systemName: "wifi")
                        .symbolEffect(.variableColor.iterative.dimInactiveLayers)
                }
            } description: {
                Text("Check that your Mac is awake and on the same Wi‑Fi network.")
            } actions: {
                Button("Try Again", action: session.retryNow)
                    .buttonStyle(.borderedProminent)
                Button("Choose Another Mac", action: showDevices)
            }

        case .pairing(let name):
            ContentUnavailableView {
                Label("Pairing with \(name)", systemImage: "macbook.and.iphone")
            } description: {
                Text("Click Pair on your Mac if the codes match.")
            } actions: {
                Button("Show Code", action: showDevices)
            }

        case .failed(let failure):
            ContentUnavailableView {
                Label(failure.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                if session.needsRepair {
                    Button("Pair Again", action: session.repairSelectedMac)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Try Again", action: session.retryNow)
                        .buttonStyle(.borderedProminent)
                }
                Button("Choose Another Mac", action: showDevices)
            }
        }
    }
}
