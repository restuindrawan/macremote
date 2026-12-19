import Foundation

/// A command, response, or event exchanged over an authenticated session.
///
/// Encodes to the flat JSON shape described in `docs/protocol.md`:
/// `{"version":1,"type":"command","id":"…","action":"navigation","value":"up"}`.
public struct Envelope: Sendable, Equatable {
    public enum Body: Sendable, Equatable {
        case command(id: String, Command)
        case response(Response)
        case event(Event)
    }

    public var version: Int
    public var body: Body

    public init(_ body: Body, version: Int = RemoteProtocol.version) {
        self.version = version
        self.body = body
    }

    public static func command(_ command: Command, id: String = UUID().uuidString) -> Envelope {
        Envelope(.command(id: id, command))
    }

    public static func response(id: String, error: ErrorInfo? = nil) -> Envelope {
        Envelope(.response(Response(id: id, error: error)))
    }

    public static func event(_ event: Event) -> Envelope {
        Envelope(.event(event))
    }
}

extension Envelope: Codable {
    enum CodingKeys: String, CodingKey {
        case version, type, id, action, value, payload, success, error, event
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == RemoteProtocol.version else {
            throw ProtocolError.unsupportedVersion(version)
        }

        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "command":
            let id = try container.decode(String.self, forKey: .id)
            guard !id.isEmpty, id.count <= ProtocolLimits.maxIdentifierLength else {
                throw ProtocolError.malformed("Invalid command identifier.")
            }
            let wire = Command.Wire(
                action: try container.decode(String.self, forKey: .action),
                value: try container.decodeIfPresent(String.self, forKey: .value),
                payload: try container.decodeIfPresent(CommandPayload.self, forKey: .payload)
            )
            self.init(.command(id: id, try Command(wire: wire)), version: version)

        case "response":
            let id = try container.decode(String.self, forKey: .id)
            let success = try container.decode(Bool.self, forKey: .success)
            let error = try container.decodeIfPresent(ErrorInfo.self, forKey: .error)
            let resolvedError = success ? nil : (error ?? ErrorInfo(code: .failed, message: "The command failed."))
            self.init(.response(Response(id: id, error: resolvedError)), version: version)

        case "event":
            let name = try container.decode(String.self, forKey: .event)
            switch name {
            case "mac.status":
                self.init(.event(.status(try container.decode(MacStatus.self, forKey: .payload))), version: version)
            case "apps.list":
                self.init(.event(.apps(try container.decode(AppsPayload.self, forKey: .payload).apps)), version: version)
            case "media.nowPlaying":
                self.init(.event(.nowPlaying(try container.decode(NowPlayingPayload.self, forKey: .payload).item)), version: version)
            default:
                throw ProtocolError.unknownEvent(name)
            }

        default:
            throw ProtocolError.malformed("Unknown message type “\(type)”.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)

        switch body {
        case .command(let id, let command):
            let wire = command.wire
            try container.encode("command", forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(wire.action, forKey: .action)
            try container.encodeIfPresent(wire.value, forKey: .value)
            if let payload = wire.payload, !payload.isEmpty {
                try container.encode(payload, forKey: .payload)
            }

        case .response(let response):
            try container.encode("response", forKey: .type)
            try container.encode(response.id, forKey: .id)
            try container.encode(response.success, forKey: .success)
            try container.encodeIfPresent(response.error, forKey: .error)

        case .event(let event):
            try container.encode("event", forKey: .type)
            try container.encode(event.name, forKey: .event)
            switch event {
            case .status(let status):
                try container.encode(status, forKey: .payload)
            case .apps(let apps):
                try container.encode(AppsPayload(apps: apps), forKey: .payload)
            case .nowPlaying(let item):
                try container.encode(NowPlayingPayload(item: item), forKey: .payload)
            }
        }
    }
}
