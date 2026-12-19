import Foundation

/// Runs AppleScript through `osascript` without blocking the caller.
///
/// macOS attributes the Apple events to MacRemote Companion, so the Automation
/// prompt and the Privacy & Security → Automation entry name this app.
nonisolated enum AppleScriptRunner {
    struct Failure: Error, Sendable {
        /// AppleScript error number, such as -1743 when the user didn't allow access.
        var code: Int?
        var message: String
    }

    static let notAuthorized = -1743

    static func run(_ source: String) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            process.terminationHandler = { process in
                let output = (process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                let errorOutput = (process.standardError as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                if process.terminationStatus == 0 {
                    let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
                    continuation.resume(returning: .success(text))
                } else {
                    let message = String(decoding: errorOutput, as: UTF8.self)
                    continuation.resume(returning: .failure(Failure(code: errorCode(in: message), message: message)))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .failure(Failure(code: nil, message: error.localizedDescription)))
            }
        }
    }

    /// Extracts the number from messages ending in "… (-1743)".
    private static func errorCode(in message: String) -> Int? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let open = trimmed.lastIndex(of: "(") else { return nil }
        return Int(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
    }
}
