import MacRemoteProtocol
import SwiftUI

enum RemoteTab: String, Hashable {
    case navigate, trackpad, media, keyboard

    /// Launch with `-RemoteTab media` (Debug builds) to open a specific tab.
    static var initial: RemoteTab {
        #if DEBUG
        UserDefaults.standard.string(forKey: "RemoteTab").flatMap(RemoteTab.init(rawValue:)) ?? .navigate
        #else
        .navigate
        #endif
    }
}

struct RootView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var selectedTab: RemoteTab = .initial
    @State private var showingDevices = false
    @State private var showingSettings = false

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Navigate", systemImage: "dpad", value: .navigate) {
                screen { NavigateView() }
            }
            Tab("Trackpad", systemImage: "hand.point.up.left", value: .trackpad) {
                screen { TrackpadView() }
            }
            Tab("Media", systemImage: "play.rectangle", value: .media) {
                screen { MediaView() }
            }
            Tab("Keyboard", systemImage: "keyboard", value: .keyboard) {
                screen { KeyboardView() }
            }
        }
        // Kept through short reconnects, so the controls above it don't jump. Hidden in
        // landscape, where it would take a third of the height from the D-pad and trackpad.
        .tabViewBottomAccessory(isEnabled: selectedTab != .media && session.controlsEnabled && verticalSizeClass != .compact) {
            MediaAccessoryBar {
                selectedTab = .media
            }
        }
        .sheet(isPresented: $showingDevices) {
            DevicesView()
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .alert(
            alertTitle,
            isPresented: Binding(
                get: { session.commandError != nil },
                set: { if !$0 { session.commandError = nil } }
            ),
            presenting: session.commandError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.message)
        }
        .task {
            if session.store.macs.isEmpty, !session.isConnected {
                showingDevices = true
            }
            #if DEBUG
            // Launch with `-Orientation landscape` to rotate without turning the phone.
            if UserDefaults.standard.string(forKey: "Orientation") == "landscape",
               let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            #endif
        }
        .onChange(of: session.isPairing) { _, isPairing in
            if isPairing, !showingDevices {
                showingDevices = true
            }
        }
    }

    private var alertTitle: String {
        switch session.commandError?.code {
        case .permissionRequired: "Allow Control on Your Mac"
        case .unsupported: "Not Available on This Mac"
        default: "Couldn’t Do That"
        }
    }

    private func screen<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        RemoteScreen(showingDevices: $showingDevices, showingSettings: $showingSettings, content: content)
    }
}

/// Shared chrome for each tab: background, title and status, Mac menu, and settings.
struct RemoteScreen<Content: View>: View {
    @Environment(RemoteSession.self) private var session
    @Binding var showingDevices: Bool
    @Binding var showingSettings: Bool
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            Group {
                if session.availability == .available {
                    content
                        .disabled(!session.controlsEnabled)
                        .transition(.blurReplace)
                } else {
                    RemoteUnavailableView { showingDevices = true }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.smooth(duration: 0.35), value: session.availability)
            .animation(.easeInOut(duration: 0.2), value: session.controlsEnabled)
            .background { RemoteBackground() }
            .navigationTitle(session.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Menu {
                        MacMenu { showingDevices = true }
                    } label: {
                        RemoteTitle()
                    }
                    .tint(.primary)
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") {
                        showingSettings = true
                    }
                }
            }
        }
    }
}

/// Title area: the Mac's name with a menu chevron, and under it the icon and name of the app
/// receiving input, or the connection status when there's no icon to show.
private struct RemoteTitle: View {
    @Environment(RemoteSession.self) private var session
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // One line in landscape, where the navigation bar is short.
        let layout = verticalSizeClass == .compact
            ? AnyLayout(HStackLayout(spacing: 8))
            : AnyLayout(VStackLayout(spacing: 2))

        layout {
            HStack(spacing: 5) {
                Text(session.navigationTitle)
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 17, height: 17)
                    .background(.fill.tertiary, in: .circle)
            }

            subtitle
                .id(subtitleKey)
                .transition(.blurReplace)
        }
        .animation(.smooth, value: subtitleKey)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Shows your Macs")
    }

    private var subtitleKey: String {
        session.controlledApp?.bundleID ?? session.navigationSubtitle
    }

    @ViewBuilder
    private var subtitle: some View {
        if let app = session.controlledApp {
            HStack(spacing: 4) {
                AppIcon(app: app)
                    .frame(width: 16, height: 16)
                Text(app.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            Text(session.navigationSubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var accessibilityText: String {
        if let app = session.controlledApp {
            return "\(session.navigationTitle), controlling \(app.name)"
        }
        return "\(session.navigationTitle), \(session.navigationSubtitle)"
    }
}

/// Title menu: switch between paired Macs, or manage them.
private struct MacMenu: View {
    @Environment(RemoteSession.self) private var session
    var showDevices: () -> Void

    var body: some View {
        let macs = session.store.macs
        if !macs.isEmpty {
            Picker("Mac", selection: Binding(
                get: { session.selectedMac?.id },
                set: { id in
                    if let id { session.connect(toPaired: id) }
                }
            )) {
                ForEach(macs) { mac in
                    Text(mac.name).tag(mac.id as String?)
                }
            }
            .pickerStyle(.inline)
        }
        Button(macs.isEmpty ? "Pair a Mac…" : "Manage Macs…", systemImage: "macbook", action: showDevices)
    }
}
