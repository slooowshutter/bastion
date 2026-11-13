import Foundation

// Card A407. Nested runs (CONTRACTS-4.md 11.6, 13.2 rule 6): the row that a
// `nested_run` event makes in the calling chat, and the order of the chat
// list with each nested chat under its parent.

/// The row of a `nested_run` in the calling chat.
public struct NestedRunRow: Equatable, Sendable {
    /// The nested chat that a click opens.
    public var chatID: String
    /// "<agent> · <model> — <title>", with the agent ID of the event as its
    /// name. An empty model is left out with its " · ": "<agent> —
    /// <title>". An empty title reads "New chat".
    public var text: String

    public init(chatID: String, text: String) {
        self.chatID = chatID
        self.text = text
    }
}

public enum NestedRuns {
    /// The row of one `nested_run` event.
    public static func row(_ run: PWNestedRun) -> NestedRunRow {
        notBuilt("A407")
    }

    /// The chats of a list in the order the list shows them:
    /// - a chat with no `parent_chat_id` keeps its place, with depth 0;
    /// - each chat whose parent is in `chats` comes right after its parent
    ///   (and after the nested chats of that parent that came before it in
    ///   `chats`), with the depth of its parent plus one;
    /// - a chat whose parent is not in `chats` (another workspace, or a
    ///   removed chat) keeps its own place at depth 0 with `orphan` true:
    ///   the list says "Started by another chat" under it.
    ///
    /// Every chat of `chats` is in the result one time.
    public static func ordered(_ chats: [PWChat]) -> [(chat: PWChat, depth: Int, orphan: Bool)] {
        notBuilt("A407")
    }
}
