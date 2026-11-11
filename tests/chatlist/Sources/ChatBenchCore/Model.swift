import AppKit

// The contract of test D2. The three candidates implement `ChatListCandidate`
// on this model. Only the lead changes this folder.

public enum Role: Sendable { case user, assistant }

/// What a block is. A paragraph is text in the text font. Code is text in a
/// fixed-width font on a darker background. A tool is one line in a card with
/// a border.
public enum BlockKind: Sendable { case paragraph, code, tool }

public struct Block: Sendable, Identifiable, Equatable {
    /// Unique in the chat, and rising.
    public let id: Int
    public let kind: BlockKind
    /// Plain text. No Markdown in it.
    public var text: String

    public init(id: Int, kind: BlockKind, text: String) {
        (self.id, self.kind, self.text) = (id, kind, text)
    }
}

public struct Message: Sendable, Identifiable, Equatable {
    public let id: Int
    public let role: Role
    public var blocks: [Block]

    public init(id: Int, role: Role, blocks: [Block]) {
        (self.id, self.role, self.blocks) = (id, role, blocks)
    }
}

public struct Chat: Sendable, Equatable {
    public var messages: [Message]

    public init(messages: [Message]) {
        self.messages = messages
    }
}

/// One step of a stream. The bench sends 100 of them each second.
public enum StreamEvent: Sendable, Equatable {
    /// A new message at the end of the chat. It has no block yet.
    case beginMessage(id: Int, role: Role)
    /// A new block at the end of the last message. Its text is empty.
    case beginBlock(id: Int, kind: BlockKind)
    /// More text at the end of the last block.
    case text(String)
}

extension Chat {
    /// The same change that a candidate must show.
    public mutating func apply(_ event: StreamEvent) {
        switch event {
        case .beginMessage(let id, let role):
            messages.append(Message(id: id, role: role, blocks: []))
        case .beginBlock(let id, let kind):
            guard !messages.isEmpty else { return }
            messages[messages.count - 1].blocks.append(Block(id: id, kind: kind, text: ""))
        case .text(let more):
            guard let last = messages.last, !last.blocks.isEmpty else { return }
            messages[messages.count - 1].blocks[last.blocks.count - 1].text += more
        }
    }
}

/// One version of the chat list. Every method runs on the main actor.
@MainActor
public protocol ChatListCandidate: AnyObject {
    /// "A", "B" or "C".
    static var name: String { get }

    init()

    /// The view. The bench puts it in a window and gives it its size. The
    /// candidate must follow a change of that size.
    var view: NSView { get }

    /// Shows the chat, scrolled to its end. Returns when the end of the chat
    /// is drawn: a `snapshot()` right after shows the last blocks. A second
    /// call replaces the first chat.
    func open(_ chat: Chat) async

    /// One step of the stream. When the view was at the bottom before, it is
    /// at the bottom after, with the new text visible at the next frame. When
    /// the person had scrolled up, the view does not move.
    /// It returns fast: the bench calls it 100 times each second.
    func apply(_ event: StreamEvent)

    /// True when the end of the chat is visible (within 2 points).
    var isAtBottom: Bool { get }

    /// Scrolls up by this many points, as a person does with the wheel.
    func scrollUp(by points: CGFloat) async

    /// Waits until everything that `apply` got is drawn.
    func settle() async

    /// Selects the whole text of the last block with the selection of the
    /// view itself (what a person gets with a drag or Cmd-A in that block),
    /// and returns what Cmd-C would copy. It does not touch the general
    /// pasteboard: the owner works on this Mac.
    func selectLastBlockAndCopy() async -> String

    /// The pixels of the view as it is now.
    func snapshot() async -> NSBitmapImageRep?

    /// For a candidate that draws outside this process (a web view): the time
    /// of each frame that it drew since the last call, in seconds. The bench
    /// then uses these, not its own display link. Every other candidate
    /// returns an empty list.
    func frameTimes() async -> [Double]
}
