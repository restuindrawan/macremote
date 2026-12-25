import Foundation
import MacRemoteCore
import MacRemoteProtocol
import Network

/// One connection. Follows the released `ClientSession` step by step.
@MainActor
final class Session {
    private enum Handshake {
        case awaitingHello
        case pairingChallenged(PairingServer)
        case awaitingApproval
        case authenticating(AuthServer)
        case established
        case rejected
    }

    private(set) var phoneID: String?
    var isAuthenticated: Bool { channel != nil }

    private unowned let mac: StandInMac
    private let connection: FrameConnection
    private var handshake: Handshake = .awaitingHello
    private var channel: SecureChannel?
    private var recentCommands = RecentCommandCache()
    private var question: UUID?
    private var timeout: Task<Void, Never>?
    private var isClosed = false

    init(connection: NWConnection, mac: StandInMac) {
        self.connection = FrameConnection(connection: connection, maxIncomingFrameBytes: ProtocolLimits.maxCommandFrameBytes)
        self.mac = mac
    }

    func start() {
        connection.onFrame = { [weak self] in self?.receive($0) }
        connection.onClose = { [weak self] _ in self?.close() }
        connection.start()
        startTimeout()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        timeout?.cancel()
        if let question { mac.cancelQuestion(question) }
        channel = nil
        connection.cancel()
        mac.closed(self)
    }

    private func receive(_ frame: Frame) {
        switch frame {
        case .text(let data):
            guard channel == nil else {
                print("refused plain text after signing in")
                close()
                return
            }
            handleHandshake(data)
        case .binary(let data):
            handleCommand(data)
        }
    }

    // MARK: - Pairing and signing in

    private func handleHandshake(_ data: Data) {
        if case .rejected = handshake { return }
        let message: HandshakeMessage
        do {
            message = try MessageCodec.decodeHandshake(data)
        } catch ProtocolError.unsupportedVersion {
            reject(.unsupportedVersion, "This Mac speaks protocol version \(RemoteProtocol.version).")
            return
        } catch {
            reject(.malformed, "The message couldn’t be read.")
            return
        }
        print("heard \(message.step)")
        if mac.isSilent { return }

        switch (handshake, message) {
        case (.awaitingHello, .pairRequest(let request)):
            if let failure = mac.admit() {
                reject(failure.code, failure.message)
                return
            }
            do {
                let server = try PairingServer(macID: mac.id, macName: mac.name, request: request)
                handshake = .pairingChallenged(server)
                say(.pairChallenge(server.makeChallenge()))
            } catch {
                reject(.malformed, "Invalid pairing request.")
            }

        case (.pairingChallenged(let server), .pairReveal(let reveal)):
            do {
                let result = try server.handle(reveal)
                handshake = .awaitingApproval
                say(.pairAwaitingApproval)
                timeout?.cancel()
                question = mac.ask(phone: server.deviceName, code: result.formattedCode) { [weak self] approved in
                    self?.decided(approved, server: server, result: result)
                }
            } catch {
                reject(.invalidProof, "The pairing exchange couldn’t be verified.")
            }

        case (.awaitingHello, .authHello(let hello)):
            guard let phone = mac.phones.first(where: { $0.id == hello.deviceID }) else {
                reject(.unknownDevice, "This iPhone isn’t paired with this Mac.")
                return
            }
            do {
                let server = try AuthServer(macID: mac.id, macName: mac.name, hello: hello, credential: phone.credential)
                handshake = .authenticating(server)
                phoneID = phone.id
                var challenge = server.makeChallenge()
                if mac.misbehaves(.id) { challenge.macID = UUID().uuidString }
                if mac.misbehaves(.proof) { challenge.proof[0] ^= 1 }
                say(.authChallenge(challenge))
            } catch {
                reject(.malformed, "Invalid authentication request.")
            }

        case (.authenticating(let server), .authResponse(let response)):
            do {
                channel = try server.verify(response)
                handshake = .established
                timeout?.cancel()
                mac.showPhones()
                sendStatus()
                send(.event(.apps(mac.apps)))
                send(.event(.nowPlaying(mac.nowPlaying)))
            } catch {
                reject(.invalidProof, "Authentication failed.")
            }

        default:
            reject(.malformed, "Unexpected handshake step.")
        }
    }

    private func decided(_ approved: Bool, server: PairingServer, result: PairingResult) {
        question = nil
        guard !isClosed else { return }
        guard approved else {
            reject(.pairingRejected, "Pairing was declined on the Mac.")
            return
        }
        mac.add(.init(id: server.deviceID, name: server.deviceName, credential: result.credential))
        handshake = .awaitingHello
        var completion = PairingServer.completion(for: result)
        if mac.misbehaves(.confirmation) { completion.confirmation[0] ^= 1 }
        say(.pairComplete(completion))
        startTimeout()
    }

