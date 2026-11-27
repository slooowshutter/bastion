import Foundation

// Card A1. IDs and stream names. CONTRACTS.md section 3.

public enum PitwallID {
    /// A new random ID: UUID version 4, lower case, with hyphens.
    public static func make() -> String {
        UUID().uuidString.lowercased()
    }

    /// True when `id` has exactly the form that `make` gives: 36 characters,
    /// lower-case hex digits, hyphens at 8, 13, 18 and 23, version digit 4.
    public static func isValid(_ id: String) -> Bool {
        isLowerUUID(id) && Array(id.utf8)[14] == UInt8(ascii: "4")
    }

    /// True for a UUID of any version in lower case: 36 characters, hyphens
    /// at 8, 13, 18 and 23, lower-case hex digits elsewhere. The rule of the
    /// host's `is_lower_uuid`, for the IDs that a phone makes: an idea, a
    /// photo of an idea, a talk (CONTRACTS-15.md 3, CONTRACTS-11.md 3.1).
    public static func isLowerUUID(_ id: String) -> Bool {
        let chars = Array(id.utf8)
        guard chars.count == 36 else { return false }
        let hyphen = UInt8(ascii: "-")
        for (index, char) in chars.enumerated() {
            switch index {
            case 8, 13, 18, 23:
                guard char == hyphen else { return false }
            default:
                let digit = char >= UInt8(ascii: "0") && char <= UInt8(ascii: "9")
                let hex = char >= UInt8(ascii: "a") && char <= UInt8(ascii: "f")
                guard digit || hex else { return false }
            }
        }
        return true
    }
}

/// The name of a stream in `subscribe`.
public enum StreamName: Equatable, Hashable, Sendable {
    /// "host"
    case host
    /// "term:<terminal_id>"
    case terminal(String)
    /// "git:<workspace_id>" (part 2, CONTRACTS-2.md 9)
    case git(String)
    /// "session:<chat_id>" (part 3)
    case session(String)
    /// "device" (part 4): the requests of the device tool for the device of
    /// this connection (CONTRACTS-4.md section 2).
    case device
    /// "talk:<talk_id>" (part 11): one part of a talk with the voice agent
    /// (CONTRACTS-11.md 3.1). It has no position. The ID is a UUID in lower
    /// case, of any version.
    case talk(String)

    /// Reads a stream name, as the host's `StreamName::parse` does. `nil`
    /// for any other text, for a talk ID that `PitwallID.isLowerUUID`
    /// refuses, and for any other ID that `PitwallID.isValid` refuses.
    public init?(_ name: String) {
        if name == "host" {
            self = .host
            return
        }
        if name == "device" {
            self = .device
            return
        }
        let parts = name.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let id = String(parts[1])
        if parts[0] == "talk" {
            guard PitwallID.isLowerUUID(id) else { return nil }
            self = .talk(id)
            return
        }
        guard PitwallID.isValid(id) else { return nil }
        switch parts[0] {
        case "term": self = .terminal(id)
        case "git": self = .git(id)
        case "session": self = .session(id)
        default: return nil
        }
    }

    /// The name as `init` reads it.
    public var name: String {
        switch self {
        case .host: return "host"
        case .terminal(let id): return "term:\(id)"
        case .git(let id): return "git:\(id)"
        case .session(let id): return "session:\(id)"
        case .device: return "device"
        case .talk(let id): return "talk:\(id)"
        }
    }
}
