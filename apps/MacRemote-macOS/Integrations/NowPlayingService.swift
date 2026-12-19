import AppKit
import MacRemoteProtocol

/// Works out which media app the iPhone controls, and what it's playing.
///
/// macOS has no public API for another app's Now Playing item, so supported players
/// and the frontmost browser are asked through AppleScript. macOS asks the user once
/// per app (Automation). Queries run only while the setting is on and an iPhone is
/// connected. Without them, commands fall back to the system media keys.
///
/// The target is chosen in this order, so what the iPhone shows is what it controls:
/// 1. The frontmost app, if it's a player with something loaded.
/// 2. The frontmost browser, if it's showing a media site.
/// 3. A player that's playing, then one that's paused, keeping the previous choice when possible.
/// 4. A background browser showing a media site, when no player has anything loaded.
@Observable
final class NowPlayingService {
    private static let enabledKey = "showNowPlaying"
    private static let pollInterval: Duration = .seconds(2)
    private static let maxTextLength = 200

    private struct App {
        let bundleID: String
        let name: String
        let script: String
    }

    private struct BrowserItem {
        let bundleID: String
        let site: MediaSite
        let item: NowPlaying
    }

    /// Each script returns `state ‖ tab ‖ title ‖ tab ‖ subtitle`, or "" when nothing is loaded.
    /// Scripts use `character id 9` because `tab` is a class name in browser dictionaries.
    private static let players: [App] = [
        App(bundleID: "com.apple.Music", name: "Music", script: trackScript(bundleID: "com.apple.Music")),
        App(bundleID: "com.apple.TV", name: "TV", script: trackScript(bundleID: "com.apple.TV")),
        App(bundleID: "com.spotify.client", name: "Spotify", script: """
            with timeout of 3 seconds
                tell application id "com.spotify.client"
                    if player state is stopped then return ""
                    set sep to character id 9
                    set subtitle to ""
                    try
                        set subtitle to artist of current track
                    end try
                    return (player state as text) & sep & (name of current track) & sep & subtitle
                end tell
            end timeout
            """),
        App(bundleID: "org.videolan.vlc", name: "VLC", script: """
            with timeout of 3 seconds
                tell application id "org.videolan.vlc"
                    set sep to character id 9
                    try
                        set itemName to name of current item
                    on error
                        return ""
                    end try
                    if playing then
                        return "playing" & sep & itemName & sep & ""
                    end if
                    return "paused" & sep & itemName & sep & ""
                end tell
            end timeout
            """),
        App(bundleID: "com.apple.QuickTimePlayerX", name: "QuickTime Player", script: """
            with timeout of 3 seconds
                tell application id "com.apple.QuickTimePlayerX"
                    if (count of documents) is 0 then return ""
                    set sep to character id 9
                    set doc to front document
                    if playing of doc then
                        return "playing" & sep & (name of doc) & sep & ""
                    end if
                    return "paused" & sep & (name of doc) & sep & ""
                end tell
            end timeout
            """),
    ]

