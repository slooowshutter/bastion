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
        let quoteOpen = CommandSplitError(message: "A quote is not closed.")
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        // `""` makes an empty text, so "a text is open" is not "current is not empty".
        var open = false
        var scalars = line.unicodeScalars.makeIterator()

        while let scalar = scalars.next() {
            switch scalar {
            case " ", "\t":
                if open {
                    parts.append(String(current))
                    current = String.UnicodeScalarView()
                    open = false
                }
            case "\\":
                guard let next = scalars.next() else {
                    throw CommandSplitError(message: "The line ends with a backslash.")
                }
                current.append(next)
                open = true
            case "'":
                open = true
                var closed = false
                while let inner = scalars.next() {
                    if inner == "'" {
                        closed = true
                        break
                    }
                    current.append(inner)
                }
                if !closed { throw quoteOpen }
            case "\"":
                open = true
                var closed = false
                while let inner = scalars.next() {
                    if inner == "\"" {
                        closed = true
                        break
                    }
                    if inner == "\\" {
                        guard let next = scalars.next() else { throw quoteOpen }
                        // Only `\"` and `\\` are escapes; any other backslash stays.
                        if next != "\"" && next != "\\" { current.append(inner) }
                        current.append(next)
                        continue
                    }
                    current.append(inner)
                }
                if !closed { throw quoteOpen }
            default:
                current.append(scalar)
                open = true
            }
        }
        if open { parts.append(String(current)) }
        return parts
    }
}
