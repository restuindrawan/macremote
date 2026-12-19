import Foundation

/// Parameter checks applied by the Mac before executing any command.
public enum CommandValidator {
    public static func validate(_ command: Command) throws {
        switch command {
        case .pointerMove(let dx, let dy), .scroll(let dx, let dy):
            try checkDelta(dx, "dx")
            try checkDelta(dy, "dy")

        case .pointerClick(_, let count):
            guard (1...ProtocolLimits.maxClickCount).contains(count) else {
                throw ProtocolError.invalidParameters("Click count must be 1 to \(ProtocolLimits.maxClickCount).")
            }

        case .volume(.set(let level)):
            guard level.isFinite, (0...1).contains(level) else {
                throw ProtocolError.invalidParameters("Volume must be between 0 and 1.")
            }

        case .text(let text):
            guard !text.isEmpty else {
                throw ProtocolError.invalidParameters("Text is empty.")
            }
            guard text.count <= ProtocolLimits.maxTextLength else {
                throw ProtocolError.invalidParameters("Text is longer than \(ProtocolLimits.maxTextLength) characters.")
            }

        case .key(_, let modifiers):
            guard modifiers.count <= ProtocolLimits.maxModifiers, Set(modifiers).count == modifiers.count else {
                throw ProtocolError.invalidParameters("Invalid modifier keys.")
            }

        case .launchApp(let bundleID):
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
            guard !bundleID.isEmpty,
                  bundleID.count <= ProtocolLimits.maxIdentifierLength,
                  bundleID.unicodeScalars.allSatisfy(allowed.contains) else {
                throw ProtocolError.invalidParameters("Invalid app identifier.")
            }

        case .navigation, .media, .volume, .pointerButton, .system, .refreshStatus, .ping:
            break
        }
    }

    private static func checkDelta(_ value: Double, _ name: String) throws {
        guard value.isFinite, abs(value) <= ProtocolLimits.maxPointerDelta else {
            throw ProtocolError.invalidParameters("“\(name)” is out of range.")
        }
    }
}

/// Remembers recent command identifiers so duplicates get the original response
/// instead of running twice.
public struct RecentCommandCache: Sendable {
    private var order: [String] = []
    private var responses: [String: Response] = [:]
    private let capacity: Int

    public init(capacity: Int = 128) {
        self.capacity = capacity
    }

    public func response(for id: String) -> Response? {
        responses[id]
    }

    public mutating func record(_ response: Response) {
        guard responses[response.id] == nil else { return }
        responses[response.id] = response
        order.append(response.id)
        if order.count > capacity {
            responses[order.removeFirst()] = nil
        }
    }
}
