import AppKit
import SwiftUI

@main
struct MacRemoteCompanionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView()
                .environment(appDelegate.companion)
        } label: {
            MenuBarIcon(companion: appDelegate.companion)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let companion = Companion()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The companion has no windows most of the time but must keep listening for phones.
        ProcessInfo.processInfo.disableAutomaticTermination("Listening for paired iPhones")
        companion.start()
        #if DEBUG
        MenuSnapshot.renderIfRequested(companion: companion)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        companion.server.stop()
    }
}

private struct MenuBarIcon: View {
    var companion: Companion

    var body: some View {
        let connected = !companion.server.connectedSessions.isEmpty
        Image(systemName: connected ? "appletvremote.gen4.fill" : "appletvremote.gen4")
            .accessibilityLabel(connected ? "MacRemote, iPhone connected" : "MacRemote")
    }
}
