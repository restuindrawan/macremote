import Foundation

/// Snapshot of the Mac's state, pushed to connected phones whenever it changes.
public struct MacStatus: Codable, Sendable, Equatable {
    public var macName: String
    /// Name of the frontmost application, which receives navigation and keyboard input.
    public var frontmostApp: String?
    public var frontmostBundleID: String?
    /// Output volume from 0 to 1, or nil when the output device doesn't report it.
    public var volume: Double?
    public var isMuted: Bool
    public var canControlVolume: Bool
    public var outputDevice: String?
    /// Whether the user has allowed the companion to post keyboard and mouse events.
    public var inputPermissionGranted: Bool

    public init(
        macName: String,
        frontmostApp: String? = nil,
        frontmostBundleID: String? = nil,
        volume: Double? = nil,
        isMuted: Bool = false,
        canControlVolume: Bool = false,
        outputDevice: String? = nil,
        inputPermissionGranted: Bool = false
    ) {
        self.macName = macName
        self.frontmostApp = frontmostApp
        self.frontmostBundleID = frontmostBundleID
        self.volume = volume
        self.isMuted = isMuted
        self.canControlVolume = canControlVolume
        self.outputDevice = outputDevice
        self.inputPermissionGranted = inputPermissionGranted
    }
}

/// An application the phone may launch or switch to.
public struct AppInfo: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var bundleID: String
    public var name: String
    public var isRunning: Bool
    /// Small PNG icon.
    public var icon: Data?

    public var id: String { bundleID }

    public init(bundleID: String, name: String, isRunning: Bool, icon: Data? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.isRunning = isRunning
        self.icon = icon
    }
}

/// The media item currently playing (or paused) on the Mac.
public struct NowPlaying: Codable, Sendable, Equatable {
    public var title: String
    /// Artist, show, or similar, when the player reports one.
    public var subtitle: String?
    public var appName: String
    public var bundleID: String
    /// `nil` when the source can't report it, such as a video in a browser tab.
    public var isPlaying: Bool?

    public init(title: String, subtitle: String? = nil, appName: String, bundleID: String, isPlaying: Bool?) {
        self.title = title
        self.subtitle = subtitle
        self.appName = appName
        self.bundleID = bundleID
        self.isPlaying = isPlaying
    }
}

public enum Event: Sendable, Equatable {
    case status(MacStatus)
    case apps([AppInfo])
    /// `nil` when nothing is playing, or when the Mac doesn't share it.
    case nowPlaying(NowPlaying?)

    var name: String {
        switch self {
        case .status: "mac.status"
        case .apps: "apps.list"
        case .nowPlaying: "media.nowPlaying"
        }
    }
}

struct AppsPayload: Codable, Sendable {
    var apps: [AppInfo]
}

struct NowPlayingPayload: Codable, Sendable {
    var item: NowPlaying?
}

public struct Response: Sendable, Equatable {
    public var id: String
    public var error: ErrorInfo?

    public var success: Bool { error == nil }

    public init(id: String, error: ErrorInfo? = nil) {
        self.id = id
        self.error = error
    }
}
