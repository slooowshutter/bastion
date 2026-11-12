// Card A27. The diff of one file, as `diff_file` gives it (CONTRACTS-6.md
// 4.2: the output of `git diff -U3` with the prefixes "a/" and "b/"), cut
// into hunks and lines for the Changes drawer. Pure: no file and no clock.

/// One line of a hunk.
public struct DiffLine: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// A line of both sides (" " in the diff).
        case context
        /// A line of the new side only ("+").
        case added
        /// A line of the old side only ("-").
        case removed
        /// A line of git about the line before it ("\ No newline at end of file").
        case note
    }

    public var kind: Kind
    /// The number of the line in the old file. `nil` for `.added` and `.note`.
    public var oldLine: Int?
    /// The number of the line in the new file. `nil` for `.removed` and `.note`.
    public var newLine: Int?
    /// The line without its first character (" ", "+", "-"). For a note:
    /// without "\" and the space after it.
    public var text: String

    public init(kind: Kind, oldLine: Int?, newLine: Int?, text: String) {
        self.kind = kind
        self.oldLine = oldLine
        self.newLine = newLine
        self.text = text
    }
}

/// One hunk: its head line and its lines.
public struct DiffHunk: Equatable, Sendable {
    /// The whole head line, for example
    /// "@@ -6,10 +6,14 @@ export type ScoreMemberResult = {".
    public var header: String
    /// The four numbers of the head line. A count that the line does not
    /// write ("@@ -3 +3 @@") is 1.
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var lines: [DiffLine]

    public init(header: String, oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, lines: [DiffLine]) {
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
    }
}

public enum UnifiedDiff {
    /// The hunks of a unified diff, in order. An empty text, and a text
    /// with no hunk (a binary file, a change of mode only): no hunk.
    ///
    /// The text is cut into lines at each "\n" (U+000A), and at nothing
    /// else. The "\n" is not part of a line, and one "\r" just before it
    /// is dropped too (a file with the line ends of Windows). The empty
    /// piece after a last "\n" is no line. In Swift "\r\n" is one
    /// `Character`: cut the `unicodeScalars` or the `utf8` of the text,
    /// never its characters.
    ///
    /// 1. **A head line** starts a new hunk: it starts with "@@ -", then
    ///    `<oldStart>` or `<oldStart>,<oldCount>`, then " +", then
    ///    `<newStart>` or `<newStart>,<newCount>`, then " @@". All four are
    ///    decimal numbers. Whatever follows (the name of a function) stays
    ///    in `header`. A line that starts with "@@" and does not have this
    ///    form ends the hunk before it and starts none.
    /// 2. **Before the first head line**, and after a hunk has all its
    ///    lines, every other line is skipped ("diff --git", "index",
    ///    "---", "+++", "rename from"), except a note (rule 4).
    /// 3. **Inside a hunk**, while it still misses lines of its old side
    ///    (`oldCount`) or of its new side (`newCount`), a line is, by its
    ///    first character:
    ///    - " ", or a line that is empty: `.context`. It counts for both
    ///      sides and has both numbers.
    ///    - "+": `.added`. It counts for the new side and has `newLine`.
    ///    - "-": `.removed`. It counts for the old side and has `oldLine`.
    ///    - any other character but "\": the hunk ends here with the lines
    ///      that it has (a diff that the host cut), and the line is looked
    ///      at again by rule 1 or 2.
    ///
    ///    The first old line has the number `oldStart` and the first new
    ///    line `newStart`. Each number grows by 1 with each line of its side.
    /// 4. **A note**: a line that starts with "\\". After a head line it is
    ///    a `.note` of the newest hunk, with no number, and it counts for
    ///    no side. Before the first hunk, and after a line that starts
    ///    with "@@" and is no head line, it is skipped.
    ///
    /// A hunk with fewer lines than its head line says (the text was cut)
    /// is kept with the lines that came. A head line with nothing after it
    /// is a hunk with no line.
    public static func parse(_ text: String) -> [DiffHunk] {
        notBuilt("A27")
    }
}

/// The counts of changed lines, as the header and the Changes drawer write
/// them. Written with the skeleton of part 6 (the usage sheet uses it too):
/// no card changes it.
public enum DiffCount {
    /// A count in at most four characters, as design 15 writes it
    /// (`compact` of `shared/parts.tsx`, line 17):
    /// - under 1,000: the number ("0", "32", "999");
    /// - under 9,950: the thousands with one digit after the point, half
    ///   up, and with no ".0": 1,000 "1k", 1,049 "1k", 1,050 "1.1k",
    ///   4,100 "4.1k", 9,949 "9.9k";
    /// - under 999,500: the whole thousands, half up: 9,950 "10k", 22,400
    ///   "22k", 22,500 "23k";
    /// - from there: the millions, by the same two rules with "M":
    ///   999,500 "1M", 1,250,000 "1.3M", 12,000,000 "12M".
    public static func compact(_ count: UInt64) -> String {
        if count < 1_000 { return "\(count)" }
        if count < 999_500 { return scaled(count, unit: 1_000, letter: "k") }
        return scaled(count, unit: 1_000_000, letter: "M")
    }

    /// "+<added>", for example "+32" and "+4.1k" (with `compact`).
    public static func addedText(_ added: UInt64) -> String {
        "+" + compact(added)
    }

    /// "-<removed>", with the ASCII minus: "-4", "-940".
    public static func removedText(_ removed: UInt64) -> String {
        "-" + compact(removed)
    }

    private static func scaled(_ count: UInt64, unit: UInt64, letter: String) -> String {
        // Tenths of the unit, half up. `count` is far below the place where this overflows.
        let tenths = (count / unit) * 10 + ((count % unit) * 10 + unit / 2) / unit
        if tenths < 100 {
            return tenths % 10 == 0 ? "\(tenths / 10)\(letter)" : "\(tenths / 10).\(tenths % 10)\(letter)"
        }
        return "\(count / unit + ((count % unit) + unit / 2) / unit)\(letter)"
    }
}
