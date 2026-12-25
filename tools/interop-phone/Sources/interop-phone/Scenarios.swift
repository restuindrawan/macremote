import Foundation
import MacRemoteCore
import MacRemoteProtocol

/// What has to work between a phone and the companion, each with a fresh companion.
@MainActor
struct Scenarios {
    let program: URL

    var all: [(name: String, run: () async throws -> Void)] {
        [
            ("pairs, signs in, uses every command and comes back without pairing", everything),
            ("stays out when the person says no", declined),
            ("stays out when nobody answers", expired),
            ("is unknown without pairing", unknown),
            ("doesn’t get in with a wrong proof", wrongProof),
            ("loses the connection when a frame is repeated", repeatedFrame),
            ("loses the connection when a frame is too large", tooLarge),
        ]
    }

    private func everything() async throws {
        let pc = try await PretendPC(program: program)
        let phone = Phone()
        let line = try await Line(to: pc)
        let credential = try await phone.pair(with: pc, on: line)

        let session = try await phone.signIn(to: pc, with: credential, on: line)
        try await expectGreeting(session)
        for (command, action) in Self.actions {
            if command.isStreaming {
                // Has no answer, unless something goes wrong.
                try session.send(command)
            } else {
                try expect(try await session.perform(command), nil)
            }
            try expect(try await pc.nextAction(), action)
        }
        for key in Key.allCases {
            for modifiers in [[], KeyModifier.allCases] {
                try expect(try await session.perform(.key(key, modifiers: modifiers)), nil)
                _ = try await pc.nextAction()
            }
        }
        for command in Self.unsupported {
            let error = try await session.perform(command)
            try expect(error?.code, .unsupported)
        }
        try expect(try await session.perform(.ping), nil)
        try expect(try await session.perform(.refreshStatus), nil)
        try expect(session.status?.volume, 0.25)
        try expect(session.status?.isMuted, true)
        line.hangUp()
        try await expectPhones("\(Phone.name)", on: pc)

        let later = try await Line(to: pc)
        let next = try await phone.signIn(to: pc, with: credential, on: later)
        try await expectGreeting(next)
        try expect(try await next.perform(.navigation(.select)), nil)
        try expect(try await pc.nextAction(), "input +Enter -Enter")
        try pc.quit()
        try expect(await later.receive(), nil)
    }

    private func declined() async throws {
        let pc = try await PretendPC(program: program)
        let line = try await Line(to: pc)
        _ = try await Phone().askToPair(on: line)
        _ = try await pc.next("pair ")
        try pc.type("n")
        try await expectFailure(.pairingRejected, on: line)
        try pc.quit()
    }

    private func expired() async throws {
        let pc = try await PretendPC(program: program, approvalSeconds: 1)
        let line = try await Line(to: pc)
        _ = try await Phone().askToPair(on: line)
        _ = try await pc.next("pair ")
        try expect(try await pc.next("pair "), "over")
        try await expectFailure(.pairingRejected, on: line)
        try pc.quit()
    }

    private func unknown() async throws {
        let pc = try await PretendPC(program: program)
        let line = try await Line(to: pc)
        let client = AuthClient(deviceID: "never-paired", expectedMacID: pc.computerID, credential: Data(count: 32))
        try line.say(.authHello(client.makeHello()))
        try await expectFailure(.unknownDevice, on: line)
        try pc.quit()
    }

    private func wrongProof() async throws {
        let pc = try await PretendPC(program: program)
        let phone = Phone()
        let line = try await Line(to: pc)
        let credential = try await phone.pair(with: pc, on: line)

        let client = AuthClient(deviceID: phone.id, expectedMacID: pc.computerID, credential: credential)
        try line.say(.authHello(client.makeHello()))
        guard case .authChallenge(let challenge) = try await line.hear() else {
            throw TestFailure("The companion refused the sign-in.")
        }
        var (response, _) = try client.handle(challenge)
        response.proof[0] ^= 0xFF
        try line.say(.authResponse(response))
        try await expectFailure(.invalidProof, on: line)

        // The right one still works.
        let session = try await phone.signIn(to: pc, with: credential, on: Line(to: pc))
        try await expectGreeting(session)
        try pc.quit()
    }

