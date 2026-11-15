import Foundation
import PitwallKit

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
        notBuilt("A722")
    }

    /// A tap on the link: `open(url)`. The link is not logged.
    @MainActor
    func open(with open: (URL) -> Void) {
        notBuilt("A722")
    }
}

/// The one place that turns a text of the host into what the chat view
/// draws, and the one owner of the link rule. No view gives a text of the
/// host to Markdown, `LocalizedStringKey` or `AttributedString(markdown:)`,
/// and card A708 never reads Markdown itself: it calls `blocks` for the text
/// of an agent and puts the result in `ChatValues.blocks`.
enum ChatText {
    /// The blocks of `text`, from `ChatMarkdown.blocks` of PitwallKit (the
    /// parser of the Mac app), each made with `runs`:
    /// - a paragraph and a quote: `.agentText`;
    /// - a heading: `.agentText` with its runs bold;
    /// - list items that follow each other: one `.agentList`, an item for
    ///   each (a nested item is an item of the same list);
    /// - a code block: `.agentText` with one `.code` run of its text;
    /// - a table: one `.agentText` for each row, the cells joined by " · ";
    /// - a rule: nothing.
    static func blocks(_ text: String) -> [PhoneBlock] {
        notBuilt("A722")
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
        notBuilt("A722")
    }
}
