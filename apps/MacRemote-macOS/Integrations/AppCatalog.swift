import AppKit
import MacRemoteProtocol

/// The apps a paired phone may open: installed media apps and browsers, plus
/// any app that's currently running.
final class AppCatalog {
    private static let curated = [
        "com.apple.TV",
        "com.apple.Music",
        "com.apple.podcasts",
        "com.apple.QuickTimePlayerX",
        "com.apple.Safari",
        "com.google.Chrome",
        "org.mozilla.firefox",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "org.videolan.vlc",
        "com.colliderli.iina",
        "com.firecore.infuse",
        "tv.plex.desktop",
        "tv.plex.plexamp",
        "org.jellyfin.jellyfinmediaplayer",
        "com.github.iwalton3.jellyfin-media-player",
        "com.spotify.client",
        "com.apple.finder",
    ]

    private static let iconSize = 64
    /// Keeps the app list message well under the protocol's frame limit.
    private static let maxApps = 40

    var onChange: (() -> Void)?
    private(set) var apps: [AppInfo] = []
    private var iconCache: [String: Data] = [:]
    private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?

    init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleRefresh()
                }
            })
        }
    }

    func contains(bundleID: String) -> Bool {
        apps.contains { $0.bundleID == bundleID }
    }

    func url(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.refresh()
            self.onChange?()
        }
    }

    private func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let runningIDs = Set(running.compactMap(\.bundleIdentifier))
        let ownID = Bundle.main.bundleIdentifier

        var result: [AppInfo] = []
        var seen: Set<String> = []

        for bundleID in Self.curated {
            guard let url = url(for: bundleID) else { continue }
            result.append(info(bundleID: bundleID, url: url, isRunning: runningIDs.contains(bundleID)))
            seen.insert(bundleID)
        }

        let others = running
            .compactMap { app -> AppInfo? in
                guard let bundleID = app.bundleIdentifier, bundleID != ownID, !seen.contains(bundleID),
                      let url = app.bundleURL else { return nil }
                return info(bundleID: bundleID, url: url, isRunning: true)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        apps = Array((result + others).prefix(Self.maxApps))
    }

    private func info(bundleID: String, url: URL, isRunning: Bool) -> AppInfo {
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return AppInfo(bundleID: bundleID, name: name, isRunning: isRunning, icon: icon(bundleID: bundleID, url: url))
    }

    private func icon(bundleID: String, url: URL) -> Data? {
        if let cached = iconCache[bundleID] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        let size = Self.iconSize
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        bitmap.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let data = bitmap.representation(using: .png, properties: [:])
        iconCache[bundleID] = data
        return data
    }
}
