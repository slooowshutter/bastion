import Foundation
import os

// Card A18. The rows of a chat: what the chat view draws, as plain values.
// A view of the Mac app (cards A19 and A20) and, later, of the iPhone app
// turns each row into one cell. No AppKit here, and no color or font.
// CONTRACTS-3.md sections 5.3, 5.4, 5.10 rule 1 and 10.

// MARK: - The rows

/// The space above a row. The view has one length for each
/// (`Theme.Chat.gapMessage` and so on).
public enum ChatGap: Equatable, Sendable {
    /// The first row of the chat.
    case none
    /// Above a message of the owner, above the first row after it, above
    /// the first row after the end of a turn, and above "Working".
    case message
    /// A new block of an answer: a text after tools, a tool group after a
    /// text, the end line of a turn, a notice.
    case block
    /// The next block of one text.
    case paragraph
    /// The next item of one list.
    case listItem
}

/// One row of the chat view.
public enum ChatRow: Equatable, Sendable, Identifiable {
    case user(UserRow)
    case text(TextRow)
    case reasoning(ReasoningRow)
    case tools(ToolsRow)
    case approval(ApprovalRow)
    case turnEnd(TurnEndRow)
    case notice(NoticeRow)
    case restored(RestoredRow)
    case working(WorkingRow)

    /// The `id` of the value that the case holds. No two rows of one list
    /// have the same.
    public var id: String {
        switch self {
        case .user(let row): return row.id
        case .text(let row): return row.id
        case .reasoning(let row): return row.id
        case .tools(let row): return row.id
        case .approval(let row): return row.id
        case .turnEnd(let row): return row.id
        case .notice(let row): return row.id
        case .restored(let row): return row.id
        case .working(let row): return row.id
        }
    }

    /// The `gapAbove` of the value that the case holds.
    public var gapAbove: ChatGap {
        switch self {
        case .user(let row): return row.gapAbove
        case .text(let row): return row.gapAbove
        case .reasoning(let row): return row.gapAbove
        case .tools(let row): return row.gapAbove
        case .approval(let row): return row.gapAbove
        case .turnEnd(let row): return row.gapAbove
        case .notice(let row): return row.gapAbove
        case .restored(let row): return row.gapAbove
        case .working(let row): return row.gapAbove
        }
    }
}

/// A message of the owner.
public struct UserRow: Equatable, Sendable, Identifiable {
    /// The ID of the item: `prompt-<prompt_id>`.
    public var id: String
    public var gapAbove: ChatGap
    /// The time of the entry (`tsMs`), as `ChatRows.time` gives it: "2:21 PM".
    public var time: String
    /// The text blocks of the item, in order, each one through
    /// `ChatMarkdown.blocks`, all in one list.
    public var blocks: [ChatTextBlock]
    /// The attachment blocks of the item, in order.
    public var attachments: [AttachmentChip]
    /// The checkpoint that "Restore to here" restores: the files as they
    /// were before this message. It is the `n` of the nearest `.checkpoint`
    /// entry before this one in `entries` that has the kind `beforePrompt`
    /// and `restored` false, when no other message of the owner (a
    /// `userMessage` item with `synthetic` false) is between the two.
    /// `nil` when there is none: the view then shows no button. (A project
    /// with no git has no checkpoint.)
    public var restorePoint: UInt32?
    /// Part 30 (CONTRACTS-30.md 10.3 rule 4): who wrote the prompt, the
    /// `author` of the entry. For any author but the owner a view draws
    /// `author.name` above the bubble (Chief with its mark, Bastion with a
    /// gear), and `blocks` hold the text without the first line of 5.2
    /// (`PromptAuthor.blocks`). A voice message keeps that line: its first
    /// block is the line, which a view may draw smaller or dimmed
    /// (`PromptAuthor.head(of:)`).
    public var author: PromptAuthor
    /// Card A3002. How many of the first `blocks` are the head of a voice
    /// message (`PromptAuthor.head(of:)`): a view draws them smaller and
    /// dimmed, the rest whole. 0 for every other prompt.
    public var headBlocks: Int
    /// Card A3002 (10.3 rule 4). A prompt of Bastion, one event on each
    /// line (a wake, section 6): each line with something on it, parsed
    /// alone, oldest first. A thread draws it folded to its first event
    /// with the count of the others, and whole on a click; `blocks` stay
    /// the text as it came. Empty for every other prompt, and for a text
    /// of one line.
    public var events: [[ChatTextBlock]]

    public init(
        id: String, gapAbove: ChatGap, time: String, blocks: [ChatTextBlock], attachments: [AttachmentChip], restorePoint: UInt32?,
        author: PromptAuthor = .owner, headBlocks: Int = 0, events: [[ChatTextBlock]] = []
    ) {
        self.id = id
        self.gapAbove = gapAbove
        self.time = time
        self.blocks = blocks
        self.attachments = attachments
        self.restorePoint = restorePoint
        self.author = author
        self.headBlocks = headBlocks
        self.events = events
    }
}

/// A file that a message of the owner holds.
public struct AttachmentChip: Equatable, Sendable {
    /// The last part of `path`: what is after its last "/". The whole path
    /// when it has no "/".
    public var name: String
    /// `Attachment.path`, as it is.
    public var path: String
    /// `Attachment.media_type`, as it is. For example "image/png".
    public var mediaType: String

    public init(name: String, path: String, mediaType: String) {
        self.name = name
        self.path = path
        self.mediaType = mediaType
    }
}

/// One block of a text of the agent. A text item gives one row for each
/// block of its markdown.
public struct TextRow: Equatable, Sendable, Identifiable {
    /// `<item_id>#<k>`: `k` counts the blocks of the item from 0.
    public var id: String
    public var gapAbove: ChatGap
    public var block: ChatTextBlock
    /// True for the last block of an item whose entry has `isStreaming`.
    public var isStreaming: Bool

    public init(id: String, gapAbove: ChatGap, block: ChatTextBlock, isStreaming: Bool) {
        self.id = id
        self.gapAbove = gapAbove
        self.block = block
        self.isStreaming = isStreaming
    }
}

/// The reasoning of the agent. Closed, it is one line: the title and the
/// preview.
public struct ReasoningRow: Equatable, Sendable, Identifiable {
    /// The ID of the item.
    public var id: String
    public var gapAbove: ChatGap
    /// The text of the item. Empty when `redacted`.
    public var text: String
    public var redacted: Bool
    /// `isStreaming` of the entry.
    public var isStreaming: Bool
    /// "Thought, hidden" when `redacted`. Else "Thinking" while it streams.
    /// Else "Thought".
    public var title: String
    /// The first line of `text` that is not empty after its spaces and tabs
    /// at both ends are removed, without them, cut to its first 120
    /// characters. Empty when there is no such line.
    public var preview: String

    public init(id: String, gapAbove: ChatGap, text: String, redacted: Bool, isStreaming: Bool, title: String, preview: String) {
        self.id = id
        self.gapAbove = gapAbove
        self.text = text
        self.redacted = redacted
        self.isStreaming = isStreaming
        self.title = title
        self.preview = preview
    }
}

/// A group of tool calls: the calls that follow each other with no other
/// row between them.
public struct ToolsRow: Equatable, Sendable, Identifiable {
    /// The item ID of the first call of the group. So the ID stays when
    /// more calls join the group.
    public var id: String
    public var gapAbove: ChatGap
    /// One line for each call, in the order of `entries`. Never empty.
    public var lines: [ToolLine]
    /// One line of the kind `execute` with a `title` (Claude makes it from
    /// the `description` of the command, as a sentence: "Run the scoring
    /// tests"): that title alone. Another line: its verb, a space and its
    /// name ("Read score-fight.ts", "Ran npm test"). More: "<n> tool calls"
    /// ("4 tool calls").
    public var title: String
    /// The count of lines with the status `failed` or `declined`.
    public var failed: Int
    /// True when a line has the status `running`.
    public var running: Bool

    public init(id: String, gapAbove: ChatGap, lines: [ToolLine], title: String, failed: Int, running: Bool) {
        self.id = id
        self.gapAbove = gapAbove
        self.lines = lines
        self.title = title
        self.failed = failed
        self.running = running
    }
}

public enum ToolLineStatus: Equatable, Sendable {
    case running, done, failed, declined, cancelled, waiting

    /// The word that a view shows for the status. A call that runs shows a
    /// spinner and no word.
    public var label: String {
        switch self {
        case .running: ""
        case .done: "done"
        case .failed: "failed"
        case .declined: "denied"
        case .cancelled: "stopped"
        case .waiting: "waiting"
        }
    }
}

