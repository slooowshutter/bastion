import Foundation
import PitwallKit
import os

// Card A722. Host data is untrusted (CONTRACTS-7.md 9.4, CONTRACTS.md 12): a
// link in a chat (Markdown, or a bare URL) opens only when its scheme is
// `http`, `https` or `mailto`; any other link shows as text and does nothing.
// The terminal of the phone (card A717) uses the same type for an OSC 8 link.

/// A link that may open. The value exists only for such a link: a view holds
/// no other URL of a host, and opens a link only through this type.
struct SafeLink: Equatable, Sendable {
    /// The schemes that open, in lower case.
    static let schemes: Set<String> = ["http", "https", "mailto"]

    /// The target, as it was checked.
    let url: URL

    /// Nil unless the scheme of `url`, compared without regard to case, is
    /// one of `schemes`, and, for `http` and `https`, the URL has a host and
    /// no user info (`https://user@host/` can make a link read as another
    /// site). A URL with no scheme is nil.
    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), Self.schemes.contains(scheme) else { return nil }
        if scheme != "mailto" {
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
            else { return nil }
        }
        self.url = url
    }

    /// True when `shown`, the text that a person reads on the link, is not
    /// its target: the target shows before the link opens.
    func needsConfirmation(shown: String) -> Bool {
        shown != url.absoluteString
    }

    /// A tap on a link that shows `shown`: the target shows first
    /// (`confirm`) when `needsConfirmation`, else the link opens at once.
    /// The one function that every control of a link calls.
    @MainActor
    func activate(shown: String, open: (URL) -> Void, confirm: (SafeLink) -> Void) {
        if needsConfirmation(shown: shown) { confirm(self) } else { self.open(with: open) }
    }

    /// A tap on the link: `open(url)`. The link is not logged.
    @MainActor
    func open(with open: (URL) -> Void) {
        open(url)
    }
}

/// The one place that turns a text of the host into what the chat view
/// draws, and the one owner of the link rule. No view gives a text of the
/// host to Markdown, `LocalizedStringKey` or `AttributedString(markdown:)`,
/// and card A708 never reads Markdown itself: it gives the parsed blocks of
/// the rows of `ChatRows` to `blocks(item:markdown:)` and puts the result in
/// `ChatValues.blocks`.
enum ChatText {
    /// `blocks(markdown:)` of `ChatMarkdown.blocks(text)`.
    static func blocks(_ text: String) -> [PhoneBlock] {
        blocks(markdown: ChatMarkdown.blocks(text))
    }

    /// `blocks(markdown:)` of the text item `itemID`, made again only when
    /// its blocks changed: a chat that streams does not read every answer
    /// again at each event. One entry for each item, so a text that grows
    /// replaces its entry.
    static func blocks(item itemID: String, markdown: [ChatTextBlock]) -> [PhoneBlock] {
        if let known = made.withLock({ $0[itemID] }), known.markdown == markdown { return known.blocks }
        let result = blocks(markdown: markdown)
        made.withLock { cache in
            // A chat that is longer than this reads some of its items again.
            if cache.count >= Limits.parsedChatItemsMax { cache.removeAll(keepingCapacity: true) }
            cache[itemID] = (markdown, result)
        }
        return result
    }

    private static let made = OSAllocatedUnfairLock(initialState: [String: (markdown: [ChatTextBlock], blocks: [PhoneBlock])]())

    /// The blocks of a parsed text (`ChatMarkdown.blocks` of PitwallKit, the
    /// parser of the Mac app), each made with `runs`:
    /// - a paragraph and a quote: `.agentText`;
    /// - a heading: `.agentText` with its runs bold;
    /// - list items that follow each other: one `.agentList`, an item for
    ///   each (a nested item is an item of the same list);
    /// - a code block: `.agentText` with one `.code` run of its text;
    /// - a table: one `.agentText` for each row, the cells joined by " · ";
    /// - a rule: nothing.
    static func blocks(markdown: [ChatTextBlock]) -> [PhoneBlock] {
        var result: [PhoneBlock] = []
        var items: [[PhoneRun]] = []
        func closeList() {
            if !items.isEmpty { result.append(.agentList(items)) }
            items = []
        }
        func add(_ runs: [PhoneRun]) {
            if !runs.isEmpty { result.append(.agentText(runs)) }
        }
        for block in markdown {
            if case .listItem(_, _, let inline) = block {
                items.append(runs(inline))
                continue
            }
            closeList()
            switch block {
            case .paragraph(let inline), .quote(let inline): add(runs(inline))
            case .heading(_, let inline): add(bold(runs(inline)))
            case .code(_, let code): add([.code(code)])
            case .table(let header, let rows):
                add(joined(header.map(runs), bold: true))
                for row in rows { add(joined(row.map(runs), bold: false)) }
            case .listItem, .rule: break
            }
        }
        closeList()
        return result
    }

