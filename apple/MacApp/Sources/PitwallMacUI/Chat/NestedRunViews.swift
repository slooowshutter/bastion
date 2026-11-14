import AppKit
import PitwallKit

// Card A407. The views of part 4 in a chat (CONTRACTS-4.md 9 rules 2 and 3,
// 11.5, 11.6): the row of a nested run in the calling chat, and the three
// buttons of an engine question. The wiring (card A408) puts them into the
// chat view (`ChatBlockViews.swift`). Every color, size and font comes from
// `Theme`.

public enum NestedRunID {
    /// The row of a nested run, by the nested chat ID: a button whose title
    /// is `NestedRunRow.text`.
    public static func row(_ chatID: String) -> String { "nested.row.\(chatID)" }
    /// The server name of an engine question, before its title.
    public static func server(_ requestID: String) -> String { "nested.server.\(requestID)" }
    /// The buttons of an engine question, by its request ID.
    public static func allowOnce(_ requestID: String) -> String { "nested.allowOnce.\(requestID)" }
    public static func always(_ requestID: String) -> String { "nested.always.\(requestID)" }
    public static func deny(_ requestID: String) -> String { "nested.deny.\(requestID)" }
}

/// The row of a `nested_run` in the calling chat: "<agent> · <model> —
/// <title>" (`NestedRunRow.text`) in `soft`, with a mark of a link. A click
/// sends the nested chat ID through `onOpen`.
public final class NestedRunRowView: NSView {
    public var row: NestedRunRow {
        get { notBuilt("A407") }
        set { notBuilt("A407") }
    }

    public var onOpen: (@MainActor (String) -> Void)?

    public init(row: NestedRunRow) {
        notBuilt("A407")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("NestedRunRowView is made in code")
    }
}

/// The head and the buttons of an approval card whose `server` is set (an
/// engine question): the server name (`NestedRunID.server`) before the
/// title, then one button for each option of `request.options` that it
/// knows, in this order: "Allow once" (`ALLOW_ONCE`), "Always"
/// (`ALLOW_ALWAYS`), "Deny" (`DENY`). A click sends that option through
/// `onAnswer`. A request with an empty `server` (a question of the agent)
/// shows no server name and no "Always", whatever its options.
public final class EngineQuestionButtons: NSView {
    public var request: PWApprovalRequested {
        get { notBuilt("A407") }
        set { notBuilt("A407") }
    }

    public var onAnswer: (@MainActor (PWApprovalOption) -> Void)?

    public init(request: PWApprovalRequested) {
        notBuilt("A407")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("EngineQuestionButtons is made in code")
    }
}
