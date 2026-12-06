import Foundation

// Card A3000 (CONTRACTS-30.md 2.1, 5.2 and 10.3 rule 4). Who wrote a prompt,
// from `PromptEvent.author`, and the text of the prompt as the apps draw it:
// without the first line that the engine puts before a text of Chief, of
// its own and of the command line, which tells the agent who speaks. A
// message that the voice agent passes to Chief keeps its first line: the
// owner's own lines under it are the point. Pure functions.

/// The author of a prompt.
public enum PromptAuthor: Equatable, Hashable, Sendable {
    /// The owner, from an app: an empty `author`.
    case owner
    /// Chief: its tool `send`, or the first prompt of a chat that it started.
    case chief
    /// The engine: a wake, or a prompt of a plan.
    case bastion
    /// The `bastion` command line: the owner in a terminal, or an agent of a
    /// workspace, which the engine cannot tell apart.
    case cli
    /// An agent, with the tool `run_agent`: only in the nested chat that the
    /// tool made.
    case agent
    /// A message that the voice agent passes to Chief: the engine's first
    /// line, the owner's own words as the ears heard them, then the voice
    /// agent's message.
    case voice
    /// An author that this build does not know, with its word. It is never
    /// read as the owner.
    case other(String)

    /// The six authors that this build knows, the owner first.
    public static let known: [PromptAuthor] = [.owner, .chief, .bastion, .cli, .agent, .voice]

    /// Reads `PromptEvent.author`: "" is the owner, "chief", "bastion",
    /// "cli", "agent" and "voice" the five others. Any other word is
    /// `.other`, with the word as it came.
    public init(_ author: String) {
        self = Self.known.first { $0.word == author } ?? .other(author)
    }

    /// The word of `PromptEvent.author`.
    public var word: String {
        switch self {
        case .owner: ""
        case .chief: "chief"
        case .bastion: "bastion"
        case .cli: "cli"
        case .agent: "agent"
        case .voice: "voice"
        case .other(let word): word
        }
    }

    /// What stands above the bubble: "Chief", "Bastion", "Command line",
    /// "An agent", "By voice", or the word of an author that this build
    /// does not know. Empty for the owner, whose bubble has no name.
    public var name: String {
        switch self {
        case .owner: ""
        case .chief: "Chief"
        case .bastion: "Bastion"
        case .cli: "Command line"
        case .agent: "An agent"
        case .voice: "By voice"
        case .other(let word): word
        }
    }

    /// The first line that the engine writes before the text of this author,
    /// with an empty line after it (5.2). `nil` for the owner, an agent and
    /// an author that this build does not know: their text has none.
    public var firstLine: String? {
        switch self {
        case .chief: "From Chief, the owner's main agent, for the owner:"
        case .bastion: "From Bastion, not from the owner:"
        case .cli: "From the bastion command line, not from the app:"
        case .voice: "From the owner, by voice. His own words, as the ears heard them:"
        case .owner, .agent, .other: nil
        }
    }

    /// True for the authors whose first line the apps take off: Chief,
    /// Bastion and the command line. A voice message keeps it (`head(of:)`).
    public var hidesFirstLine: Bool {
        switch self {
        case .chief, .bastion, .cli: true
        case .owner, .agent, .voice, .other: false
        }
    }

    /// `text` as the apps draw it: for Chief, Bastion and the command line
    /// without their first line and the empty line after it. Only the author
    /// says that a text has the line: a text of the owner or of an agent is
    /// kept whole, also when it starts with the same words, and so is a
    /// voice message, whose line stays. A text that does not start with its
    /// author's line (an older engine, a cut) is kept whole too.
    public func text(_ text: String) -> String {
        guard hidesFirstLine, let rest = rest(of: text) else { return text }
        return String(rest)
    }

    /// The blocks of a prompt as the apps draw them: the first text block
    /// through `text(_:)`, and left out when nothing of it is left. The
    /// attachments stay.
    public func blocks(_ blocks: [BNPromptBlock]) -> [BNPromptBlock] {
        guard hidesFirstLine, let index = Self.firstText(of: blocks), let rest = rest(of: blocks[index].text) else { return blocks }
        var shown = blocks
        if rest.isEmpty {
            shown.remove(at: index)
        } else {
            shown[index].text = String(rest)
        }
        return shown
    }

    /// A voice message that starts with its first line: that line, which a
    /// view may draw smaller or dimmed as a head, and the text under it
    /// without the line ends between them. The whole text is still drawn:
    /// `head` and then `rest`. `nil` for every other author, whose line is
    /// taken off or who has none, and for a text that does not start with
    /// the line.
    public func head(of text: String) -> (head: String, rest: String)? {
        guard !hidesFirstLine, let firstLine, let rest = rest(of: text) else { return nil }
        return (firstLine, String(rest))
    }

    /// The author of a prompt that has no author field: a prompt in the
    /// queue of a `SessionReset` (`QueuedPrompt`, CONTRACTS-30.md 14). It is
    /// read from the first line of its first text: Chief, Bastion, the
    /// command line or a voice message when it starts with the line of one
    /// of them, else the owner. So a prompt of an agent reads as the owner's
    /// here, and one that the owner started with such a line reads as that
    /// author's while it waits; its message names its author once it is
    /// delivered.
    public init(firstLineOf blocks: [BNPromptBlock]) {
        self = Self.firstText(of: blocks).map { Self(firstLineOf: blocks[$0].text) } ?? .owner
    }

    /// The same, for one text.
    public init(firstLineOf text: String) {
        self = Self.known.first { $0.rest(of: text) != nil } ?? .owner
    }

    /// What follows the first line of this author and the line ends after
    /// it. `nil` when `text` does not start with that line, or this author
    /// has none.
    private func rest(of text: String) -> Substring? {
        guard let firstLine, text.hasPrefix(firstLine) else { return nil }
        let rest = text.dropFirst(firstLine.count)
        // The line must end there: "…for the owner: and more" is not it.
        guard rest.isEmpty || rest.first?.isNewline == true else { return nil }
        return rest.drop { $0.isNewline }
    }

    /// The place of the first text block. It may come after an attachment.
    private static func firstText(of blocks: [BNPromptBlock]) -> Int? {
        blocks.firstIndex { if case .text? = $0.block { true } else { false } }
    }
}
