import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network
import Testing

/// Resumes a continuation at most once.
@MainActor
private final class Gate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>, timeout: Duration) {
        self.continuation = continuation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            self?.fail(TransportTestError.timedOut)
        }
    }

    func succeed(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }

    func fail(_ error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

private enum TransportTestError: Error {
    case timedOut
    case closed(String)
}

/// Echoes every frame back to the sender.
@MainActor
private final class EchoServer {
    let listener: NWListener
    private let maxIncomingFrameBytes: Int
    private var connections: [FrameConnection] = []

    init(serviceName: String? = nil, maxIncomingFrameBytes: Int = ProtocolLimits.maxFrameBytes) throws {
        self.maxIncomingFrameBytes = maxIncomingFrameBytes
        listener = try NWListener(using: RemoteNetwork.makeParameters(), on: .any)
        if let serviceName {
            listener.service = NWListener.Service(
                name: serviceName,
                type: RemoteProtocol.serviceType,
                domain: nil,
                txtRecord: RemoteNetwork.txtRecord(macID: "test-mac")
            )
        }
    }

    func start() async throws -> NWEndpoint.Port {
        try await withCheckedThrowingContinuation { continuation in
            let gate = Gate(continuation, timeout: .seconds(10))
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        if let port = self?.listener.port { gate.succeed(port) }
                    case .failed(let error), .waiting(let error):
                        gate.fail(error)
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated {
                    self?.accept(connection)
                }
            }
            listener.start(queue: .main)
        }
    }

    func stop() {
        connections.forEach { $0.cancel() }
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        let frameConnection = FrameConnection(connection: connection, maxIncomingFrameBytes: maxIncomingFrameBytes)
        frameConnection.onFrame = { [weak frameConnection] frame in
            switch frame {
            case .text(let data) where data == Data("big".utf8):
                // Reply with a frame far larger than this side accepts inbound.
                frameConnection?.send(.binary(Data(repeating: 7, count: 200_000)))
            default:
                frameConnection?.send(frame)
            }
        }
        connections.append(frameConnection)
        frameConnection.start()
    }
}

@MainActor
private func echo(_ frames: [Frame], via endpoint: NWEndpoint) async throws -> [Frame] {
    let client = FrameConnection(endpoint: endpoint)
    defer { client.cancel() }

    return try await withCheckedThrowingContinuation { continuation in
        let gate = Gate(continuation, timeout: .seconds(10))
        var received: [Frame] = []
        client.onReady = {
            frames.forEach { client.send($0) }
        }
        client.onFrame = { frame in
            received.append(frame)
            if received.count == frames.count { gate.succeed(received) }
        }
        client.onClose = { error in
            gate.fail(TransportTestError.closed(error.map { "\($0)" } ?? "closed"))
        }
        client.start()
    }
}

@MainActor
@Suite("Framed TCP transport", .serialized)
struct TransportTests {
    private let frames: [Frame] = [
        .text(Data(#"{"hello":"world"}"#.utf8)),
        .binary(Data((0..<2048).map { UInt8($0 % 251) })),
    ]

    @Test func exchangesFramesOverLoopback() async throws {
        let server = try EchoServer()
        let port = try await server.start()
        defer { server.stop() }

        let received = try await echo(frames, via: .hostPort(host: "127.0.0.1", port: port))
        #expect(received == frames)
    }

    @Test func incomingLimitDoesNotRestrictOutgoingFrames() async throws {
        let server = try EchoServer(maxIncomingFrameBytes: 16 * 1024)
        let port = try await server.start()
        defer { server.stop() }

        let received = try await echo([.text(Data("big".utf8))], via: .hostPort(host: "127.0.0.1", port: port))
        #expect(received == [.binary(Data(repeating: 7, count: 200_000))])
    }

    @Test func rejectsOversizedIncomingFrames() async throws {
        let server = try EchoServer(maxIncomingFrameBytes: 1024)
        let port = try await server.start()
        defer { server.stop() }

        await #expect(throws: TransportTestError.self) {
            try await echo([.binary(Data(count: 4096))], via: .hostPort(host: "127.0.0.1", port: port))
        }
    }

    @Test func connectsToBonjourServiceEndpoint() async throws {
        let name = "MacRemote Test \(UUID().uuidString.prefix(8))"
        let server = try EchoServer(serviceName: name)
        _ = try await server.start()
        defer { server.stop() }

        let endpoint: NWEndpoint = try await withCheckedThrowingContinuation { continuation in
            let gate = Gate(continuation, timeout: .seconds(15))
            let browser = NWBrowser(for: RemoteNetwork.bonjourBrowseDescriptor, using: NWParameters())
            browser.browseResultsChangedHandler = { results, _ in
                MainActor.assumeIsolated {
                    if let match = results.first(where: {
                        if case .service(let serviceName, _, _, _) = $0.endpoint { return serviceName == name }
                        return false
                    }) {
                        if case .bonjour(let txt) = match.metadata {
                            #expect(txt[RemoteProtocol.TXTKey.macID] == "test-mac")
                        }
                        browser.cancel()
                        gate.succeed(match.endpoint)
                    }
                }
            }
            browser.start(queue: .main)
        }

        let received = try await echo(frames, via: endpoint)
        #expect(received == frames)
    }
}
