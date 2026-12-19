import SwiftUI

/// Layout constants shared by every remote screen.
enum Metrics {
    /// Horizontal margin for screens that aren't lists.
    static let margin: CGFloat = 20
    /// Spacing between controls in a row.
    static let controlSpacing: CGFloat = 12
    /// Corner radius for large touch surfaces such as the trackpad.
    static let surfaceRadius: CGFloat = 28
}

// Liquid Glass is reserved for floating controls (D-pad, transport, click buttons).
// Surfaces use system fills, and controls inside lists use standard bordered styles,
// so glass never sits on top of glass.

/// Secondary floating control: an icon-only glass capsule. The title is its accessibility label.
struct ControlButton: View {
    var title: String
    var systemImage: String
    var repeatsWhileHeld = false
    /// Highlights the button, for example while a mode it toggles is on.
    var isProminent = false
    var action: () -> Void

    /// Fixed icon height so every control button matches, whatever the symbol's shape.
    @ScaledMetric(relativeTo: .body) private var iconHeight: CGFloat = 30
    /// Bounces the symbol on each tap. The result appears on the Mac, so this confirms the tap here.
    @State private var taps = 0

    var body: some View {
        let button = Button {
            taps += 1
            action()
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .imageScale(.large)
                .frame(maxWidth: .infinity)
                .frame(height: iconHeight)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: taps)
        }
        .controlSize(.large)
        .buttonRepeatBehavior(repeatsWhileHeld ? .enabled : .disabled)

        if isProminent {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

/// Circular floating control for media transport. The prominent variant marks the primary action.
struct RoundControlButton: View {
    var title: String
    var systemImage: String
    var diameter: CGFloat
    var isProminent = false
    var action: () -> Void

    @State private var taps = 0

    var body: some View {
        let button = Button {
            taps += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.32, weight: .semibold))
                .frame(width: diameter, height: diameter)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: taps)
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(title)

        if isProminent {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

/// A key inside a list: a solid keycap with a symbol over a short caption, styled
/// like the system keyboard so it stays legible in a dark room.
struct KeyCapButton: View {
    var title: String
    var systemImage: String
    var repeatsWhileHeld = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(KeyCapStyle())
        .buttonRepeatBehavior(repeatsWhileHeld ? .enabled : .disabled)
        .accessibilityLabel(title)
    }
}

/// Fill shared by keycaps and key-combination chips.
enum KeyCapColors {
    static let fill = Color(uiColor: .systemGray4)
    static let pressedFill = Color(uiColor: .systemGray2)
}

private struct KeyCapStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        KeyCapBody(configuration: configuration)
    }
}

private struct KeyCapBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(.primary)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(configuration.isPressed ? KeyCapColors.pressedFill : KeyCapColors.fill)
            }
            .contentShape(.rect(cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// A key combination such as "⌘ Space", drawn as a small keycap.
struct KeyComboLabel: View {
    var keys: String

    var body: some View {
        Text(keys)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(KeyCapColors.fill, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

/// Fill for large touch surfaces: a system fill with a hairline edge.
struct RemoteSurface<S: InsettableShape>: View {
    var shape: S

    var body: some View {
        shape
            .fill(.fill.tertiary)
            .overlay {
                shape.strokeBorder(.separator, lineWidth: 0.5)
            }
    }
}

/// Presses down like a Home Screen icon. Skips the scale with Reduce Motion.
struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressScaleBody(configuration: configuration)
    }
}

private struct PressScaleBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}
