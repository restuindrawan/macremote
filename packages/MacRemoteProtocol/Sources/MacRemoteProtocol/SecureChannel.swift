import CryptoKit
import Foundation

/// Authenticated encryption for an established session.
///
/// Each frame is `counter (8 bytes, big-endian) ‖ ciphertext ‖ tag (16 bytes)`,
/// sealed with ChaCha20-Poly1305 using the counter as the nonce. Counters must
/// arrive strictly in order, so replayed, duplicated, reordered, or tampered
/// frames are rejected.
public struct SecureChannel: Sendable {
    private static let associatedData = Data("macremote.frame.v1".utf8)
    private static let counterSize = 8
    private static let tagSize = 16

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var nextReceiveCounter: UInt64 = 0

    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    public mutating func seal(_ plaintext: Data) throws -> Data {
        let counter = sendCounter
        sendCounter += 1
        let header = Self.encode(counter)
        let box = try ChaChaPoly.seal(
            plaintext,
            using: sendKey,
            nonce: try Self.nonce(for: counter),
            authenticating: header + Self.associatedData
        )
        return header + box.ciphertext + box.tag
    }

    public mutating func open(_ frame: Data) throws -> Data {
        guard frame.count >= Self.counterSize + Self.tagSize else {
            throw ProtocolError.decryptionFailed
        }
        let bytes = Data(frame)
        let header = bytes.prefix(Self.counterSize)
        let counter = header.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard counter == nextReceiveCounter else {
            throw ProtocolError.replayDetected
        }

        let body = bytes.dropFirst(Self.counterSize)
        let box = try ChaChaPoly.SealedBox(
            nonce: try Self.nonce(for: counter),
            ciphertext: body.dropLast(Self.tagSize),
            tag: body.suffix(Self.tagSize)
        )
        do {
            let plaintext = try ChaChaPoly.open(box, using: receiveKey, authenticating: header + Self.associatedData)
            nextReceiveCounter += 1
            return plaintext
        } catch {
            throw ProtocolError.decryptionFailed
        }
    }

    private static func encode(_ counter: UInt64) -> Data {
        var bigEndian = counter.bigEndian
        return Data(bytes: &bigEndian, count: counterSize)
    }

    private static func nonce(for counter: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + encode(counter))
    }
}
