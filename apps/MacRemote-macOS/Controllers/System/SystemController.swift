import AppKit

/// Power actions. Both use `pmset`, which works for the logged-in user without admin rights.
enum SystemController {
    static func sleepDisplay() throws {
        try run(["displaysleepnow"])
    }

    static func sleepMac() throws {
        try run(["sleepnow"])
    }

    private static func run(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        try process.run()
    }
}