/// One tool call.
public struct ToolLine: Equatable, Sendable, Identifiable {
    /// The ID of the item.
    public var id: String
    /// By `tool_kind`: `read` "Read", `edit` "Edited", `search` "Searched",
    /// `execute` "Ran", `fetch` "Fetched", `agent` "Asked an agent",
    /// `question` "Asked", `planExit` "Planned", `mcp` "Used", `other` and
    /// every other value "Used".
    public var verb: String
    /// The first of these that is not empty:
    /// 0. For the kind `execute`: the first line of `command` (the line
    ///    shows what runs, not the agent's words about it).
    /// 1. `title` of the item.
    /// 2. For the kind `search`: the text value of the key `pattern` of
    ///    the input, else of the key `query`.
    /// 3. For a tool name of the form `mcp__<server>__<tool>` (the server
    ///    is what is between the first `mcp__` and the next `__`, the tool
    ///    is all that follows, and neither is empty): "<tool> (<server>)".
    /// 4. The tool name (`name` of the item).
    ///
    /// "The input" is `input_json` of the item, read as a JSON object. When
    /// it is not one, it has no key.
    public var name: String
    /// True for the kinds `read` and `edit`: the name is a file.
    public var isPath: Bool
    /// An explicit relative path from the completed tool title, never a fallback name.
    public var fileReference: String? { fileBytes.map { String(decoding: $0, as: UTF8.self) } }
    // Row equality must distinguish canonically equivalent names in the host's listing.
    fileprivate var fileBytes: Data?
    /// From `status` of the item: `pending` and `running` are `.running`,
    /// `completed` `.done`, `failed` `.failed`, `declined` `.declined`,
    /// `cancelled` `.cancelled`, `awaitingApproval` `.waiting`, every other
    /// value `.running`.
    public var status: ToolLineStatus
    /// For the kind `execute`: the text value of the key `command` of the
    /// input. Else, and when there is none, empty.
    public var command: String
    /// `output` of the item, as it is.
    public var output: String
    /// `output_cut` of the item.
    public var outputCut: Bool
    /// `input_json` of the item, as it is. `ChatStore` keeps the input that
    /// a call had when a newer item has none (CONTRACTS-3.md 5.10 rule 1).
    public var inputJSON: String
    fileprivate var inputCut = false
    fileprivate var redacted = false

    /// Keep the recorded bytes intact for matching evidence. Mask the copy that goes to the UI.
    public var forDisplay: ToolLine {
        guard redacted || inputCut else { return self }
        var copy = self
        copy.command = ""
        if redacted {
            copy.inputJSON = "Sensitive content hidden."
            copy.output = "Sensitive content hidden."
        } else {
            copy.inputJSON = #"{"cut":true}"#
        }
        return copy
    }

    /// Changes confirmed by this call, independent of the workspace's diff.
    public fileprivate(set) var editCount: EditCount?
    /// The recorded outside server and tool, independent of the agent's title.
    public fileprivate(set) var hubCall: HubCallName?
    /// Elapsed time between the recorded start and result of this exact call.
    public fileprivate(set) var recordedDuration: String?
    /// A numeric outcome from the complete, recorded tool response.
    public fileprivate(set) var recordedResult: String?

    public init(id: String, verb: String, name: String, isPath: Bool, status: ToolLineStatus, command: String, output: String, outputCut: Bool, inputJSON: String) {
        self.id = id
        self.verb = verb
        self.name = name
        self.isPath = isPath
        self.status = status
        self.command = command
        self.output = output
        self.outputCut = outputCut
        self.inputJSON = inputJSON
    }
}

/// A question of the agent that waits for the owner: "Allow" or "Deny".
public struct ApprovalRow: Equatable, Sendable, Identifiable {
    /// `approval-<request_id>`.
    public var id: String
    public var gapAbove: ChatGap
    public var requestID: String
    /// The tool call that waits.
    public var itemID: String
    public var summary: ApprovalSummary
    /// True for the first entry of `ChatState.approvals`: its card shows
    /// the hint of the keys.
    public var isFirst: Bool
    /// Card A38. The buttons of a request of part 5
    /// (`ApprovalChoices.make`). Empty for a request of part 3
    /// (`ApprovalChoices.isPartThree`): the card shows "Allow" and "Deny".
    public var buttons: [ApprovalButton] = []
    /// Card A38. `ApprovalChoices.denyNote` of a request of part 5. `nil`
    /// for a request of part 3.
    public var denyNote: String?
    /// The request, when its `server` is set: a question of the engine
    /// before an outside tool or `run_agent` (CONTRACTS-4.md 9, 11.5). Its
    /// card shows the server and the options of the request. `nil`: a
    /// question of the agent, with "Allow" and "Deny".
    public var engineQuestion: BNApprovalRequested?

    public init(id: String, gapAbove: ChatGap, requestID: String, itemID: String, summary: ApprovalSummary, isFirst: Bool, engineQuestion: BNApprovalRequested? = nil) {
        self.id = id
        self.gapAbove = gapAbove
        self.requestID = requestID
        self.itemID = itemID
        self.summary = summary
        self.isFirst = isFirst
        self.engineQuestion = engineQuestion
    }
}

/// What an approval card says. The card never hides a part of what the
/// owner allows: it shows the real input that will run, whole, never a
/// free text of the agent in its place, and what cannot be seen in a text
/// is made visible or named.
///
/// "The input" is `input_json` of the request, read as a JSON object. By
/// `tool_name` of the request:
///
/// | Tool | `title` | `box` | `body` | `detail` |
/// |---|---|---|---|---|
/// | `Bash`, when the input has a text `command` | "Run a command" | the command | `nil` | the text `description` of the input |
/// | `Write`, when the input has a text `file_path` | "Write a file" | the path | the text `content` of the input | `nil` |
/// | `Edit`, when the input has a text `file_path` | "Edit a file" | the path | the change of `old_string` to `new_string` | `nil` |
/// | `MultiEdit`, when the input has a text `file_path` | "Edit a file" | the path | the change of each entry of the list `edits`, in order, with one empty line between two | `nil` |
/// | Every other tool, and a tool above without that text | The title above for these four tools. Else "Use <title of the request>", and "Use <tool_name>" when that title is empty | the input, printed again: `JSONSerialization` with `.prettyPrinted`, `.sortedKeys` and `.withoutEscapingSlashes`. `input_json` as it is when it is no JSON | `nil` | `description` of the request |
///
/// **A change** of one text to another is: one line "- <line>" for each
/// line of the old text, then one line "+ <line>" for each line of the new
/// text, joined with line ends. The lines of a text are its parts between
/// line ends (U+000A); an empty text, and a key that is missing or no text,
/// has no line.
///
/// A `body` or a `detail` that would be empty is `nil`.
///
/// **Marks.** In `box`, `body` and `detail`, every Unicode scalar that a
/// view would not show is replaced by the mark `⟨U+XXXX⟩`: its code point
/// in hexadecimal digits in upper case, at least 4 of them, between U+27E8
/// and U+27E9 (`⟨U+202E⟩`, `⟨U+001B⟩`, `⟨U+E0041⟩`). These are the scalars
/// whose `properties.generalCategory` is `.control` (except the line end
/// U+000A and the tab U+0009), `.format`, `.lineSeparator`,
/// `.paragraphSeparator`, `.privateUse` or `.unassigned`, and those with
/// `properties.isDefaultIgnorableCodePoint`. No list of code points is
/// written: these properties cover the bidi controls, the characters of no
/// width, the variation selectors and the tag characters. So a carriage
/// return is a mark too.
public struct ApprovalSummary: Equatable, Sendable {
    public var title: String
    /// The real input that will run, whole, with the marks. It is never cut
    /// here: the host already keeps the input under
    /// `TOOL_INPUT_EVENT_MAX_BYTES`.
    public var box: String
    /// True for the first row of the table: `box` is a command, and the
    /// view puts "$ " before it.
    public var boxIsCommand: Bool
    /// What follows `box` in the box of the card: the content of a file,
    /// or a change. Whole, with the marks. `nil`: nothing.
    public var body: String?
    /// What the agent says about the call, with the marks: a second line
    /// outside the box. It is never in the place of the input. `nil`: nothing.
    public var detail: String?
    /// True when `box` or `body`, before the marks, holds a run of white
    /// space that can push text out of sight: more than 3 scalars with
    /// `properties.isWhitespace` in a row at the end of a line (before a
    /// line end U+000A, or at the end of the text), or more than 40 in a
    /// row anywhere. The line end U+000A itself is not counted. The view
    /// then says "This command holds long runs of spaces." under the box.
    public var hasHiddenSpace: Bool
    /// True when the host cut the input: `input_cut` of the request is
    /// true, or its `input_json` is exactly `{"cut":true}`. The owner
    /// cannot see what he would allow, so the view says "The host cut this
    /// input: it is too long to show whole." and its "Allow" button is off.
    public var inputCut: Bool
    /// Card A725. `ApprovalChoices.needsNewerApp` of the request: the view
    /// says that this request needs a newer Bastion.
    public var needsNewerApp: Bool

    public init(
        title: String, box: String, boxIsCommand: Bool, body: String? = nil, detail: String? = nil, hasHiddenSpace: Bool = false, inputCut: Bool = false,
        needsNewerApp: Bool = false
    ) {
        self.title = title
        self.box = box
        self.boxIsCommand = boxIsCommand
        self.body = body
        self.detail = detail
        self.hasHiddenSpace = hasHiddenSpace
        self.inputCut = inputCut
        self.needsNewerApp = needsNewerApp
    }
}

