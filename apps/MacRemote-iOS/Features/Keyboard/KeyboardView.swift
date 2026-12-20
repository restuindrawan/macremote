import MacRemoteProtocol
import SwiftUI

struct KeyboardView: View {
    @Environment(RemoteSession.self) private var session
    @Environment(AppSettings.self) private var settings
    @State private var isTyping = false
    @State private var echo = ""
    @State private var draft = ""
    @State private var pendingConfirmation: RemoteShortcut?
    @FocusState private var draftFocused: Bool

    var body: some View {
        List {
            liveTypingSection
            sendTextSection
            KeysSection()
            shortcutSection("Shortcuts", RemoteShortcut.common)
            shortcutSection("System", RemoteShortcut.system)
        }
        .headerProminence(.increased)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .liveTyping(isActive: $isTyping, onInsert: appendEcho) {
            if !echo.isEmpty { echo.removeLast() }
        }
        .confirmationDialog(
            pendingConfirmation?.confirmationTitle ?? "",
            isPresented: Binding(
                get: { pendingConfirmation != nil },
                set: { if !$0 { pendingConfirmation = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingConfirmation
        ) { shortcut in
            Button(shortcut.title, role: .destructive) {
                session.perform(shortcut.command, feedback: .press)
            }
        } message: { shortcut in
            Text(shortcut.confirmationMessage ?? "")
        }
    }

    // MARK: Sections

    private var liveTypingSection: some View {
        Section {
            Button {
                draftFocused = false
                withAnimation(.smooth) { isTyping.toggle() }
                Haptics.tap()
            } label: {
                Label(
                    isTyping ? "Hide Keyboard" : "Type on Mac",
                    systemImage: isTyping ? "keyboard.chevron.compact.down" : "keyboard"
                )
                .contentTransition(.symbolEffect(.replace))
            }

            if isTyping || !echo.isEmpty {
                Text(echo.isEmpty ? "Start typing…" : echo)
                    .font(.body.monospaced())
                    .foregroundStyle(echo.isEmpty ? .secondary : .primary)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .accessibilityLabel(echo.isEmpty ? "Nothing typed yet" : "Recently typed: \(echo)")
            }
        } header: {
            Text("Live Typing")
        }
    }

    private var sendTextSection: some View {
        @Bindable var settings = settings

        return Section {
            HStack(spacing: 8) {
                TextField("Text to send", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .focused($draftFocused)
                    .onSubmit(sendDraft)
                    .onChange(of: draftFocused) { _, focused in
                        if focused { isTyping = false }
                    }

                if !draft.isEmpty {
                    Button(action: sendDraft) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Send")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: draft.isEmpty)

            Toggle("Press Return After Sending", isOn: $settings.pressReturnAfterSending)
        } header: {
            Text("Send Text")
        }
    }

    private func shortcutSection(_ title: String, _ shortcuts: [RemoteShortcut]) -> some View {
        Section(title) {
            ForEach(shortcuts) { shortcut in
                Button(role: shortcut.isDestructive ? .destructive : nil) {
                    if shortcut.needsConfirmation {
                        Haptics.warning()
                        pendingConfirmation = shortcut
                    } else {
                        session.perform(shortcut.command)
                    }
                } label: {
                    LabeledContent {
                        if let keys = shortcut.keys {
                            KeyComboLabel(keys: keys)
                                .accessibilityLabel(shortcut.spokenKeys ?? keys)
                        }
                    } label: {
                        Label {
                            Text(shortcut.title)
                                .foregroundStyle(shortcut.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        } icon: {
                            Image(systemName: shortcut.systemImage)
                                .foregroundStyle(shortcut.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                        }
                    }
                }
            }
        }
    }

    // MARK: Typing

    private func appendEcho(_ text: String) {
        echo = String((echo + text).suffix(80))
    }

    private func sendDraft() {
        let text = String(draft.prefix(ProtocolLimits.maxTextLength))
        guard !text.isEmpty else { return }
        if session.perform(.text(text), feedback: .press) {
            if settings.pressReturnAfterSending {
                session.send(.key(.returnKey, modifiers: []))
            }
            draft = ""
        }
        // Stay in the field so the next text can follow right away.
        draftFocused = true
    }
}

/// Special keys in a 4 × 3 grid of labeled keycaps.
private struct KeysSection: View {
    @Environment(RemoteSession.self) private var session

    private struct KeyItem: Identifiable {
        var title: String
        var systemImage: String
        var key: Key
        var repeats = false
        var id: String { title }
    }

    private let keys: [KeyItem] = [
        KeyItem(title: "Esc", systemImage: "escape", key: .escape),
        KeyItem(title: "Tab", systemImage: "arrow.right.to.line", key: .tab),
        KeyItem(title: "Space", systemImage: "space", key: .space, repeats: true),
        KeyItem(title: "Return", systemImage: "return", key: .returnKey),
        KeyItem(title: "Delete", systemImage: "delete.left", key: .delete, repeats: true),
        KeyItem(title: "Fwd Delete", systemImage: "delete.right", key: .forwardDelete, repeats: true),
        KeyItem(title: "Page Up", systemImage: "arrow.up.to.line", key: .pageUp, repeats: true),
        KeyItem(title: "Page Down", systemImage: "arrow.down.to.line", key: .pageDown, repeats: true),
        KeyItem(title: "Left", systemImage: "arrow.left", key: .left, repeats: true),
        KeyItem(title: "Up", systemImage: "arrow.up", key: .up, repeats: true),
        KeyItem(title: "Down", systemImage: "arrow.down", key: .down, repeats: true),
        KeyItem(title: "Right", systemImage: "arrow.right", key: .right, repeats: true),
    ]

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // Three rows of four in portrait, two rows of six in landscape.
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: verticalSizeClass == .compact ? 6 : 4)

        Section("Keys") {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(keys) { item in
                    KeyCapButton(title: item.title, systemImage: item.systemImage, repeatsWhileHeld: item.repeats) {
                        session.perform(.key(item.key, modifiers: []), feedback: item.repeats ? .tick : .tap)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }
}

struct RemoteShortcut: Identifiable, Equatable {
    var id: String { title }
    var title: String
    /// Key combination shown at the trailing edge, using Mac key symbols.
    var keys: String?
    var spokenKeys: String?
    var systemImage: String
    var command: Command
    var isDestructive = false
    var confirmationTitle: String? = nil
    var confirmationMessage: String? = nil

    var needsConfirmation: Bool { confirmationTitle != nil }

    static let common: [RemoteShortcut] = [
        RemoteShortcut(title: "Spotlight", keys: "⌘ Space", spokenKeys: "Command Space", systemImage: "magnifyingglass", command: .key(.space, modifiers: [.command])),
        RemoteShortcut(title: "Switch App", keys: "⌘ Tab", spokenKeys: "Command Tab", systemImage: "square.on.square", command: .key(.tab, modifiers: [.command])),
        RemoteShortcut(title: "Full Screen", keys: "⌃⌘F", spokenKeys: "Control Command F", systemImage: "arrow.up.left.and.arrow.down.right", command: .key(.f, modifiers: [.control, .command])),
        RemoteShortcut(title: "Video Full Screen", keys: "F", systemImage: "rectangle.inset.filled", command: .key(.f, modifiers: [])),
        RemoteShortcut(title: "Find", keys: "⌘F", spokenKeys: "Command F", systemImage: "text.magnifyingglass", command: .key(.f, modifiers: [.command])),
        RemoteShortcut(title: "Address Bar", keys: "⌘L", spokenKeys: "Command L", systemImage: "link", command: .key(.l, modifiers: [.command])),
        RemoteShortcut(title: "New Tab", keys: "⌘T", spokenKeys: "Command T", systemImage: "plus.square.on.square", command: .key(.t, modifiers: [.command])),
        RemoteShortcut(title: "Close Tab", keys: "⌘W", spokenKeys: "Command W", systemImage: "xmark.square", command: .key(.w, modifiers: [.command])),
        RemoteShortcut(title: "Reload", keys: "⌘R", spokenKeys: "Command R", systemImage: "arrow.clockwise", command: .key(.r, modifiers: [.command])),
        RemoteShortcut(
            title: "Quit App",
            keys: "⌘Q",
            spokenKeys: "Command Q",
            systemImage: "xmark.app",
            command: .key(.q, modifiers: [.command]),
            confirmationTitle: "Quit the frontmost app?",
            confirmationMessage: "Unsaved changes in that app may be lost."
        ),
    ]

    static let system: [RemoteShortcut] = [
        RemoteShortcut(
            title: "Turn Off Display",
            systemImage: "display",
            command: .system(.displaySleep),
            confirmationTitle: "Turn off the Mac’s display?",
            confirmationMessage: "Move the pointer or press a key to turn it back on."
        ),
        RemoteShortcut(
            title: "Sleep Mac",
            systemImage: "moon.zzz",
            command: .system(.sleep),
            isDestructive: true,
            confirmationTitle: "Put the Mac to sleep?",
            confirmationMessage: "Your iPhone will disconnect. Wake the Mac with its keyboard, mouse, or power button."
        ),
    ]
}
