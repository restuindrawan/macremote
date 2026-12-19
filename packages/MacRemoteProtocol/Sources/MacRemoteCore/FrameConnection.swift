import Foundation
import MacRemoteProtocol
import Network

public enum Frame: Sendable, Equatable {
    /// Plaintext JSON handshake message.
    case text(Data)
    /// Encrypted session frame.
    case binary(Data)
}

/// A persistent TCP connection that delivers whole frames on the main actor.
///
/// Wire format: `kind (1 byte) ‖ length (4 bytes, big-endian) ‖ payload`.
/// The transport knows nothing about the protocol: it moves frames and reports
/// readiness and closure.
@MainActor
public final class FrameConnection {
    public enum State: Sendable, Equatable {
        case setup, connecting, ready, closed
    }

    private enum Kind: UInt8 {
        case text = 0x01
        case binary = 0x02
    }

    private static let headerSize = 5

    public var onReady: (() -> Void)?
    public var onFrame: ((Frame) -> Void)?
    public var onClose: ((NWError?) -> Void)?

    public private(set) var state: State = .setup
    public let connection: NWConnection
    private let maxIncomingFrameBytes: Int

    /// - Parameter maxIncomingFrameBytes: Largest frame accepted from the peer. Outgoing
    ///   frames may be up to `ProtocolLimits.maxFrameBytes`.
    public init(connection: NWConnection, maxIncomingFrameBytes: Int = ProtocolLimits.maxFrameBytes) {
        self.connection = connection
        self.maxIncomingFrameBytes = maxIncomingFrameBytes
    }

    public convenience init(endpoint: NWEndpoint) {
        self.init(connection: NWConnection(to: endpoint, using: RemoteNetwork.makeParameters()))
    }

    public var endpoint: NWEndpoint { connection.endpoint }

    /// The resolved address of the peer once connected.
    public var remoteEndpoint: NWEndpoint? { connection.currentPath?.remoteEndpoint }

    public func start() {
        guard state == .setup else { return }
        state = .connecting
        connection.stateUpdateHandler = { [weak self] newState in
            MainActor.assumeIsolated {
                self?.handle(newState)
            }
        }
        connection.start(queue: .main)
    }

    public func send(_ frame: Frame) {
        guard state == .ready else { return }
        let kind: Kind
        let payload: Data
        switch frame {
        case .text(let data):
            kind = .text
            payload = data
        case .binary(let data):
            kind = .binary
            payload = data
        }
        guard payload.count <= ProtocolLimits.maxFrameBytes else {
            assertionFailure("Frame of \(payload.count) bytes exceeds the protocol limit")
            return
        }

        var message = Data(capacity: Self.headerSize + payload.count)
        message.append(kind.rawValue)
        var length = UInt32(payload.count).bigEndian
        message.append(Data(bytes: &length, count: 4))
        message.append(payload)

        connection.send(content: message, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            MainActor.assumeIsolated {
                self?.close(error)
            }
        })
    }

    /// Closes the connection. `onClose` fires once, with `nil` for a clean close.
    public func cancel() {
        close(nil)
    }

    private func handle(_ newState: NWConnection.State) {
        switch newState {
        case .ready:
            guard state == .connecting else { return }
            state = .ready
            onReady?()
            receiveHeader()
        case .waiting(let error), .failed(let error):
            close(error)
        case .cancelled:
            close(nil)
        default:
            break
        }
    }

    private func receiveHeader() {
        connection.receive(minimumIncompleteLength: Self.headerSize, maximumLength: Self.headerSize) {
            [weak self] content, _, isComplete, error in
            MainActor.assumeIsolated {
                self?.handleHeader(content, isComplete: isComplete, error: error)
            }
        }
    }

    private func handleHeader(_ content: Data?, isComplete: Bool, error: NWError?) {
        guard state == .ready else { return }
        if let error {
            close(error)
            return
        }
        guard let content, content.count == Self.headerSize else {
            // The peer closed the connection.
            close(nil)
            return
        }

        let bytes = Array(content)
        let length = bytes[1...].reduce(0) { ($0 << 8) | Int($1) }
        guard let kind = Kind(rawValue: bytes[0]), length <= maxIncomingFrameBytes else {
            close(.posix(.EBADMSG))
            return
        }

        if length == 0 {
            deliver(kind, Data())
            return
        }

        connection.receive(minimumIncompleteLength: length, maximumLength: length) {
            [weak self] content, _, _, error in
            MainActor.assumeIsolated {
                self?.handleBody(content, kind: kind, length: length, error: error)
            }
        }
    }

    private func handleBody(_ content: Data?, kind: Kind, length: Int, error: NWError?) {
        guard state == .ready else { return }
        if let error {
            close(error)
            return
        }
        guard let content, content.count == length else {
            close(nil)
            return
        }
        deliver(kind, content)
    }

    private func deliver(_ kind: Kind, _ payload: Data) {
        switch kind {
        case .text: onFrame?(.text(payload))
        case .binary: onFrame?(.binary(payload))
        }
        if state == .ready {
            receiveHeader()
        }
    }

    private func close(_ error: NWError?) {
        guard state != .closed else { return }
        state = .closed
        connection.stateUpdateHandler = nil
        connection.cancel()

        let handler = onClose
        onReady = nil
        onFrame = nil
        onClose = nil
        handler?(error)
    }
}