    /// Each script returns `title ‖ tab ‖ URL` for the front window's active tab.
    private static let browsers: [App] = [
        App(bundleID: "com.apple.Safari", name: "Safari", script: """
            with timeout of 3 seconds
                tell application id "com.apple.Safari"
                    if (count of windows) is 0 then return ""
                    set t to current tab of front window
                    return (name of t) & (character id 9) & (URL of t)
                end tell
            end timeout
            """),
        App(bundleID: "com.google.Chrome", name: "Google Chrome", script: chromiumScript(bundleID: "com.google.Chrome")),
        App(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", script: chromiumScript(bundleID: "com.microsoft.edgemac")),
        App(bundleID: "com.brave.Browser", name: "Brave", script: chromiumScript(bundleID: "com.brave.Browser")),
        App(bundleID: "company.thebrowser.Browser", name: "Arc", script: chromiumScript(bundleID: "company.thebrowser.Browser")),
    ]

    /// Music and TV share a scripting dictionary.
    private static func trackScript(bundleID: String) -> String {
        """
        with timeout of 3 seconds
            tell application id "\(bundleID)"
                if player state is stopped then return ""
                set sep to character id 9
                set t to current track
                set subtitle to ""
                try
                    set subtitle to show of t
                end try
                if subtitle is "" then
                    try
                        set subtitle to artist of t
                    end try
                end if
                return (player state as text) & sep & (name of t) & sep & subtitle
            end tell
        end timeout
        """
    }

    private static func chromiumScript(bundleID: String) -> String {
        """
        with timeout of 3 seconds
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return ""
                set t to active tab of front window
                return (title of t) & (character id 9) & (URL of t)
            end tell
        end timeout
        """
    }

    /// Sites whose pages are treated as media when the browser is in front.
    private static let mediaSites: [(host: String, name: String)] = [
        ("music.youtube.com", "YouTube Music"), ("netflix.com", "Netflix"), ("primevideo.com", "Prime Video"),
        ("disneyplus.com", "Disney+"), ("hotstar.com", "Disney+ Hotstar"), ("hulu.com", "Hulu"), ("max.com", "Max"),
        ("twitch.tv", "Twitch"), ("vimeo.com", "Vimeo"), ("open.spotify.com", "Spotify"), ("soundcloud.com", "SoundCloud"),
        ("tv.apple.com", "Apple TV"), ("music.apple.com", "Apple Music"), ("app.plex.tv", "Plex"),
        ("crunchyroll.com", "Crunchyroll"), ("dailymotion.com", "Dailymotion"), ("bilibili.com", "bilibili"),
        ("vidio.com", "Vidio"), ("viu.com", "Viu"), ("iq.com", "iQIYI"), ("wetv.vip", "WeTV"),
    ]

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            deniedApps.removeAll()
            if isEnabled {
                // Ask running apps now, so any permission prompts appear while the user is at the Mac.
                Task { await refresh() }
            } else {
                playerItems = [:]
                browserItems = [:]
                target = .system
                update(nil)
            }
        }
    }

    private(set) var current: NowPlaying?
    /// Apps the user didn't allow. They're skipped until the setting is turned on again.
    private(set) var deniedApps: [String] = []

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var shouldPoll: () -> Bool = { false }
    @ObservationIgnored private(set) var target: MediaTarget = .system
    @ObservationIgnored private var playerItems: [String: NowPlaying] = [:]
    /// Browsers showing a media site, by bundle ID. Background browsers are checked only
    /// when no player has anything loaded.
    @ObservationIgnored private var browserItems: [String: BrowserItem] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard let self else { return }
                if self.isEnabled, self.shouldPoll() {
                    await self.refresh()
                }
            }
        }
    }

    /// The target for a command right now. Uses the latest query results, but re-checks
    /// the frontmost app so switching apps on the Mac takes effect immediately.
    func targetForCommand() -> MediaTarget {
        guard isEnabled else { return .system }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return Self.choose(frontmost: frontmost, players: playerItems, browsers: browserItems, previous: target).target
    }

    /// Asks again shortly after a media command, so changes reach the iPhone quickly.
    func refreshSoon() {
        guard isEnabled else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            await self?.refresh()
        }
    }

    private func refresh() async {
        guard isEnabled, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        var items: [String: NowPlaying] = [:]
        for player in Self.players where running.contains(player.bundleID) && !deniedApps.contains(player.name) {
            if let output = await query(player), let item = Self.parsePlayer(output, player: player) {
                items[player.bundleID] = item
            }
        }

        // The frontmost browser always; the others only when no player has anything loaded.
        var browsers: [String: BrowserItem] = [:]
        for app in Self.browsers where running.contains(app.bundleID) && !deniedApps.contains(app.name) {
            guard app.bundleID == frontmost || items.isEmpty else { continue }
            if let output = await query(app), let item = Self.parseBrowser(output, browser: app) {
                browsers[app.bundleID] = item
            }
        }

        guard isEnabled else { return }
        playerItems = items
        browserItems = browsers
        let choice = Self.choose(frontmost: frontmost, players: items, browsers: browsers, previous: target)
        target = choice.target
        update(choice.item)
    }

    private func query(_ app: App) async -> String? {
        switch await AppleScriptRunner.run(app.script) {
        case .success(let output):
            return output
        case .failure(let failure):
            if failure.code == AppleScriptRunner.notAuthorized, !deniedApps.contains(app.name) {
                deniedApps.append(app.name)
            }
            return nil
        }
    }

    private func update(_ item: NowPlaying?) {
        guard item != current else { return }
        current = item
        onChange?()
    }

    // MARK: - Choosing the target

    private static func choose(
        frontmost: String?,
        players items: [String: NowPlaying],
        browsers: [String: BrowserItem],
        previous: MediaTarget
    ) -> (target: MediaTarget, item: NowPlaying?) {
        if let frontmost, let item = items[frontmost] {
            return (.player(bundleID: frontmost), item)
        }
        if let frontmost, let browser = browsers[frontmost] {
            return (.browser(bundleID: browser.bundleID, site: browser.site), browser.item)
        }
        if let pick = preferred(items.filter { $0.value.isPlaying == true }, previous: previous)
            ?? preferred(items, previous: previous) {
            return (.player(bundleID: pick.bundleID), pick.item)
        }
        if let browser = preferredBrowser(browsers, previous: previous) {
            return (.browser(bundleID: browser.bundleID, site: browser.site), browser.item)
        }
        return (.system, nil)
    }

    private static func preferredBrowser(_ candidates: [String: BrowserItem], previous: MediaTarget) -> BrowserItem? {
        if case .browser(let bundleID, _) = previous, let item = candidates[bundleID] {
            return item
        }
        return browsers.lazy.compactMap { candidates[$0.bundleID] }.first
    }

    /// Keeps the previous player when it's still a candidate, so the target doesn't flip.
    private static func preferred(_ candidates: [String: NowPlaying], previous: MediaTarget) -> (bundleID: String, item: NowPlaying)? {
        if case .player(let bundleID) = previous, let item = candidates[bundleID] {
            return (bundleID, item)
        }
        for player in players {
            if let item = candidates[player.bundleID] {
                return (player.bundleID, item)
            }
        }
        return nil
    }

    // MARK: - Parsing

    private static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespaces).prefix(maxTextLength))
    }

    private static func parsePlayer(_ output: String, player: App) -> NowPlaying? {
        let fields = output.components(separatedBy: "\t")
        guard fields.count >= 2 else { return nil }
        let state = fields[0]
        let title = clean(fields[1])
        guard state == "playing" || state == "paused", !title.isEmpty else { return nil }

        let subtitle = fields.count > 2 ? clean(fields[2]) : ""
        return NowPlaying(
            title: title,
            subtitle: subtitle.isEmpty ? nil : subtitle,
            appName: player.name,
            bundleID: player.bundleID,
            isPlaying: state == "playing"
        )
    }

    private static func parseBrowser(_ output: String, browser: App) -> BrowserItem? {
        let fields = output.components(separatedBy: "\t")
        guard fields.count >= 2,
              let url = URL(string: fields[1]),
              let (site, siteName) = mediaSite(for: url) else { return nil }

        var title = clean(fields[0])
        // YouTube prefixes unread notifications, like "(3) Title - YouTube".
        if let match = title.firstMatch(of: /^\(\d+\)\s+/) {
            title.removeSubrange(match.range)
        }
        for separator in [" - ", " – ", " | "] where title.hasSuffix(separator + siteName) {
            title.removeLast(separator.count + siteName.count)
        }
        if title.isEmpty || title == siteName {
            title = siteName
        }

        return BrowserItem(
            bundleID: browser.bundleID,
            site: site,
            item: NowPlaying(
                title: title,
                subtitle: title == siteName ? nil : siteName,
                appName: browser.name,
                bundleID: browser.bundleID,
                isPlaying: nil
            )
        )
    }

    private static func mediaSite(for url: URL) -> (MediaSite, String)? {
        guard var host = url.host()?.lowercased() else { return nil }
        for prefix in ["www.", "m."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }

        if host == "youtube.com" || host == "youtu.be" {
            // Only video pages; the home page or search results aren't playing anything.
            let path = url.path()
            let isVideo = host == "youtu.be" || ["/watch", "/shorts/", "/live/", "/embed/"].contains { path.hasPrefix($0) }
            return isVideo ? (.youtube, "YouTube") : nil
        }

        for site in mediaSites where host == site.host || host.hasSuffix("." + site.host) {
            return (.other(name: site.name), site.name)
        }
        return nil
    }
}
