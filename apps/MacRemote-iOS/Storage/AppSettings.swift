import SwiftUI

enum AppearancePreference: String, CaseIterable, Identifiable {
    case dark, system, light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .system: "System"
        case .light: "Light"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .system: nil
        case .light: .light
        }
    }
}

/// User preferences stored in `UserDefaults`.
@Observable
final class AppSettings {
    private enum Key {
        static let haptics = "settings.haptics"
        static let appearance = "settings.appearance"
        static let pointerSpeed = "settings.pointerSpeed"
        static let naturalScrolling = "settings.naturalScrolling"
        static let pressReturnAfterSending = "settings.pressReturnAfterSending"
        static let deviceName = "settings.deviceName"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var hapticsEnabled: Bool {
        didSet {
            defaults.set(hapticsEnabled, forKey: Key.haptics)
            Haptics.isEnabled = hapticsEnabled
        }
    }

    var appearance: AppearancePreference {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// Pointer speed multiplier, 0.5–3.
    var pointerSpeed: Double {
        didSet { defaults.set(pointerSpeed, forKey: Key.pointerSpeed) }
    }

    /// Content follows your fingers, like a Mac trackpad with natural scrolling.
    var naturalScrolling: Bool {
        didSet { defaults.set(naturalScrolling, forKey: Key.naturalScrolling) }
    }

    /// Presses Return on the Mac after Send Text, for searches and address bars.
    var pressReturnAfterSending: Bool {
        didSet { defaults.set(pressReturnAfterSending, forKey: Key.pressReturnAfterSending) }
    }

    /// Name shown on the Mac while pairing.
    var deviceName: String {
        didSet { defaults.set(deviceName, forKey: Key.deviceName) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.haptics: true,
            Key.appearance: AppearancePreference.dark.rawValue,
            Key.pointerSpeed: 1.4,
            Key.naturalScrolling: true,
            Key.pressReturnAfterSending: true,
        ])

        hapticsEnabled = defaults.bool(forKey: Key.haptics)
        appearance = AppearancePreference(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .dark
        pointerSpeed = defaults.double(forKey: Key.pointerSpeed)
        naturalScrolling = defaults.bool(forKey: Key.naturalScrolling)
        pressReturnAfterSending = defaults.bool(forKey: Key.pressReturnAfterSending)
        deviceName = defaults.string(forKey: Key.deviceName) ?? UIDevice.current.name
        Haptics.isEnabled = hapticsEnabled
    }
}
