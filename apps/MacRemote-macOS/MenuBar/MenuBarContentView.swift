import AppKit
import MacRemoteProtocol
import SwiftUI

/// Menu bar window laid out like the system's own menu bar extras and System Settings:
/// small title-case section headers over grouped, rounded rows, labels leading
/// and controls trailing, 13 pt body text with 11 pt secondary text.
struct MenuBarContentView: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HeaderView()

            if !companion.permissions.canPostEvents {
                if companion.permissions.usesLimitedAccess {
                    LimitedAccessSection()
                } else {
                    PermissionSection()
                }
            }

            DevicesSection()
            OptionsSection()
            ThisMacSection()

            FooterView()
        }
        .padding(16)
        .frame(width: 320)
        .onAppear {
            companion.permissions.refresh()
            companion.launchAtLogin.refresh()
        }
    }
}

// MARK: - Building blocks

/// A titled group of rows on a rounded platter, with an optional footer.
private struct MenuSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }

            VStack(spacing: 0) {
                content
            }
            .background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 10))

            if let footer {
                Text(footer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// One row inside a `MenuSection`: consistent height and insets.
private struct MenuRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

/// Inset separator between rows, aligned with the row text.
private struct RowDivider: View {
    var leadingInset: CGFloat = 10

    var body: some View {
        Divider()
            .padding(.leading, leadingInset)
    }
}

/// A switch row: label leading, switch trailing.
private struct ToggleRow: View {
    var title: String
    @Binding var isOn: Bool

    var body: some View {
        MenuRow {
            Text(title)
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

// MARK: - Header and footer

private struct HeaderView: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("MacRemote")
                    .font(.headline)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    private var statusColor: Color {
        switch companion.server.state {
        case .ready: .green
        case .starting, .stopped: .orange
        case .failed: .red
        }
    }

    private var statusText: String {
        switch companion.server.state {
        case .ready:
            let count = companion.server.connectedSessions.count
            return switch count {
            case 0: "Ready"
            case 1: "1 iPhone connected"
            default: "\(count) iPhones connected"
            }
        case .starting, .stopped:
            return "Starting…"
        case .failed(let message):
            return "Unavailable: \(message)"
        }
    }
}

private struct FooterView: View {
    var body: some View {
        HStack {
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Quit MacRemote") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Permission

private struct PermissionSection: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        let permissions = companion.permissions

        MenuSection(
            title: "Keyboard and Pointer Control",
            footer: "Volume, app launching, and sleep work without it."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 16)
                    Text("Needed for navigation, typing, and the trackpad.")
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 10) {
                    if permissions.usesProtectionOverride {
                        VStack(alignment: .leading, spacing: 4) {
                            step(1, "Open **System & App Protection Override**.")
                            step(2, "Click **+** and add MacRemote Companion.")
                            step(3, "Choose **Bypass System Protections**.")
                        }
                    }

                    HStack(spacing: 8) {
                        Button(permissions.usesProtectionOverride ? "Open Privacy & Security" : "Allow Access…") {
                            permissions.requestAccess()
                        }
                        .buttonStyle(.borderedProminent)
                        if permissions.hasOpenedSettings {
                            Button("Relaunch") {
                                permissions.relaunch()
                            }
                            .buttonStyle(.bordered)
                            .help("Relaunch so macOS applies the permission. If it was already on, remove MacRemote Companion with −, add it again, then relaunch.")
                        }
                    }
                    .controlSize(.small)
                }
                .padding(.leading, 26)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)

            if permissions.usesProtectionOverride {
                RowDivider()
                MenuRow {
                    Text("Chose specific apps instead?")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Confirm") {
                        permissions.setLimitedAccess(true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Set each app to At Any Time. macOS doesn’t report access for specific apps, so confirming hides this card.")
                }
            }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).")
                .monospacedDigit()
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

private struct LimitedAccessSection: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        MenuSection(
            title: "Keyboard and Pointer Control",
            footer: "Works in the apps you chose under System & App Protection Override."
        ) {
            MenuRow {
                Image(systemName: "checklist")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Specific Apps")
                Spacer(minLength: 8)
                Menu {
                    Button("Change Apps…") {
                        companion.permissions.openSettings()
                    }
                    Button("Show Setup Again") {
                        companion.permissions.setLimitedAccess(false)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Options")
            }
        }
    }
}

// MARK: - Devices

private struct DevicesSection: View {
    @Environment(Companion.self) private var companion
    @State private var deviceToRemove: PairedDevice?

    var body: some View {
        let devices = companion.devices.devices

        MenuSection(title: "iPhones", footer: pairingHint(hasDevices: !devices.isEmpty)) {
            if devices.isEmpty {
                MenuRow {
                    Image(systemName: "iphone")
                        .foregroundStyle(.tertiary)
                        .frame(width: 16)
                    Text("No Paired iPhones")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                    if index > 0 {
                        RowDivider(leadingInset: 36)
                    }
                    deviceRow(device)
                }
            }
        }
        .confirmationDialog(
            "Remove “\(deviceToRemove?.name ?? "")”?",
            isPresented: Binding(get: { deviceToRemove != nil }, set: { if !$0 { deviceToRemove = nil } }),
            presenting: deviceToRemove
        ) { device in
            Button("Remove", role: .destructive) {
                companion.devices.revoke(id: device.id)
            }
        } message: { _ in
            Text("This iPhone will be disconnected and must pair again to control this Mac.")
        }

        if let error = companion.devices.lastError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .padding(.horizontal, 4)
        }
    }

    private func deviceRow(_ device: PairedDevice) -> some View {
        let session = companion.server.connectedSessions.first { $0.deviceID == device.id }

        return MenuRow {
            Image(systemName: "iphone")
                .font(.title3)
                .foregroundStyle(session == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if session != nil {
                        Circle()
                            .fill(.green)
                            .frame(width: 6, height: 6)
                        Text("Connected")
                    } else {
                        Text(lastSeenText(device))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Menu {
                if let session {
                    Button("Disconnect") {
                        session.close()
                    }
                    Divider()
                }
                Button("Remove…", role: .destructive) {
                    deviceToRemove = device
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Options for \(device.name)")
        }
        .accessibilityElement(children: .contain)
    }

    private func pairingHint(hasDevices: Bool) -> String? {
        if !companion.pairing.allowsNewPairings {
            return hasDevices ? nil : "Turn on Allow New Pairings to pair an iPhone."
        }
        return hasDevices
            ? "To pair another iPhone, open MacRemote on it and choose this Mac."
            : "To pair, open MacRemote on your iPhone and choose this Mac."
    }

    private func lastSeenText(_ device: PairedDevice) -> String {
        if let lastSeen = device.lastSeen {
            return "Last connected \(lastSeen.formatted(.relative(presentation: .named)))"
        }
        return "Paired \(device.pairedAt.formatted(date: .abbreviated, time: .omitted))"
    }
}

// MARK: - Options

private struct OptionsSection: View {
    @Environment(Companion.self) private var companion

    var body: some View {
        @Bindable var pairing = companion.pairing
        @Bindable var nowPlaying = companion.nowPlaying
        let launchAtLogin = companion.launchAtLogin

        MenuSection(title: "Options", footer: footer) {
            ToggleRow(title: "Allow New Pairings", isOn: $pairing.allowsNewPairings)
            RowDivider()
            ToggleRow(title: "Show What’s Playing", isOn: $nowPlaying.isEnabled)
            RowDivider()
            ToggleRow(
                title: "Open at Login",
                isOn: Binding(
                    get: { launchAtLogin.isEnabled || launchAtLogin.needsApproval },
                    set: { launchAtLogin.setEnabled($0) }
                )
            )
            if launchAtLogin.needsApproval {
                RowDivider()
                MenuRow {
                    Text("Needs approval in Login Items")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Open…") {
                        launchAtLogin.openLoginItemsSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

extension OptionsSection {
    private var footer: String? {
        if let error = companion.launchAtLogin.lastError {
            return error
        }
        let denied = companion.nowPlaying.deniedApps
        if companion.nowPlaying.isEnabled, !denied.isEmpty {
            return "Not allowed for \(denied.formatted(.list(type: .and))). Change this in Privacy & Security → Automation."
        }
        return nil
    }
}

// MARK: - This Mac

private struct ThisMacSection: View {
    @Environment(Companion.self) private var companion
    @State private var copied = false

    var body: some View {
        MenuSection(title: "This Mac", footer: "Use the address when your iPhone can’t find this Mac automatically.") {
            MenuRow {
                Text("Name")
                Spacer(minLength: 8)
                Text(companion.server.advertisedName ?? companion.macName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            RowDivider()
            MenuRow {
                Text("Address")
                Spacer(minLength: 8)
                if let address {
                    Text(address)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.borderless)
                    .help("Copy Address")
                    .accessibilityLabel("Copy Address")
                } else {
                    Text("Not available")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var address: String? {
        guard case .ready(let port) = companion.server.state, let ip = companion.addresses.first else { return nil }
        return "\(ip):\(port)"
    }
}