/// The line at the end of a turn: "Opus 5.5  2:15 PM  48s".
public struct TurnEndRow: Equatable, Sendable, Identifiable {
    /// The ID of the entry: `turn-<turn_id>`.
    public var id: String
    public var gapAbove: ChatGap
    /// `ModelChoices.name` of the model of the last `assistantText` item
    /// with the `turnID` of this entry that has a model. With none: of the
    /// model of the first entry of `usage` of the turn. With none: empty.
    public var model: String
    /// The time of the entry (`tsMs`), as `ChatRows.time` gives it.
    public var time: String
    /// `ChatRows.duration` of `duration_ms`. Empty when the turn has none.
    public var duration: String
    /// `completed`: `nil`. `interrupted`: "Stopped". `maxTurns`: "Stopped
    /// at the turn limit". `failed`: "Failed: <error_message>", and
    /// "Failed" when the message is empty; a message that starts with the
    /// word "failed" alone, its first letter in upper case ("Failed to
    /// authenticate: …", never "Failed: Failed to …"). Every other value:
    /// `nil`.
    public var status: String?
    /// True for `failed`.
    public var isError: Bool

    public init(id: String, gapAbove: ChatGap, model: String, time: String, duration: String, status: String?, isError: Bool) {
        self.id = id
        self.gapAbove = gapAbove
        self.model = model
        self.time = time
        self.duration = duration
        self.status = status
        self.isError = isError
    }
}

/// A notice of the host or of the agent.
public struct NoticeRow: Equatable, Sendable, Identifiable {
    /// The ID of the entry: `notice-<seq>`. For a message that the agent
    /// made (`synthetic`): the ID of the item.
    public var id: String
    public var gapAbove: ChatGap
    /// The level of the notice. `info` for a message that the agent made.
    public var level: BNNoticeLevel
    /// The text of the notice. For a message that the agent made: its text
    /// blocks, joined with a line end.
    public var text: String
    /// Part 5. `Notice.action`: the button under the notice
    /// (`NoticeActions`, card A41). Empty: none.
    public var action = ""
    /// Part 5. `Notice.subject`: a path relative to the folder of the
    /// workspace, for `project_config` and `nested_repo`. Else empty.
    public var subject = ""
    /// Set for the row of a `nested_run` (CONTRACTS-4.md 11.6): the view
    /// shows a link that opens the nested chat in place of the text.
    public var nestedRun: NestedRunRow?

    public init(id: String, gapAbove: ChatGap, level: BNNoticeLevel, text: String, nestedRun: NestedRunRow? = nil) {
        self.id = id
        self.gapAbove = gapAbove
        self.level = level
        self.text = text
        self.nestedRun = nestedRun
    }
}

/// The files were restored to a checkpoint.
public struct RestoredRow: Equatable, Sendable, Identifiable {
    /// The ID of the entry: `checkpoint-<seq>`.
    public var id: String
    public var gapAbove: ChatGap
    public var n: UInt32
    public var savedAs: UInt32
    /// "Files restored to checkpoint <n>. What was there before is
    /// checkpoint <savedAs>."
    public var text: String

    public init(id: String, gapAbove: ChatGap, n: UInt32, savedAs: UInt32, text: String) {
        self.id = id
        self.gapAbove = gapAbove
        self.n = n
        self.savedAs = savedAs
        self.text = text
    }
}

/// The agent works and shows nothing yet. Card A1201: or the steps of the
/// start of its process (CONTRACTS-12.md 8), live, then folded into one
/// line that stays in the transcript.
public struct WorkingRow: Equatable, Sendable, Identifiable {
    /// "working" for the row at the end of the chat. Card A1201:
    /// `start-<start_id>` for the folded line of a start that ended.
    public var id: String
    public var gapAbove: ChatGap
    /// "Starting <agent>" in the state `starting` (`ChatRows.make` says
    /// which name), "Working" in the state `running`. Card A1201: with
    /// `start`, its `title`: the label of the step that runs ("Connecting
    /// MCP servers"), or the folded line
    /// ("Started in 52 s · slowest: startup hooks 32 s").
    public var text: String
    /// Card A1201. The steps of the start. `nil`: no steps (a Codex or ACP
    /// chat, an engine of an older part), the row of before.
    public var start: StartRow?
    /// Card A1901. The retry of the agent, while its newest try shows
    /// (`RetryLine.shows`): the row is the retry line in place of "Working"
    /// (CONTRACTS-3.md 5.11). `nil`: no retry, or a row with `start`.
    public var retry: RetryRow?

    public init(id: String, gapAbove: ChatGap, text: String, start: StartRow? = nil, retry: RetryRow? = nil) {
        self.id = id
        self.gapAbove = gapAbove
        self.text = text
        self.start = start
        self.retry = retry
    }
}

/// A prompt that waits above the composer.
public struct ChatQueueRow: Equatable, Sendable, Identifiable {
    /// The `prompt_id`.
    public var id: String
    /// The first text block of the prompt, with every line end replaced by
    /// one space. Empty when it has no text block.
    public var text: String
    /// The count of attachment blocks of the prompt.
    public var attachments: Int
    /// The host did not answer yet: the state of the prompt is `sending`.
    public var sending: Bool
    /// `cut` of the prompt: the host cut its text.
    public var cut: Bool
    /// Part 30 (CONTRACTS-30.md 10.3 rule 4): who wrote the prompt. `text`
    /// is without the first line of 5.2 (`PromptAuthor.blocks`).
    public var author: PromptAuthor

    public init(id: String, text: String, attachments: Int, sending: Bool, cut: Bool, author: PromptAuthor = .owner) {
        self.id = id
        self.text = text
        self.attachments = attachments
        self.sending = sending
        self.cut = cut
        self.author = author
    }
}

public enum ChatRows {
    /// The rows of a chat, oldest first. A pure function: the same state
    /// gives the same rows, and a row whose content did not change is equal
    /// to the one of the call before. (The view reloads only the rows that
    /// changed.)
    ///
    /// **Each entry of `state.entries`, in order, gives:**
    /// - An item of the kind `userMessage`, not `synthetic`: one `.user` row.
    /// - An item of the kind `userMessage`, `synthetic`: one `.notice` row
    ///   (for example "[Request interrupted by user]").
    /// - An item of the kind `assistantText`: one `.text` row for each block
    ///   of `ChatMarkdown.blocks(text)`. No block: no row.
    /// - A reasoning item gives one row. An empty transient start is a
    ///   progress indicator only until the next item arrives.
    /// - An item of the kind `toolCall`: when an entry of `state.approvals`
    ///   has its `itemID`, one `.approval` row for that approval. Else one
    ///   line of a `.tools` row.
    /// - An item of any other kind: no row.
    /// - A notice: one `.notice` row.
    /// - A checkpoint with `restored` true: one `.restored` row. Any other
    ///   checkpoint: no row.
    /// - A turn whose `completed` is set: one `.turnEnd` row. Else no row.
    /// - Card A1201. A start (its stored `start_steps`): one `.working` row
    ///   with the ID of the entry, `start` `StartSteps.row(steps,
    ///   eventTsMs: 0)` and its `title` as the text.
    ///
    /// **Groups.** Tool calls that give lines go into one `.tools` row as
    /// long as no entry between them gives a row. An entry that gives no
    /// row does not end a group. So a call with an approval that waits cuts
    /// its group in two, and after the answer the group is one again.
    ///
    /// **After the entries:**
    /// - Each entry of `state.approvals` whose `itemID` no tool call of
    ///   `entries` has: one `.approval` row, in the order of `approvals`.
    /// - One `.working` row when the state of the chat is `starting` or
    ///   `running`, unless the last row so far is a `.text` or a
    ///   `.reasoning` row with `isStreaming` true. Card A1201: also when a
    ///   start runs (`state.startSteps`, not `done`), whatever the state of
    ///   the chat (CONTRACTS-12.md 8.7: no blank chat while the engine
    ///   prepares). Then its `start` is `StartSteps.row(state.startSteps,
    ///   eventTsMs: state.startStepsTsMs)` with `head` the text of a start
    ///   with no steps ("Starting <name>", below), and its text the `title`
    ///   of that. Card A1901: with no start, its `retry` is `state.retry`
    ///   when its newest try shows (`RetryLine.shows`).
    ///
    /// **The gap above a row** is the first of these that fits:
    /// 1. The first row: `.none`.
    /// 2. A `.user` row, a `.working` row, and the row after a `.user` or a
    ///    `.turnEnd` row: `.message`.
    /// 3. A `.text` row whose `k` is above 0: `.listItem` when its block
    ///    and the block of the row before are both `.listItem`, else
    ///    `.paragraph`.
    /// 4. Every other row: `.block`.
    ///
    /// Wrong JSON in an `input_json` never fails: it is text of the agent.
    /// `parent_item_id` of a tool call is not used: the call of a sub-agent
    /// is a line as any other.
    public static func make(_ state: ChatState, timeZone: TimeZone, locale: Locale) -> [ChatRow] {
        make(state, nestedRuns: [], timeZone: timeZone, locale: locale)
    }

