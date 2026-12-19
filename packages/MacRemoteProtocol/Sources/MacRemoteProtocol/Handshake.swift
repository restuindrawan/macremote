import Foundation

// Handshake messages travel as plaintext JSON text frames before a session is
// established. They only carry public keys, nonces, and MACs — never secrets.

public struct PairRequest: Codable, Sendable, Equatable {
    public var deviceID: String
    public var deviceName: String
    /// SHA-256 commitment to the phone's public key and nonce, revealed later.
    public var commitment: Data
}

public struct PairChallenge: Codable, Sendable, Equatable {
    public var macID: String
    public var macName: String
    public var publicKey: Data
    public var nonce: Data
}

public struct PairReveal: Codable, Sendable, Equatable {
    public var publicKey: Data
    public var nonce: Data
}

public struct PairComplete: Codable, Sendable, Equatable {
    /// Proves the Mac derived the same credential as the phone.
    public var confirmation: Data
}

public struct AuthHello: Codable, Sendable, Equatable {
    public var deviceID: String
    public var publicKey: Data
    public var nonce: Data
}

public struct AuthChallenge: Codable, Sendable, Equatable {
    public var macID: String
    public var macName: String
    public var publicKey: Data
    public var nonce: Data
    public var proof: Data
}

public struct AuthResponse: Codable, Sendable, Equatable {
    public var proof: Data
}

public enum HandshakeFailureCode: String, Codable, Sendable {
    case unknownDevice
    case pairingRejected
    case pairingDisabled
    case pairingBusy
    case rateLimited
    case invalidProof
    case unsupportedVersion
    case timeout
    case malformed
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HandshakeFailureCode(rawValue: raw) ?? .unknown
    }
}

public struct HandshakeFailure: Codable, Sendable, Equatable, Error {
    public var code: HandshakeFailureCode
    public var message: String

    public init(_ code: HandshakeFailureCode, _ message: String) {
        self.code = code
        self.message = message
    }
}

public enum HandshakeMessage: Sendable, Equatable {
    case pairRequest(PairRequest)
    case pairChallenge(PairChallenge)
    case pairReveal(PairReveal)
    case pairAwaitingApproval
    case pairComplete(PairComplete)
    case authHello(AuthHello)
    case authChallenge(AuthChallenge)
    case authResponse(AuthResponse)
    case failure(HandshakeFailure)

    public var step: String {
        switch self {
        case .pairRequest: "pair.request"
        case .pairChallenge: "pair.challenge"
        case .pairReveal: "pair.reveal"
        case .pairAwaitingApproval: "pair.awaitingApproval"
        case .pairComplete: "pair.complete"
        case .authHello: "auth.hello"
        case .authChallenge: "auth.challenge"
        case .authResponse: "auth.response"
        case .failure: "failure"
        }
    }
}

private struct EmptyPayload: Codable {}

extension HandshakeMessage: Codable {
    enum CodingKeys: String, CodingKey {
        case version, type, step, payload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == RemoteProtocol.version else {
            throw ProtocolError.unsupportedVersion(version)
        }
        guard try container.decode(String.self, forKey: .type) == "handshake" else {
            throw ProtocolError.malformed("Expected a handshake message.")
        }

        let step = try container.decode(String.self, forKey: .step)
        switch step {
        case "pair.request":
            self = .pairRequest(try container.decode(PairRequest.self, forKey: .payload))
        case "pair.challenge":
            self = .pairChallenge(try container.decode(PairChallenge.self, forKey: .payload))
        case "pair.reveal":
            self = .pairReveal(try container.decode(PairReveal.self, forKey: .payload))
        case "pair.awaitingApproval":
            self = .pairAwaitingApproval
        case "pair.complete":
            self = .pairComplete(try container.decode(PairComplete.self, forKey: .payload))
        case "auth.hello":
            self = .authHello(try container.decode(AuthHello.self, forKey: .payload))
        case "auth.challenge":
            self = .authChallenge(try container.decode(AuthChallenge.self, forKey: .payload))
        case "auth.response":
            self = .authResponse(try container.decode(AuthResponse.self, forKey: .payload))
        case "failure":
            self = .failure(try container.decode(HandshakeFailure.self, forKey: .payload))
        default:
            throw ProtocolError.malformed("Unknown handshake step “\(step)”.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(RemoteProtocol.version, forKey: .version)
        try container.encode("handshake", forKey: .type)
        try container.encode(step, forKey: .step)

        switch self {
        case .pairRequest(let payload): try container.encode(payload, forKey: .payload)
        case .pairChallenge(let payload): try container.encode(payload, forKey: .payload)
        case .pairReveal(let payload): try container.encode(payload, forKey: .payload)
        case .pairAwaitingApproval: try container.encode(EmptyPayload(), forKey: .payload)
        case .pairComplete(let payload): try container.encode(payload, forKey: .payload)
        case .authHello(let payload): try container.encode(payload, forKey: .payload)
        case .authChallenge(let payload): try container.encode(payload, forKey: .payload)
        case .authResponse(let payload): try container.encode(payload, forKey: .payload)
        case .failure(let payload): try container.encode(payload, forKey: .payload)
        }
    }
}
