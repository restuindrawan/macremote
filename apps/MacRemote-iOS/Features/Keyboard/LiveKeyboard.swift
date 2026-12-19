import SwiftUI
import UIKit

/// Invisible view that owns the system keyboard and forwards each keystroke.
final class KeyInputView: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onResign: (() -> Void)?

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default

    override var canBecomeFirstResponder: Bool { true }

    // Always report text so Delete keeps working on an empty field.
    var hasText: Bool { true }

    func insertText(_ text: String) {
        onText?(text)
    }

    func deleteBackward() {
        onDelete?()
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }
}

struct LiveKeyboard: UIViewRepresentable {
    @Binding var isActive: Bool
    var onText: (String) -> Void
    var onDelete: () -> Void

    func makeUIView(context: Context) -> KeyInputView {
        KeyInputView()
    }

    func updateUIView(_ view: KeyInputView, context: Context) {
        view.onText = onText
        view.onDelete = onDelete
        view.onResign = { [binding = $isActive] in
            if binding.wrappedValue { binding.wrappedValue = false }
        }

        if isActive, !view.isFirstResponder {
            Task { @MainActor in view.becomeFirstResponder() }
        } else if !isActive, view.isFirstResponder {
            Task { @MainActor in view.resignFirstResponder() }
        }
    }
}

/// Hosts the hidden keyboard and sends each keystroke to the Mac while `isActive` is true.
/// Typing stops when the connection drops, or when the view leaves the screen, since
/// UIKit then takes first-responder status away from the hidden view.
private struct LiveTypingModifier: ViewModifier {
    @Environment(RemoteSession.self) private var session
    @Binding var isActive: Bool
    var onInsert: (String) -> Void
    var onDelete: () -> Void

    func body(content: Content) -> some View {
        content
            .background {
                LiveKeyboard(isActive: $isActive, onText: send, onDelete: delete)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .accessibilityHidden(true)
            }
            .onChange(of: session.controlsEnabled) { _, enabled in
                // Short reconnects keep the keyboard up; a real disconnect closes it.
                if !enabled { isActive = false }
            }
    }

    private func send(_ text: String) {
        switch text {
        case "\n":
            session.perform(.key(.returnKey, modifiers: []), feedback: .tick)
            onInsert("⏎")
        case "\t":
            session.perform(.key(.tab, modifiers: []), feedback: .tick)
            onInsert("⇥")
        default:
            session.perform(.text(text), feedback: .tick)
            onInsert(text)
        }
    }

    private func delete() {
        session.perform(.key(.delete, modifiers: []), feedback: .tick)
        onDelete()
    }
}

extension View {
    /// Sends keystrokes from the iPhone keyboard straight to the Mac while `isActive` is true.
    func liveTyping(
        isActive: Binding<Bool>,
        onInsert: @escaping (String) -> Void = { _ in },
        onDelete: @escaping () -> Void = {}
    ) -> some View {
        modifier(LiveTypingModifier(isActive: isActive, onInsert: onInsert, onDelete: onDelete))
    }
}
