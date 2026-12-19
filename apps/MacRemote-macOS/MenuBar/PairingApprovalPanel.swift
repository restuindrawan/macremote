import AppKit
import SwiftUI

/// Floating window asking the person at the Mac to confirm a pairing code.
final class PairingApprovalPanel {
    private var panel: NSPanel?
    private var decision: ((Bool) -> Void)?
    private var closeObserver: NSObjectProtocol?

    func show(deviceName: String, code: String, decision: @escaping (Bool) -> Void) {
        close()
        self.decision = decision

        let view = PairingApprovalView(deviceName: deviceName, code: code) { [weak self] approved in
            self?.decide(approved)
        }
        let hosting = NSHostingView(rootView: view)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 320),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Pair iPhone"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        panel.center()

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.decide(false)
            }
        }

        self.panel = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
        closeObserver = nil
        decision = nil
        panel?.close()
        panel = nil
    }

    private func decide(_ approved: Bool) {
        let decision = decision
        self.decision = nil
        close()
        decision?(approved)
    }
}

private struct PairingApprovalView: View {
    var deviceName: String
    var code: String
    var onDecision: (Bool) -> Void

    private var formattedCode: String {
        "\(code.prefix(3)) \(code.suffix(3))"
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tint)
                .padding(.top, 8)

            VStack(spacing: 6) {
                Text("Pair “\(deviceName)”?")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text("Make sure your iPhone shows the same code. Paired iPhones can control this Mac’s keyboard, pointer, and media.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(formattedCode)
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .kerning(3)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .glassEffect(.regular.tint(.accentColor.opacity(0.2)), in: .rect(cornerRadius: 18))
                .accessibilityLabel("Code \(code.map { String($0) }.joined(separator: " "))")

            HStack(spacing: 12) {
                Button("Don’t Pair") { onDecision(false) }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button("Pair") { onDecision(true) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .padding(.bottom, 4)
        }
        .padding(28)
        .frame(width: 380)
    }
}
