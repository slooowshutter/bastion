import Foundation

// Card A1. IDs and stream names. CONTRACTS.md section 3.

public enum PitwallID {
    /// A new random ID: UUID version 4, lower case, with hyphens.
    public static func make() -> String {
        notBuilt("A1")
    }

    /// True when `id` has exactly the form that `make` gives: 36 characters,
    /// lower-case hex digits, hyphens at 8, 13, 18 and 23, version digit 4.
    public static func isValid(_ id: String) -> Bool {
        notBuilt("A1")
    }
}

/// The name of a stream in `subscribe`.
public enum StreamName: Equatable, Hashable, Sendable {
    /// "host"
    case host
    /// "term:<terminal_id>"
    case terminal(String)

    /// Reads a stream name. `nil` for any other text, and for a terminal ID
    /// that `PitwallID.isValid` refuses.
    public init?(_ name: String) {
        notBuilt("A1")
    }

    /// The name as `init` reads it.
    public var name: String {
        notBuilt("A1")
    }
}