    /// The rows of `make`, with the row of each nested run (CONTRACTS-4.md
    /// 11.6): those of `state.nestedRuns`, then those that the caller adds
    /// (a nested chat that the host lists, whose event is older than the
    /// events read so far).
    ///
    /// Each of these events whose body is `nested_run` gives one
    /// `.notice` row: the ID `nested-<chat_id>`, the level `info`,
    /// `NestedRuns.row(run).text` as its text, and that row as its
    /// `nestedRun`. Only the first event of one nested chat counts. The row
    /// comes before the first entry whose `tsMs` is above the `tsMs` of the
    /// event; with none, after the rows of every entry and before the
    /// approvals that no tool call holds. Its gap is the one of a notice.
    ///
    /// `agents`: the agent list of the host. The `.working` row of the state
    /// `starting` says "Starting <name>" with `AgentKinds.name(ofAgent:in:)`:
    /// the `name` of the entry whose `agentID` is the agent of the chat (an
    /// empty agent is "claude"); with no such entry, the name of the
    /// built-in entry of that ID ("Claude Code", "Codex", "OpenCode"), else
    /// the ID.
    ///
    /// A long chat that streams is not parsed again at each event: the blocks
    /// of an item are kept with its text, and only an item whose text
    /// changed is parsed again.
    public static func make(_ state: ChatState, nestedRuns: [BNAgentEvent], timeZone: TimeZone, locale: Locale, agents: [BNAgent] = []) -> [ChatRow] {
        make(state, nestedRuns: nestedRuns, timeZone: timeZone, locale: locale, agents: agents, fileReferences: false)
    }

    /// The Mac editor can resolve relative destinations. They never enter the web link field.
    public static func make(
        _ state: ChatState, nestedRuns: [BNAgentEvent], timeZone: TimeZone, locale: Locale, agents: [BNAgent], fileReferences: Bool
    ) -> [ChatRow] {
        func formatTime(_ tsMs: UInt64) -> String {
            time(tsMs, timeZone: timeZone, locale: locale)
        }
        let lookups = Lookups(state.entries)

        var nested: [(tsMs: UInt64, row: NestedRunRow)] = []
        var nestedChats = Set<String>()
        for event in state.nestedRuns + nestedRuns {
            guard case .nestedRun(let run)? = event.body, nestedChats.insert(run.chatID).inserted else { continue }
            nested.append((event.tsMs, NestedRuns.row(run)))
        }
        // A stable sort: two runs of one millisecond keep their order.
        nested = nested.enumerated().sorted { ($0.element.tsMs, $0.offset) < ($1.element.tsMs, $1.offset) }.map(\.element)

        let approvalsByItem = Dictionary(state.approvals.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        let firstApprovalID = state.approvals.first?.id

        var rows: [ChatRow] = []
        var group: [(item: BNItem, line: ToolLine)] = []
        lazy var observations = LoadedToolCall.Observations(in: state)

        func flush() {
            guard let first = group.first else { return }
            let lines = group.map(\.line)
            let title: String
            if group.count > 1 {
                title = "\(group.count) tool calls"
            } else if first.item.redacted && first.item.title.isEmpty {
                title = lines[0].verb
            } else if first.item.toolKind == .execute && !first.item.title.isEmpty {
                title = first.item.title
            } else {
                title = "\(lines[0].verb) \(lines[0].name)"
            }
            let failed = lines.count { $0.status == .failed || $0.status == .declined }
            let running = lines.contains { $0.status == .running }
            rows.append(.tools(ToolsRow(id: first.item.itemID, gapAbove: .none, lines: lines, title: title, failed: failed, running: running)))
            group = []
        }

        var nextNested = 0
        func placeNested(before tsMs: UInt64?) {
            while nextNested < nested.count, tsMs.map({ nested[nextNested].tsMs < $0 }) ?? true {
                flush()
                let row = nested[nextNested].row
                rows.append(.notice(NoticeRow(id: "nested-\(row.chatID)", gapAbove: .none, level: .info, text: row.text, nestedRun: row)))
                nextNested += 1
            }
        }

        let lastItem = state.entries.lastIndex { if case .item = $0.body { true } else { false } }
        for (index, entry) in state.entries.enumerated() {
            placeNested(before: entry.tsMs)
            switch entry.body {
            case .item(let item):
                switch item.kind {
                case .toolCall:
                    if let approval = approvalsByItem[item.itemID] {
                        flush()
                        rows.append(.approval(approvalRow(approval, isFirst: approval.id == firstApprovalID)))
                    } else {
                        let recorded = !entry.isStreaming && !entry.turnID.isEmpty && !entry.id.isEmpty
                            && entry.id.utf8.elementsEqual(item.itemID.utf8)
                        var line = toolLine(item, recorded: recorded, fileReferences: fileReferences)
                        if recorded, entry.toolDurationMs != nil || item.toolKind == .mcp || line.recordedResult != nil
                            || line.editCount != nil || line.fileBytes != nil {
                            if let call = observations[line] {
                                line.hubCall = HubCallName(item)
                                line.recordedDuration = call.duration
                            } else {
                                // Another entry claiming this ID leaves the text, but no verified result or destination.
                                line.recordedResult = nil
                                line.editCount = nil
                                line.fileBytes = nil
                            }
                        }
                        group.append((item, line))
                    }
                case .userMessage:
                    flush()
                    if item.synthetic {
                        rows.append(.notice(syntheticNotice(item)))
                    } else {
                        rows.append(
                            .user(userRow(item: item, author: entry.author, restorePoint: lookups.restorePoints[entry.id],
                                          time: formatTime(entry.tsMs), fileReferences: fileReferences)))
                    }
                case .assistantText:
                    let blocks = parsed(item.text, key: item.itemID, fileReferences: fileReferences, assistant: true)
                    if !blocks.isEmpty {
                        flush()
                        for (k, block) in blocks.enumerated() {
                            let streaming = entry.isStreaming && k == blocks.count - 1
                            rows.append(.text(TextRow(id: "\(item.itemID)#\(k)", gapAbove: .none, block: block, isStreaming: streaming)))
                        }
                    }
                case .reasoning:
                    // Codex can finish with no summary and no stored completion.
                    // Leave the entry in the store in case a late delta fills it.
                    if entry.isStreaming, !item.redacted, item.text.isEmpty, index != lastItem { continue }
                    flush()
                    rows.append(.reasoning(reasoningRow(entry: entry, item: item)))
                default:
                    break
                }
            case .notice(let notice):
                flush()
                var row = NoticeRow(id: entry.id, gapAbove: .none, level: notice.level, text: notice.text)
                // Part 5: the button of the notice (CONTRACTS-5.md 18.6).
                row.action = notice.action
                row.subject = notice.subject
                rows.append(.notice(row))
            case .checkpoint(let checkpoint):
                if checkpoint.restored {
                    flush()
                    rows.append(.restored(RestoredRow(id: entry.id, gapAbove: .none, n: checkpoint.n, savedAs: checkpoint.savedAs, text: restoredText(checkpoint))))
                }
            case .turn(let turn):
                if let completed = turn.completed {
                    flush()
                    rows.append(.turnEnd(turnEndRow(entry: entry, turn: turn, completed: completed, models: lookups.models, time: formatTime(entry.tsMs))))
                }
            case .start(let steps):
                flush()
                let start = StartSteps.row(steps, eventTsMs: 0)
                rows.append(.working(WorkingRow(id: entry.id, gapAbove: .none, text: start.title, start: start)))
            }
        }
        flush()
        placeNested(before: nil)

        let toolItemIDs = Set(state.entries.compactMap { entry -> String? in
            if case .item(let item) = entry.body, item.kind == .toolCall { return item.itemID }
            return nil
        })
        for approval in state.approvals where !toolItemIDs.contains(approval.itemID) {
            rows.append(.approval(approvalRow(approval, isFirst: approval.id == firstApprovalID)))
        }

        let session = state.chat.state
        if var live = state.startSteps.flatMap({ $0.done ? nil : StartSteps.row($0, eventTsMs: state.startStepsTsMs) }), !live.title.isEmpty {
            live.head = starting(state.chat, agents: agents)
            rows.append(.working(WorkingRow(id: "working", gapAbove: .none, text: live.title, start: live)))
        } else if session == .starting || session == .running {
            let quiet = rows.last.map { row -> Bool in
                switch row {
                case .text(let text): return text.isStreaming
                case .reasoning(let reasoning): return reasoning.isStreaming
                default: return false
                }
            } ?? false
            if !quiet {
                let retry = state.retry.flatMap { RetryLine.shows($0.newest.retry) ? RetryLine.row($0, timeZone: timeZone, locale: locale) : nil }
                rows.append(
                    .working(
                        WorkingRow(
                            id: "working", gapAbove: .none, text: session == .starting ? starting(state.chat, agents: agents) : "Working",
                            retry: retry)))
            }
        }

        return applyGaps(rows)
    }

    /// The prompts that wait, in the order of `state.queue`.
    public static func queue(_ state: ChatState) -> [ChatQueueRow] {
        state.queue.map { prompt in
            // Part 30: the text of Chief, Bastion and the command line without their first line (10.3 rule 4).
            let firstText = prompt.author.blocks(prompt.blocks).lazy.compactMap { block -> String? in
                if case .text(let text)? = block.block { return text }
                return nil
            }.first ?? ""
            let text = firstText
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n", with: " ")
            let attachments = prompt.blocks.count { block in
                if case .attachment? = block.block { return true }
                return false
            }
            return ChatQueueRow(
                id: prompt.id, text: text, attachments: attachments, sending: prompt.state == .sending, cut: prompt.cut, author: prompt.author)
        }
    }

    /// A time of the host clock, in milliseconds since 1970, as the chat
    /// shows it: the format `h:mm a` of a `DateFormatter` with this time
    /// zone and this locale. "2:21 PM".
    public static func time(_ tsMs: UInt64, timeZone: TimeZone, locale: Locale) -> String {
        let date = Date(timeIntervalSince1970: Double(tsMs) / 1000)
        return formatters.withLock { formatters in
            let key = FormatterKey(timeZone: timeZone, locale: locale)
            if let formatter = formatters[key] { return formatter.string(from: date) }
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"
            formatter.timeZone = timeZone
            formatter.locale = locale
            formatters[key] = formatter
            return formatter.string(from: date)
        }
    }

    /// How long a turn took. `s` is the whole seconds of `ms` (rounded
    /// down). Below one minute: "<s>s" ("48s", "0s"). Below one hour:
    /// "<m>m <s>s" ("2m 5s", "2m 0s"). Else "<h>h <m>m" ("1h 2m").
    public static func duration(_ ms: UInt64) -> String {
        let seconds = ms / 1000
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }

    // MARK: - The rows of one entry

    private struct FormatterKey: Hashable {
        var timeZone: TimeZone
        var locale: Locale
    }

    /// One formatter for each time zone and locale: making one costs more
    /// than the rest of the rows. It formats under the lock.
    private static let formatters = OSAllocatedUnfairLock(initialState: [FormatterKey: DateFormatter]())

    /// The blocks of each item that was parsed, with the text they are of,
    /// by the key of the item. One entry for each item: a text that grows
    /// replaces its entry.
    private struct ParseKey: Hashable {
        let id: String
        let fileReferences: Bool
        let assistant: Bool
    }
    private static let parsedItems = OSAllocatedUnfairLock(initialState: [ParseKey: (text: String, blocks: [ChatTextBlock])]())

    /// `ChatMarkdown.blocks(text)`, parsed again only when the text of `key`
    /// changed since the last call.
    private static func parsed(_ text: String, key id: String, fileReferences: Bool = false, assistant: Bool = false) -> [ChatTextBlock] {
        let key = ParseKey(id: id, fileReferences: fileReferences, assistant: assistant)
        if let known = parsedItems.withLock({ $0[key] }), known.text.utf8.elementsEqual(text.utf8) { return known.blocks }
        let blocks = ChatMarkdown.blocks(text, fileReferences: fileReferences, assistant: assistant)
        parsedItems.withLock { cache in
            if cache.count >= Limits.parsedChatItemsMax { cache.removeAll(keepingCapacity: true) }
            cache[key] = (text, blocks)
        }
        return blocks
    }

    /// What some rows look up in the whole chat, found in one pass of the
    /// entries, so that a long chat is not read again for each row.
    private struct Lookups {
        /// `UserRow.restorePoint` of each entry ID. For an ID that two
        /// entries have, the one of the last.
        var restorePoints: [String: UInt32] = [:]
        /// The model of the last `assistantText` item of each turn ID that
        /// has a model.
        var models: [String: String] = [:]

        init(_ entries: [ChatEntry]) {
            var nearest: UInt32?
            for entry in entries {
                restorePoints[entry.id] = nearest
                guard case .item(let item) = entry.body else {
                    if case .checkpoint(let checkpoint) = entry.body, checkpoint.kind == .beforePrompt, !checkpoint.restored { nearest = checkpoint.n }
                    continue
                }
                if item.kind == .userMessage && !item.synthetic { nearest = nil }
                if item.kind == .assistantText && !item.model.isEmpty { models[entry.turnID] = item.model }
            }
        }
    }

    /// The text of the `.working` row of a chat that starts (`make`). An
    /// empty agent is an engine before part 5: always Claude Code.
    private static func starting(_ chat: BNChat, agents: [BNAgent]) -> String {
        "Starting \(AgentKinds.name(ofAgent: chat.agent, in: agents))"
    }

    private static func userRow(item: BNItem, author: PromptAuthor, restorePoint: UInt32?, time: String, fileReferences: Bool) -> UserRow {
        var blocks: [ChatTextBlock] = []
        var attachments: [AttachmentChip] = []
        var headBlocks = 0
        var events: [[ChatTextBlock]] = []
        // Part 30: a prompt of Chief or Bastion is drawn without its first line (CONTRACTS-30.md 10.3 rule 4).
        for (index, block) in author.blocks(item.blocks).enumerated() {
            switch block.block {
            case .text(let text)?:
                if blocks.isEmpty, let head = author.head(of: text) {
                    // A voice message keeps its line: the view draws it as a head.
                    headBlocks = parsed(head.head, key: "\(item.itemID)/head").count
                }
                if author == .bastion, blocks.isEmpty {
                    events = wakeEvents(text, key: "\(item.itemID)/\(index)", fileReferences: fileReferences)
                }
                blocks.append(contentsOf: parsed(text, key: "\(item.itemID)/\(index)", fileReferences: fileReferences))
            case .attachment(let attachment)?:
                attachments.append(AttachmentChip(name: lastName(attachment.path), path: attachment.path, mediaType: attachment.mediaType))
            case nil:
                break
            }
        }
        return UserRow(
            id: item.itemID, gapAbove: .none, time: time, blocks: blocks, attachments: attachments, restorePoint: restorePoint, author: author,
            headBlocks: headBlocks, events: events)
    }

    /// The events of a text of Bastion: each line with something on it,
    /// parsed alone (the engine writes one event on each line, section 6).
    /// Empty for a text of one line: there is nothing to fold.
    private static func wakeEvents(_ text: String, key: String, fileReferences: Bool) -> [[ChatTextBlock]] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count > 1 else { return [] }
        return lines.enumerated().map { index, line in parsed(line, key: "\(key)/line\(index)", fileReferences: fileReferences) }
    }

