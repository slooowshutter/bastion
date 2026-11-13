import Foundation

// Card A28a. What the pull request sheet starts with, and what it refuses.
// Pure. CONTRACTS-6.md 5.3.

/// The title, the body and the draft mark of a pull request, as the owner
/// edits them before "Create".
public struct PullRequestDraft: Equatable, Sendable {
    public var title: String
    public var body: String
    public var isDraft: Bool

    public init(title: String, body: String, isDraft: Bool) {
        self.title = title
        self.body = body
        self.isDraft = isDraft
    }

    /// The first line of every body.
    public static let credit = "Made with Pitwall."

    /// What the sheet shows when it opens.
    ///
    /// - Parameter chatTitles: the titles of the chats of the workspace,
    ///   the newest chat first. Empty titles are left out.
    ///
    /// - `title`: the title of the newest chat, made fit: every control
    ///   character (a scalar under U+0020, and U+007F) becomes a space,
    ///   the white space at its two ends is removed, and it is cut to
    ///   `Limits.prTitleMax` characters. With no chat: empty.
    /// - `body`: `credit`; and with at least one title, an empty line and
    ///   then one line for each title, in the order given: "- `<title>`".
    ///   The title stands in a code span, so an `@name` in it notifies
    ///   nobody on GitHub; a "`" of a title becomes "'", and a line end
    ///   becomes a space, so nothing leaves the span. No line end after
    ///   the last line.
    /// - `isDraft`: false.
    public static func make(chatTitles: [String]) -> PullRequestDraft {
        let titles = chatTitles.filter { !$0.isEmpty }
        let title = fitted(titles.first ?? "")
        var lines = [credit]
        if !titles.isEmpty {
            lines.append("")
            lines.append(contentsOf: titles.map { "- `\(span($0))`" })
        }
        return PullRequestDraft(title: title, body: lines.joined(separator: "\n"), isDraft: false)
    }

    /// A title that no longer holds a control character, with no white space
    /// at its two ends, cut to `Limits.prTitleMax` characters.
    private static func fitted(_ title: String) -> String {
        var replaced = ""
        for scalar in title.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7f {
                replaced.unicodeScalars.append(" ")
            } else {
                replaced.unicodeScalars.append(scalar)
            }
        }
        let trimmed = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(Limits.prTitleMax))
    }

    /// A title inside the code span of the body: a "`" becomes "'", and a
    /// line end becomes a space, so nothing leaves the span.
    private static func span(_ title: String) -> String {
        title.replacingOccurrences(of: "`", with: "'")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
    }

    public enum Problem: String, Error, Equatable, Sendable {
        /// The title is empty after trimming, has more than
        /// `Limits.prTitleMax` characters, or holds a control character.
        case title
        /// The body has more than `Limits.prBodyMaxBytes` bytes of UTF-8.
        case body

        /// The line of the sheet: "The title must be 1 to 256 characters,
        /// with no control character." and "The body must be at most
        /// 65,536 bytes."
        public var text: String {
            switch self {
            case .title: "The title must be 1 to 256 characters, with no control character."
            case .body: "The body must be at most 65,536 bytes."
            }
        }
    }

    /// The first problem (the title, then the body), or `nil`: "Create" is on.
    public var problem: Problem? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || title.count > Limits.prTitleMax
            || PullRequestDraft.hasControlCharacter(title)
        {
            return .title
        }
        if body.utf8.count > Limits.prBodyMaxBytes {
            return .body
        }
        return nil
    }

    /// The draft for the host: the title with no white space at its two
    /// ends, the body as it is.
    public var cleaned: PullRequestDraft {
        PullRequestDraft(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body,
            isDraft: isDraft
        )
    }

    /// The line about files that are not committed (CONTRACTS-6.md 5.3:
    /// they are not in the pull request). 0: empty, the sheet shows no
    /// line. 1: "1 file is not committed: it is not in the pull request."
    /// More: "<n> files are not committed: they are not in the pull request."
    public static func uncommittedText(_ files: Int) -> String {
        switch files {
        case ..<1: ""
        case 1: "1 file is not committed: it is not in the pull request."
        default: "\(files) files are not committed: they are not in the pull request."
        }
    }

    /// True for a control character, which a title refuses.
    private static func hasControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}