    private static func bold(_ runs: [PhoneRun]) -> [PhoneRun] {
        runs.map { if case .plain(let text) = $0 { .bold(text) } else { $0 } }
    }

    /// The cells of a row of a table, in one line, with " · " between them.
    private static func joined(_ cells: [[PhoneRun]], bold isBold: Bool) -> [PhoneRun] {
        var line: [PhoneRun] = []
        for cell in cells where !cell.isEmpty {
            if !line.isEmpty { line.append(.plain(" · ")) }
            line += isBold ? bold(cell) : cell
        }
        return line
    }

    /// The runs of one piece of inline text of `ChatMarkdown`: bold, inline
    /// code, plain; bare URLs found in plain text. A link (Markdown or bare)
    /// becomes `.link(text:_:)` only when `SafeLink` takes its target; any
    /// other link becomes plain text with its shown text. A link whose shown
    /// text differs from its target keeps its shown text, as the Mac app
    /// does (`ChatListView` puts the target in a tooltip); the phone shows the
    /// target in the menu of a long press (Simulator test of card A718:
    /// `a718_simLinkShowsItsTarget`).
    static func runs(_ inline: [InlineRun]) -> [PhoneRun] {
        var result: [PhoneRun] = []
        func plain(_ text: String, bold: Bool = false) {
            guard !text.isEmpty else { return }
            switch (result.last, bold) {
            case (.plain(let before)?, false): result[result.count - 1] = .plain(before + text)
            case (.bold(let before)?, true): result[result.count - 1] = .bold(before + text)
            default: result.append(bold ? .bold(text) : .plain(text))
            }
        }
        for run in inline {
            if run.text.isEmpty && run.link == nil { continue }
            if let target = run.link, let url = URL(string: target) {
                if let link = SafeLink(url) {
                    result.append(.link(text: run.text.isEmpty ? target : run.text, link))
                } else if url.scheme?.lowercased() == "file" {
                    // A file reference that the protocol cannot carry shows as code.
                    result.append(.code(run.text.isEmpty ? target : run.text))
                } else {
                    plain(run.text, bold: run.style.contains(.bold))
                }
            } else if run.style.contains(.code) {
                result.append(.code(run.text))
            } else if run.style.contains(.bold) {
                plain(run.text, bold: true)
            } else {
                for piece in scan(run.text) {
                    if case .plain(let text) = piece { plain(text) } else { result.append(piece) }
                }
            }
        }
        return result
    }

    private static let bareStarts = ["https://", "http://", "mailto:"]

    /// Plain text with the bare URLs in it: a URL starts at `http://`,
    /// `https://` or `mailto:` (any case) that does not follow a letter or
    /// digit, and ends at white space, less the marks that close a sentence.
    private static func scan(_ text: String) -> [PhoneRun] {
        var result: [PhoneRun] = []
        func plain(_ text: String) {
            if !text.isEmpty { result.append(.plain(text)) }
        }
        var rest = Substring(text)
        var pending = ""
        while !rest.isEmpty {
            let isStart = (pending.last.map { !$0.isLetter && !$0.isNumber } ?? true)
                && bareStarts.contains { rest.prefix($0.count).lowercased() == $0 }
            guard isStart else {
                pending.append(rest.removeFirst())
                continue
            }
            var end = rest.firstIndex { $0.isWhitespace } ?? rest.endIndex
            // Counted once: the marks at the end go one by one, so the work
            // stays in proportion to the length of the text.
            var open = 0, close = 0
            for character in rest[rest.startIndex..<end] {
                if character == "(" { open += 1 } else if character == ")" { close += 1 }
            }
            while end > rest.startIndex {
                let last = rest[rest.index(before: end)]
                if ".,;:!?'\"]}>".contains(last) {
                    end = rest.index(before: end)
                } else if last == ")" && close > open {
                    close -= 1
                    end = rest.index(before: end)
                } else {
                    break
                }
            }
            let word = String(rest[rest.startIndex..<end])
            if let url = URL(string: word), let link = SafeLink(url) {
                plain(pending)
                pending = ""
                result.append(.link(text: word, link))
            } else {
                pending += word
            }
            rest = rest[end...]
        }
        plain(pending)
        return result
    }
}
