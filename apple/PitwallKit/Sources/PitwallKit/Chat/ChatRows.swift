import Foundation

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
    public var id: String { notBuilt("A18") }

    /// The `gapAbove` of the value that the case holds.
    public var gapAbove: ChatGap { notBuilt("A18") }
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

    public init(id: String, gapAbove: ChatGap, time: String, blocks: [ChatTextBlock], attachments: [AttachmentChip], restorePoint: UInt32?) {
        self.id = id
        self.gapAbove = gapAbove
        self.time = time
        self.blocks = blocks
        self.attachments = attachments
        self.restorePoint = restorePoint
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

    public init(id: String, gapAbove: ChatGap, requestID: String, itemID: String, summary: ApprovalSummary, isFirst: Bool) {
        self.id = id
        self.gapAbove = gapAbove
        self.requestID = requestID
        self.itemID = itemID
        self.summary = summary
        self.isFirst = isFirst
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

    public init(title: String, box: String, boxIsCommand: Bool, body: String? = nil, detail: String? = nil, hasHiddenSpace: Bool = false, inputCut: Bool = false) {
        self.title = title
        self.box = box
        self.boxIsCommand = boxIsCommand
        self.body = body
        self.detail = detail
        self.hasHiddenSpace = hasHiddenSpace
        self.inputCut = inputCut
    }
}

/// The line at the end of a turn: "Opus 5.5  2:15 PM  48s".
public struct TurnEndRow: Equatable, Sendable, Identifiable {
    /// The ID of the entry: `turn-<turn_id>`.
    public var id: String
    public var gapAbove: ChatGap
    /// `AgentModels.name` of the model of the last `assistantText` item
    /// with the `turnID` of this entry that has a model. With none: of the
    /// model of the first entry of `usage` of the turn. With none: empty.
    public var model: String
    /// The time of the entry (`tsMs`), as `ChatRows.time` gives it.
    public var time: String
    /// `ChatRows.duration` of `duration_ms`. Empty when the turn has none.
    public var duration: String
    /// `completed`: `nil`. `interrupted`: "Stopped". `maxTurns`: "Stopped
    /// at the turn limit". `failed`: "Failed: <error_message>", and
    /// "Failed" when the message is empty. Every other value: `nil`.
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
    public var level: PWNoticeLevel
    /// The text of the notice. For a message that the agent made: its text
    /// blocks, joined with a line end.
    public var text: String

    public init(id: String, gapAbove: ChatGap, level: PWNoticeLevel, text: String) {
        self.id = id
        self.gapAbove = gapAbove
        self.level = level
        self.text = text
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

/// The agent works and shows nothing yet.
public struct WorkingRow: Equatable, Sendable, Identifiable {
    /// Always "working".
    public var id: String
    public var gapAbove: ChatGap
    /// "Starting Claude" in the state `starting`, "Working" in the state `running`.
    public var text: String

    public init(id: String, gapAbove: ChatGap, text: String) {
        self.id = id
        self.gapAbove = gapAbove
        self.text = text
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

    public init(id: String, text: String, attachments: Int, sending: Bool, cut: Bool) {
        self.id = id
        self.text = text
        self.attachments = attachments
        self.sending = sending
        self.cut = cut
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
    /// - An item of the kind `reasoning`: one `.reasoning` row.
    /// - An item of the kind `toolCall`: when an entry of `state.approvals`
    ///   has its `itemID`, one `.approval` row for that approval. Else one
    ///   line of a `.tools` row.
    /// - An item of any other kind: no row.
    /// - A notice: one `.notice` row.
    /// - A checkpoint with `restored` true: one `.restored` row. Any other
    ///   checkpoint: no row.
    /// - A turn whose `completed` is set: one `.turnEnd` row. Else no row.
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
    ///   `.reasoning` row with `isStreaming` true.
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
        notBuilt("A18")
    }

    /// The prompts that wait, in the order of `state.queue`.
    public static func queue(_ state: ChatState) -> [ChatQueueRow] {
        notBuilt("A18")
    }

    /// A time of the host clock, in milliseconds since 1970, as the chat
    /// shows it: the format `h:mm a` of a `DateFormatter` with this time
    /// zone and this locale. "2:21 PM".
    public static func time(_ tsMs: UInt64, timeZone: TimeZone, locale: Locale) -> String {
        notBuilt("A18")
    }

    /// How long a turn took. `s` is the whole seconds of `ms` (rounded
    /// down). Below one minute: "<s>s" ("48s", "0s"). Below one hour:
    /// "<m>m <s>s" ("2m 5s", "2m 0s"). Else "<h>h <m>m" ("1h 2m").
    public static func duration(_ ms: UInt64) -> String {
        notBuilt("A18")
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
        notBuilt("A18")
    }
}

// MARK: - Models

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

/// The models and the efforts of Claude, by name. These are data of the
/// app, not limits of the protocol, so they are here and not in `Limits`.
public enum AgentModels {
    /// The choices of the model picker for the agent `claude`, in order.
    /// An alias lets the agent pick its newest model of that family.
    public static let models: [AgentChoice] = [
        AgentChoice(id: "", name: "Default", note: "The model of your Claude settings"),
        AgentChoice(id: "fable", name: "Fable 5.2", note: "For the hardest work"),
        AgentChoice(id: "opus", name: "Opus 5.5", note: "Deep work"),
        AgentChoice(id: "sonnet", name: "Sonnet 5.5", note: "Everyday work"),
        AgentChoice(id: "haiku", name: "Haiku 5.5", note: "Fast and light"),
    ]

    /// The choices of the effort picker, in order: the values of `claude --effort`.
    public static let efforts: [AgentChoice] = [
        AgentChoice(id: "", name: "Default", note: ""),
        AgentChoice(id: "low", name: "Low", note: ""),
        AgentChoice(id: "medium", name: "Medium", note: ""),
        AgentChoice(id: "high", name: "High", note: ""),
        AgentChoice(id: "xhigh", name: "Extra high", note: ""),
        AgentChoice(id: "max", name: "Max", note: ""),
    ]

    /// The name of a model for the owner. The first of these that fits:
    /// 1. An `id` of `models` (the empty text too): the name of that choice.
    /// 2. The form `claude-<family>-<major>`, `claude-<family>-<major>-<minor>`,
    ///    or one of the two with `-<date>` at its end. The parts are what
    ///    is between the "-". The family is only letters. Major and minor
    ///    are 1 or 2 digits each. The date is 8 digits. It gives the family
    ///    with its first letter in upper case, a space, and
    ///    "<major>.<minor>" or "<major>": `claude-opus-5-5` "Opus 5.5",
    ///    `claude-haiku-4-5-20251001` "Haiku 4.5", `claude-sonnet-4-20250514`
    ///    "Sonnet 4".
    /// 3. Any other text: as it is.
    public static func name(_ modelID: String) -> String {
        notBuilt("A18")
    }

    /// The name of an effort for the owner: the name of the choice of
    /// `efforts` with this `id` (the empty text too). Any other text: as it is.
    public static func effortName(_ effort: String) -> String {
        notBuilt("A18")
    }
}