    private static func lastName(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    private static func reasoningRow(entry: ChatEntry, item: BNItem) -> ReasoningRow {
        let redacted = item.redacted
        let title: String
        if redacted {
            title = "Thought, hidden"
        } else if entry.isStreaming {
            title = "Thinking"
        } else {
            title = "Thought"
        }
        let text = redacted ? "" : item.text
        return ReasoningRow(
            id: item.itemID, gapAbove: .none, text: text, redacted: redacted, isStreaming: entry.isStreaming,
            title: title, preview: preview(text))
    }

    private static func preview(_ text: String) -> String {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = trimSpacesAndTabs(line)
            if !trimmed.isEmpty { return String(trimmed.prefix(120)) }
        }
        return ""
    }

    private static func trimSpacesAndTabs(_ text: Substring) -> Substring {
        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start] == " " || text[start] == "\t" { start = text.index(after: start) }
        while end > start {
            let previous = text.index(before: end)
            if text[previous] == " " || text[previous] == "\t" { end = previous } else { break }
        }
        return text[start..<end]
    }

    private static func syntheticNotice(_ item: BNItem) -> NoticeRow {
        let text = item.blocks.compactMap { block -> String? in
            if case .text(let text)? = block.block { return text }
            return nil
        }.joined(separator: "\n")
        return NoticeRow(id: item.itemID, gapAbove: .none, level: .info, text: text)
    }

    private static func turnEndRow(entry: ChatEntry, turn: ChatTurn, completed: BNTurnCompleted, models: [String: String], time: String) -> TurnEndRow {
        var isError = false
        let status: String?
        switch completed.status {
        case .interrupted: status = "Stopped"
        case .maxTurns: status = "Stopped at the turn limit"
        case .failed:
            isError = true
            status = failedStatus(completed.errorMessage)
        default: status = nil
        }
        let duration = completed.hasDurationMs ? duration(completed.durationMs) : ""
        return TurnEndRow(id: entry.id, gapAbove: .none, model: modelName(entry: entry, turn: turn, models: models), time: time, duration: duration, status: status, isError: isError)
    }

    /// The status of a failed turn (`TurnEndRow.status`): the word "Failed"
    /// once, so a message of the agent that starts with it stands alone.
    private static func failedStatus(_ message: String) -> String {
        guard !message.isEmpty else { return "Failed" }
        let word = message.prefix { $0.isLetter }
        guard word.lowercased() == "failed" else { return "Failed: \(message)" }
        return "F" + message.dropFirst()
    }

    private static func modelName(entry: ChatEntry, turn: ChatTurn, models: [String: String]) -> String {
        if let model = models[entry.turnID] { return ModelChoices.name(model) }
        if let first = turn.usage.first, !first.model.isEmpty { return ModelChoices.name(first.model) }
        return ""
    }

    private static func restoredText(_ checkpoint: BNCheckpointEvent) -> String {
        "Files restored to checkpoint \(checkpoint.n). What was there before is checkpoint \(checkpoint.savedAs)."
    }

    /// Parse the literal path and optional line. Only the current workspace listing
    /// can establish whether it names an ordinary file.
    public static func relativeFile(_ text: String) -> (path: String, line: Int?)? {
        let parts = text.unicodeScalars.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = parts.first, !path.isEmpty, path.first != "~",
              !path.contains(where: { "\\%?#".unicodeScalars.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { return nil }
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            let component = String(part)
            guard !component.isEmpty, component != ".", component != "..", component.lowercased() != ".git" else { return nil }
        }
        var line: Int?
        if parts.count == 2 {
            let digits = String(parts[1])
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits), number > 0 else { return nil }
            line = number
        }
        return (String(path), line)
    }

    private static func toolLine(_ item: BNItem, recorded: Bool, fileReferences: Bool) -> ToolLine {
        let input = item.redacted || item.inputCut ? nil : jsonObject(item.inputJson)
        let isExecute = item.toolKind == .execute
        let command = isExecute ? (input?["command"] as? String ?? "") : ""
        var line = ToolLine(
            id: item.itemID, verb: verb(item.toolKind), name: toolName(item: item, input: input), isPath: item.toolKind == .read || item.toolKind == .edit,
            status: status(item.status), command: command, output: item.output, outputCut: item.outputCut, inputJSON: item.inputJson)
        line.inputCut = item.inputCut
        line.redacted = item.redacted
        if recorded, item.toolKind != .edit, let input {
            line.recordedResult = ToolCallResult.summary(item, input: input)
        }
        guard recorded, line.isPath, line.status == .done, !item.redacted, !item.synthetic,
              !item.inputCut, !item.textCut, !item.outputCut, input?["cut"] == nil,
              item.inputJson.utf8.count <= Limits.toolInputEventMaxBytes else { return line }
        if item.toolKind == .edit, let input { line.editCount = EditCount(tool: item.name, input: input) }
        // A basename or a title cut at the host's limit could name a different file.
        if fileReferences, item.title.contains("/"), item.title.unicodeScalars.count < Limits.toolTitleMax,
           relativeFile(item.title) != nil {
            line.fileBytes = Data(item.title.utf8)
        }
        return line
    }

    private static func toolName(item: BNItem, input: [String: Any]?) -> String {
        // Keep the supplied title, without deriving a label from hidden arguments or a server name.
        if item.redacted { return item.title }
        if item.toolKind == .execute {
            let command = input?["command"] as? String ?? ""
            let firstLine = command.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            if !firstLine.isEmpty { return firstLine }
        }
        if !item.title.isEmpty { return item.title }
        if item.toolKind == .search {
            if let pattern = input?["pattern"] as? String, !pattern.isEmpty { return pattern }
            if let query = input?["query"] as? String, !query.isEmpty { return query }
        }
        if let mcp = mcpName(item.name) { return mcp }
        return item.name
    }

    private static func mcpName(_ name: String) -> String? {
        guard name.hasPrefix("mcp__") else { return nil }
        let rest = name.dropFirst("mcp__".count)
        guard let range = rest.range(of: "__") else { return nil }
        let server = rest[..<range.lowerBound]
        let tool = rest[range.upperBound...]
        guard !server.isEmpty, !tool.isEmpty else { return nil }
        return "\(tool) (\(server))"
    }

    static func verb(_ kind: BNToolKind) -> String {
        switch kind {
        case .read: return "Read"
        case .edit: return "Edited"
        case .search: return "Searched"
        case .execute: return "Ran"
        case .fetch: return "Fetched"
        case .agent: return "Asked an agent"
        case .question: return "Asked"
        case .planExit: return "Planned"
        case .mcp: return "Used"
        default: return "Used"
        }
    }

    static func status(_ status: BNToolStatus) -> ToolLineStatus {
        switch status {
        case .pending, .running: return .running
        case .completed: return .done
        case .failed: return .failed
        case .declined: return .declined
        case .cancelled: return .cancelled
        case .awaitingApproval: return .waiting
        default: return .running
        }
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard !text.isEmpty, let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: - Approvals

    private static func approvalRow(_ approval: ChatApproval, isFirst: Bool) -> ApprovalRow {
        var row = ApprovalRow(
            id: "approval-\(approval.id)", gapAbove: .none, requestID: approval.id, itemID: approval.itemID, summary: approvalSummary(approval.request),
            isFirst: isFirst, engineQuestion: approval.request.server.isEmpty ? nil : approval.request)
        // Part 5 (card A38): only a request of part 5 gets buttons of its own.
        // A question of the engine (part 4) has its own card.
        if row.engineQuestion == nil, !ApprovalChoices.isPartThree(approval.request) {
            row.buttons = ApprovalChoices.make(approval.request)
            row.denyNote = ApprovalChoices.denyNote(approval.request)
        }
        return row
    }

    private static func approvalSummary(_ request: BNApprovalRequested) -> ApprovalSummary {
        let input = jsonObject(request.inputJson)
        let tool = request.toolName
        var title = ""
        var box = ""
        var boxIsCommand = false
        var body: String?
        var detail: String?
        var matched = false

        if tool == "Bash", let command = input?["command"] as? String {
            matched = true
            title = "Run a command"
            box = command
            boxIsCommand = true
            if let description = input?["description"] as? String, !description.isEmpty { detail = description }
        } else if tool == "Write", let path = input?["file_path"] as? String {
            matched = true
            title = "Write a file"
            box = path
            if let content = input?["content"] as? String, !content.isEmpty { body = content }
        } else if tool == "Edit", let path = input?["file_path"] as? String {
            matched = true
            title = "Edit a file"
            box = path
            let change = change(old: input?["old_string"] as? String, new: input?["new_string"] as? String)
            if !change.isEmpty { body = change }
        } else if tool == "MultiEdit", let path = input?["file_path"] as? String {
            matched = true
            title = "Edit a file"
            box = path
            let change = multiChange(input?["edits"] as? [[String: Any]])
            if !change.isEmpty { body = change }
        }
        if !matched {
            switch tool {
            case "Bash": title = "Run a command"
            case "Write": title = "Write a file"
            case "Edit", "MultiEdit": title = "Edit a file"
            default: title = "Use \(request.title.isEmpty ? tool : request.title)"
            }
            box = prettyJSON(request.inputJson)
            if !request.description_p.isEmpty { detail = request.description_p }
        }

        let rawBody = body
        let hasHiddenSpace = hiddenRuns(title) || hiddenRuns(box) || (rawBody.map(hiddenRuns) ?? false)
        let inputCut = request.inputCut || request.inputJson == #"{"cut":true}"#
        // Card A975. The title too: an agent's title (ACP's carries the command) is drawn as the box is, marked.
        return ApprovalSummary(
            title: mark(title), box: mark(box), boxIsCommand: boxIsCommand, body: rawBody.map(mark), detail: detail.map(mark), hasHiddenSpace: hasHiddenSpace, inputCut: inputCut,
            needsNewerApp: ApprovalChoices.needsNewerApp(request))
    }

    private static func prettyJSON(_ text: String) -> String {
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) else { return text }
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let out = try? JSONSerialization.data(withJSONObject: object, options: options) else { return text }
        return String(decoding: out, as: UTF8.self)
    }

    private static func change(old: String?, new: String?) -> String {
        var lines: [String] = []
        if let old { for line in textLines(old) { lines.append("- " + line) } }
        if let new { for line in textLines(new) { lines.append("+ " + line) } }
        return lines.joined(separator: "\n")
    }

    private static func multiChange(_ edits: [[String: Any]]?) -> String {
        guard let edits else { return "" }
        let changes = edits.map { change(old: $0["old_string"] as? String, new: $0["new_string"] as? String) }.filter { !$0.isEmpty }
        return changes.joined(separator: "\n\n")
    }

    private static func textLines(_ text: String) -> [String] {
        if text.isEmpty { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// `text` with each scalar that a view would not show replaced by its
    /// mark `⟨U+XXXX⟩` (see "Marks" of `ApprovalSummary`). Card A969: also
    /// for a text that a view takes out of an input after a parse.
    public static func mark(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if isHiddenScalar(scalar) {
                out += "⟨U+\(hexPad(scalar.value))⟩"
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func hexPad(_ value: UInt32) -> String {
        var digits = String(value, radix: 16, uppercase: true)
        while digits.count < 4 { digits = "0" + digits }
        return digits
    }

    private static func isHiddenScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned:
            return scalar != "\n" && scalar != "\t"
        default:
            return scalar.properties.isDefaultIgnorableCodePoint
        }
    }

    /// True when `text`, before the marks, holds a run of white space that
    /// can push text out of sight (`ApprovalSummary.hasHiddenSpace`).
    public static func hiddenRuns(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if isCountedWhitespace(scalars[index]) {
                var end = index
                while end < scalars.count, isCountedWhitespace(scalars[end]) { end += 1 }
                let length = end - index
                if length > 40 { return true }
                if length > 3, end == scalars.count || scalars[end] == "\n" { return true }
                index = end
            } else {
                index += 1
            }
        }
        return false
    }

    private static func isCountedWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace && scalar != "\n"
    }

    // MARK: - The gaps

    private static func applyGaps(_ rows: [ChatRow]) -> [ChatRow] {
        var result: [ChatRow] = []
        result.reserveCapacity(rows.count)
        for index in rows.indices {
            result.append(setGap(rows[index], gapAbove(rows: rows, index: index)))
        }
        return result
    }

    private static func gapAbove(rows: [ChatRow], index: Int) -> ChatGap {
        if index == 0 { return .none }
        let row = rows[index]
        let previous = rows[index - 1]
        if isUser(row) || isWorking(row) { return .message }
        if isUser(previous) || isTurnEnd(previous) { return .message }
        if case .text(let text) = row, let block = blockIndex(text.id), block > 0 {
            return isListItem(previous) && isListItem(row) ? .listItem : .paragraph
        }
        return .block
    }

    private static func setGap(_ row: ChatRow, _ gap: ChatGap) -> ChatRow {
        switch row {
        case .user(var value): value.gapAbove = gap; return .user(value)
        case .text(var value): value.gapAbove = gap; return .text(value)
        case .reasoning(var value): value.gapAbove = gap; return .reasoning(value)
        case .tools(var value): value.gapAbove = gap; return .tools(value)
        case .approval(var value): value.gapAbove = gap; return .approval(value)
        case .turnEnd(var value): value.gapAbove = gap; return .turnEnd(value)
        case .notice(var value): value.gapAbove = gap; return .notice(value)
        case .restored(var value): value.gapAbove = gap; return .restored(value)
        case .working(var value): value.gapAbove = gap; return .working(value)
        }
    }

    private static func isUser(_ row: ChatRow) -> Bool {
        if case .user = row { return true }
        return false
    }

    private static func isWorking(_ row: ChatRow) -> Bool {
        if case .working = row { return true }
        return false
    }

    private static func isTurnEnd(_ row: ChatRow) -> Bool {
        if case .turnEnd = row { return true }
        return false
    }

    private static func isListItem(_ row: ChatRow) -> Bool {
        if case .text(let text) = row, case .listItem = text.block { return true }
        return false
    }

    private static func blockIndex(_ id: String) -> Int? {
        guard let hash = id.lastIndex(of: "#") else { return nil }
        return Int(id[id.index(after: hash)...])
    }
}

