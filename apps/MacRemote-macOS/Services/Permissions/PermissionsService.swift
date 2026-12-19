import AppKit
import ApplicationServices
import CoreGraphics

/// Tracks whether the companion may post keyboard and mouse events (the `PostEvent` privilege).
///
/// - Before macOS 27.3 this appears under Privacy & Security → Accessibility.
/// - From macOS 27.3 it appears under Privacy & Security → System & App Protection
///   Override. Requesting access no longer shows a prompt or adds the app to the
///   list, so the user adds it with + in System Settings.
///
/// The system doesn't notify on changes, so status is re-checked on a timer.
/// `CGPreflightPostEventAccess()` can keep reporting the state from launch, so
/// `AXIsProcessTrusted()`, which is evaluated live, is checked as well.
@Observable
final class PermissionsService {
    private static let limitedAccessKey = "permissions.limitedAccess"

    private(set) var canPostEvents = false
    /// The user granted access to specific apps only ("Choose Apps" on macOS 27.3+).
    /// No public API reports per-app grants, so input is attempted and works for those apps.
    private(set) var usesLimitedAccess = false
    /// Set after the user opens System Settings from the setup card.
    private(set) var hasOpenedSettings = false

    /// Whether commands that synthesize input should be attempted.
    var allowsInput: Bool { canPostEvents || usesLimitedAccess }

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var hasRequestedThisLaunch = false

    /// macOS 27.3 moved the privilege from Accessibility to System & App Protection Override.
    let usesProtectionOverride = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
    )

    var settingName: String {
        usesProtectionOverride ? "System & App Protection Override" : "Accessibility"
    }

    init() {
        usesLimitedAccess = UserDefaults.standard.bool(forKey: Self.limitedAccessKey)
        canPostEvents = Self.checkAccess()
        startPolling()
    }

    func refresh() {
        let granted = Self.checkAccess()
        guard granted != canPostEvents else { return }
        canPostEvents = granted
        if granted, usesLimitedAccess {
            setLimitedAccess(false)
        }
        onChange?()
    }

    /// Registers the request with the system and opens the relevant settings.
    func requestAccess() {
        hasRequestedThisLaunch = true
        // Before 27.3 this shows a prompt. On 27.3+ it only lists the app under
        // "Recently requested" when the user clicks + in System Settings.
        let granted = CGRequestPostEventAccess()
        if !granted {
            openSettings()
        }
        refresh()
    }

    /// Registers the request once per launch, the first time a phone needs input access.
    /// Doesn't open System Settings, since the user is probably on the couch.
    func requestAccessIfNeeded() {
        guard !allowsInput, !hasRequestedThisLaunch else { return }
        hasRequestedThisLaunch = true
        _ = CGRequestPostEventAccess()
    }

    func openSettings() {
        hasOpenedSettings = true
        // There's no documented link to System & App Protection Override; the
        // Accessibility anchor opens Privacy & Security on 27.3+.
        let link = usesProtectionOverride
            ? "x-apple.systempreferences:com.apple.preference.security"
            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    func setLimitedAccess(_ limited: Bool) {
        usesLimitedAccess = limited
        UserDefaults.standard.set(limited, forKey: Self.limitedAccessKey)
        onChange?()
    }

    /// Relaunches the companion so the system re-evaluates its privileges.
    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            openSettings()
        }
    }

    private static func checkAccess() -> Bool {
        CGPreflightPostEventAccess() || AXIsProcessTrusted()
    }

    private func startPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.refresh()
            }
        }
    }
}
