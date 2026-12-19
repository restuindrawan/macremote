import SwiftUI

/// Lists paired and nearby Macs, and hosts the pairing flow.
struct DevicesView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var showingManualConnect = false
    @State private var macPendingForget: PairedMac?
    /// Set once pairing starts here, so the sheet closes when the new Mac connects.
    @State private var pairedInThisSheet = false
    /// Shows the success state briefly before the sheet closes.
    @State private var pairingSucceeded = false
    @State private var lastCode: String?

    /// Pairing stays on screen from the first request until the sheet closes, including the
    /// moment between the Mac's approval and the first authenticated connection.
    private var showsPairing: Bool {
        session.isPairing || pairingSucceeded || (pairedInThisSheet && session.phase == .connecting)
    }

    private var pairingCode: String? {
        if case .pairing(let code) = session.phase, let code { return code }
        return lastCode
    }

    var body: some View {
        NavigationStack {
            Group {
                if showsPairing {
                    PairingView(macName: session.macName ?? "Mac", code: pairingCode, isComplete: pairingSucceeded)
                        .transition(.blurReplace)
                } else {
                    deviceList
                        .transition(.blurReplace)
                }
            }
            .animation(.smooth, value: showsPairing)
            .navigationTitle(showsPairing ? "Pair Mac" : "Macs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsPairing {
                    if !pairingSucceeded {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .cancel) {
                                pairedInThisSheet = false
                                session.cancelPairing()
                            }
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showingManualConnect) {
                ManualConnectView()
            }
            .confirmationDialog(
                "Forget \(macPendingForget?.name ?? "this Mac")?",
                isPresented: Binding(
                    get: { macPendingForget != nil },
                    set: { if !$0 { macPendingForget = nil } }
                ),
                titleVisibility: .visible,
                presenting: macPendingForget
            ) { mac in
                Button("Forget Mac", role: .destructive) {
                    session.forget(mac)
                }
            } message: { _ in
                Text("You’ll need to pair again to control it. To fully revoke access, also remove this iPhone in MacRemote Companion on the Mac.")
            }
        }
        .onChange(of: session.phase) { _, newPhase in
            if case .pairing(let code) = newPhase {
                pairedInThisSheet = true
                if let code { lastCode = code }
            } else if newPhase == .connected, pairedInThisSheet {
                pairedInThisSheet = false
                withAnimation(.smooth) { pairingSucceeded = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.1))
                    dismiss()
                }
            } else if case .failed = newPhase {
                pairedInThisSheet = false
            }
        }
        .interactiveDismissDisabled(session.isPairing)
    }

    private var unpairedNearby: [DiscoveredMac] {
        let pairedIDs = Set(session.store.macs.map(\.id))
        return session.discovery.macs.filter { mac in
            guard let macID = mac.macID else { return true }
            return !pairedIDs.contains(macID)
        }
    }

    private var deviceList: some View {
        List {
            if case .failed(let failure) = session.phase {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failure.title)
                            Text(failure.message)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if session.needsRepair {
                        Button("Pair Again", action: session.repairSelectedMac)
                    } else {
                        Button("Try Again", action: session.retryNow)
                    }
                }
            }

            if !session.store.macs.isEmpty {
                Section("My Macs") {
                    ForEach(session.store.macs) { mac in
                        pairedRow(mac)
                    }
                }
            }

            Section {
                if session.discovery.state == .permissionDenied {
                    localNetworkDeniedRows
                } else if unpairedNearby.isEmpty {
                    Text(session.store.macs.isEmpty ? "Open MacRemote Companion on your Mac." : "No Other Macs")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(unpairedNearby) { mac in
                        Button {
                            session.pair(with: mac)
                        } label: {
                            Label {
                                Text(mac.name)
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "macbook")
                            }
                        }
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Nearby")
                    if session.discovery.state == .browsing {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
            }

            Section {
                Button("Connect by Address…") {
                    showingManualConnect = true
                }
            }
        }
    }

    private func pairedRow(_ mac: PairedMac) -> some View {
        let isSelected = session.selectedMac?.id == mac.id
        let isNearby = session.discovery.mac(withID: mac.id) != nil
        let detail = isSelected ? session.statusDescription : (isNearby ? "Nearby" : "Not Nearby")

        return Button {
            if isSelected, session.isConnected {
                dismiss()
            } else {
                session.connect(toPaired: mac.id)
            }
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mac.name)
                            .foregroundStyle(.primary)
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "macbook")
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Selected")
                }
            }
        }
        .swipeActions {
            Button("Forget", role: .destructive) {
                macPendingForget = mac
            }
        }
        .contextMenu {
            Button("Forget Mac", systemImage: "trash", role: .destructive) {
                macPendingForget = mac
            }
        }
    }

    @ViewBuilder
    private var localNetworkDeniedRows: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Local Network Access Is Off")
            }
        } icon: {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(.orange)
        }
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }
}

struct PairingView: View {
    var macName: String
    var code: String?
    var isComplete = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: isComplete ? "checkmark.circle.fill" : "macbook.and.iphone")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(isComplete ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: code == nil && !isComplete)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(isComplete ? "Paired with \(macName)" : "Pair with \(macName)")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                if !isComplete {
                    Text(code == nil ? "Connecting securely…" : "Click Pair on your Mac if the codes match.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 32)

            Group {
                if isComplete {
                    Color.clear
                        .frame(height: 90)
                } else if let code {
                    Text(code)
                        .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                        .kerning(4)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 16)
                        .background {
                            RemoteSurface(shape: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .accessibilityLabel("Pairing code \(code.filter(\.isNumber).map { String($0) }.joined(separator: " "))")
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .frame(height: 90)
                }
            }
            .animation(.spring(duration: 0.4, bounce: 0.3), value: code)

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth, value: isComplete)
    }
}

struct ManualConnectView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var port = "47863"

    private var isValid: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && UInt16(port) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Address") {
                        TextField("192.168.1.20", text: $host)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Port") {
                        TextField("47863", text: $port)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                } footer: {
                    Text("Shown in the MacRemote menu on your Mac.")
                }
            }
            .navigationTitle("Connect by Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect", role: .confirm) {
                        session.connectManually(host: host, port: UInt16(port) ?? 0)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
