import Foundation

/// The Windows companion with a computer that only tells what it would do. It runs as a
/// program of its own: `windows/companion/examples/pretend.rs`.
@MainActor
final class PretendPC {
    let computerID: String
    let port: UInt16

    private let process = Process()
    private let answers = Pipe()
    private let lines: AsyncStream<String>

    init(program: URL, approvalSeconds: Int = 120) async throws {
        let output = Pipe()
        process.executableURL = program
        process.arguments = ["--port", "0", "--name", "Stand-in PC", "--approval-seconds", "\(approvalSeconds)"]
        process.standardInput = answers
        process.standardOutput = output
        try process.run()

        let (lines, incoming) = AsyncStream.makeStream(of: String.self)
        self.lines = lines
        Task.detached {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    incoming.yield(line)
                }
            } catch {
                print("Can’t read what the companion prints: \(error.localizedDescription)")
            }
            incoming.finish()
        }

        computerID = try await lines.next("id ")
        guard let port = UInt16(try await lines.next("ready ")) else {
            throw TestFailure("The companion didn’t say which port it uses.")
        }
        self.port = port
    }

    /// What follows this start in the next line that has it. Skips other lines.
    func next(_ start: String) async throws -> String {
        try await lines.next(start)
    }

    /// The next thing the computer would have done, such as `input +Left -Left`.
    func nextAction() async throws -> String {
        for await line in lines where ["input", "volume", "muted"].contains(where: line.hasPrefix) {
            return line
        }
        throw TestFailure("The companion quit.")
    }

    /// Types an answer for the person at the computer.
    func type(_ answer: String) throws {
        try answers.fileHandleForWriting.write(contentsOf: Data("\(answer)\n".utf8))
    }

    /// Closing its input makes the companion quit.
    func quit() throws {
        try answers.fileHandleForWriting.close()
        process.waitUntilExit()
        try expect(process.terminationStatus, 0)
    }
}

extension AsyncStream<String> {
    fileprivate func next(_ start: String) async throws -> String {
        for await line in self where line.hasPrefix(start) {
            return String(line.dropFirst(start.count))
        }
        throw TestFailure("The companion quit.")
    }
}