    private func say(_ message: HandshakeMessage) {
        do {
            connection.send(.text(try MessageCodec.encode(message)))
        } catch {
            quit("Can’t write \(message.step): \(error.localizedDescription)")
        }
    }

    private func reject(_ code: HandshakeFailureCode, _ message: String) {
        say(.failure(HandshakeFailure(code, message)))
        handshake = .rejected
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            close()
        }
    }

    private func startTimeout() {
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, !self.isAuthenticated else { return }
            self.reject(.timeout, "The connection took too long to set up.")
        }
    }

    // MARK: - Commands

    private func handleCommand(_ data: Data) {
        guard channel != nil else {
            print("refused a command before signing in")
            close()
            return
        }
        let plaintext: Data
        do {
            plaintext = try channel!.open(data)
        } catch {
            print("refused a frame: \(error.localizedDescription)")
            close()
            return
        }

        let envelope: Envelope
        do {
            envelope = try MessageCodec.decodeEnvelope(plaintext, maxBytes: ProtocolLimits.maxCommandFrameBytes)
        } catch {
            print("refused a message: \(error.localizedDescription)")
            if let error = error as? ProtocolError, let id = MessageCodec.probeIdentifier(plaintext) {
                answer(Response(id: id, error: ErrorInfo(error)))
            }
            return
        }
        guard case .command(let id, let command) = envelope.body else { return }
        if let known = recentCommands.response(for: id) {
            print("repeated \(command.line)")
            answer(known)
            return
        }

        let error: ErrorInfo?
        do {
            try CommandValidator.validate(command)
            error = mac.execute(command)
        } catch let invalid as ProtocolError {
            print("refused \(command.line): \(invalid.localizedDescription)")
            error = ErrorInfo(invalid)
        } catch {
            quit("Can’t check a command: \(error.localizedDescription)")
        }
        if command == .refreshStatus {
            sendStatus()
            send(.event(.apps(mac.apps)))
        }
        if command.isStreaming, error == nil { return }
        let response = Response(id: id, error: error)
        recentCommands.record(response)
        answer(response)
    }

    private func answer(_ response: Response) {
        send(Envelope(.response(response)))
    }

    func sendStatus() {
        send(.event(.status(mac.status)))
    }

    private func send(_ envelope: Envelope) {
        guard isAuthenticated, !mac.isSilent else { return }
        do {
            sendEncrypted(try MessageCodec.encode(envelope))
        } catch {
            quit("Can’t write a message: \(error.localizedDescription)")
        }
    }

    private func sendEncrypted(_ plaintext: Data) {
        guard let frame = seal(plaintext) else { return }
        connection.send(.binary(frame))
    }

    private func seal(_ plaintext: Data) -> Data? {
        do {
            return try channel?.seal(plaintext)
        } catch {
            quit("Can’t encrypt: \(error.localizedDescription)")
        }
    }

    // MARK: - What a Mac never does

    func sendTwice() {
        guard let frame = seal(Data("{}".utf8)) else { return }
        connection.send(.binary(frame))
        connection.send(.binary(frame))
    }

    func sendDamaged() {
        guard var frame = seal(Data("{}".utf8)) else { return }
        frame[frame.count - 1] ^= 1
        connection.send(.binary(frame))
    }

    /// Only announces it. The phone has to hang up without waiting for the rest.
    func sendOversized() {
        guard isAuthenticated else { return }
        let length = UInt32(ProtocolLimits.maxFrameBytes + 1)
        let header = Data([2]) + withUnsafeBytes(of: length.bigEndian) { Data($0) }
        connection.connection.send(content: header, completion: .contentProcessed { _ in })
    }

    /// Nearly 1 MiB, which a Mac with many app icons could send.
    func sendLarge() {
        let icon = Data(repeating: 0x55, count: 780_000)
        send(.event(.apps([AppInfo(bundleID: "large", name: "Large", isRunning: false, icon: icon)])))
    }

    func sendUnknown() {
        for message in [
            #"{"version":1,"type":"event","event":"mac.later","payload":{"a":[1]}}"#,
            #"{"version":1,"type":"later"}"#,
            #"{"version":1,"type":"event","event":"mac.status","payload":{"macName":"Broken"}}"#,
            "not JSON",
        ] {
            sendEncrypted(Data(message.utf8))
        }
    }
}
