import Foundation

// Card A403. Splits the command line of a stdio server, as the owner types
// it in the MCP servers sheet, into the program and its arguments
// (CONTRACTS-4.md 11.4). It never runs a shell, and it expands nothing: no
// variable, no `~`, no glob. The engine runs the texts as process arguments
// (6.2 rule 1). Named `CommandSplit`, not `CommandLine`: that name is the
// standard library's.

/// A line that does not split: a quote that is not closed, or a backslash
/// at the very end.
public struct CommandSplitError: Error, Equatable, Sendable {
    /// For the sheet: "A quote is not closed." or "The line ends with a
    /// backslash.".
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

public enum CommandSplit {
    /// The texts of `line`, in order, by these rules:
    /// - Spaces and tabs split texts; a run of them is one split, and they
    ///   are dropped at both ends. A line of only spaces gives `[]`.
    /// - `'…'`: every character up to the next `'` is taken as it is.
    /// - `"…"`: every character up to the next `"` that is not escaped is
    ///   taken as it is, but `\"` gives `"` and `\\` gives `\`; any other
    ///   backslash stays.
    /// - Outside quotes, `\` takes the next character as it is (`\ ` is a
    ///   space inside a text).
    /// - Quoted parts join the characters next to them into one text:
    ///   `a"b c"d` is `ab cd`. `""` alone is one empty text.
    ///
    /// A quote that is not closed, or a `\` at the very end, throws
    /// `CommandSplitError`.
    public static func split(_ line: String) throws -> [String] {
        notBuilt("A403")
    }
}
