import CryptoKit
import Foundation

/// Length-prefixed transcript of handshake values, hashed to bind derived keys to the exchange.
struct Transcript {
    private var bytes = Data()

    init(label: String) {
        append(label)
    }

    mutating func append(_ data: Data) {
        var length = UInt32(data.count).bigEndian
        bytes.append(Data(bytes: &length, count: 4))
        bytes.append(data)
    }

    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }

    var hash: Data {
        Data(SHA256.hash(data: bytes))
    }
}

enum CryptoSupport {
    static func randomBytes(_ count: Int = ProtocolLimits.keyLength) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    static func data(_ key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    static func deriveKey(from ikm: SymmetricKey, salt: Data, info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: ProtocolLimits.keyLength
        )
    }

    static func mac(_ label: String, _ data: Data, key: SymmetricKey) -> Data {
        var message = Data(label.utf8)
        message.append(data)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
    }

    static func verifyMAC(_ code: Data, _ label: String, _ data: Data, key: SymmetricKey) -> Bool {
        var message = Data(label.utf8)
        message.append(data)
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: message, using: key)
    }

    /// Constant-time comparison for equal-length secrets.
    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            difference |= a ^ b
        }
        return difference == 0
    }

    static func publicKey(_ data: Data) throws -> Curve25519.KeyAgreement.PublicKey {
        guard data.count == ProtocolLimits.keyLength else {
            throw ProtocolError.malformed("Invalid public key.")
        }
        do {
            return try Curve25519.KeyAgreement.PublicKey(rawRepresentation: data)
        } catch {
            throw ProtocolError.malformed("Invalid public key.")
        }
    }

    static func requireNonce(_ data: Data) throws {
        guard data.count == ProtocolLimits.keyLength else {
            throw ProtocolError.malformed("Invalid nonce.")
        }
    }

    static func validateIdentifier(_ value: String, _ field: String) throws {
        guard !value.isEmpty, value.count <= ProtocolLimits.maxIdentifierLength else {
            throw ProtocolError.malformed("Invalid \(field).")
        }
    }

    static func sanitizedName(_ name: String, fallback: String) -> String {
        let trimmed = name
            .filter { !$0.isNewline && $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } }
            .trimmingCharacters(in: .whitespaces)
        let limited = String(trimmed.prefix(ProtocolLimits.maxNameLength))
        return limited.isEmpty ? fallback : limited
    }
}
