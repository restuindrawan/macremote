import Foundation

/// Errors raised while decoding, validating, or securing protocol messages.
public enum ProtocolError: Error, Sendable, Equatable {
    case unsupportedVersion(Int)
    case malformed(String)
    case unknownAction(String)
    case unknownEvent(String)
    case invalidParameters(String)
    case frameTooLarge(Int)
    case decryptionFailed
    case replayDetected
    case commitmentMismatch
    case invalidProof
    case unexpectedPeer
}

extension ProtocolError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            "Protocol version \(version) isn't supported. Update both apps to the same version."
        case .malformed(let detail):
            "The message couldn't be read: \(detail)"
        case .unknownAction(let action):
            "Unknown command “\(action)”."
        case .unknownEvent(let event):
            "Unknown event “\(event)”."
        case .invalidParameters(let detail):
            "Invalid command parameters: \(detail)"
        case .frameTooLarge(let size):
            "Message too large (\(size) bytes)."
        case .decryptionFailed:
            "A message failed its integrity check."
        case .replayDetected:
            "A message arrived out of order or more than once."
        case .commitmentMismatch:
            "The pairing exchange was tampered with."
        case .invalidProof:
            "The other device couldn't prove it's paired."
        case .unexpectedPeer:
            "Connected to a different Mac than expected."
        }
    }
}

/// Error codes carried in command responses.
public enum ErrorCode: String, Codable, Sendable, CaseIterable {
    case invalidMessage
    case unsupportedVersion
    case unknownCommand
    case invalidParameters
    case permissionRequired
    case unsupported
    case failed
    case rateLimited
    case unauthorized
    /// Any code this build doesn't recognize.
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ErrorCode(rawValue: raw) ?? .unknown
    }
}

/// Error details returned to the phone when a command fails.
public struct ErrorInfo: Codable, Sendable, Equatable, Error {
    public var code: ErrorCode
    public var message: String

    public init(code: ErrorCode, message: String) {
        self.code = code
        self.message = message
    }

    public init(_ error: ProtocolError) {
        switch error {
        case .unsupportedVersion:
            self.init(code: .unsupportedVersion, message: error.localizedDescription)
        case .unknownAction:
            self.init(code: .unknownCommand, message: error.localizedDescription)
        case .invalidParameters:
            self.init(code: .invalidParameters, message: error.localizedDescription)
        default:
            self.init(code: .invalidMessage, message: error.localizedDescription)
        }
    }
}
