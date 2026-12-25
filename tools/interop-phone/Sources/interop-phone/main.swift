import Foundation

// Runs the released iPhone's own code against the Windows companion:
//
//     cargo build -p companion --example pretend          (in windows/)
//     swift run --package-path tools/interop-phone interop-phone windows/target/debug/examples/pretend

struct TestFailure: LocalizedError {
    let errorDescription: String?

    init(_ description: String) {
        errorDescription = description
    }
}

func expect<Value: Equatable>(
    _ actual: Value, _ expected: Value, file: StaticString = #fileID, line: UInt = #line
) throws {
    if actual != expected {
        throw TestFailure("\(file):\(line): \(actual) instead of \(expected)")
    }
}

guard CommandLine.arguments.count == 2 else {
    print("usage: interop-phone <path to the pretend companion>")
    exit(2)
}

// A companion that has quit must not take this program with it.
signal(SIGPIPE, SIG_IGN)

for scenario in Scenarios(program: URL(filePath: CommandLine.arguments[1])).all {
    let limit = Task {
        try await Task.sleep(for: .seconds(20))
        print("✗ The phone \(scenario.name): takes too long")
        exit(1)
    }
    do {
        try await scenario.run()
        print("✓ The phone \(scenario.name)")
    } catch {
        print("✗ The phone \(scenario.name): \(error.localizedDescription)")
        exit(1)
    }
    limit.cancel()
}
