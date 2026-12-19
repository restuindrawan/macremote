import CryptoKit
import Foundation

// Pairing uses an ephemeral X25519 exchange with a commitment, then derives a
// six-digit comparison code from the transcript. The user confirms on the Mac
// that the code matches the one on the iPhone. The commitment stops a
// man-in-the-middle from choosing keys that produce matching codes, so an
// attacker has a one-in-a-million chance per attempt (see docs/security.md).

/// Outcome of a completed key exchange, before the user confirms the code.
public struct PairingResult: Sendable, Equatable {
    /// Six-digit comparison code shown on both devices.
    public let code: String
    /// Long-term, device-specific secret stored in the Keychain on both sides.
    public let credential: Data
    public let peerID: String
    public let peerName: String
    let transcriptHash: Data

    /// The code split into two groups for readability, for example “482 913”.
    public var formattedCode: String {
        "\(code.prefix(3)) \(code.suffix(3))"
    }
}

enum Pairing {
    static let commitmentLabel = "macremote.pair.commitment.v1"

    static func commitment(publicKey: Data, nonce: Data) -> Data {
        var data = Data(commitmentLabel.utf8)
        data.append(publicKey)
        data.append(nonce)
        return Data(SHA256.hash(data: data))
    }

    static func result(
        shared: SharedSecret,
        deviceID: String,
        macID: String,
        phonePublicKey: Data,
        macPublicKey: Data,
        phoneNonce: Data,
        macNonce: Data,
        peerID: String,
        peerName: String
    ) -> PairingResult {
        var transcript = Transcript(label: "macremote.pair.v1")
        transcript.append(deviceID)
        transcript.append(macID)
        transcript.append(phonePublicKey)
        transcript.append(macPublicKey)
        transcript.append(phoneNonce)
        transcript.append(macNonce)
        let hash = transcript.hash

        let credential = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: hash,
            sharedInfo: Data("macremote.pair.credential.v1".utf8),
            outputByteCount: ProtocolLimits.keyLength
        )
        let codeKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: hash,
            sharedInfo: Data("macremote.pair.code.v1".utf8),
            outputByteCount: ProtocolLimits.keyLength
        )
        let digest = Array(HMAC<SHA256>.authenticationCode(for: hash, using: codeKey))
        let number = (UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3]))
            % 1_000_000
        let digits = String(number)
        let code = String(repeating: "0", count: 6 - digits.count) + digits

        return PairingResult(
            code: code,
            credential: CryptoSupport.data(credential),
            peerID: peerID,
            peerName: peerName,
            transcriptHash: hash
        )
    }

    static func confirmation(for result: PairingResult) -> Data {
        CryptoSupport.mac("macremote.pair.confirm.v1", result.transcriptHash, key: SymmetricKey(data: result.credential))
    }
}

/// Phone side of pairing.
public struct PairingClient: Sendable {
    public let deviceID: String
    public let deviceName: String
    private let privateKey: Curve25519.KeyAgreement.PrivateKey
    private let nonce: Data

    public init(deviceID: String, deviceName: String) {
        self.deviceID = deviceID
        self.deviceName = CryptoSupport.sanitizedName(deviceName, fallback: "iPhone")
        self.privateKey = Curve25519.KeyAgreement.PrivateKey()
        self.nonce = CryptoSupport.randomBytes()
    }

    public func makeRequest() -> PairRequest {
        PairRequest(
            deviceID: deviceID,
            deviceName: deviceName,
            commitment: Pairing.commitment(publicKey: privateKey.publicKey.rawRepresentation, nonce: nonce)
        )
    }

    public func handle(_ challenge: PairChallenge) throws -> (reveal: PairReveal, result: PairingResult) {
        try CryptoSupport.validateIdentifier(challenge.macID, "Mac identifier")
        try CryptoSupport.requireNonce(challenge.nonce)
        let macKey = try CryptoSupport.publicKey(challenge.publicKey)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: macKey)
        let publicKey = privateKey.publicKey.rawRepresentation

        let result = Pairing.result(
            shared: shared,
            deviceID: deviceID,
            macID: challenge.macID,
            phonePublicKey: publicKey,
            macPublicKey: challenge.publicKey,
            phoneNonce: nonce,
            macNonce: challenge.nonce,
            peerID: challenge.macID,
            peerName: CryptoSupport.sanitizedName(challenge.macName, fallback: "Mac")
        )
        return (PairReveal(publicKey: publicKey, nonce: nonce), result)
    }

    /// Checks that the Mac derived the same credential before it's stored.
    public static func verify(_ completion: PairComplete, for result: PairingResult) -> Bool {
        CryptoSupport.verifyMAC(
            completion.confirmation,
            "macremote.pair.confirm.v1",
            result.transcriptHash,
            key: SymmetricKey(data: result.credential)
        )
    }
}

/// Mac side of pairing.
public struct PairingServer: Sendable {
    public let request: PairRequest
    public let macID: String
    public let macName: String
    private let privateKey: Curve25519.KeyAgreement.PrivateKey
    private let nonce: Data

    public init(macID: String, macName: String, request: PairRequest) throws {
        try CryptoSupport.validateIdentifier(request.deviceID, "device identifier")
        guard request.commitment.count == SHA256.byteCount else {
            throw ProtocolError.malformed("Invalid commitment.")
        }
        self.request = request
        self.macID = macID
        self.macName = macName
        self.privateKey = Curve25519.KeyAgreement.PrivateKey()
        self.nonce = CryptoSupport.randomBytes()
    }

    public var deviceID: String { request.deviceID }

    public var deviceName: String {
        CryptoSupport.sanitizedName(request.deviceName, fallback: "iPhone")
    }

    public func makeChallenge() -> PairChallenge {
        PairChallenge(macID: macID, macName: macName, publicKey: privateKey.publicKey.rawRepresentation, nonce: nonce)
    }

    public func handle(_ reveal: PairReveal) throws -> PairingResult {
        try CryptoSupport.requireNonce(reveal.nonce)
        let phoneKey = try CryptoSupport.publicKey(reveal.publicKey)
        let expected = Pairing.commitment(publicKey: reveal.publicKey, nonce: reveal.nonce)
        guard CryptoSupport.constantTimeEquals(expected, request.commitment) else {
            throw ProtocolError.commitmentMismatch
        }
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: phoneKey)

        return Pairing.result(
            shared: shared,
            deviceID: request.deviceID,
            macID: macID,
            phonePublicKey: reveal.publicKey,
            macPublicKey: privateKey.publicKey.rawRepresentation,
            phoneNonce: reveal.nonce,
            macNonce: nonce,
            peerID: request.deviceID,
            peerName: deviceName
        )
    }

    public static func completion(for result: PairingResult) -> PairComplete {
        PairComplete(confirmation: Pairing.confirmation(for: result))
    }
}
