import MacRemoteProtocol
import SwiftUI

struct SettingsView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("iPhone", text: $settings.deviceName)
                            .textInputAutocapitalization(.words)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("This iPhone")
                }

                Section("Controls") {
                    Toggle("Haptic Feedback", isOn: $settings.hapticsEnabled)
                    Toggle("Natural Scrolling", isOn: $settings.naturalScrolling)
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Pointer Speed") {
                            Text(settings.pointerSpeed, format: .number.precision(.fractionLength(1)))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.pointerSpeed, in: 0.5...3, step: 0.1) {
                            Text("Pointer Speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise")
                                .foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Image(systemName: "hare")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Appearance") {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(AppearancePreference.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                }

                if let status = session.status, session.isConnected {
                    Section("Connected Mac") {
                        LabeledContent("Name", value: status.macName)
                        if let app = status.frontmostApp {
                            LabeledContent("Active App", value: app)
                        }
                        if let output = status.outputDevice {
                            LabeledContent("Sound Output", value: output)
                        }
                        LabeledContent("Keyboard & Pointer") {
                            Text(status.inputPermissionGranted ? "Allowed" : "Not Allowed")
                                .foregroundStyle(status.inputPermissionGranted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        }
                        if let roundTrip = session.roundTrip {
                            LabeledContent("Latency", value: "\(Int(roundTrip.inMilliseconds)) ms")
                        }
                    }
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.shortVersion)
                    LabeledContent("Protocol", value: "Version \(RemoteProtocol.version)")
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
    }
}

private extension Bundle {
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}

private extension Duration {
    var inMilliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
