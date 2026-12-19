import Foundation

/// JSON encoding and decoding with size limits.
public enum MessageCodec {
    private struct IdentifierProbe: Decodable {
        var id: String?
    }

    public static func encode(_ envelope: Envelope) throws -> Data {
        try JSONEncoder().encode(envelope)
    }

    public static func encode(_ message: HandshakeMessage) throws -> Data {
        try JSONEncoder().encode(message)
    }

    public static func decodeEnvelope(_ data: Data, maxBytes: Int = ProtocolLimits.maxFrameBytes) throws -> Envelope {
        guard data.count <= maxBytes else {
            throw ProtocolError.frameTooLarge(data.count)
        }
        return try decode(Envelope.self, from: data)
    }

    public static func decodeHandshake(_ data: Data) throws -> HandshakeMessage {
        guard data.count <= ProtocolLimits.maxHandshakeBytes else {
            throw ProtocolError.frameTooLarge(data.count)
        }
        return try decode(HandshakeMessage.self, from: data)
    }

    /// Best-effort extraction of a command identifier from a message that failed to decode,
    /// so the error response can be correlated.
    public static func probeIdentifier(_ data: Data) -> String? {
        guard let id = try? JSONDecoder().decode(IdentifierProbe.self, from: data).id,
              !id.isEmpty, id.count <= ProtocolLimits.maxIdentifierLength else {
            return nil
        }
        return id
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as ProtocolError {
            throw error
        } catch let DecodingError.keyNotFound(key, _) {
            throw ProtocolError.malformed("Missing “\(key.stringValue)”.")
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            throw ProtocolError.malformed("Unexpected value for “\(path)”.")
        } catch {
            throw ProtocolError.malformed("Invalid JSON.")
        }
    }
}
