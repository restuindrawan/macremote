import Foundation
import Testing
@testable import MacRemoteProtocol

@Suite("Pairing and authentication")
struct SecurityTests {
    private func pair() throws -> (client: PairingResult, server: PairingResult, completion: PairComplete) {
        let client = PairingClient(deviceID: "phone-1", deviceName: "Test iPhone")
        let server = try PairingServer(macID: "mac-1", macName: "MacBook Air", request: client.makeRequest())
        let (reveal, clientResult) = try client.handle(server.makeChallenge())
        let serverResult = try server.handle(reveal)
        return (clientResult, serverResult, PairingServer.completion(for: serverResult))
    }

    @Test func pairingDerivesMatchingCodeAndCredential() throws {
        let (client, server, completion) = try pair()
        #expect(client.code == server.code)
        #expect(client.code.count == 6)
        #expect(client.code.allSatisfy { $0.isNumber })
        #expect(client.credential == server.credential)
        #expect(client.credential.count == 32)
        #expect(client.peerID == "mac-1")
        #expect(server.peerID == "phone-1")
        #expect(PairingClient.verify(completion, for: client))
    }

    @Test func pairingRejectsRevealThatDoesNotMatchCommitment() throws {
        let client = PairingClient(deviceID: "phone-1", deviceName: "iPhone")
        let server = try PairingServer(macID: "mac-1", macName: "Mac", request: client.makeRequest())
        let attacker = PairingClient(deviceID: "phone-1", deviceName: "iPhone")
        let (forgedReveal, _) = try attacker.handle(server.makeChallenge())

        #expect(throws: ProtocolError.commitmentMismatch) {
            try server.handle(forgedReveal)
        }
    }

    @Test func manInTheMiddleProducesDifferentCodes() throws {
        // The phone talks to the attacker; the attacker talks to the Mac.
        let phone = PairingClient(deviceID: "phone-1", deviceName: "iPhone")
        let attackerAsMac = try PairingServer(macID: "mac-1", macName: "Mac", request: phone.makeRequest())
        let (phoneReveal, phoneResult) = try phone.handle(attackerAsMac.makeChallenge())
        _ = try attackerAsMac.handle(phoneReveal)

        let attackerAsPhone = PairingClient(deviceID: "phone-1", deviceName: "iPhone")
        let mac = try PairingServer(macID: "mac-1", macName: "Mac", request: attackerAsPhone.makeRequest())
        let (attackerReveal, _) = try attackerAsPhone.handle(mac.makeChallenge())
        let macResult = try mac.handle(attackerReveal)

        #expect(phoneResult.credential != macResult.credential)
        #expect(!PairingClient.verify(PairingServer.completion(for: macResult), for: phoneResult))
    }

    @Test func rejectsMalformedPairingInputs() throws {
        let bad = PairRequest(deviceID: "", deviceName: "x", commitment: Data(count: 32))
        #expect(throws: ProtocolError.self) {
            try PairingServer(macID: "mac", macName: "Mac", request: bad)
        }
        let client = PairingClient(deviceID: "d", deviceName: "iPhone")
        let challenge = PairChallenge(macID: "mac", macName: "Mac", publicKey: Data(count: 5), nonce: Data(count: 32))
        #expect(throws: ProtocolError.self) {
            try client.handle(challenge)
        }
    }

    @Test func authenticationEstablishesWorkingChannels() throws {
        let (client, _, _) = try pair()
        let authClient = AuthClient(deviceID: "phone-1", expectedMacID: "mac-1", credential: client.credential)
        let authServer = try AuthServer(macID: "mac-1", macName: "Mac", hello: authClient.makeHello(), credential: client.credential)
        var (response, phoneChannel) = try authClient.handle(authServer.makeChallenge())
        var macChannel = try authServer.verify(response)

        let command = try MessageCodec.encode(.command(.navigation(.up), id: "1"))
        #expect(try macChannel.open(phoneChannel.seal(command)) == command)

        let reply = try MessageCodec.encode(.response(id: "1"))
        #expect(try phoneChannel.open(macChannel.seal(reply)) == reply)

        response.proof[0] ^= 0xFF
        #expect(throws: ProtocolError.invalidProof) {
            try authServer.verify(response)
        }
    }

    @Test func authenticationFailsWithWrongCredential() throws {
        let (client, _, _) = try pair()
        let authClient = AuthClient(deviceID: "phone-1", expectedMacID: "mac-1", credential: client.credential)
        let impostor = try AuthServer(macID: "mac-1", macName: "Mac", hello: authClient.makeHello(), credential: Data(count: 32))
        #expect(throws: ProtocolError.invalidProof) {
            try authClient.handle(impostor.makeChallenge())
        }
    }

    @Test func authenticationRejectsUnexpectedMac() throws {
        let (client, _, _) = try pair()
        let authClient = AuthClient(deviceID: "phone-1", expectedMacID: "mac-1", credential: client.credential)
        let other = try AuthServer(macID: "mac-2", macName: "Other", hello: authClient.makeHello(), credential: client.credential)
        #expect(throws: ProtocolError.unexpectedPeer) {
            try authClient.handle(other.makeChallenge())
        }
    }

    @Test func channelRejectsReplayAndTampering() throws {
        let (client, _, _) = try pair()
        let authClient = AuthClient(deviceID: "phone-1", expectedMacID: "mac-1", credential: client.credential)
        let authServer = try AuthServer(macID: "mac-1", macName: "Mac", hello: authClient.makeHello(), credential: client.credential)
        let (response, initialPhoneChannel) = try authClient.handle(authServer.makeChallenge())
        var phoneChannel = initialPhoneChannel
        var macChannel = try authServer.verify(response)

        let first = try phoneChannel.seal(Data("one".utf8))
        let second = try phoneChannel.seal(Data("two".utf8))

        #expect(throws: ProtocolError.replayDetected) { try macChannel.open(second) }
        #expect(try macChannel.open(first) == Data("one".utf8))
        #expect(throws: ProtocolError.replayDetected) { try macChannel.open(first) }

        var tampered = second
        tampered[tampered.count - 1] ^= 0x01
        #expect(throws: ProtocolError.decryptionFailed) { try macChannel.open(tampered) }
        #expect(try macChannel.open(second) == Data("two".utf8))
    }
}
