import UIKit

/// Haptic feedback that respects the user's setting.
enum Haptics {
    static var isEnabled = true

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    /// Standard button press.
    static func tap() {
        guard isEnabled else { return }
        light.impactOccurred()
    }

    /// Primary action such as Select or Play/Pause.
    static func press() {
        guard isEnabled else { return }
        medium.impactOccurred()
    }

    /// Very light feedback for repeated input like key auto-repeat.
    static func tick() {
        guard isEnabled else { return }
        soft.impactOccurred(intensity: 0.6)
    }

    static func selectionChanged() {
        guard isEnabled else { return }
        selection.selectionChanged()
    }

    static func success() {
        guard isEnabled else { return }
        notification.notificationOccurred(.success)
    }

    static func warning() {
        guard isEnabled else { return }
        notification.notificationOccurred(.warning)
    }

    static func error() {
        guard isEnabled else { return }
        notification.notificationOccurred(.error)
    }
}
