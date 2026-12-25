import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// An iPhone, made of the parts the released app is made of.
@MainActor
struct Phone {
    static let name = "Stand-in iPhone"

    let id = UUID().uuidString

    /// Gets to the point where the person has to compare the codes.
    func askToPair(on line: Line) async throws -> PairingResult {
        let client = PairingClient(deviceID: id, deviceName: Self.name)
        try line.say(.pairRequest(client.makeRequest()))
        guard case .pairChallenge(let challenge) = try await line.hear() else {
            throw TestFailure("The companion refused to pair.")
        }
        let (reveal, result) = try client.handle(challenge)
        try line.say(.pairReveal(reveal))
        try expect(try await line.hear(), .pairAwaitingApproval)
        return result
    }

    /// Pairs, with a person who sees the same code on both sides, and returns the credential.
    func pair(with pc: PretendPC, on line: Line) async throws -> Data {
        let result = try await askToPair(on: line)
        try expect(try await pc.next("pair "), "\(result.formattedCode) \(Self.name)")
        try pc.type("y")
        guard case .pairComplete(let completion) = try await line.hear() else {
            throw TestFailure("The companion didn’t finish pairing.")
        }
        try expect(PairingClient.verify(completion, for: result), true)
        try expect(result.peerID, pc.computerID)
        try expect(result.peerName, "Stand-in PC")
        return result.credential
    }

    func signIn(to pc: PretendPC, with credential: Data, on line: Line) async throws -> Session {
        let client = AuthClient(deviceID: id, expectedMacID: pc.computerID, credential: credential)
        try line.say(.authHello(client.makeHello()))
        guard case .authChallenge(let challenge) = try await line.hear() else {
            throw TestFailure("The companion refused the sign-in.")
        }
        let (response, channel) = try client.handle(challenge)
        try line.say(.authResponse(response))
        return Session(line: line, channel: channel)
    }
}

/// The encrypted connection after signing in.
@MainActor
final class Session {
    private let line: Line
    private var channel: SecureChannel
    /// The last status the computer sent.
    private(set) var status: MacStatus?

    init(line: Line, channel: SecureChannel) {
        self.line = line
        self.channel = channel
    }

    func receive() async throws -> Envelope.Body {
        guard case .binary(let frame) = await line.receive() else {
            throw TestFailure("Expected an encrypted message.")
        }
        let message = try MessageCodec.decodeEnvelope(channel.open(frame)).body
        if case .event(.status(let status)) = message {
            self.status = status
        }
        return message
    }

    /// Sends a command without waiting for anything, and returns its identifier.
    @discardableResult
    func send(_ command: Command) throws -> String {
        let id = UUID().uuidString
        line.send(.binary(try seal(command, id: id)))
        return id
    }

    func seal(_ command: Command, id: String = UUID().uuidString) throws -> Data {
        try channel.seal(MessageCodec.encode(.command(command, id: id)))
    }

    /// Sends a command and returns the error in its answer, if any. The status may come first.
    func perform(_ command: Command) async throws -> ErrorInfo? {
        let id = try send(command)
        while true {
            switch try await receive() {
            case .response(let response):
                try expect(response.id, id)
                return response.error
            case .event:
                continue
            case .command:
                throw TestFailure("Computers don’t send commands.")
            }
        }
    }
}

/// A connection over the network, exactly the one the app uses.
@MainActor
final class Line {
    private let connection: FrameConnection
    private let frames: AsyncStream<Frame>

    init(to pc: PretendPC) async throws {
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: pc.port))
        let connection = FrameConnection(endpoint: endpoint)
        let (frames, incoming) = AsyncStream.makeStream(of: Frame.self)
        self.connection = connection
        self.frames = frames

        connection.onFrame = { incoming.yield($0) }
        try await withCheckedThrowingContinuation { (opened: CheckedContinuation<Void, Error>) in
            connection.onReady = {
                connection.onClose = { _ in incoming.finish() }
                opened.resume()
            }
            connection.onClose = { error in
                opened.resume(throwing: error ?? TestFailure("The companion hung up at once."))
            }
            connection.start()
        }
    }

    func send(_ frame: Frame) {
        connection.send(frame)
    }

    /// The next frame, or nothing when the companion has closed the connection.
    func receive() async -> Frame? {
        var frames = frames.makeAsyncIterator()
        return await frames.next()
    }

    func say(_ message: HandshakeMessage) throws {
        send(.text(try MessageCodec.encode(message)))
    }

    func hear() async throws -> HandshakeMessage {
        guard case .text(let message) = await receive() else {
            throw TestFailure("Expected a handshake message.")
        }
        return try MessageCodec.decodeHandshake(message)
    }

    func hangUp() {
        connection.cancel()
    }
}
