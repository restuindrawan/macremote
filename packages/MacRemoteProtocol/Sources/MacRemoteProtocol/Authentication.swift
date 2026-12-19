import CryptoKit
import Foundation

// Every connection after pairing runs a mutual challenge-response handshake.
// Both sides contribute an ephemeral X25519 key and a nonce. Proofs and
// session keys are derived from the paired credential *and* the ephemeral
// shared secret, giving mutual authentication and forward secrecy.

enum Authentication {
    struct Keys: Sendable {
        var proofKey: SymmetricKey
        var clientToServer: SymmetricKey
        var serverToClient: SymmetricKey
        var transcriptHash: Data
    }

    static func keys(
        credential: Data,
        shared: SharedSecret,
        deviceID: String,
        macID: String,
        clientPublicKey: Data,
        serverPublicKey: Data,
        clientNonce: Data,
        serverNonce: Data
    ) -> Keys {
        var transcript = Transcript(label: "macremote.auth.v1")
        transcript.append(deviceID)
        transcript.append(macID)
        transcript.append(clientPublicKey)
        transcript.append(serverPublicKey)
        transcript.append(clientNonce)
        transcript.append(serverNonce)
        let hash = transcript.hash

        var material = credential
        shared.withUnsafeBytes { material.append(contentsOf: $0) }
        let ikm = SymmetricKey(data: material)

        return Keys(
            proofKey: CryptoSupport.deriveKey(from: ikm, salt: hash, info: "macremote.auth.proof.v1"),
            clientToServer: CryptoSupport.deriveKey(from: ikm, salt: hash, info: "macremote.session.c2s.v1"),
            serverToClient: CryptoSupport.deriveKey(from: ikm, salt: hash, info: "macremote.session.s2c.v1"),
            transcriptHash: hash
        )
    }
}

/// Phone side of the connection handshake.
public struct AuthClient: Sendable {
    public let deviceID: String
    public let expectedMacID: String
    private let credential: Data
    private let privateKey: Curve25519.KeyAgreement.PrivateKey
    private let nonce: Data

    public init(deviceID: String, expectedMacID: String, credential: Data) {
        self.deviceID = deviceID
        self.expectedMacID = expectedMacID
        self.credential = credential
        self.privateKey = Curve25519.KeyAgreement.PrivateKey()
        self.nonce = CryptoSupport.randomBytes()
    }

    public func makeHello() -> AuthHello {
        AuthHello(deviceID: deviceID, publicKey: privateKey.publicKey.rawRepresentation, nonce: nonce)
    }

    /// Verifies the Mac's proof and returns the response plus an encrypted channel.
    public func handle(_ challenge: AuthChallenge) throws -> (response: AuthResponse, channel: SecureChannel) {
        guard challenge.macID == expectedMacID else {
            throw ProtocolError.unexpectedPeer
        }
        try CryptoSupport.requireNonce(challenge.nonce)
        let serverKey = try CryptoSupport.publicKey(challenge.publicKey)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: serverKey)

        let keys = Authentication.keys(
            credential: credential,
            shared: shared,
            deviceID: deviceID,
            macID: challenge.macID,
            clientPublicKey: privateKey.publicKey.rawRepresentation,
            serverPublicKey: challenge.publicKey,
            clientNonce: nonce,
            serverNonce: challenge.nonce
        )

        guard CryptoSupport.verifyMAC(challenge.proof, "server", keys.transcriptHash, key: keys.proofKey) else {
            throw ProtocolError.invalidProof
        }

        let response = AuthResponse(proof: CryptoSupport.mac("client", keys.transcriptHash, key: keys.proofKey))
        let channel = SecureChannel(sendKey: keys.clientToServer, receiveKey: keys.serverToClient)
        return (response, channel)
    }
}

/// Mac side of the connection handshake.
public struct AuthServer: Sendable {
    public let deviceID: String
    private let keys: Authentication.Keys
    private let challenge: AuthChallenge

    public init(macID: String, macName: String, hello: AuthHello, credential: Data) throws {
        try CryptoSupport.validateIdentifier(hello.deviceID, "device identifier")
        try CryptoSupport.requireNonce(hello.nonce)
        let clientKey = try CryptoSupport.publicKey(hello.publicKey)

        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let nonce = CryptoSupport.randomBytes()
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: clientKey)

        let keys = Authentication.keys(
            credential: credential,
            shared: shared,
            deviceID: hello.deviceID,
            macID: macID,
            clientPublicKey: hello.publicKey,
            serverPublicKey: privateKey.publicKey.rawRepresentation,
            clientNonce: hello.nonce,
            serverNonce: nonce
        )

        self.deviceID = hello.deviceID
        self.keys = keys
        self.challenge = AuthChallenge(
            macID: macID,
            macName: macName,
            publicKey: privateKey.publicKey.rawRepresentation,
            nonce: nonce,
            proof: CryptoSupport.mac("server", keys.transcriptHash, key: keys.proofKey)
        )
    }

    public func makeChallenge() -> AuthChallenge {
        challenge
    }

    /// Verifies the phone's proof and returns the encrypted channel.
    public func verify(_ response: AuthResponse) throws -> SecureChannel {
        guard CryptoSupport.verifyMAC(response.proof, "client", keys.transcriptHash, key: keys.proofKey) else {
            throw ProtocolError.invalidProof
        }
        return SecureChannel(sendKey: keys.serverToClient, receiveKey: keys.clientToServer)
    }
}