// MARK: - Markdown

/// The look of a piece of text inside a block.
public struct InlineStyle: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let bold = InlineStyle(rawValue: 1)
    public static let italic = InlineStyle(rawValue: 2)
    /// Inline code.
    public static let code = InlineStyle(rawValue: 4)
    public static let strike = InlineStyle(rawValue: 8)
}

/// A piece of text with one look.
public struct InlineRun: Equatable, Sendable {
    public var text: String
    public var style: InlineStyle
    /// The target of a link, as text: an `http`, `https` or `mailto` URL.
    /// `nil`: no link.
    public var link: String?
    /// A literal Markdown destination or bracket reference. It has no authority to open anything.
    public var fileReference: String? { fileBytes.map { String(decoding: $0, as: UTF8.self) } }
    fileprivate var fileBytes: Data?

    public init(_ text: String, style: InlineStyle = [], link: String? = nil) {
        self.text = text
        self.style = style
        self.link = link
    }
}

/// One block of a markdown text.
public enum ChatTextBlock: Equatable, Sendable {
    case paragraph([InlineRun])
    /// `level` from 1.
    case heading(level: Int, [InlineRun])
    /// `ordinal`: the number of the item in a numbered list, `nil` in a
    /// list of bullets. `depth`: 0 for a list, 1 for a list inside an item
    /// of a list, and so on.
    case listItem(ordinal: Int?, depth: Int, [InlineRun])
    case quote([InlineRun])
    /// `language` is empty when the block names none.
    case code(language: String, code: String)
    /// Every row has one entry for each column of the head, in order. A
    /// cell with no text is an empty list.
    case table(header: [[InlineRun]], rows: [[[InlineRun]]])
    /// A line across the column ("---").
    case rule
}