    private func repeatedFrame() async throws {
        let pc = try await PretendPC(program: program)
        let phone = Phone()
        let line = try await Line(to: pc)
        let credential = try await phone.pair(with: pc, on: line)
        let session = try await phone.signIn(to: pc, with: credential, on: line)
        try await expectGreeting(session)

        let frame = Frame.binary(try session.seal(.navigation(.left)))
        line.send(frame)
        guard case .response = try await session.receive() else {
            throw TestFailure("The first one has to work.")
        }
        line.send(frame)
        try expect(await line.receive(), nil)
        try expect(try await pc.nextAction(), "input +Left -Left")
        try pc.quit()
    }

    private func tooLarge() async throws {
        let pc = try await PretendPC(program: program)
        let line = try await Line(to: pc)
        line.send(.text(Data(count: ProtocolLimits.maxCommandFrameBytes + 1)))
        try expect(await line.receive(), nil)
        try pc.quit()
    }

    // MARK: - What to expect

    /// The first messages after signing in. The app counts as connected with the first one.
    private func expectGreeting(_ session: Session) async throws {
        guard case .event(.status(let status)) = try await session.receive() else {
            throw TestFailure("The status has to come first.")
        }
        try expect(status.macName, "Stand-in PC")
        try expect(status.frontmostApp, "Pretend app")
        try expect(status.outputDevice, "Pretend speakers")
        try expect(status.canControlVolume, true)
        try expect(status.inputPermissionGranted, true)
        try expect(try await session.receive(), .event(.apps([])))
        try expect(try await session.receive(), .event(.nowPlaying(nil)))
    }

    private func expectFailure(_ code: HandshakeFailureCode, on line: Line) async throws {
        guard case .failure(let failure) = try await line.hear() else {
            throw TestFailure("Expected the failure \(code).")
        }
        try expect(failure.code, code)
        try expect(await line.receive(), nil)
    }

    private func expectPhones(_ phones: String, on pc: PretendPC) async throws {
        while try await pc.next("phones: ") != phones {}
    }

    /// Every kind of command that does something, and what it does on Windows.
    private static let actions: [(Command, String)] = [
        (.navigation(.up), "input +Up -Up"),
        (.navigation(.down), "input +Down -Down"),
        (.navigation(.left), "input +Left -Left"),
        (.navigation(.right), "input +Right -Right"),
        (.navigation(.select), "input +Enter -Enter"),
        (.navigation(.back), "input +Alt +Left -Left -Alt"),
        (.navigation(.home), "input +Windows +Tab -Tab -Windows"),
        (.navigation(.escape), "input +Escape -Escape"),
        (.media(.playPause), "input +PlayPause -PlayPause"),
        (.media(.next), "input +NextTrack -NextTrack"),
        (.media(.previous), "input +PreviousTrack -PreviousTrack"),
        (.media(.seekForward), "input +Right -Right"),
        (.media(.seekBackward), "input +Left -Left"),
        (.volume(.up), "volume 0.5625"),
        (.volume(.down), "volume 0.5"),
        (.volume(.set(0.25)), "volume 0.25"),
        (.volume(.toggleMute), "muted true"),
        (.pointerMove(dx: 10, dy: -20), "input pointer:970,520"),
        (.pointerClick(button: .left, count: 1), "input +LeftButton -LeftButton"),
        (.pointerClick(button: .right, count: 1), "input +RightButton -RightButton"),
        (.pointerButton(button: .left, isPressed: true), "input +LeftButton"),
        (.pointerButton(button: .left, isPressed: false), "input -LeftButton"),
        (.scroll(dx: 0, dy: 100), "input wheel:120,0"),
        (.text("Grüße 👋\n"), "input typed:8 +Enter -Enter"),
        (.key(.c, modifiers: [.command]), "input +Ctrl +C -C -Ctrl"),
        (.key(.tab, modifiers: [.command]), "input +Alt +Tab -Tab -Alt"),
        (.key(.delete, modifiers: []), "input +Backspace -Backspace"),
    ]

    /// What the pilot leaves out, answered with a reason the phone can show.
    private static let unsupported: [Command] = [
        .launchApp(bundleID: "com.apple.TV"),
        .system(.sleep),
        .system(.displaySleep),
    ]
}
