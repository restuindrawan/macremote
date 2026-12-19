import Foundation
import Testing
@testable import MacRemoteProtocol

@Suite("Envelope encoding")
struct EnvelopeTests {
    private func roundTrip(_ envelope: Envelope) throws -> Envelope {
        try MessageCodec.decodeEnvelope(MessageCodec.encode(envelope))
    }

    @Test("Every command survives a round trip", arguments: [
        Command.navigation(.up),
        .navigation(.home),
        .media(.playPause),
        .media(.seekBackward),
        .volume(.up),
        .volume(.toggleMute),
        .volume(.set(0.42)),
        .pointerMove(dx: 3.5, dy: -2),
        .pointerClick(button: .right, count: 2),
        .pointerButton(button: .left, isPressed: true),
        .scroll(dx: 0, dy: 12),
        .text("Héllo 👋"),
        .key(.w, modifiers: [.command]),
        .key(.returnKey, modifiers: []),
        .launchApp(bundleID: "org.videolan.vlc"),
        .system(.displaySleep),
        .refreshStatus,
        .ping,
    ])
    func commandRoundTrip(command: Command) throws {
        let envelope = Envelope.command(command, id: "abc")
        #expect(try roundTrip(envelope) == envelope)
    }

    @Test func decodesDocumentedNavigationExample() throws {
        let json = #"{"version":1,"type":"command","id":"command-unique-id","action":"navigation","value":"up"}"#
        let envelope = try MessageCodec.decodeEnvelope(Data(json.utf8))
        #expect(envelope == .command(.navigation(.up), id: "command-unique-id"))
    }

    @Test func decodesDocumentedMediaExample() throws {
        let json = #"{"version":1,"type":"command","id":"command-unique-id","action":"media.playPause"}"#
        let envelope = try MessageCodec.decodeEnvelope(Data(json.utf8))
        #expect(envelope == .command(.media(.playPause), id: "command-unique-id"))
    }

    @Test func encodesNavigationInDocumentedShape() throws {
        let data = try MessageCodec.encode(.command(.navigation(.left), id: "1"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["version"] as? Int == 1)
        #expect(object["type"] as? String == "command")
        #expect(object["action"] as? String == "navigation")
        #expect(object["value"] as? String == "left")
        #expect(object["payload"] == nil)
    }

    @Test func responsesAndEventsRoundTrip() throws {
        let success = Envelope.response(id: "1")
        let failure = Envelope.response(id: "2", error: ErrorInfo(code: .permissionRequired, message: "Allow access"))
        let status = Envelope.event(.status(MacStatus(macName: "MacBook Air", frontmostApp: "Music", volume: 0.5)))
        let apps = Envelope.event(.apps([AppInfo(bundleID: "com.apple.Music", name: "Music", isRunning: true, icon: Data([1, 2]))]))
        let playing = Envelope.event(.nowPlaying(NowPlaying(title: "Song", subtitle: "Artist", appName: "Music", bundleID: "com.apple.Music", isPlaying: true)))
        let nothingPlaying = Envelope.event(.nowPlaying(nil))
        let browserVideo = Envelope.event(.nowPlaying(NowPlaying(title: "Video", subtitle: "YouTube", appName: "Safari", bundleID: "com.apple.Safari", isPlaying: nil)))

        for envelope in [success, failure, status, apps, playing, nothingPlaying, browserVideo] {
            #expect(try roundTrip(envelope) == envelope)
        }
    }

    @Test func rejectsUnsupportedVersion() {
        let json = #"{"version":2,"type":"command","id":"1","action":"ping"}"#
        #expect(throws: ProtocolError.unsupportedVersion(2)) {
            try MessageCodec.decodeEnvelope(Data(json.utf8))
        }
    }

    @Test func rejectsUnknownAction() {
        let json = #"{"version":1,"type":"command","id":"1","action":"shell.run","value":"rm"}"#
        #expect(throws: ProtocolError.unknownAction("shell.run")) {
            try MessageCodec.decodeEnvelope(Data(json.utf8))
        }
        #expect(MessageCodec.probeIdentifier(Data(json.utf8)) == "1")
    }

    @Test func rejectsOversizedFrames() {
        let data = Data(repeating: 0x20, count: 100)
        #expect(throws: ProtocolError.frameTooLarge(100)) {
            try MessageCodec.decodeEnvelope(data, maxBytes: 50)
        }
    }

    @Test func unknownErrorCodesDecode() throws {
        let json = #"{"version":1,"type":"response","id":"1","success":false,"error":{"code":"brandNew","message":"x"}}"#
        let envelope = try MessageCodec.decodeEnvelope(Data(json.utf8))
        guard case .response(let response) = envelope.body else {
            Issue.record("Expected a response")
            return
        }
        #expect(response.error?.code == .unknown)
    }

    @Test func handshakeRoundTrip() throws {
        let messages: [HandshakeMessage] = [
            .pairRequest(PairRequest(deviceID: "d", deviceName: "iPhone", commitment: Data(count: 32))),
            .pairAwaitingApproval,
            .failure(HandshakeFailure(.pairingRejected, "Denied")),
        ]
        for message in messages {
            #expect(try MessageCodec.decodeHandshake(MessageCodec.encode(message)) == message)
        }
    }
}

@Suite("Command validation")
struct ValidationTests {
    @Test func acceptsReasonableCommands() throws {
        try CommandValidator.validate(.pointerMove(dx: 10, dy: -10))
        try CommandValidator.validate(.text("hello"))
        try CommandValidator.validate(.volume(.set(1)))
        try CommandValidator.validate(.launchApp(bundleID: "com.apple.Music"))
    }

    @Test("Rejects invalid parameters", arguments: [
        Command.pointerMove(dx: .infinity, dy: 0),
        .scroll(dx: 0, dy: 1_000_000),
        .pointerClick(button: .left, count: 9),
        .volume(.set(1.5)),
        .volume(.set(.nan)),
        .text(""),
        .text(String(repeating: "a", count: 513)),
        .key(.a, modifiers: [.command, .command]),
        .launchApp(bundleID: "../../etc/passwd"),
    ])
    func rejectsInvalid(command: Command) {
        #expect(throws: ProtocolError.self) {
            try CommandValidator.validate(command)
        }
    }

    @Test func cacheReturnsRecordedResponses() {
        var cache = RecentCommandCache(capacity: 2)
        cache.record(Response(id: "a"))
        cache.record(Response(id: "b"))
        cache.record(Response(id: "c"))
        #expect(cache.response(for: "a") == nil)
        #expect(cache.response(for: "c") == Response(id: "c"))
    }
}