extension WorkspaceArtifact {
    /// These are candidate names only. A click must still verify the current
    /// chat and find the exact path in a fresh listing of the same workspace.
    public static func references(in reply: String) -> [String] {
        guard reply.contains(directory) else { return [] }
        var seen = Set<Data>()
        return ChatMarkdown.blocks(reply, fileReferences: true, assistant: true)
            .flatMap { references(in: $0) }
            .filter { seen.insert(Data($0.utf8)).inserted }
    }

    public static func references(in block: ChatTextBlock) -> [String] {
        let runs: [InlineRun]
        switch block {
        case .paragraph(let items), .heading(_, let items), .listItem(_, _, let items): runs = items
        case .quote, .code, .table, .rule: return []
        }
        var seen = Set<Data>()
        return runs.compactMap { run in
            guard run.link == nil, !run.style.contains(.strike),
                  let path = run.fileReference ?? (run.style.contains(.code) ? run.text : nil),
                  accepts(path: path), !path.contains(where: { "%?#".contains($0) }),
                  seen.insert(Data(path.utf8)).inserted else { return nil }
            return path
        }
    }
}

public enum ChatMarkdown {
    /// The blocks of a markdown text, in order. It never fails, and a text
    /// that is not only white space never gives an empty list: a text that
    /// streams ends in the middle of a construct.
    ///
    /// The parser is Foundation's: `AttributedString(markdown:options:)`
    /// with `interpretedSyntax: .full` and `failurePolicy:
    /// .returnPartiallyParsedIfPossible`. Write no parser.
    ///
    /// **Blocks.** The runs of the result are read in order. Each run has a
    /// `presentationIntent` whose components go from the innermost one to
    /// the outermost one. The first component says what the run is part of:
    /// - `codeBlock`: `.code`. The language is its hint, or empty. The code
    ///   is the text of the run without the one line end at its end. Also
    ///   for a block that is not closed yet, and for one inside a list.
    /// - `header`: `.heading` with its level.
    /// - `thematicBreak`: `.rule`. The text of the run is not used.
    /// - `tableCell`: a cell of the `.table` of its table component. The
    ///   cell is in the head when its second component is `tableHeaderRow`,
    ///   else in the row of its `tableRow` component, at the column of the
    ///   cell. The rows are in the order of their row numbers. The table
    ///   has the count of columns that its `table` component names.
    /// - `paragraph`: the nearest component after it that is a `listItem`
    ///   or a `blockQuote` decides. A `listItem`: `.listItem`. Its ordinal
    ///   is the one of the component when the component after it is an
    ///   `orderedList`, else `nil`. Its depth is the count of `listItem`
    ///   components of the run, minus 1. A `blockQuote`: `.quote`. None:
    ///   `.paragraph`.
    /// - A run with no `presentationIntent` (a block of HTML): `.paragraph`
    ///   of its text as plain text, without the line ends at its end.
    ///
    /// Runs that follow each other are one block as long as the component
    /// that decided (the code block, the header, the table, the list item,
    /// the quote, or the paragraph itself) has the same `identity`. A new
    /// paragraph inside the same list item or the same quote goes on in
    /// the same block, after one run with the text of a line end.
    ///
    /// **Inline runs.** From `inlinePresentationIntent`: `stronglyEmphasized`
    /// is `.bold`, `emphasized` `.italic`, `code` `.code`, `strikethrough`
    /// `.strike`. `link` of the run, as its absolute text, is the link, but
    /// only when its scheme is `http`, `https` or `mailto` (in any case of
    /// letters). A link of any other scheme (`file`, `javascript`, the
    /// scheme of an app) and one with no scheme (a relative URL) is no
    /// link: its text is a run with `link` `nil`. An image is its
    /// alternative text with its URL as the link, by the same rule. A soft break
    /// (a line end inside a paragraph) and a hard break are both the text of
    /// one line end, "\n". Inline HTML is plain text. Runs that follow each
    /// other in one block with the same style and the same link are joined
    /// into one.
    ///
    /// **When the parser gives nothing.** When it throws, or gives no block
    /// for a text that is not only white space: one `.paragraph` with the
    /// whole text as one plain run. A text of only white space: no block.
    public static func blocks(_ text: String) -> [ChatTextBlock] {
        blocks(text, fileReferences: false)
    }

    fileprivate static func blocks(_ text: String, fileReferences: Bool, assistant: Bool = false) -> [ChatTextBlock] {
        if text.allSatisfy(\.isWhitespace) { return [] }
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .full
        options.failurePolicy = .returnPartiallyParsedIfPossible
        let brackets = fileReferences && assistant && text.contains("[[")
        let keepPositions = brackets || (fileReferences && text.contains("]("))
        options.appliesSourcePositionAttributes = keepPositions
        guard let attributed = try? AttributedString(markdown: text, options: options) else {
            return [.paragraph([InlineRun(text)])]
        }
        let blocks = buildBlocks(attributed, source: keepPositions ? text : nil, brackets: brackets)
        if blocks.isEmpty { return [.paragraph([InlineRun(text)])] }
        return blocks
    }

