import SwiftUI

@main
struct MacRemoteApp: App {
    @State private var settings: AppSettings
    @State private var session: RemoteSession
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _session = State(initialValue: RemoteSession(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .onChange(of: scenePhase) { _, newPhase in
            session.scenePhaseChanged(newPhase)
        }
    }
}
