import Foundation

// Card A1. IDs and stream names. CONTRACTS.md section 3.

public enum BastionID {
    /// A new random ID: UUID version 4, lower case, with hyphens.
    public static func make() -> String {
        UUID().uuidString.lowercased()
    }

    /// True when `id` has exactly the form that `make` gives: 36 characters,
    /// lower-case hex digits, hyphens at 8, 13, 18 and 23, version digit 4.
    public static func isValid(_ id: String) -> Bool {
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
        return chars[14] == UInt8(ascii: "4")
    }
}

/// The name of a stream in `subscribe`.
public enum StreamName: Equatable, Hashable, Sendable {
    /// "host"
    case host
    /// "term:<terminal_id>"
    case terminal(String)
    /// "session:<chat_id>" (part 3)
    case session(String)
    /// "device" (part 4): the requests of the device tool for the device of
    /// this connection (CONTRACTS-4.md section 2).
    case device
    /// "phone" (part 26): Phone Bridge live queries for this phone (CONTRACTS-26.md).
    case phone
    /// "talk:<talk_id>" (part 11): one part of a talk with the voice agent
    /// (CONTRACTS-11.md 3.1). It has no position.
    case talk(String)
    /// "dictate:<id>" (part 28): the mic of a composer, its words back
    /// (CONTRACTS-28.md 2). It has no position.
    case dictate(String)

    /// Reads a stream name. `nil` for any other text, and for an ID that
    /// `BastionID.isValid` refuses.
    public init?(_ name: String) {
        if name == "host" {
            self = .host
            return
        }
        if name == "device" {
            self = .device
            return
        }
        if name == "phone" {
            self = .phone
            return
        }
        let parts = name.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, BastionID.isValid(String(parts[1])) else { return nil }
        switch parts[0] {
        case "term": self = .terminal(String(parts[1]))
        case "session": self = .session(String(parts[1]))
        case "talk": self = .talk(String(parts[1]))
        case "dictate": self = .dictate(String(parts[1]))
        default: return nil
        }
    }

    /// The name as `init` reads it.
    public var name: String {
        switch self {
        case .host: return "host"
        case .terminal(let id): return "term:\(id)"
        case .session(let id): return "session:\(id)"
        case .device: return "device"
        case .phone: return "phone"
        case .talk(let id): return "talk:\(id)"
        case .dictate(let id): return "dictate:\(id)"
        }
    }
}