    private static func buildBlocks(_ attributed: AttributedString, source: String?, brackets: Bool) -> [ChatTextBlock] {
        var groups: [[MarkdownRun]] = []
        var currentKey: Int?
        var syntheticKey = 0
        for run in attributed.runs {
            let rawText = String(attributed.characters[run.range])
            let inline = run.inlinePresentationIntent
            let isBreak = (inline?.contains(.softBreak) ?? false) || (inline?.contains(.lineBreak) ?? false)
            var info = classify(
                intent: run.presentationIntent, text: isBreak ? "\n" : rawText, style: inlineStyle(inline), link: linkTarget(run.link, imageURL: run.imageURL), syntheticKey: &syntheticKey)
            // Foundation can unescape entities and backslashes. Only a literal destination qualifies.
            if let source, let link = run.link, link.scheme == nil, run.imageURL == nil,
               let position = run.markdownSourcePosition, let range = Range(position, in: source),
               source[range.upperBound...].utf8.starts(with: "](\(link.relativeString))".utf8) {
                info.fileReference = link.relativeString
            } else if brackets, run.link == nil, run.imageURL == nil, !info.style.contains(.code),
                      let source, rawText.contains("[["), let position = run.markdownSourcePosition,
                      let range = Range(position, in: source), source[range].utf8.elementsEqual(rawText.utf8) {
                info.literalBrackets = true
            }
            if currentKey != info.key {
                groups.append([])
                currentKey = info.key
            }
            groups[groups.count - 1].append(info)
        }
        return groups.compactMap(block)
    }

    private static func classify(intent: PresentationIntent?, text: String, style: InlineStyle, link: String?, syntheticKey: inout Int) -> MarkdownRun {
        guard let intent, let first = intent.components.first else {
            syntheticKey -= 1
            return MarkdownRun(key: syntheticKey, decision: .paragraph, paragraphID: syntheticKey, text: trimTrailingLineEnds(text), style: style, link: link, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        }
        let components = intent.components
        switch first.kind {
        case .codeBlock(let hint):
            return MarkdownRun(key: first.identity, decision: .code(language: hint ?? ""), paragraphID: first.identity, text: text, style: [], link: nil, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        case .header(let level):
            return MarkdownRun(key: first.identity, decision: .heading(level: level), paragraphID: first.identity, text: text, style: style, link: link, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        case .thematicBreak:
            return MarkdownRun(key: first.identity, decision: .rule, paragraphID: first.identity, text: text, style: [], link: nil, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        case .tableCell(let column):
            var key = first.identity
            var columns = 0
            var isHeader = false
            var rowIndex = 0
            for component in components {
                switch component.kind {
                case .table(let list):
                    key = component.identity
                    columns = list.count
                case .tableHeaderRow:
                    isHeader = true
                case .tableRow(let index):
                    rowIndex = index
                default:
                    break
                }
            }
            return MarkdownRun(key: key, decision: .table, paragraphID: first.identity, text: text, style: style, link: link, columns: columns, isHeaderCell: isHeader, rowIndex: rowIndex, columnIndex: column)
        case .paragraph:
            for (offset, component) in components.enumerated() where offset > 0 {
                switch component.kind {
                case .listItem(let ordinal):
                    let depth = components.count { if case .listItem = $0.kind { return true } else { return false } } - 1
                    let ordered: Bool
                    if offset + 1 < components.count {
                        if case .orderedList = components[offset + 1].kind { ordered = true } else { ordered = false }
                    } else {
                        ordered = false
                    }
                    return MarkdownRun(
                        key: component.identity, decision: .listItem(ordinal: ordered ? ordinal : nil, depth: depth), paragraphID: first.identity, text: text, style: style, link: link, columns: 0,
                        isHeaderCell: false, rowIndex: 0, columnIndex: 0)
                case .blockQuote:
                    return MarkdownRun(
                        key: component.identity, decision: .quote, paragraphID: first.identity, text: text, style: style, link: link, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
                default:
                    continue
                }
            }
            return MarkdownRun(key: first.identity, decision: .paragraph, paragraphID: first.identity, text: text, style: style, link: link, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        default:
            return MarkdownRun(key: first.identity, decision: .paragraph, paragraphID: first.identity, text: text, style: style, link: link, columns: 0, isHeaderCell: false, rowIndex: 0, columnIndex: 0)
        }
    }

    private static func block(_ runs: [MarkdownRun]) -> ChatTextBlock? {
        guard let first = runs.first else { return nil }
        switch first.decision {
        case .paragraph:
            let inline = inlineRuns(runs)
            return inline.isEmpty ? nil : .paragraph(inline)
        case .heading(let level):
            return .heading(level: level, inlineRuns(runs))
        case .listItem(let ordinal, let depth):
            return .listItem(ordinal: ordinal, depth: depth, inlineRuns(runs))
        case .quote:
            return .quote(inlineRuns(runs))
        case .rule:
            return .rule
        case .code(let language):
            return .code(language: language, code: codeText(runs))
        case .table:
            return buildTable(runs)
        }
    }

    private static func inlineRuns(_ runs: [MarkdownRun]) -> [InlineRun] {
        var out: [InlineRun] = []
        var lastParagraph = Int.min
        for run in runs {
            if run.paragraphID != lastParagraph {
                if lastParagraph != Int.min { append(&out, "\n", [], nil) }
                lastParagraph = run.paragraphID
            }
            if run.literalBrackets {
                var rest = run.text[...]
                while let start = rest.range(of: "[["), let end = rest[start.upperBound...].range(of: "]]") {
                    let target = String(rest[start.upperBound..<end.lowerBound])
                    // Foundation leaves some URL schemes in plain text. A bracket
                    // inside such a token is not a separate prose reference.
                    let before = rest[..<start.lowerBound]
                    let separate = before.last.map { $0.isWhitespace || "({\"'“‘—".contains($0) } ?? true
                    if separate, !target.contains("[["), ChatRows.relativeFile(target) != nil {
                        append(&out, String(before), run.style, nil)
                        append(&out, (target as NSString).lastPathComponent, run.style, nil, target)
                    } else {
                        append(&out, String(rest[..<end.upperBound]), run.style, nil)
                    }
                    rest = rest[end.upperBound...]
                }
                append(&out, String(rest), run.style, nil)
            } else {
                append(&out, run.text, run.style, run.link, run.fileReference)
            }
        }
        return out
    }

    private static func codeText(_ runs: [MarkdownRun]) -> String {
        var text = runs.map(\.text).joined()
        if text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    private static func buildTable(_ runs: [MarkdownRun]) -> ChatTextBlock {
        let columns = runs.first?.columns ?? 0
        var header: [[InlineRun]] = Array(repeating: [], count: columns)
        var rowOrder: [Int] = []
        var rows: [Int: [[InlineRun]]] = [:]
        for run in runs {
            guard run.columnIndex >= 0, run.columnIndex < columns else { continue }
            if run.isHeaderCell {
                append(&header[run.columnIndex], run.text, run.style, run.link, run.fileReference)
            } else {
                if rows[run.rowIndex] == nil {
                    rows[run.rowIndex] = Array(repeating: [], count: columns)
                    rowOrder.append(run.rowIndex)
                }
                var row = rows[run.rowIndex] ?? []
                append(&row[run.columnIndex], run.text, run.style, run.link, run.fileReference)
                rows[run.rowIndex] = row
            }
        }
        return .table(header: header, rows: rowOrder.sorted().map { rows[$0] ?? [] })
    }

    private static func append(_ runs: inout [InlineRun], _ text: String, _ style: InlineStyle, _ link: String?, _ file: String? = nil) {
        guard !text.isEmpty else { return }
        let bytes = file.map { Data($0.utf8) }
        if var last = runs.last, last.style == style, last.link == link, last.fileBytes == bytes {
            last.text += text
            runs[runs.count - 1] = last
        } else {
            var run = InlineRun(text, style: style, link: link)
            run.fileBytes = bytes
            runs.append(run)
        }
    }

    private static func inlineStyle(_ inline: InlinePresentationIntent?) -> InlineStyle {
        guard let inline else { return [] }
        var style: InlineStyle = []
        if inline.contains(.stronglyEmphasized) { style.insert(.bold) }
        if inline.contains(.emphasized) { style.insert(.italic) }
        if inline.contains(.code) { style.insert(.code) }
        if inline.contains(.strikethrough) { style.insert(.strike) }
        return style
    }

    private static func linkTarget(_ link: URL?, imageURL: URL?) -> String? {
        guard let url = link ?? imageURL else { return nil }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" else { return nil }
        return url.absoluteString
    }

    private static func trimTrailingLineEnds(_ text: String) -> String {
        var text = text
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }
}

// MARK: - Models

/// One run of a parsed markdown text, with the decision that its
/// `presentationIntent` gives. `key` is the identity of the component that
/// decides the block; runs that follow each other with the same key are one
/// block.
private struct MarkdownRun {
    var key: Int
    var decision: MarkdownDecision
    var paragraphID: Int
    var text: String
    var style: InlineStyle
    var link: String?
    var fileReference: String?
    var literalBrackets = false
    var columns: Int
    var isHeaderCell: Bool
    var rowIndex: Int
    var columnIndex: Int
}

private enum MarkdownDecision: Equatable {
    case paragraph
    case heading(level: Int)
    case listItem(ordinal: Int?, depth: Int)
    case quote
    case code(language: String)
    case rule
    case table
}

/// A choice of a picker of the composer.
public struct AgentChoice: Equatable, Sendable, Identifiable {
    /// What the host gets: `Chat.model` or `Chat.effort`. Empty: the default.
    public var id: String
    /// What the picker shows.
    public var name: String
    /// A second line for the menu. Empty: none.
    public var note: String

    public init(id: String, name: String, note: String) {
        self.id = id
        self.name = name
        self.note = note
    }
}
