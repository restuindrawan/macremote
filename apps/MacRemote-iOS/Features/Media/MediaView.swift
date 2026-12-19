import MacRemoteProtocol
import SwiftUI

struct MediaView: View {
    @Environment(RemoteSession.self) private var session

    var body: some View {
        List {
            Section {
                TransportControls()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            VolumeSection()

            if !session.apps.isEmpty {
                AppsSection()
            }
        }
        .headerProminence(.increased)
        .scrollContentBackground(.hidden)
    }
}

private struct TransportControls: View {
    @Environment(RemoteSession.self) private var session

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            VStack(spacing: 20) {
                if let item = session.nowPlaying {
                    NowPlayingTitle(item: item)
                        .id(item.bundleID + item.title)
                        .transition(.blurReplace)
                }

                HStack(spacing: 24) {
                    RoundControlButton(title: "Previous", systemImage: "backward.end.fill", diameter: 64) {
                        session.perform(.media(.previous))
                    }
                    RoundControlButton(title: session.playPauseLabel, systemImage: session.playPauseSymbol, diameter: 92, isProminent: true) {
                        session.perform(.media(.playPause), feedback: .press)
                    }
                    RoundControlButton(title: "Next", systemImage: "forward.end.fill", diameter: 64) {
                        session.perform(.media(.next))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.smooth, value: session.nowPlaying)
        }
    }
}

/// Title and artist of what's playing, above the transport controls.
private struct NowPlayingTitle: View {
    var item: NowPlaying

    var body: some View {
        VStack(spacing: 2) {
            Text(item.title)
                .font(.headline)
            Text(item.subtitle ?? item.appName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .multilineTextAlignment(.center)
        .padding(.horizontal, Metrics.margin)
        .accessibilityElement(children: .combine)
    }
}

private struct VolumeSection: View {
    @Environment(RemoteSession.self) private var session
    @State private var level: Double = 0.5
    @State private var isEditing = false
    @State private var lastSent = ContinuousClock.now

    var body: some View {
        let status = session.status
        let canControl = status?.canControlVolume ?? false

        Section {
            HStack(spacing: 12) {
                stepButton("Volume Down", systemImage: status?.isMuted == true ? "speaker.slash.fill" : "speaker.fill", action: .down)
                Slider(value: $level, in: 0...1) { editing in
                    isEditing = editing
                    if !editing { sendLevel(force: true) }
                }
                .onChange(of: level) { _, _ in
                    if isEditing { sendLevel(force: false) }
                }
                .accessibilityLabel("Volume")
                .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
                stepButton("Volume Up", systemImage: "speaker.wave.3.fill", variableValue: level, action: .up)
            }
            .disabled(!canControl)

            Toggle("Mute", isOn: Binding(
                get: { status?.isMuted ?? false },
                set: { muted in
                    if muted != (status?.isMuted ?? false) {
                        session.perform(.volume(.toggleMute))
                    }
                }
            ))
            .disabled(!canControl)

            if let device = status?.outputDevice {
                LabeledContent("Output", value: device)
            }
        } header: {
            Text("Volume")
        } footer: {
            if status != nil, !canControl {
                Text("Use your TV or speaker remote for this output.")
            }
        }
        .onAppear(perform: syncFromStatus)
        .onChange(of: session.status?.volume) { _, _ in syncFromStatus() }
    }

    private func stepButton(_ title: String, systemImage: String, variableValue: Double? = nil, action: VolumeAction) -> some View {
        Button {
            session.perform(.volume(action))
        } label: {
            // The waves fill with the level, like the Control Center volume slider.
            Image(systemName: systemImage, variableValue: variableValue)
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(title)
    }

    private func syncFromStatus() {
        guard !isEditing, let volume = session.status?.volume else { return }
        level = volume
    }

    private func sendLevel(force: Bool) {
        let now = ContinuousClock.now
        guard force || now - lastSent > .milliseconds(80) else { return }
        lastSent = now
        session.send(.volume(.set(min(max(level, 0), 1))))
        if force { Haptics.selectionChanged() }
    }
}

private struct AppsSection: View {
    @Environment(RemoteSession.self) private var session

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 8)]

    var body: some View {
        Section {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(session.apps) { app in
                    Button {
                        session.perform(.launchApp(bundleID: app.bundleID), feedback: .press)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(app: app)
                                .frame(width: 52, height: 52)
                            Text(app.name)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Circle()
                                .fill(app.isRunning ? AnyShapeStyle(.secondary) : AnyShapeStyle(.clear))
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .accessibilityLabel(app.isRunning ? "\(app.name), running" : app.name)
                    .accessibilityHint("Opens on your Mac")
                }
            }
            .padding(.vertical, 8)
        } header: {
            Text("Apps")
        }
    }
}

struct AppIcon: View {
    var app: AppInfo

    var body: some View {
        if let data = app.icon, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "app.dashed")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
                .padding(6)
        }
    }
}

/// Compact transport controls shown above the tab bar on the other tabs, with
/// what's playing when the Mac shares it. Tapping outside the buttons opens Media.
struct MediaAccessoryBar: View {
    @Environment(RemoteSession.self) private var session
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    var openMedia: () -> Void

    var body: some View {
        let expanded = placement != .inline

        HStack(spacing: 4) {
            if expanded, let item = session.nowPlaying {
                HStack(spacing: 10) {
                    if let app = session.apps.first(where: { $0.bundleID == item.bundleID }) {
                        AppIcon(app: app)
                            .frame(width: 30, height: 30)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                        Text(item.subtitle ?? item.appName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .padding(.leading, 10)
                .id(item.bundleID + item.title)
                .transition(.blurReplace)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens Media")

                Spacer(minLength: 8)
                transportButtons
                    .padding(.trailing, 6)
            } else {
                // Nothing to show: center the buttons.
                Spacer(minLength: 0)
                transportButtons
                Spacer(minLength: 0)
            }
        }
        .animation(.smooth, value: session.nowPlaying)
        .disabled(!session.controlsEnabled)
        // The buttons take their own taps; anywhere else opens Media.
        .contentShape(.rect)
        .onTapGesture(perform: openMedia)
    }

    private var transportButtons: some View {
        HStack(spacing: 4) {
            accessoryButton("Previous", systemImage: "backward.fill") {
                session.perform(.media(.previous))
            }
            accessoryButton(session.playPauseLabel, systemImage: session.playPauseSymbol) {
                session.perform(.media(.playPause), feedback: .press)
            }
            accessoryButton("Next", systemImage: "forward.fill") {
                session.perform(.media(.next))
            }
        }
    }

    private func accessoryButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
