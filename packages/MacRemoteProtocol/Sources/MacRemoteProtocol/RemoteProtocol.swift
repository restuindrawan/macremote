import Foundation

/// Constants shared by the iPhone controller and the Mac companion.
public enum RemoteProtocol {
    /// Version carried in every message. Peers reject any other version.
    public static let version = 1

    /// Bonjour service type advertised by the Mac companion.
    public static let serviceType = "_macremote._tcp"

    /// Preferred listening port, used for manual connections when Bonjour is unavailable.
    public static let defaultPort: UInt16 = 47863

    /// Keys used in the Bonjour TXT record. The record never carries secrets.
    public enum TXTKey {
        /// Random, stable identifier of the Mac companion.
        public static let macID = "id"
        /// Protocol version supported by the companion.
        public static let version = "v"
    }
}

public enum ProtocolLimits {
    /// Largest WebSocket message either side accepts.
    public static let maxFrameBytes = 1024 * 1024
    /// Largest encrypted command frame the Mac accepts from a phone.
    public static let maxCommandFrameBytes = 16 * 1024
    /// Largest plaintext handshake message.
    public static let maxHandshakeBytes = 4 * 1024
    public static let maxTextLength = 512
    public static let maxNameLength = 64
    public static let maxIdentifierLength = 128
    public static let maxPointerDelta = 2_000.0
    public static let maxClickCount = 3
    public static let maxModifiers = 4
    public static let keyLength = 32
}
