import Foundation

public enum NavigationAction: String, Codable, Sendable, CaseIterable {
    case up, down, left, right, select, back, home, escape
}

public enum MediaAction: String, Codable, Sendable, CaseIterable {
    case playPause, next, previous, seekForward, seekBackward
}

public enum VolumeAction: Sendable, Equatable {
    case up
    case down
    case toggleMute
    /// Absolute level from 0 to 1.
    case set(Double)
}

public enum MouseButton: String, Codable, Sendable, CaseIterable {
    case left, right
}

public enum KeyModifier: String, Codable, Sendable, CaseIterable {
    case command, option, control, shift
}

public enum SystemAction: String, Codable, Sendable, CaseIterable {
    case sleep, displaySleep
}

/// Keys the phone can press on the Mac. Letters and digits use the ANSI layout position.
public enum Key: String, Codable, Sendable, CaseIterable {
    case returnKey = "return"
    case delete, forwardDelete, tab, escape, space
    case up, down, left, right
    case pageUp, pageDown, home, end
    case a, b, c, d, e, f, g, h, i, j, k, l, m
    case n, o, p, q, r, s, t, u, v, w, x, y, z
    case digit0 = "0", digit1 = "1", digit2 = "2", digit3 = "3", digit4 = "4"
    case digit5 = "5", digit6 = "6", digit7 = "7", digit8 = "8", digit9 = "9"
    case leftBracket = "["
    case rightBracket = "]"
    case comma = ","
    case period = "."
    case minus = "-"
    case equal = "="
}

/// Every action the Mac companion is willing to execute.
public enum Command: Sendable, Equatable {
    case navigation(NavigationAction)
    case media(MediaAction)
    case volume(VolumeAction)
    case pointerMove(dx: Double, dy: Double)
    case pointerClick(button: MouseButton, count: Int)
    case pointerButton(button: MouseButton, isPressed: Bool)
    case scroll(dx: Double, dy: Double)
    case text(String)
    case key(Key, modifiers: [KeyModifier])
    case launchApp(bundleID: String)
    case system(SystemAction)
    case refreshStatus
    case ping

    /// High-frequency commands that get no success response; failures are still reported.
    public var isStreaming: Bool {
        switch self {
        case .pointerMove, .scroll: true
        default: false
        }
    }

    /// Whether the command synthesizes keyboard or mouse input on the Mac.
    public var requiresInputPermission: Bool {
        switch self {
        case .navigation(let action): action != .home
        case .media, .pointerMove, .pointerClick, .pointerButton, .scroll, .text, .key: true
        case .volume, .launchApp, .system, .refreshStatus, .ping: false
        }
    }
}

/// Optional structured parameters for a command.
struct CommandPayload: Codable, Sendable, Equatable {
    var dx: Double?
    var dy: Double?
    var button: MouseButton?
    var count: Int?
    var pressed: Bool?
    var modifiers: [KeyModifier]?
    var level: Double?

    var isEmpty: Bool { self == CommandPayload() }
}

extension Command {
    struct Wire {
        var action: String
        var value: String?
        var payload: CommandPayload?
    }

    var wire: Wire {
        switch self {
        case .navigation(let action):
            Wire(action: "navigation", value: action.rawValue)
        case .media(let action):
            Wire(action: "media.\(action.rawValue)")
        case .volume(.up):
            Wire(action: "volume.up")
        case .volume(.down):
            Wire(action: "volume.down")
        case .volume(.toggleMute):
            Wire(action: "volume.toggleMute")
        case .volume(.set(let level)):
            Wire(action: "volume.set", payload: CommandPayload(level: level))
        case .pointerMove(let dx, let dy):
            Wire(action: "pointer.move", payload: CommandPayload(dx: dx, dy: dy))
        case .pointerClick(let button, let count):
            Wire(action: "pointer.click", payload: CommandPayload(button: button, count: count))
        case .pointerButton(let button, let isPressed):
            Wire(action: "pointer.button", payload: CommandPayload(button: button, pressed: isPressed))
        case .scroll(let dx, let dy):
            Wire(action: "pointer.scroll", payload: CommandPayload(dx: dx, dy: dy))
        case .text(let text):
            Wire(action: "keyboard.text", value: text)
        case .key(let key, let modifiers):
            Wire(
                action: "keyboard.key",
                value: key.rawValue,
                payload: modifiers.isEmpty ? nil : CommandPayload(modifiers: modifiers)
            )
        case .launchApp(let bundleID):
            Wire(action: "app.launch", value: bundleID)
        case .system(let action):
            Wire(action: "system.\(action.rawValue)")
        case .refreshStatus:
            Wire(action: "status.refresh")
        case .ping:
            Wire(action: "ping")
        }
    }

    init(wire: Wire) throws {
        let payload = wire.payload ?? CommandPayload()

        func requireValue() throws -> String {
            guard let value = wire.value else {
                throw ProtocolError.invalidParameters("“\(wire.action)” needs a value.")
            }
            return value
        }

        func require<T>(_ field: T?, _ name: String) throws -> T {
            guard let field else {
                throw ProtocolError.invalidParameters("“\(wire.action)” needs “\(name)”.")
            }
            return field
        }

        switch wire.action {
        case "navigation":
            let value = try requireValue()
            guard let action = NavigationAction(rawValue: value) else {
                throw ProtocolError.invalidParameters("Unknown navigation “\(value)”.")
            }
            self = .navigation(action)
        case "volume.up":
            self = .volume(.up)
        case "volume.down":
            self = .volume(.down)
        case "volume.toggleMute":
            self = .volume(.toggleMute)
        case "volume.set":
            self = .volume(.set(try require(payload.level, "level")))
        case "pointer.move":
            self = .pointerMove(dx: try require(payload.dx, "dx"), dy: try require(payload.dy, "dy"))
        case "pointer.click":
            self = .pointerClick(button: payload.button ?? .left, count: payload.count ?? 1)
        case "pointer.button":
            self = .pointerButton(button: payload.button ?? .left, isPressed: try require(payload.pressed, "pressed"))
        case "pointer.scroll":
            self = .scroll(dx: payload.dx ?? 0, dy: try require(payload.dy, "dy"))
        case "keyboard.text":
            self = .text(try requireValue())
        case "keyboard.key":
            let value = try requireValue()
            guard let key = Key(rawValue: value) else {
                throw ProtocolError.invalidParameters("Unknown key “\(value)”.")
            }
            self = .key(key, modifiers: payload.modifiers ?? [])
        case "app.launch":
            self = .launchApp(bundleID: try requireValue())
        case "status.refresh":
            self = .refreshStatus
        case "ping":
            self = .ping
        default:
            if wire.action.hasPrefix("media."),
               let action = MediaAction(rawValue: String(wire.action.dropFirst("media.".count))) {
                self = .media(action)
            } else if wire.action.hasPrefix("system."),
                      let action = SystemAction(rawValue: String(wire.action.dropFirst("system.".count))) {
                self = .system(action)
            } else {
                throw ProtocolError.unknownAction(wire.action)
            }
        }
    }
}
