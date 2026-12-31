import AppKit
import BastionKit
import struct SwiftUI.EmptyView

// Card A21. The composer: the box under the chat where the owner writes,
// with the prompts that wait above it. Every size, font and color is in
// `Theme.Chat` and `Theme.Color`. CONTRACTS-3.md sections 7.2, 7.4 and 15.

private typealias Look = Theme.Chat

/// A file that the owner added to the prompt he writes.
public struct ComposerAttachment: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// On its way to the host. The value is from 0 to 1.
        case uploading(Double)
        /// On the host, at this path of the workspace.
        case ready(path: String)
        /// The upload failed. The text says why.
        case failed(String)
    }

    public var id: String
    /// The name of the file, for example "Screen Shot.png".
    public var name: String
    public var bytes: UInt64
    public var isImage: Bool
    public var state: State
    private(set) var dataDisclosure: String?
    private(set) var dataSymbol: String?
    private(set) var dataMediaType: String?

    var dataDescription: String? {
        dataDisclosure.map { "Database · \(name). \($0)" }
    }

    init(id: String, database file: DataAgentFile) {
        self.init(id: id, name: file.label, bytes: UInt64(file.text.utf8.count), isImage: false, state: .uploading(0))
        dataDisclosure = file.disclosure
        dataMediaType = file.mediaType
        dataSymbol = switch file.label {
        case "Redis key": "key"
        case "JSON shape": "curlybraces"
        default: "tablecells"
        }
    }

    public init(id: String, name: String, bytes: UInt64, isImage: Bool, state: State) {
        self.id = id
        self.name = name
        self.bytes = bytes
        self.isImage = isImage
        self.state = state
    }
}

/// What the composer shows. Its owner (card A23) makes it from the chat.
public struct ComposerModel: Equatable, Sendable {
    /// These choices start fresh conversations and never switch an existing agent.
    public var newChatModels: [NewChatModel] = []
    /// The text of the box, as the owner of the view knows it. See
    /// `ComposerView.model` for when the view takes it.
    public var draft = ""
    /// `Chat.model`. Empty: the default.
    public var modelID = ""
    /// `Chat.effort`. Empty: the default.
    public var effort = ""
    /// Card A36a. `Chat.account`: the name of the account of the chat.
    public var account = ""
    /// Card A36a. The accounts that the chat can run under
    /// (`ChatAccounts.names`). With fewer than two the account picker is
    /// not shown.
    public var accounts: [String] = []
    /// Card A37. The name of the agent of the chat, for the agent chip
    /// (`AgentChoices.name(of:in:)`). Empty: no chip, as in part 3. Card
    /// A39 also names the agent with it in the menu of the model picker.
    public var agentName = ""
    /// Card A39. `Chat.capabilities`. `nil`: a chat of a host of an older
    /// part, Claude Code's. The controls follow "The pickers by capability".
    public var capabilities: [String]?
    /// Card A39. What the model picker knows of `list_models`. `nil`: not
    /// asked yet.
    public var modelList: ModelPickerState?
    public var attachments: [ComposerAttachment] = []
    /// The prompts that wait, from `ChatRows.queue`.
    public var queue: [ChatQueueRow] = []
    /// The machine of the chat, for "Runs on <hostName>". Empty: that part
    /// is not shown.
    public var hostName = ""
    /// "#rrggbb", the color of the machine. Any other text: `Theme.Color.mute`.
    public var hostColorHex = ""
    /// A turn of the chat runs.
    public var isRunning = false
    /// Card A1701. The workspace of the chat is not ready yet: what its
    /// setup does now (`WorkspaceList.stepText`). `nil`: it is ready.
    public var workspaceStep: String?
    /// Card A1701. `ChatState.sessionState` of the chat: with it, a prompt
    /// of the queue says what it waits for (`QueueReason`). `nil`: not
    /// given; a prompt says "Queued", or "Sends when this turn ends" while
    /// `isRunning`.
    public var sessionState: BNSessionState?
    /// False: the owner cannot write or send (the host is not connected).
    public var isEnabled = true
    /// Shown in the box while it has no text.
    public var placeholder = "Ask for a change, @ for files, / for skills"
    /// Part 28. The mic of this chat while it listens: the row is the
    /// dictation bar. `nil`: the normal row.
    public var dictation: ComposerDictation?
    /// Part 28. Why the last dictation of this chat ended before its
    /// words came, as a line under the text. `nil`: none.
    public var dictationError: String?

    public init() {}

    /// What the model picker shows: the name of `modelID` in the list of
    /// `modelList` when it is `.loaded`, else as `ModelChoices.name` gives it.
    public var modelLabel: String {
        var loaded: BNModelList?
        if case .loaded(let list)? = modelList { loaded = list }
        return ModelChoices.label(modelID: modelID, list: loaded)
    }
    /// What the effort picker shows.
    public var effortLabel: String { ModelChoices.effortName(effort) }
}

/// Part 28 (CONTRACTS-28.md 4.2). A dictation into the composer, as its
/// owner gives it from `Dictation`.
public struct ComposerDictation: Equatable, Sendable {
    /// ✓ was pressed: the mic stopped and the last words are on their way.
    public var isFinishing: Bool
    /// The tap: the time counts from it.
    public var startedAt: Date
    /// The level of the mic now, from 0 to 1.
    public var level: Float

    public init(isFinishing: Bool = false, startedAt: Date, level: Float = 0) {
        self.isFinishing = isFinishing
        self.startedAt = startedAt
        self.level = level
    }
}

/// One thing of a paste that is not text.
public enum PastedItem: Equatable, Sendable {
    /// A file, as Finder copies it.
    case file(URL)
    /// A picture, as a screenshot copies it: its bytes, and their media
    /// type ("image/png").
    case image(Data, mediaType: String)
}

/// What the owner did in the composer.
public enum ComposerAction: Equatable, Sendable {
    case newChatModel(NewChatModel)
    case newChatMenuOpened
    /// The text of the box changed by the hand of the owner. The whole new text.
    case draftChanged(String)
    /// Send a prompt with this text (without the white space and the line
    /// ends at its two ends) and the attachments that are ready.
    case send(String)
    /// Card A318. As `send`, into the turn that runs: `send_prompt` with
    /// `steer` true (CONTRACTS-3.md 18.8 rule 2).
    case steer(String)
    /// Stop the turn that runs.
    case stop
    /// A choice of the model picker: an `id` of `ModelChoices.models`, or
    /// the name that the owner typed in the popover "Another model…"
    /// (card A39).
    case pickModel(String)
    /// A choice of the effort picker: an `id` of `ModelChoices.efforts` (card A39).
    case pickEffort(String)
    /// Card A39. The model picker opens: for a chat whose agent lists its
    /// models, its owner sets `modelList` to `.loading` and asks `list_models`.
    case modelMenuOpened
    /// Card A39. "Try again" of a model list that failed.
    case retryModels
    /// Card A36a. A choice of the account picker: the name of an account.
    /// The owner of the view shows the confirmation (`AccountChangeSheet`)
    /// before it changes anything.
    case pickAccount(String)
    /// The attach button: the owner of the view opens a file picker.
    case attach
    /// A paste of files or pictures.
    case paste([PastedItem])
    /// The "x" of an attachment (its `id`).
    case removeAttachment(String)
    /// The "x" of a prompt that waits (its `id`).
    case cancelQueued(String)
    /// Card A318. The Steer button of a prompt that waits (its `id`):
    /// `steer_prompt` (CONTRACTS-3.md 18.8 rule 3).
    case steerQueued(String)
    /// The microphone. Part 28: the owner of the view makes the text view
    /// the first responder and starts a dictation of Bastion into this
    /// chat (no more the dictation of macOS).
    case dictate
    /// Part 28. ✓ of the dictation bar, Send or Return while it listens:
    /// the mic stops and the last words come.
    case dictateDone
    /// Part 28. ✕ of the dictation bar, or Escape: the text goes back to
    /// what it was at the tap.
    case dictateCancel
}

/// The identifiers of the views of the composer: `view.identifier?.rawValue`.
public enum ComposerID {
    /// The box: the view with the border.
    public static let box = "composer.box"
    /// The `NSTextView` that the owner writes in.
    public static let text = "composer.text"
    /// The label of the placeholder.
    public static let placeholder = "composer.placeholder"
    /// The model picker and the effort picker.
    public static let model = "composer.model"
    public static let effort = "composer.effort"
    /// Card A36a. The account picker.
    public static let account = "composer.account"
    /// Card A39. The field of the popover that "Another model…" opens: an
    /// `NSTextField` in the view of `NSPopover.contentViewController`.
    public static let modelField = "composer.modelField"
    /// Card A39. The spinner of the menu of the model picker while the
    /// list is on its way: an `NSProgressIndicator`, in the `view` of an item.
    public static let modelSpinner = "composer.modelSpinner"
    /// Card A39. The `representedObject` of "Try again" in that menu.
    public static let retryModels = "composer.retryModels"
    public static let attach = "composer.attach"
    static let tools = "composer.tools"
    public static let dictate = "composer.dictate"
    /// Part 28. The dictation bar: ✕, the level of the mic, the time since
    /// the tap, ✓; after ✓ the spinner and "Transcribing…"; and the line
    /// under the text of a dictation that ended early.
    public static let dictateCancel = "composer.dictateCancel"
    public static let dictateLevel = "composer.dictateLevel"
    public static let dictateTime = "composer.dictateTime"
    public static let dictateDone = "composer.dictateDone"
    public static let dictateSpinner = "composer.dictateSpinner"
    public static let dictateStatus = "composer.dictateStatus"
    public static let dictateError = "composer.dictateError"
    public static let send = "composer.send"
    public static let stop = "composer.stop"
    /// The label "Runs on <machine>".
    public static let host = "composer.host"
    /// The chip of an attachment, and its "x".
    public static func attachment(_ id: String) -> String { "composer.attachment.\(id)" }
    public static func removeAttachment(_ id: String) -> String { "composer.removeAttachment.\(id)" }
    /// The row of a prompt that waits, and its "x".
    public static func queueRow(_ id: String) -> String { "composer.queueRow.\(id)" }
    /// Card A912. The open menu of a picker in the web's look, and its
    /// item at `index` (the index of the item in the picker's `menu`).
    public static let menu = "composer.menu"
    public static func menuItem(_ index: Int) -> String { "composer.menuItem.\(index)" }
    public static func cancelQueued(_ id: String) -> String { "composer.cancelQueued.\(id)" }
    /// Card A318. The Steer button of a prompt that waits.
    public static func steerQueued(_ id: String) -> String { "composer.steerQueued.\(id)" }
}

/// The composer.
///
/// The view draws nothing behind itself outside the box and the rows of
/// the queue: the window shows through.
///
/// The view is "dumb" except for its text: the text that the owner types
/// is the one state that it keeps. Every click sends an action through
/// `onAction` and changes nothing else. Every button is an `NSControl`:
/// `performClick(nil)` clicks it, and `isEnabled` says if it can be
/// clicked. The view lays out with no window on the screen.
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **The layout**, from the bottom of the view: `composerBottomPadding`,
/// the box, and above the box the rows of `model.queue`. The box and the
/// rows have the same width and are centered: the width of the view minus
/// 2 times `composerSidePadding`, at most `composerMaxWidth`.
///
/// **The box** has the identifier `ComposerID.box`: `surface` behind,
/// corners of `composerRadius`, and a border of 1 in `lineStrong`, or in
/// `composerFocusBorder` while the text view is the first responder. Inside
/// it, from the top:
/// 1. `composerPaddingTop`.
/// 2. With attachments: the chips, in one row from `composerPaddingX`,
///    `chipGap` apart, then `chipsSpace`. Chips that do not fit scroll
///    sideways, with no scroller shown. A chip has the identifier
///    `ComposerID.attachment(id)`: `chipHeight` high, corners of
///    `chipRadius`, `raised` behind, `chipPaddingX` at each side, and from
///    the left, `chipInnerGap` apart: an SF Symbol of `chipIcon` in `soft`
///    (`photo` when `isImage`, else `doc`); the name
///    (`Theme.Font.ui(chipNameSize)`, `body`, at most `chipNameMaxWidth`
///    wide, cut with "…"); a second text in `Theme.Font.ui(chipMetaSize)`;
///    and a button with the SF Symbol `xmark` in `mute`, the identifier
///    `ComposerID.removeAttachment(id)`, which sends `.removeAttachment(id)`.
///    The second text: `.ready`: the size of the file, from
///    `ByteCountFormatter.string(fromByteCount:countStyle:)` with `.file`,
///    in `mute`. `.uploading(p)`: the whole percent, "40%", in `mute`.
///    `.failed(text)`: the text, in `del`.
/// 3. The text: an `NSTextView` with the identifier `ComposerID.text`, in a
///    scroll view with no scroller shown, `composerPaddingX` from each side
///    of the box. Rich text is off: it holds plain text only.
///    `Theme.Font.ui(composerTextSize)`, in `text`, with the line height
///    `composerLineHeight`, no background, a line fragment padding of 0. It
///    is as high as its lines, at least `composerMinLines` and at most
///    `composerMaxLines` of them, then it scrolls. While it has no text, a
///    label with the identifier `ComposerID.placeholder` shows
///    `model.placeholder` at the place of the first line, in the same font,
///    in `composerPlaceholder`. With text the label is hidden. The text view
///    is editable when `model.isEnabled`. Card A318: while the box can steer
///    (`model.isRunning` and `ChatCapabilities.canSteer`), a default
///    placeholder reads `steerPlaceholder` or `queuePlaceholder`, by
///    "While the agent works" of the Chat page; it follows a change of that
///    setting at once. The label is never wider than the text.
/// 4. `controlRowTop`, the row of controls (`controlRowHeight` high, each
///    control centered in it, `controlRowPaddingX` from each side of the
///    box), `controlRowBottom`. From the left, `controlGap` apart:
///    - The model picker (`ComposerID.model`): a pill `pillHeight` high
///      with `pillPaddingX` at each side, the text `model.modelLabel` in
///      `Theme.Font.ui(controlSize, .medium)`, `text`, then `pillGap` and
///      the SF Symbol `chevron.down` of `pillChevron` in `mute`.
///    - The effort picker (`ComposerID.effort`): the same, with
///      `model.effortLabel` in the regular weight, in `soft`.
///    - The attach button (`ComposerID.attach`): round, `attachButton`
///      wide, the SF Symbol `paperclip` of `attachIcon` in `mute`. It sends
///      `.attach`.
///    - When the active chat has a verified Tools destination, its button
///      follows Attach with the same size and spacing.
///
///    From the right: the send button or the stop button; `controlGap`; the
///    dictation button (`ComposerID.dictate`: round, `micButton` wide, the
///    SF Symbol `mic` of `micIcon` in `mute`; it sends `.dictate`);
///    `micLeft`; and, when `model.hostName` is not empty, the label
///    `ComposerID.host` with the text "Runs on <hostName>" in
///    `Theme.Font.ui(runsOnSize)`, `mute`, with no dot (the web's, 729).
///
///    While the pointer is over a pill or a round button of the row,
///    `Theme.Color.hoverWash` is behind it. With `model.isEnabled` false,
///    no control of the row is enabled.
///
///    **A row that is too narrow (card A42).** The model pill is at most
///    `modelPillMaxWidth` wide; a longer text is cut at its end with "…",
///    and the whole text is the tooltip of the pill. When the two sides of
///    the row still do not fit with `controlGap` between them, the controls
///    go in this order: "Runs on <hostName>", the account, Tools, dictate,
///    attach, the effort; then the model pill gets narrower, down to "…".
///    Send always stays, no other control is cut, and no two controls of
///    the row overlap.
///
/// **The pickers.** Each is an `NSPopUpButton`, or a button with a `menu`
/// that it opens. Beside what AppKit adds, the menu has one item for each
/// choice (below), in order: its title is the name of the choice, its `representedObject` is the `id` of
/// the choice (a `String`), and its `state` is `.on` for the choice whose
/// `id` is `model.modelID` (or `model.effort`). Each item has its own
/// `target` and `action`, so `menu.performActionForItem(at:)` picks it as a
/// click does. On macOS 14.4 and newer the
/// `subtitle` of an item is the note of the choice, when it has one. A
/// choice sends `.pickModel(id)` or `.pickEffort(id)`. The view shows the
/// new choice only when its owner sets a new `model`.
///
/// **The account picker (card A36a).** When `model.accounts` has two or
/// more names, a third pill stands after the effort picker and before the
/// attach button, `controlGap` apart (`ComposerID.account`): the same
/// pill as the effort picker (regular weight, `soft`), with the text
/// `ChatAccounts.label(model.account)`. Its menu has one item for each
/// name of `model.accounts`, in order: its title is
/// `ChatAccounts.label(name)`, its `representedObject` the name, its
/// `state` `.on` for `model.account`, and its own `target` and `action`.
/// A choice of another account sends `.pickAccount(name)`; the choice of
/// the account that the chat has sends nothing. The view shows the new
/// account only when its owner sets a new `model`. With fewer than two
/// names the pill is not in the view. With `model.isEnabled` false it is
/// not enabled.
///
/// **The agent (card A37).** The row has no agent chip (the web's, card
/// A912): the agent heads the menu of the model picker.
///
/// **The pickers by capability (card A39).** The model picker, the effort
/// picker and the account picker, in this order (CONTRACTS-5.md 18.2). Let
/// `c` be `ChatCapabilities(model.capabilities)`; with no capabilities (a
/// chat of a host of an older part, always Claude Code's) `c` has
/// `effort` and `account`. The app has no list of models of its own: every
/// list is the host's (`list_models`, 25 Nov 2026).
/// - **The model picker** (`ComposerID.model`) is always shown.
///   - The text of the pill is `model.modelLabel`: `ModelChoices.label(modelID:list:)`
///     with the list of `model.modelList` when it is `.loaded`, else `nil`.
///     The menu has a delegate: when it opens (`menuWillOpen(_:)`) the view
///     sends `.modelMenuOpened`. Its items, by `model.modelList`:
///     - `nil` or `.loading`: one item that is not enabled, whose `view` is
///       a row `pillHeight` high and `modelMenuWidth` wide with, from
///       `pillPaddingX`, a spinner (`ComposerID.modelSpinner`, an
///       `NSProgressIndicator` of the spinning style that runs, of
///       `modelSpinnerSize`) and, `pillGap` after it, "Asking <agentName>
///       for its models…" in `Theme.Font.ui(controlSize)`, `mute` (an
///       empty `agentName` reads "the agent").
///     - With `ModelChoices.problem(_:agentName:)` not `nil`: one item that
///       is not enabled, with the problem as its `attributedTitle` in
///       `Theme.Font.ui(controlSize)`, `del`; then "Try again", whose
///       `representedObject` is `ComposerID.retryModels`, which sends
///       `.retryModels`.
///     - Else one item for each choice of `ModelChoices.models(list,
///       current: model.modelID)`, as the items above are: the title is
///       the name, the `representedObject` the `id`, the `state` `.on` for
///       the `id` that is `model.modelID`, the `subtitle` the note on macOS
///       14.4 and newer. A pick sends `.pickModel(id)`.
///
///     Then, in every state, a separator and a last item "Another model…"
///     (`Theme.Font.ui(controlSize)` as the other items: no attributed
///     title; no `representedObject`; it is always there). It is not a
///     field in the menu: a text field in an open menu does not take keys
///     reliably. Choosing it opens an `NSPopover` (behavior `.transient`)
///     that is anchored at the place of the model pill (in the composer, so
///     that a new `model` does not close it), `modelMenuWidth` wide, with, at
///     `pillPaddingX` from the edges and `pillGap` apart: a field that can
///     be edited (`ComposerID.modelField`, `Theme.Sheet.fieldHeight` high,
///     the placeholder "Another model, by its name", the font
///     `Theme.Font.ui(controlSize)`) that is the first responder as soon as
///     the popover is shown, and a button "Use" (`Theme.Sheet.buttonHeight`
///     high, `text` behind, its title in `bg`, `Theme.Sheet.buttonSize`
///     medium; the key Return). The action of the field (Return) and "Use"
///     send `.pickModel(text)` with the text without the white space at its
///     two ends, when that is not empty, empty the field and close the
///     popover. Escape closes it and sends nothing. So a model can always
///     be named.
///
///     The menu is one `NSMenu` for the life of the view. When `modelList`
///     changes, only the items of the models (the waiting row, the problem
///     and "Try again", or the choices) are made again, in place, so that
///     a list that comes while the menu is open shows in the open menu; the
///     separator and "Another model…" stay.
/// - **The effort picker** (`ComposerID.effort`) is shown only with
///   `c.hasEffort`. Its text is `ModelChoices.effortName(model.effort)`.
///   Its items, as above (title, `representedObject`, `state`,
///   `subtitle`), are `ModelChoices.efforts(_:current:)` with
///   `model.effort` and the `efforts` of `model.modelList` when it is
///   `.loaded`, else none. A pick sends `.pickEffort(id)`.
/// - **The account picker** (`ComposerID.account`): with
///   `c.accountIsMenu`, as card A36a above (a menu with two names or more,
///   no pill with fewer). Without it, nothing (the web's row, card A912).
/// - **The attachments**: without `c.sendsPictures`, the chip of an
///   attachment with `isImage` in the state `.ready` reads "<size> · sent
///   as a file path" as its second text, in `mute`, where part 3 reads the
///   size alone. The paperclip, a paste and a drop work for every chat.
///
/// With `model.isEnabled` false no picker is enabled, as above. A new
/// `model` never sends an action.
///
/// **Send and stop.** One round button of `sendButton` is at that place:
/// - The stop button (`ComposerID.stop`) while `model.isRunning` is true
///   and the box is empty: its text has only white space and it has no
///   attachment. `Theme.Color.text` behind, the SF Symbol `stop.fill` of
///   `sendIcon` in `bg`. It sends `.stop`.
/// - Else the send button (`ComposerID.send`), with the SF Symbol `arrow.up`
///   of `sendIcon`. It is enabled when "send is on": `model.isEnabled`, and
///   no attachment is `.uploading` or `.failed`, and the text has more than
///   white space or an attachment is `.ready`. Enabled: `Theme.Color.text`
///   behind and the arrow in `bg`. Not enabled: `raised` behind and the
///   arrow in `mute`.
///
/// The one that is not shown is hidden or not in the view. A click on the
/// send button, and Return (see `handleKey`), send: first `.send(text)`
/// with the text without the white space and the line ends at its two
/// ends, then the box is made empty and `.draftChanged("")` is sent. With
/// text in the box while a turn runs, the button sends: the host puts the
/// prompt in the queue. Card A318: while the box can steer, the button and
/// the key send `.steer(text)` in place of `.send(text)` when "While the
/// agent works" is "Steer"; ⌥ with the key does the other one (see
/// `handleKey`). A text of more than `Limits.promptTextMaxBytes`
/// UTF-8 bytes stays in the box after `.send`: the host refuses it, so the
/// owner of the view does not send it and says why.
///
/// **The mic (part 28, CONTRACTS-28.md 4.2).** While `model.dictation` is
/// set, the row is the dictation bar: no picker, no attach, no "Runs on",
/// no mic. From the left: ✕ (`ComposerID.dictateCancel`, as attach, the SF
/// Symbol `xmark`; it sends `.dictateCancel`); the level of the mic
/// (`ComposerID.dictateLevel`, bars that come in at the right, one each
/// `dictationStep`); the time since the tap (`ComposerID.dictateTime`,
/// "0:12", at each whole second of `now`); and in the place of send ✓
/// (`ComposerID.dictateDone`, as send that is on, the SF Symbol
/// `checkmark`; it sends `.dictateDone`). The level gives way first, then
/// the time: ✕ and ✓ always stay. With `isFinishing` the level and the
/// time give their place to a spinner (`ComposerID.dictateSpinner`) and
/// "Transcribing…" (`ComposerID.dictateStatus`, cut with "…"), and ✓ is
/// not enabled. While it listens Return (as it sends) is ✓ and Escape is
/// ✕, and an empty box reads "Listening…". The owner can type meanwhile.
/// With `model.dictationError` and no dictation, the line
/// `ComposerID.dictateError` is under the text, in `del`.
///
/// **The text of the owner.** Every change of the text by the owner (a
/// key, a paste of text, a cut, dictation) sends `.draftChanged` with the
/// whole new text. A change by a new `model` sends nothing.
///
/// **A paste** into the text view (`paste(_:)` of the text view, which is a
/// subclass that overrides it) reads `pasteboard`, in this order:
/// 1. File URLs (`readObjects(forClasses: [NSURL.self], options:
///    [.urlReadingFileURLsOnly: true])`): `.paste` with one `.file` for each.
/// 2. Data of the type `.png`: `.paste([.image(data, mediaType: "image/png")])`
///    with the data as it is.
/// 3. Data of the type `.tiff`: the same, with the picture written again as
///    PNG (`NSBitmapImageRep`).
/// 4. A string: it is put in the text at the selection, as typed text.
///
/// In the cases 1 to 3 the text does not change. With `model.isEnabled`
/// false a paste does nothing.
///
/// **The queue.** One row for each entry of `model.queue`, in order, the
/// first at the top, `queueGap` apart, and `queueBottom` between the last
/// one and the box. A row has the identifier `ComposerID.queueRow(id)`:
/// `queueRowHeight` high, corners of `queueRowRadius`, `surface` behind, a
/// border of 1 in `line`, `queueRowPaddingX` at each side, and from the
/// left, `queueRowInnerGap` apart: why the prompt waits (card A1701,
/// `QueueReason`), or "Sending" when `sending` (`Theme.Font.ui(queueLabelSize)`,
/// `mute`; as wide as its words, else the room that the prompt's text
/// leaves but at least half of the room, cut with "…"); the text of the
/// prompt on one line (`Theme.Font.ui(queueTextSize)`, `body`, cut with "…"
/// when it does not fit; with no text and `attachments` above 0: "1 file",
/// "<n> files"); and at the right end a button with the SF Symbol `xmark`
/// of `queueCancelIcon` in `mute`, the identifier
/// `ComposerID.cancelQueued(id)`, which sends `.cancelQueued(id)`. That
/// button is not enabled while the row is `sending`: the host does not
/// have the prompt yet. Card A318: while the box can steer, a row that is
/// not `sending` also has, just left of the "x", the same button with the
/// SF Symbol `arrow.up.to.line`, the identifier `ComposerID.steerQueued(id)`
/// and the tooltip "Send into the turn that runs", which sends
/// `.steerQueued(id)`.
@MainActor
public final class ComposerView: NSView {
    /// What the view shows. A new value never sends an action.
    ///
    /// The text of the box is replaced by `model.draft` only when the draft
    /// of the new value is not the draft of the value before, and is not
    /// the text of the box. So an owner that only changes `isRunning` does
    /// not touch what is typed, and a switch to another chat shows the
    /// draft of that chat.
    public var model: ComposerModel {
        get { storedModel }
        set {
            // The chat sets it at each keystroke: an equal value makes nothing again.
            guard newValue != storedModel else { return }
            let previous = storedModel
            storedModel = newValue
            // Part 28: the level of the mic changes ten times a second; it moves the bars alone.
            var levelAlone = newValue
            levelAlone.dictation?.level = previous.dictation?.level ?? 0
            if levelAlone == previous, let level = newValue.dictation?.level {
                levelMeter?.level = level
                return
            }
            if newValue.draft != previous.draft, newValue.draft != textView.string {
                setText(newValue.draft)
            }
            render()
        }
    }

    // A button AppKit still tracks must not send or attach in the next chat.
    func retireAttachmentControls() {
        closeSlash()
        closeWebMenu()
        storedModel.attachments = []
        buildChips()
        if storedModel.dictation != nil {
            builtRow = nil
            buildControls()
            return
        }
        // The pickers depend on rowInput. Only the actions belong to this visit.
        toolsTarget = nil
        openTools = nil
        for case let button as RoundButton in controlViews {
            button.action = nil
            button.removeFromSuperview()
        }
        controlViews.removeAll { $0 is RoundButton }
        buildButtons()
        builtSend = nil
        buildSendOrStop()
        needsLayout = true
    }

    var slashChoices: (@MainActor (String) -> ComposerSlash.Target?)?
    var onSlash: (@MainActor (ComposerSlash, ComposerSlash.Target, String) -> Void)?
    private(set) var slashMenu: ComposerMenuView?
    private var slashTarget: ComposerSlash.Target?

    var canPickSlashModel: Bool {
        guard let modelPill else { return false }
        return !modelPill.isHidden && modelPill.isEnabled && modelPill.menu != nil
    }

    func showSlashModels() {
        if let modelPill, canPickSlashModel { toggleWebMenu(from: modelPill) }
    }

    func replaceSlash(_ command: String, with draft: String) {
        guard textView.string.utf8.elementsEqual(command.utf8), canShowSlash else { return }
        textView.insertText(draft, replacementRange: NSRange(location: 0, length: command.utf16.count))
    }

    private var acceptsEditingKey: Bool {
        window?.firstResponder === textView && textView.isEditable && !textView.hasMarkedText()
            && !isHiddenOrHasHiddenAncestor && webMenu == nil && !isRendering
            && storedModel.isEnabled && !storedModel.isRunning && storedModel.workspaceStep == nil
            && storedModel.dictation == nil && storedModel.queue.isEmpty
    }

    private var canShowSlash: Bool { acceptsEditingKey && storedModel.attachments.isEmpty }

    private func closeSlash() {
        slashMenu?.removeFromSuperview()
        slashMenu = nil
        slashTarget = nil
    }

    private func offerSlash() {
        closeSlash()
        let text = textView.string
        guard text.hasPrefix("/"), canShowSlash, let target = slashChoices?(text), !target.items.isEmpty,
              let host = window?.contentView, let pane = superview else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in target.items {
            let code = "/" + item.kind.rawValue
            let title = code + "   " + item.label
            let words = NSMutableAttributedString(string: title, attributes: [
                .font: Theme.Font.ui(Look.menuRowSize),
                .foregroundColor: item.enabled ? Theme.Color.text : Theme.Color.mute,
            ])
            words.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: Look.menuRowSize, weight: .medium),
                               range: NSRange(location: 0, length: code.utf16.count))
            let entry = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            entry.attributedTitle = words
            entry.isEnabled = item.enabled
        }
        let plain = menu.addItem(withTitle: "Use as text", action: nil, keyEquivalent: "")
        plain.isEnabled = true
        let width = min(pane.bounds.width - 2 * Look.menuGap, Look.modelMenuWebWidth)
        guard width >= Look.menuWidth else { return }
        let view = ComposerMenuView(menu: menu, head: nil, width: width, scrolling: true)
        view.identifier = NSUserInterfaceItemIdentifier("composer.commands")
        view.onClose = { [weak self] in self?.closeSlash() }
        view.onPick = { [weak self, weak view] index in
            guard let self, let view, self.slashMenu === view else { return }
            self.closeSlash()
            guard self.canShowSlash, self.textView.string == text, target.items.indices.contains(index),
                  target.items[index].enabled, self.slashChoices?(text) == target else { return }
            self.onSlash?(target.items[index].kind, target, text)
        }
        host.addSubview(view)
        slashMenu = view
        slashTarget = target
        placeSlash()
        view.moveHighlight(by: 1)
    }

    private func placeSlash() {
        guard let view = slashMenu else { return }
        guard let host = view.superview, let pane = superview, canShowSlash, let slashTarget,
              slashChoices?(textView.string) == slashTarget else { closeSlash(); return }
        let edge = box.convert(box.bounds, to: host)
        let bounds = pane.convert(pane.bounds, to: host).intersection(host.bounds)
        let space = host.isFlipped ? edge.minY - bounds.minY : bounds.maxY - edge.maxY
        let height = min(view.preferredHeight, space - 2 * Look.menuGap)
        guard height >= Look.menuRowHeight + 2 * Look.menuPadding,
              bounds.width >= view.menuWidth else { closeSlash(); return }
        let x = min(max(edge.minX, bounds.minX), bounds.maxX - view.menuWidth)
        let y = host.isFlipped ? edge.minY - height - Look.menuGap : edge.maxY + Look.menuGap
        view.frame = NSRect(x: x, y: y, width: view.menuWidth, height: height)
    }

    private func slashKey(_ event: NSEvent) -> Bool {
        guard let menu = slashMenu else { return false }
        let keys = event.modifierFlags.intersection([.shift, .option, .control, .command])
        guard keys.isEmpty, !textView.hasMarkedText() else { return false }
        switch event.keyCode {
        case 53: closeSlash()
        case 125, 126: menu.moveHighlight(by: event.keyCode == 125 ? 1 : -1)
        case 36, 76:
            if !event.isARepeat { menu.pickHighlighted() }
        default: return false
        }
        return true
    }

    /// Every click, every change of the text and every paste of files.
    public var onAction: (@MainActor (ComposerAction) -> Void)?

    var acceptsStarter: Bool {
        storedModel.isEnabled && !storedModel.isRunning && storedModel.workspaceStep == nil
            && storedModel.draft.isEmpty && storedModel.attachments.isEmpty && storedModel.queue.isEmpty
            && storedModel.dictation == nil && storedModel.dictationError == nil && webMenu == nil
            && textView.isEditable && textView.string.isEmpty && !textView.hasMarkedText() && !isRendering
    }

    /// Where a paste reads from. A test gives its own.
    public var pasteboard: NSPasteboard = .general

    /// Card A939. The Chat page, read at each Return: "Send with". A test
    /// gives a store of its own. Card A318: "While the agent works" too,
    /// whose change the placeholder follows at once.
    var settings: ChatSettings {
        didSet {
            guard settings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: ChatSettings.didChange, object: oldValue)
            NotificationCenter.default.addObserver(self, selector: #selector(chatSettingsChanged(_:)), name: ChatSettings.didChange, object: settings)
            updatePlaceholder()
            updateSendHelp()
        }
    }

    /// Card A951. The Appearance page, whose chat text size the text of the
    /// box takes at its change (`AppearanceSettings.chatSizeDidChange`). A
    /// test gives values of its own.
    var appearanceSettings: AppearanceSettings {
        didSet {
            guard appearanceSettings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: AppearanceSettings.chatSizeDidChange, object: oldValue)
            NotificationCenter.default.addObserver(
                self, selector: #selector(chatSizeChanged(_:)), name: AppearanceSettings.chatSizeDidChange, object: appearanceSettings)
            NotificationCenter.default.removeObserver(self, name: AppearanceSettings.layoutDidChange, object: oldValue)
            watchLayout()
            applyChatSize()
            applyLayout()
        }
    }

    /// Card A951. The chat text size against the theme's (1 at the default
    /// size, where nothing moves), read at its change, never at each layout.
    private var chatScale: CGFloat
    /// The size and the line height of the text of the box.
    private var textSize: CGFloat { Look.composerTextSize * chatScale }
    private var lineHeight: CGFloat { Look.composerLineHeight * chatScale }

    private var storedModel: ComposerModel
    private let box = NSView()
    private let textScroll = NSScrollView()
    private let textView: ComposerTextView
    private let placeholderLabel = NSTextField(labelWithString: "")
    private var chipScroll: NSScrollView?
    private var queueRowViews: [QueueRowView] = []
    private var controlViews: [NSView] = []

    private var modelPill: PickerPill?
    private var effortPill: PickerPill?
    private var accountPill: PickerPill?
    private var attachButton: RoundButton?
    private var toolsButton: RoundButton?
    private var toolsTarget: ChatController.ComposerTools?
    private var openTools: (@MainActor (ChatController.ComposerTools) -> Void)?
    private var dictateButton: RoundButton?
    private var hostLabel: NSTextField?
    private var sendOrStop: RoundButton?
    /// Part 28. The dictation bar's parts, while `model.dictation` is set.
    private var dictateCancelButton: RoundButton?
    private(set) var levelMeter: DictationMeter?
    private var timeLabel: NSTextField?
    private var statusSpinner: NSView?
    private var statusLabel: NSTextField?
    private var dictationTicker: Task<Void, Never>?
    /// Part 28. The line under the text of a dictation that ended early.
    private var errorLabel: NSTextField?

    /// What the chips, the row, send and the queue were made from last: each
    /// is made again only when its own inputs change, so a keystroke makes
    /// none of them again (but send, when the box fills or empties). `nil`:
    /// made at the next render (a new theme).
    private var builtChips: ChipsInput?
    private var builtRow: ComposerModel?
    private var builtSend: SendInput?
    private var builtQueue: QueueInput?

    private struct ChipsInput: Equatable {
        var attachments: [ComposerAttachment]
        var picturesAsPath: Bool
    }

    private enum SendInput: Equatable {
        case stop(enabled: Bool)
        case send(on: Bool)
        /// Part 28: ✓ of the dictation bar.
        case done(enabled: Bool)
    }

    private struct QueueInput: Equatable {
        var rows: [ChatQueueRow]
        /// Card A318: the rows have their Steer button.
        var steers: Bool
    }

    /// True while the view puts text into the box, so that no `.draftChanged`
    /// goes out for a change that the owner did not make.
    private var isRendering = false

    /// The menu of the model picker with the list of the engine (card A39).
    /// It lives as long as the view: the items of the models change in
    /// place, also while it is open. The separator and "Another model…"
    /// are added once, after them.
    private let listMenu = NSMenu()
    private var listMenuKey: ListMenuKey?
    private var listMenuModelItems: [NSMenuItem] = []
    private var anotherModelItem: NSMenuItem?
    /// The popover of "Another model…". Read by the tests.
    private(set) var anotherModelPopover: NSPopover?
    /// Card A912. The menu of a picker in the web's look, open in the
    /// composer's superview above the box, and the identifier of its picker.
    private(set) var webMenu: ComposerMenuView?
    private var webMenuPicker: String?
    private var webMenuMonitor: Any?
    /// What had the keyboard before the menu took it.
    private weak var webMenuPreviousResponder: NSResponder?
    private var modelNameForm: ModelNameForm?

    /// The text of `model.draft` is in the box from the start.
    public init(model: ComposerModel) {
        self.storedModel = model
        self.settings = .shared
        self.appearanceSettings = .current
        self.chatScale = AppearanceSettings.current.chatSize / Theme.Chat.textSize
        self.textView = ComposerTextView.make()
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(
            self, selector: #selector(chatSizeChanged(_:)), name: AppearanceSettings.chatSizeDidChange, object: appearanceSettings)
        NotificationCenter.default.addObserver(self, selector: #selector(chatSettingsChanged(_:)), name: ChatSettings.didChange, object: settings)

        box.identifier = NSUserInterfaceItemIdentifier(ComposerID.box)
        box.wantsLayer = true
        box.layer?.backgroundColor = Self.boxColor.cgColor
        box.layer?.borderWidth = 1
        watchLayout()
        applyLayout()
        addSubview(box)

        textView.identifier = NSUserInterfaceItemIdentifier(ComposerID.text)
        textView.composer = self
        textView.delegate = self

        textScroll.drawsBackground = false
        textScroll.borderType = .noBorder
        textScroll.hasHorizontalScroller = false
        textScroll.hasVerticalScroller = false
        textScroll.horizontalScrollElasticity = .none
        textScroll.verticalScrollElasticity = .allowed
        textScroll.documentView = textView
        box.addSubview(textScroll)

        placeholderLabel.identifier = NSUserInterfaceItemIdentifier(ComposerID.placeholder)
        placeholderLabel.font = Theme.Font.ui(textSize)
        placeholderLabel.textColor = Look.composerPlaceholder
        placeholderLabel.isEditable = false
        placeholderLabel.isBezeled = false
        placeholderLabel.drawsBackground = false
        placeholderLabel.isSelectable = false
        // A long placeholder in a narrow box ends with "…" (card A318).
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.maximumNumberOfLines = 1
        box.addSubview(placeholderLabel)

        applyTextSize()
        setText(model.draft)
        render()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ComposerView is made in code")
    }

    @objc private func chatSizeChanged(_ note: Notification) {
        applyChatSize()
    }

    @objc private func chatSettingsChanged(_ note: Notification) {
        updatePlaceholder()
        updateSendHelp()
    }

    private func updateSendHelp() {
        guard case .send = builtSend, let sendOrStop else { return }
        let help = settings.sendsWithCommand
            ? "Command-Return sends. Return adds a new line."
            : "Return sends. Shift-Return adds a new line."
        sendOrStop.toolTip = help
        sendOrStop.setAccessibilityHelp(help)
    }

    /// Card A951. The text of the box, its placeholder and its lines at the
    /// chat text size, at once; what is typed stays, with its selection.
    private func applyChatSize() {
        let scale = appearanceSettings.chatSize / Theme.Chat.textSize
        guard scale != chatScale else { return }
        chatScale = scale
        applyTextSize()
        needsLayout = true
        superview?.needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func applyTextSize() {
        placeholderLabel.font = Theme.Font.ui(textSize)
        let attributes = textAttributes()
        textView.font = Theme.Font.ui(textSize)
        if let style = attributes[.paragraphStyle] as? NSParagraphStyle { textView.defaultParagraphStyle = style }
        textView.typingAttributes = attributes
        if let storage = textView.textStorage, storage.length > 0 {
            let all = NSRange(location: 0, length: storage.length)
            storage.addAttributes([.font: Theme.Font.ui(textSize), .paragraphStyle: attributes[.paragraphStyle] ?? NSParagraphStyle()], range: all)
        }
    }

    /// The height that the view needs, for the layout of its owner:
    ///
    /// - the queue: for `n` rows above 0, `n` times `queueRowHeight` +
    ///   (`n` - 1) times `queueGap` + `queueBottom`;
    /// - the box: 2 for its border + `composerPaddingTop` + with
    ///   attachments `chipHeight` + `chipsSpace` + the lines of the text
    ///   (from `composerMinLines` to `composerMaxLines`) times
    ///   `composerLineHeight` + `controlRowTop` + `controlRowHeight` +
    ///   `controlRowBottom`;
    /// - `composerBottomPadding`.
    ///
    /// The lines of the text are its laid out lines at the width of the
    /// text view. `intrinsicContentSize.height` is this value, with no
    /// intrinsic width, and the view calls
    /// `invalidateIntrinsicContentSize()` when the value changes.
    public var preferredHeight: CGFloat {
        queueHeight + boxHeight + Look.composerBottomPadding
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: preferredHeight)
    }

    /// A key that goes to the text view. The text view (a subclass) calls
    /// it first in `keyDown(with:)`, and passes the event on to `super`
    /// only when the answer is false. A test calls it with an event that
    /// it made.
    ///
    /// Return and the Enter of the number pad (the key codes 36 and 76)
    /// with none of Shift, Option and Control held (card A939: and with
    /// Command held, when `settings` sends with ⌘ Return):
    /// - While the text view has marked text (`hasMarkedText()`: an input
    ///   method, or the dictation of macOS, still composes): false. The
    ///   Return ends the marking and sends nothing.
    /// - Else true, and when send is on, the prompt is sent as the send
    ///   button sends it. When send is off, nothing happens: no line is
    ///   added.
    ///
    /// Every other key, and Return with Shift, Option or Control: false.
    /// (The text view then adds a line for Shift+Return, and for Return
    /// alone when ⌘ Return sends.)
    ///
    /// Card A318 (CONTRACTS-3.md 18.8 rule 2). While the box can steer, the
    /// key also counts with Option held, and the prompt goes the other way
    /// of "While the agent works": `.send` for "Steer", `.steer` for
    /// "Queue". While the box cannot steer, Option is as before.
    ///
    /// Part 28. While `model.dictation` is set, the Return that would send
    /// sends `.dictateDone` (nothing after ✓), and Escape with no modifier
    /// sends `.dictateCancel`: true for both.
    public func handleKey(_ event: NSEvent) -> Bool {
        if slashKey(event) { return true }
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 51, event.type == .keyDown, !event.isARepeat, held.isEmpty,
           acceptsEditingKey, slashMenu == nil, window?.attachedSheet == nil,
           storedModel.draft.isEmpty, textView.string.isEmpty, let last = storedModel.attachments.last,
           last.dataDisclosure != nil, let onAction {
            onAction(.removeAttachment(last.id))
            return true
        }
        if storedModel.dictation != nil, event.keyCode == 53, held.intersection([.shift, .option, .control, .command]).isEmpty,
            !textView.hasMarkedText()
        {
            onAction?(.dictateCancel)
            return true
        }
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        let otherWay = canSteer && held.contains(.option)
        guard held.intersection(otherWay ? [.shift, .control] : [.shift, .option, .control]).isEmpty else { return false }
        if settings.sendsWithCommand, !held.contains(.command) { return false }
        guard !textView.hasMarkedText() else { return false }
        if let dictation = storedModel.dictation {
            if !dictation.isFinishing { onAction?(.dictateDone) }
            return true
        }
        if isSendOn {
            sendCurrentText(otherWay: otherWay)
        }
        return true
    }

    // MARK: - The model of the views

    private var boxHeight: CGFloat {
        var height = 2 + Look.composerPaddingTop + CGFloat(lineCount) * lineHeight
        height += Look.controlRowTop + Look.controlRowHeight + Look.controlRowBottom
        height += errorBlock(textWidth: textWidthForBounds)
        if !storedModel.attachments.isEmpty {
            height += Look.chipHeight + Look.chipsSpace
        }
        return height
    }

    private var queueHeight: CGFloat {
        let count = storedModel.queue.count
        guard count > 0 else { return 0 }
        return CGFloat(count) * Look.queueRowHeight + CGFloat(count - 1) * Look.queueGap + Look.queueBottom
    }

    private var lineCount: Int {
        min(Look.composerMaxLines, max(Look.composerMinLines, rawLineCount))
    }

    private var rawLineCount: Int {
        guard !textView.string.isEmpty else { return 1 }
        let height = measuredTextHeight(textWidth: textWidthForBounds)
        return max(1, Int((height / lineHeight).rounded()))
    }

    private var textWidthForBounds: CGFloat {
        let width = bounds.width
        let boxWidth = width > 0 ? min(width - 2 * Look.composerSidePadding, Look.composerMaxWidth) : Look.composerMaxWidth
        return max(1, boxWidth - 2 * Look.composerPaddingX)
    }

    private func measuredTextHeight(textWidth: CGFloat) -> CGFloat {
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return 0 }
        container.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).height)
    }

    /// Send is on: `isEnabled`, no attachment that uploads or failed, and
    /// text with more than white space, or an attachment that is ready.
    private var isSendOn: Bool {
        guard storedModel.isEnabled else { return false }
        let blocked = storedModel.attachments.contains { attachment in
            switch attachment.state {
            case .uploading, .failed: return true
            case .ready: return false
            }
        }
        if blocked { return false }
        let hasReady = storedModel.attachments.contains {
            if case .ready = $0.state { return true } else { return false }
        }
        return hasText || hasReady
    }

    private var showStop: Bool {
        storedModel.isRunning && !hasText && storedModel.attachments.isEmpty
    }

    /// Card A318. A turn runs and the chat has `steer`. With no
    /// capabilities (a host of an older part), the host knows no steering.
    private var canSteer: Bool {
        storedModel.isRunning && storedModel.capabilities.map { ChatCapabilities($0).canSteer } == true
    }

    private var hasText: Bool {
        textView.string.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil
    }

    /// `otherWay`: ⌥ was held with the key (card A318).
    private func sendCurrentText(otherWay: Bool = false) {
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let steer = canSteer && settings.steersWhileWorking != otherWay
        onAction?(steer ? .steer(text) : .send(text))
        // A large paste above the prompt limit of the host is not sent: the
        // text stays where the owner can shorten it (review finding 6).
        guard text.utf8.count <= Limits.promptTextMaxBytes else { return }
        setText("")
        onAction?(.draftChanged(""))
    }

    // MARK: - Render

    /// The box: the web's `raised` (A912, set by the lead).
    private static var boxColor: NSColor { Theme.Color.raised }

    private var notion: Bool { appearanceSettings.layout == .notion }

    private func watchLayout() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(applyLayout), name: AppearanceSettings.layoutDidChange, object: appearanceSettings)
    }

    private func border(typing: Bool) -> NSColor {
        if notion {
            return typing ? Theme.style.text.color(NotionMetrics.composerFocusAlpha) : Theme.Color.line
        }
        return typing ? Look.composerFocusBorder : Look.composerBorder
    }

    private func sendColors(enabled: Bool) -> (arrow: NSColor, fill: NSColor) {
        if notion {
            if enabled { return (NotionButton<EmptyView>.onAccent(Theme.style).color(), Theme.style.accent.color()) }
            return (Theme.Color.mute, Theme.style.text.color(Theme.style.pressAlpha))
        }
        return enabled ? (Theme.Color.bg, Theme.Color.text) : (Theme.Color.mute, Look.sendOff)
    }

    // Repaint in place so changing the layout cannot interrupt composition or focus.
    @objc private func applyLayout() {
        box.layer?.cornerRadius = notion ? NotionMetrics.composerRadius : Look.composerRadius
        box.layer?.borderColor = border(typing: textView.window?.firstResponder === textView).cgColor
        if case .send(let enabled) = builtSend {
            let paint = sendColors(enabled: enabled)
            sendOrStop?.contentTintColor = paint.arrow
            sendOrStop?.baseBackground = paint.fill
        }
    }

    /// Card A907. The colors of `Theme.Color` again, after a change of the
    /// theme: the box, the text (what is typed stays, with its selection),
    /// and the chips, the controls and the queue, made again.
    func applyColors() {
        // An open menu of the web's look was drawn in the old colors.
        closeWebMenu()
        box.layer?.backgroundColor = Self.boxColor.cgColor
        // The border of a box being typed into is the focus border.
        let typing = textView.window?.firstResponder === textView
        box.layer?.borderColor = border(typing: typing).cgColor
        placeholderLabel.textColor = Look.composerPlaceholder
        textView.typingAttributes = textAttributes()
        if let storage = textView.textStorage {
            storage.addAttribute(.foregroundColor, value: Theme.Color.text, range: NSRange(location: 0, length: storage.length))
        }
        builtChips = nil
        builtRow = nil
        builtSend = nil
        builtQueue = nil
        errorLabel?.textColor = Theme.Color.del
        render()
    }

    private func render() {
        textView.isEditable = storedModel.isEnabled
        updatePlaceholder()
        buildChips()
        buildControls()
        buildQueue()
        buildError()
        countWhileDictating()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func setText(_ value: String) {
        isRendering = true
        let attributes = textAttributes()
        // Part 28: the words of a dictation come at the end while the owner
        // may type: the cursor stays where he left it, in the text that did not change.
        let previous = textView.string as NSString
        let selection = textView.selectedRange()
        textView.textStorage?.setAttributedString(NSAttributedString(string: value, attributes: attributes))
        if storedModel.dictation != nil {
            let kept = (value as NSString).commonPrefix(with: previous as String, options: .literal) as NSString
            // A cursor at the end follows the words.
            let atEnd = NSMaxRange(selection) >= previous.length
            textView.setSelectedRange(!atEnd && NSMaxRange(selection) <= kept.length ? selection : NSRange(location: (value as NSString).length, length: 0))
        }
        textView.typingAttributes = attributes
        isRendering = false
        updatePlaceholder()
        buildControls()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func textAttributes() -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return [
            .font: Theme.Font.ui(textSize),
            .foregroundColor: Theme.Color.text,
            .paragraphStyle: style,
        ]
    }

    /// Card A912. The web's placeholder (712), in place of the default one.
    static let webPlaceholder = "Ask for a change"
    /// Card A318. The default placeholder while the box can steer, by
    /// "While the agent works" (CONTRACTS-3.md 18.8 rule 2).
    static let steerPlaceholder = "Steer the agent: it reads this at its next step"
    static let queuePlaceholder = "Queue a message for when the agent is done"
    private static let defaultPlaceholder = ComposerModel().placeholder

    /// Part 28. An empty box while the mic listens.
    static let listeningPlaceholder = "Listening…"

    private func updatePlaceholder() {
        // Part 28: while the mic listens the empty box says so; nothing after ✓.
        let text =
            if let dictation = storedModel.dictation {
                dictation.isFinishing ? "" : Self.listeningPlaceholder
            } else if storedModel.placeholder != Self.defaultPlaceholder {
                storedModel.placeholder
            } else if canSteer {
                settings.steersWhileWorking ? Self.steerPlaceholder : Self.queuePlaceholder
            } else {
                Self.webPlaceholder
            }
        if placeholderLabel.stringValue != text {
            placeholderLabel.stringValue = text
            needsLayout = true
        }
        placeholderLabel.isHidden = !textView.string.isEmpty
    }

    /// A chat with capabilities and no `images`: a picture goes as its path.
    private var sendsPicturesAsPath: Bool {
        guard let capabilities = storedModel.capabilities else { return false }
        return !ChatCapabilities(capabilities).sendsPictures
    }

    private func buildChips() {
        let input = ChipsInput(attachments: storedModel.attachments, picturesAsPath: sendsPicturesAsPath)
        guard input != builtChips else { return }
        builtChips = input
        chipScroll?.removeFromSuperview()
        chipScroll = nil
        guard !storedModel.attachments.isEmpty else { return }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        let content = NSView()
        var x: CGFloat = 0
        for attachment in storedModel.attachments {
            let chip = ChipView(attachment: attachment, sentAsPath: sendsPicturesAsPath && attachment.isImage)
            chip.closeButton.target = self
            chip.closeButton.action = #selector(removeAttachmentPressed(_:))
            chip.frame = NSRect(x: x, y: 0, width: chip.preferredWidth, height: Look.chipHeight)
            content.addSubview(chip)
            x += chip.preferredWidth + Look.chipGap
        }
        content.frame = NSRect(x: 0, y: 0, width: max(0, x - Look.chipGap), height: Look.chipHeight)
        scroll.documentView = content
        // Under the row, as when everything was made at once.
        box.addSubview(scroll, positioned: .above, relativeTo: placeholderLabel)
        chipScroll = scroll
    }

    /// Card A39: adds the pickers of "The pickers by capability" to the row,
    /// after the agent chip and before the attach button. A chat with no
    /// capabilities is of a host of an older part: Claude Code's, with the
    /// effort and the account pickers.
    private func buildPickers(_ capabilities: ChatCapabilities?) {
        let enabled = storedModel.isEnabled

        let model = PickerPill(text: storedModel.modelLabel, weight: Look.modelWeight, color: Theme.Color.text)
        model.identifier = NSUserInterfaceItemIdentifier(ComposerID.model)
        refreshListMenu()
        model.menu = listMenu
        model.isEnabled = enabled
        modelPill = model
        addControl(model)

        if capabilities?.hasEffort ?? true {
            var efforts: [String] = []
            if case .loaded(let list)? = storedModel.modelList { efforts = list.efforts }
            let effort = makePickerPill(
                id: ComposerID.effort, text: storedModel.effortLabel, weight: .regular, color: Theme.Color.soft,
                choices: ModelChoices.efforts(efforts, current: storedModel.effort), current: storedModel.effort,
                selector: #selector(effortItemPicked(_:)))
            effort.isEnabled = enabled
            effortPill = effort
            addControl(effort)
        }

        if capabilities?.accountIsMenu ?? true, storedModel.accounts.count >= 2 {
            let account = makeAccountPill()
            account.isEnabled = enabled
            accountPill = account
            addControl(account)
        }
    }

    /// What the items of `listMenu` are made from.
    private struct ListMenuKey: Equatable {
        var state: ModelPickerState?
        var modelID: String
        var agentName: String
    }

    /// Makes the items of the models of `listMenu` again when what they
    /// show changed. The separator and "Another model…" are not touched.
    private func refreshListMenu() {
        let key = ListMenuKey(state: storedModel.modelList, modelID: storedModel.modelID, agentName: storedModel.agentName)
        listMenu.delegate = self
        if anotherModelItem == nil {
            // The items have no state of AppKit to check: each is set here.
            listMenu.autoenablesItems = false
            listMenu.addItem(.separator())
            let other = NSMenuItem(title: "Another model…", action: #selector(anotherModelPicked(_:)), keyEquivalent: "")
            other.target = self
            listMenu.addItem(other)
            anotherModelItem = other
        }
        guard key != listMenuKey else { return }
        listMenuKey = key
        for item in listMenuModelItems { listMenu.removeItem(item) }

        var items: [NSMenuItem] = []
        let waiting: Bool
        switch key.state {
        case nil, .loading?: waiting = true
        default: waiting = false
        }
        if waiting {
            let item = NSMenuItem()
            item.view = makeSpinnerRow()
            item.isEnabled = false
            items.append(item)
        } else if let state = key.state, let problem = ModelChoices.problem(state, agentName: key.agentName) {
            let item = NSMenuItem(title: problem, action: nil, keyEquivalent: "")
            item.attributedTitle = NSAttributedString(
                string: problem, attributes: [.font: Theme.Font.ui(Look.controlSize), .foregroundColor: Theme.Color.del])
            item.isEnabled = false
            items.append(item)
            let retry = NSMenuItem(title: "Try again", action: #selector(retryModelsPicked(_:)), keyEquivalent: "")
            retry.target = self
            retry.representedObject = ComposerID.retryModels
            items.append(retry)
        } else if case .loaded(let list)? = key.state {
            for choice in ModelChoices.models(list, current: key.modelID) {
                let item = NSMenuItem(title: choice.name, action: #selector(modelItemPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = choice.id
                item.state = choice.id == key.modelID ? .on : .off
                if #available(macOS 14.4, *), !choice.note.isEmpty {
                    item.subtitle = choice.note
                }
                items.append(item)
            }
        }
        for (index, item) in items.enumerated() { listMenu.insertItem(item, at: index) }
        listMenuModelItems = items
        if let open = webMenu, open.source === listMenu {
            open.reload()
            placeWebMenu()
        }
    }

    private func makeSpinnerRow() -> NSView {
        let row = NSView(frame: NSRect(x: 0, y: 0, width: Look.modelMenuWidth, height: Look.pillHeight))
        let spinner = NSProgressIndicator()
        spinner.identifier = NSUserInterfaceItemIdentifier(ComposerID.modelSpinner)
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.controlSize = .small
        spinner.frame = NSRect(
            x: Look.pillPaddingX, y: (Look.pillHeight - Look.modelSpinnerSize) / 2,
            width: Look.modelSpinnerSize, height: Look.modelSpinnerSize)
        spinner.startAnimation(nil)
        row.addSubview(spinner)
        let name = storedModel.agentName.isEmpty ? "the agent" : storedModel.agentName
        let label = makeLabel("Asking \(name) for its models…", font: Theme.Font.ui(Look.controlSize), color: Theme.Color.mute)
        let size = fittedSize(label)
        label.frame = NSRect(
            x: spinner.frame.maxX + Look.pillGap, y: (Look.pillHeight - size.height) / 2,
            width: min(size.width + 2, Look.modelMenuWidth - spinner.frame.maxX - Look.pillGap - Look.pillPaddingX),
            height: size.height)
        label.lineBreakMode = .byTruncatingTail
        row.addSubview(label)
        return row
    }

    func setTools(_ target: ChatController.ComposerTools?, open: (@MainActor (ChatController.ComposerTools) -> Void)? = nil) {
        guard toolsTarget != target else { return }
        toolsTarget = target
        openTools = target == nil ? nil : open
        guard storedModel.dictation == nil else { return }
        if let toolsButton {
            toolsButton.removeFromSuperview()
            controlViews.removeAll { $0 === toolsButton }
        }
        buildToolsButton()
        needsLayout = true
    }

    private func buildControls() {
        buildRow()
        buildSendOrStop()
    }

    /// What the row but send shows: the model without what it never reads.
    private var rowInput: ComposerModel {
        // Part 28: the dictation bar reads its dictation alone, so the end of
        // a turn meanwhile does not make its level again. The level moves the bars alone.
        if var dictation = storedModel.dictation {
            dictation.level = 0
            var input = ComposerModel()
            input.dictation = dictation
            return input
        }
        var input = storedModel
        input.draft = ""
        input.attachments = []
        input.queue = []
        input.placeholder = ""
        input.hostColorHex = ""
        // Part 28: the line under the text is not in the row.
        input.dictationError = nil
        return input
    }

    private func buildRow() {
        let input = rowInput
        guard input != builtRow else { return }
        builtRow = input
        // Send sits after attach: it is made again with the row.
        builtSend = nil
        attachButton?.action = nil
        for view in controlViews { view.removeFromSuperview() }
        controlViews.removeAll()
        modelPill = nil
        effortPill = nil
        accountPill = nil
        attachButton = nil
        toolsButton = nil
        dictateButton = nil
        hostLabel = nil
        dictateCancelButton = nil
        levelMeter = nil
        timeLabel = nil
        statusSpinner = nil
        statusLabel = nil

        if let dictation = storedModel.dictation {
            buildDictationBar(dictation)
            return
        }

        // Card A912. The web's row has no agent chip: the agent heads the
        // model's menu instead.
        buildPickers(storedModel.capabilities.map(ChatCapabilities.init))
        appendNewChatModels()
        buildButtons()

        if !storedModel.hostName.isEmpty {
            let label = makeLabel("Runs on \(storedModel.hostName)", font: Theme.Font.ui(Look.runsOnSize), color: Theme.Color.mute)
            label.identifier = NSUserInterfaceItemIdentifier(ComposerID.host)
            hostLabel = label
            addControl(label)
        }
    }

    private func buildButtons() {
        let enabled = storedModel.isEnabled
        let attach = makeRoundButton(
            id: ComposerID.attach, symbol: "paperclip", icon: Look.attachIcon, diameter: Look.attachButton,
            color: Theme.Color.mute, background: nil, selector: #selector(attachPressed))
        attach.isEnabled = enabled
        attachButton = attach
        addControl(attach)

        buildToolsButton()

        let dictate = makeRoundButton(
            id: ComposerID.dictate, symbol: "mic", icon: Look.micIcon, diameter: Look.micButton,
            color: Theme.Color.mute, background: nil, selector: #selector(dictatePressed))
        dictate.isEnabled = enabled
        dictateButton = dictate
        addControl(dictate)
    }

    private func buildToolsButton() {
        toolsButton = nil
        guard toolsTarget != nil else { return }
        let tools = makeRoundButton(
            id: ComposerID.tools, symbol: "wrench.and.screwdriver", icon: Look.attachIcon, diameter: Look.attachButton,
            color: Theme.Color.mute, background: nil, selector: #selector(toolsPressed(_:)))
        tools.setAccessibilityLabel("Chat tools")
        tools.toolTip = "Show tools for this chat"
        tools.isEnabled = storedModel.isEnabled
        toolsButton = tools
        addControl(tools)
    }

    /// Send, or stop: the one control that the text of the box changes.
    private func buildSendOrStop() {
        var input: SendInput = showStop ? .stop(enabled: storedModel.isEnabled) : .send(on: isSendOn)
        if let dictation = storedModel.dictation { input = .done(enabled: !dictation.isFinishing) }
        guard input != builtSend else { return }
        builtSend = input
        sendOrStop?.action = nil
        sendOrStop?.removeFromSuperview()
        let button: RoundButton
        switch input {
        case .done(let enabled):
            // In the place of send, as send that is on: the one way out that keeps the words.
            button = makeRoundButton(
                id: ComposerID.dictateDone, symbol: "checkmark", icon: Look.sendIcon, diameter: Look.sendButton,
                color: enabled ? Theme.Color.bg : Theme.Color.mute,
                background: enabled ? Theme.Color.text : Look.sendOff,
                selector: #selector(dictateDonePressed), weight: .semibold)
            button.isEnabled = enabled
            button.toolTip = enabled ? "Done: the words stay in the text" : nil
            button.setAccessibilityLabel("Done dictating")
        case .stop(let enabled):
            button = makeRoundButton(
                id: ComposerID.stop, symbol: "stop.fill", icon: Look.sendIcon, diameter: Look.sendButton,
                color: Theme.Color.bg, background: Theme.Color.text, selector: #selector(stopPressed))
            button.isEnabled = enabled
        case .send(let on):
            let paint = sendColors(enabled: on)
            button = makeRoundButton(
                id: ComposerID.send, symbol: "arrow.up", icon: Look.sendIcon, diameter: Look.sendButton,
                color: paint.arrow, background: paint.fill,
                selector: #selector(sendPressed))
            button.isEnabled = on
        }
        sendOrStop = button
        updateSendHelp()
        // In the row's order: after attach, before dictate.
        box.addSubview(button, positioned: .above, relativeTo: attachButton)
    }

    private func buildQueue() {
        let input = QueueInput(rows: storedModel.queue, steers: canSteer)
        guard input != builtQueue else {
            // The same rows; what they wait for can change all the same (a
            // turn, a step of the setup, the machine): card A1701.
            noteWaits()
            refreshQueueStates()
            countWhileWaiting()
            return
        }
        builtQueue = input
        for view in queueRowViews { view.removeFromSuperview() }
        queueRowViews.removeAll()
        noteWaits()
        for entry in storedModel.queue {
            let row = QueueRowView(entry: entry, state: queueState(entry), steers: input.steers)
            row.cancelButton.target = self
            row.cancelButton.action = #selector(cancelQueuedPressed(_:))
            row.steerButton?.target = self
            row.steerButton?.action = #selector(steerQueuedPressed(_:))
            queueRowViews.append(row)
            addSubview(row)
        }
        countWhileWaiting()
    }

    // MARK: - Why a prompt waits (card A1701)

    /// The clock of "Waiting for <machine> · <n> s". A test gives its own.
    var now: @MainActor () -> Date = { Date() }
    /// Since when each prompt of the queue waits with nothing in its way (no
    /// setup, no turn), by its ID: its count starts there.
    var waitStarts: [String: Date] = [:]
    private var waitTicker: Task<Void, Never>?

    /// What the prompts of the queue wait for (`QueueReason.wait`).
    private var queueWait: QueueReason.Wait {
        QueueReason.wait(workspaceStep: storedModel.workspaceStep, isRunning: storedModel.isRunning, session: storedModel.sessionState)
    }

    /// Keeps the start of each wait with nothing in its way, and forgets
    /// the prompts that wait for something else or left the queue.
    private func noteWaits() {
        let free = queueWait == .machine
        let date = now()
        var starts: [String: Date] = [:]
        for entry in storedModel.queue where free && !entry.sending {
            starts[entry.id] = waitStarts[entry.id] ?? date
        }
        waitStarts = starts
    }

    /// The words of a row in the place of the bare "Queued".
    private func queueState(_ entry: ChatQueueRow) -> String {
        if entry.sending { return "Sending" }
        let waited = waitStarts[entry.id].map { now().timeIntervalSince($0) } ?? 0
        return QueueReason.text(queueWait, machine: storedModel.hostName, waited: waited)
    }

    /// The rows say again why they wait, at the time of `now`.
    func refreshQueueStates() {
        for (row, entry) in zip(queueRowViews, storedModel.queue) { row.setState(queueState(entry)) }
    }

    /// While a prompt waits with nothing in its way, its row counts at each
    /// whole second of the wait.
    private func countWhileWaiting() {
        guard waitTicker == nil else { return }
        waitTicker = Task { [weak self] in
            while let wait = self?.untilNextSecond() {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { break }
                self.refreshQueueStates()
            }
            self?.waitTicker = nil
        }
    }

    /// The time until the count of the oldest wait grows by one. `nil`: no
    /// prompt waits with nothing in its way.
    private func untilNextSecond() -> TimeInterval? {
        guard let start = waitStarts.values.min() else { return nil }
        let waited = max(0, now().timeIntervalSince(start))
        return waited.rounded(.down) + 1 - waited
    }

    private func addControl(_ view: NSView) {
        controlViews.append(view)
        box.addSubview(view)
        if let pill = view as? PickerPill {
            pill.onOpen = { [weak self] pill in self?.toggleWebMenu(from: pill) }
            pill.showsOpen = pill.identifier?.rawValue == webMenuPicker
        }
    }

    // MARK: - The web's menu (card A912)

    /// Opens the menu of `pill` the way the web does (645 to 787): a panel
    /// above the box, in the window, with the items of the pill's `menu`.
    /// A pick does what the item of the `NSMenu` does. A second click on
    /// the pill, a click elsewhere, or Escape closes it.
    ///
    /// The panel sits in the window's content view, outside the chat's
    /// pane, and has the keyboard while it is open: so Return and Escape go
    /// to the menu, as they go to a system menu, and never answer an
    /// approval card (the chat answers only keys that the pane has).
    func toggleWebMenu(from pill: NSView) {
        closeSlash()
        let id = pill.identifier?.rawValue
        let wasOpen = webMenuPicker != nil && webMenuPicker == id
        closeWebMenu()
        guard !wasOpen, let menu = pill.menu, let host = window?.contentView ?? superview else { return }
        menu.delegate?.menuWillOpen?(menu)
        var head: String?
        if id == ComposerID.model, !storedModel.agentName.isEmpty { head = storedModel.agentName }
        if id == ComposerID.effort { head = "Effort" }
        let view = ComposerMenuView(menu: menu, head: head, width: id == ComposerID.model ? Look.modelMenuWebWidth : Look.menuWidth)
        view.onPick = { [weak self, weak view] index in
            guard let source = view?.source, source.items.indices.contains(index) else { return }
            self?.closeWebMenu()
            source.performActionForItem(at: index)
        }
        view.onClose = { [weak self] in self?.closeWebMenu() }
        host.addSubview(view)
        webMenu = view
        webMenuPicker = id
        for case let other as PickerPill in controlViews { other.showsOpen = other.identifier?.rawValue == id }
        placeWebMenu()
        webMenuPreviousResponder = window?.firstResponder
        window?.makeFirstResponder(view)
        webMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.closeWebMenuOnClickOutside(event) }
            return event
        }
    }

    func closeWebMenu() {
        if let monitor = webMenuMonitor { NSEvent.removeMonitor(monitor) }
        webMenuMonitor = nil
        if let menu = webMenu, let window = menu.window, window.firstResponder === menu {
            // The keyboard goes back where it was (the text of the box).
            let previous = webMenuPreviousResponder
            let stillThere = (previous as? NSView)?.window === window
            window.makeFirstResponder(stillThere ? previous : nil)
        }
        webMenuPreviousResponder = nil
        webMenu?.removeFromSuperview()
        webMenu = nil
        webMenuPicker = nil
        for case let pill as PickerPill in controlViews { pill.showsOpen = false }
    }

    /// A click outside the menu and its picker closes it.
    private func closeWebMenuOnClickOutside(_ event: NSEvent) {
        guard let menu = webMenu, event.window === window else { return }
        let inMenu = menu.bounds.contains(menu.convert(event.locationInWindow, from: nil))
        let picker = controlViews.first { $0.identifier?.rawValue == webMenuPicker }
        let inPicker = picker.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
        if !inMenu, !inPicker { closeWebMenu() }
    }

    /// The menu's bottom is `menuGap` above the box, and its text in line
    /// with its picker's (683); it stays over the composer's superview (the
    /// chat's pane).
    private func placeWebMenu() {
        guard let menu = webMenu, let host = menu.superview,
            let picker = controlViews.first(where: { $0.identifier?.rawValue == webMenuPicker })
        else { return }
        let pill = picker.convert(picker.bounds, to: host)
        let boxRect = box.convert(box.bounds, to: host)
        let room = (superview ?? self).convert((superview ?? self).bounds, to: host)
        let available = host.isFlipped ? boxRect.minY - host.bounds.minY : host.bounds.maxY - boxRect.maxY
        let height = menu.scrolls ? min(menu.preferredHeight, max(Look.menuRowHeight, available - 2 * Look.menuGap)) : menu.preferredHeight
        let size = NSSize(width: min(menu.menuWidth, room.width - 2 * Look.menuGap), height: height)
        let x = max(room.minX + Look.menuGap, min(pill.minX - Look.menuShift, room.maxX - Look.menuGap - size.width))
        let y = host.isFlipped ? boxRect.minY - Look.menuGap - size.height : boxRect.maxY + Look.menuGap
        menu.frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { closeSlash() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        closeSlash()
        closeWebMenu()
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        let boxWidth = min(width - 2 * Look.composerSidePadding, Look.composerMaxWidth)
        let boxX = ((width - boxWidth) / 2).rounded()
        let boxY = Look.composerBottomPadding
        let height = boxHeight
        box.frame = NSRect(x: boxX, y: boxY, width: boxWidth, height: height)

        let textWidth = boxWidth - 2 * Look.composerPaddingX
        let rowTop = 1 + Look.controlRowBottom + Look.controlRowHeight + Look.controlRowTop
        // Part 28: the line of a dictation that ended early sits between the text and the row.
        let errorSpace = errorBlock(textWidth: textWidth)
        if let label = errorLabel {
            label.frame = NSRect(x: Look.composerPaddingX, y: rowTop, width: textWidth, height: max(0, errorSpace - Look.dictationErrorTop))
        }
        let textBottom = rowTop + errorSpace
        let textHeight = CGFloat(lineCount) * lineHeight
        textScroll.frame = NSRect(x: Look.composerPaddingX, y: textBottom, width: textWidth, height: textHeight)
        let used = measuredTextHeight(textWidth: textWidth)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: max(used, textHeight))

        let placeholderHeight = ceil(placeholderLabel.fittingSize.height)
        placeholderLabel.frame = NSRect(
            x: Look.composerPaddingX,
            y: textBottom + textHeight - placeholderHeight,
            width: min(ceil(placeholderLabel.fittingSize.width) + 2, textWidth),
            height: placeholderHeight)

        if let chips = chipScroll {
            chips.frame = NSRect(
                x: Look.composerPaddingX,
                y: textBottom + textHeight + Look.chipsSpace,
                width: textWidth,
                height: Look.chipHeight)
        }

        layoutControls(boxWidth: boxWidth)
        layoutQueue(boxX: boxX, boxWidth: boxWidth, boxHeight: height)
        placeWebMenu()
        placeSlash()
    }

    /// Card A912. The web's row (717 to 745): the model, the effort (and the
    /// account, which the web does not have) and attach at the left; "Runs
    /// on", dictate and send at the right. When the box is too narrow for
    /// all of them, they go in this order, so no two ever overlap: "Runs
    /// on" (the web cuts it first), the account, Tools, dictate, attach, the
    /// effort; then the model gets narrower, down to "…". Send always stays.
    private func layoutControls(boxWidth: CGFloat) {
        if storedModel.dictation != nil { return layoutDictationBar(boxWidth: boxWidth) }
        let center = 1 + Look.controlRowBottom + Look.controlRowHeight / 2
        let gap = Look.controlGap
        let hostWidth = hostLabel.map { ceil($0.fittingSize.width) + 2 } ?? 0
        // Each control that can go, in the order it goes, with the room it takes.
        var droppable: [(view: NSView, room: CGFloat)] = []
        if let label = hostLabel { droppable.append((label, hostWidth + Look.micLeft - gap)) }
        if let pill = accountPill { droppable.append((pill, pill.preferredWidth + gap)) }
        if let button = toolsButton { droppable.append((button, Look.attachButton + gap)) }
        if let button = dictateButton { droppable.append((button, Look.micButton + gap)) }
        if let button = attachButton { droppable.append((button, Look.attachButton + gap)) }
        if let pill = effortPill { droppable.append((pill, pill.preferredWidth + gap)) }

        let room = boxWidth - 2 * Look.controlRowPaddingX
        var need = droppable.reduce(0) { $0 + $1.room }
        if let button = sendOrStop { need += button.diameter + Look.sendLeft + gap }
        var modelWidth = modelPill.map { min($0.preferredWidth, Look.modelPillMaxWidth) } ?? 0
        need += modelWidth
        var hidden = Set<ObjectIdentifier>()
        for item in droppable where need > room {
            hidden.insert(ObjectIdentifier(item.view))
            need -= item.room
        }
        if let pill = modelPill, need > room {
            modelWidth = max(pill.minimumWidth, modelWidth - (need - room))
        }
        // Inside `layout`: a view that is hidden again marks the row for one
        // more layout, so the value is set only when it changes.
        for item in droppable {
            let hide = hidden.contains(ObjectIdentifier(item.view))
            if item.view.isHidden != hide { item.view.isHidden = hide }
        }

        var left = Look.controlRowPaddingX
        func place(_ view: NSView?, width: CGFloat, height: CGFloat) {
            guard let view, !view.isHidden else { return }
            view.frame = NSRect(x: left, y: center - height / 2, width: width, height: height)
            left = view.frame.maxX + gap
        }
        place(modelPill, width: modelWidth, height: Look.pillHeight)
        place(effortPill, width: effortPill?.preferredWidth ?? 0, height: Look.pillHeight)
        place(accountPill, width: accountPill?.preferredWidth ?? 0, height: Look.pillHeight)
        place(attachButton, width: Look.attachButton, height: Look.attachButton)
        place(toolsButton, width: Look.attachButton, height: Look.attachButton)

        var right = boxWidth - Look.controlRowPaddingX
        if let button = sendOrStop {
            button.frame = NSRect(x: right - button.diameter, y: center - button.diameter / 2, width: button.diameter, height: button.diameter)
            right = button.frame.minX - Look.sendLeft - gap
        }
        if let button = dictateButton, !button.isHidden {
            button.frame = NSRect(x: right - Look.micButton, y: center - Look.micButton / 2, width: Look.micButton, height: Look.micButton)
            right = button.frame.minX - Look.micLeft
        }
        if let label = hostLabel, !label.isHidden {
            let height = ceil(label.fittingSize.height)
            label.frame = NSRect(x: right - hostWidth, y: center - height / 2, width: hostWidth, height: height)
        }
    }

    private func layoutQueue(boxX: CGFloat, boxWidth: CGFloat, boxHeight: CGFloat) {
        let composerTop = Look.composerBottomPadding + boxHeight + queueHeight
        for (index, row) in queueRowViews.enumerated() {
            let y = composerTop - CGFloat(index) * (Look.queueRowHeight + Look.queueGap) - Look.queueRowHeight
            row.frame = NSRect(x: boxX, y: y, width: boxWidth, height: Look.queueRowHeight)
        }
    }

    // MARK: - Actions

    @objc private func sendPressed() {
        guard isSendOn else { return }
        sendCurrentText()
    }

    @objc private func stopPressed() {
        onAction?(.stop)
    }

    @objc private func attachPressed() {
        onAction?(.attach)
    }

    @objc private func toolsPressed(_ sender: NSButton) {
        guard sender === toolsButton, sender.isEnabled, !sender.isHiddenOrHasHiddenAncestor,
              !sender.visibleRect.isEmpty, let toolsTarget else { return }
        openTools?(toolsTarget)
    }

    @objc private func dictatePressed() {
        onAction?(.dictate)
    }

    @objc private func dictateCancelPressed() {
        onAction?(.dictateCancel)
    }

    @objc private func dictateDonePressed() {
        guard storedModel.dictation?.isFinishing == false else { return }
        onAction?(.dictateDone)
    }

    @objc private func modelItemPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onAction?(.pickModel(id))
    }

    private func appendNewChatModels() {
        for item in freshModelItems { item.menu?.removeItem(item) }
        freshModelItems = []
        guard let menu = modelPill?.menu, !storedModel.newChatModels.isEmpty else { return }
        menu.delegate = self
        // Another agent's model starts a fresh chat; this chat keeps its agent.
        for group in NewChatModel.byAgent(storedModel.newChatModels) {
            let heading = NSMenuItem(title: "New \(group.first?.agentName ?? "") chat", action: nil, keyEquivalent: "")
            heading.isEnabled = false
            freshModelItems += [NSMenuItem.separator(), heading]
            for choice in group {
                let item = NSMenuItem(title: choice.name, action: #selector(freshModelPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = choice
                item.isEnabled = storedModel.isEnabled
                freshModelItems.append(item)
            }
        }
        for item in freshModelItems { menu.addItem(item) }
        if let open = webMenu, webMenuPicker == ComposerID.model {
            open.replaceSource(menu)
            placeWebMenu()
        }
    }

    private var freshModelItems: [NSMenuItem] = []

    @objc private func freshModelPicked(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? NewChatModel else { return }
        onAction?(.newChatModel(choice))
    }

    @objc private func effortItemPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onAction?(.pickEffort(id))
    }

    @objc private func retryModelsPicked(_ sender: NSMenuItem) {
        onAction?(.retryModels)
    }

    /// "Another model…": the popover with the field, at the model pill.
    @objc private func anotherModelPicked(_ sender: NSMenuItem) {
        guard let pill = modelPill else { return }
        makeModelNameForm().show(at: pill, in: self)
    }

    /// The form of "Another model…", made once and wired to `onAction`. Apart
    /// from `anotherModelPicked` so that the tests can reach the popover
    /// without showing it.
    func makeModelNameForm() -> ModelNameForm {
        let form = modelNameForm ?? ModelNameForm()
        form.onUse = { [weak self] name in self?.onAction?(.pickModel(name)) }
        modelNameForm = form
        anotherModelPopover = form.popover
        return form
    }

    @objc private func accountItemPicked(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        guard name != storedModel.account else { return }
        onAction?(.pickAccount(name))
    }

    @objc private func removeAttachmentPressed(_ sender: NSButton) {
        guard sender.isDescendant(of: self), let id = sender.identifier?.rawValue,
              id.hasPrefix("composer.removeAttachment.") else { return }
        onAction?(.removeAttachment(String(id.dropFirst("composer.removeAttachment.".count))))
    }

    @objc private func cancelQueuedPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, id.hasPrefix("composer.cancelQueued.") else { return }
        onAction?(.cancelQueued(String(id.dropFirst("composer.cancelQueued.".count))))
    }

    @objc private func steerQueuedPressed(_ sender: NSButton) {
        let prefix = ComposerID.steerQueued("")
        guard let id = sender.identifier?.rawValue, id.hasPrefix(prefix) else { return }
        onAction?(.steerQueued(String(id.dropFirst(prefix.count))))
    }

    // MARK: - The paste

    /// The paste of the text view: files, pictures, then text. The text is
    /// returned for the text view to put in at the selection; the other
    /// cases send `.paste` and change nothing.
    fileprivate func pasteToInsert() -> String? {
        guard storedModel.isEnabled else { return nil }
        if let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            let urls = objects.compactMap { ($0 as? NSURL).map { $0 as URL } }
            if !urls.isEmpty {
                onAction?(.paste(urls.map { .file($0) }))
                return nil
            }
        }
        if let data = pasteboard.data(forType: .png) {
            onAction?(.paste([.image(data, mediaType: "image/png")]))
            return nil
        }
        if let tiff = pasteboard.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            onAction?(.paste([.image(png, mediaType: "image/png")]))
            return nil
        }
        return pasteboard.string(forType: .string)
    }

    // MARK: - The pieces of the row

    private func makeLabel(_ string: String, font: NSFont, color: NSColor, truncating: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = font
        label.textColor = color
        label.isEditable = false
        label.isBezeled = false
        label.drawsBackground = false
        label.isSelectable = false
        label.maximumNumberOfLines = 1
        label.lineBreakMode = truncating ? .byTruncatingTail : .byClipping
        return label
    }

    private func makePickerPill(id: String, text: String, weight: NSFont.Weight, color: NSColor, choices: [AgentChoice], current: String, selector: Selector) -> PickerPill {
        let pill = PickerPill(text: text, weight: weight, color: color)
        pill.identifier = NSUserInterfaceItemIdentifier(id)
        let menu = NSMenu()
        for choice in choices {
            let item = NSMenuItem(title: choice.name, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = choice.id
            item.state = choice.id == current ? .on : .off
            if #available(macOS 14.4, *), !choice.note.isEmpty {
                item.subtitle = choice.note
            }
            menu.addItem(item)
        }
        pill.menu = menu
        return pill
    }

    private func makeAccountPill() -> PickerPill {
        let pill = PickerPill(text: ChatAccounts.label(storedModel.account), weight: .regular, color: Theme.Color.soft)
        pill.identifier = NSUserInterfaceItemIdentifier(ComposerID.account)
        let menu = NSMenu()
        for name in storedModel.accounts {
            let item = NSMenuItem(title: ChatAccounts.label(name), action: #selector(accountItemPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == storedModel.account ? .on : .off
            menu.addItem(item)
        }
        pill.menu = menu
        return pill
    }

    private func makeRoundButton(
        id: String, symbol: String, icon: CGFloat, diameter: CGFloat, color: NSColor, background: NSColor?, selector: Selector,
        weight: NSFont.Weight = .regular
    ) -> RoundButton {
        // Attach and dictate are the web's rounded squares (270); send stays round.
        let square = background == nil ? Look.iconButtonRadius : .greatestFiniteMagnitude
        let button = RoundButton(diameter: diameter, radius: min(diameter / 2, square))
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: icon, weight: weight))
        button.contentTintColor = color
        button.baseBackground = background
        button.target = self
        button.action = selector
        return button
    }
}

// MARK: - The dictation bar (part 28)

extension ComposerView {
    /// ✕, the level and the time; after ✓ the spinner and "Transcribing…".
    /// ✓ is made in the place of send (`buildSendOrStop`).
    private func buildDictationBar(_ dictation: ComposerDictation) {
        // The pickers are gone: a menu that one of them opened goes with them.
        closeWebMenu()
        let cancel = makeRoundButton(
            id: ComposerID.dictateCancel, symbol: "xmark", icon: Look.attachIcon, diameter: Look.attachButton,
            color: Theme.Color.mute, background: nil, selector: #selector(dictateCancelPressed))
        cancel.toolTip = "Cancel: the text goes back to what it was (Esc)"
        cancel.setAccessibilityLabel("Cancel dictation")
        dictateCancelButton = cancel
        addControl(cancel)

        if dictation.isFinishing {
            let side = Look.modelSpinnerSize
            let spinner = StartSpinner(frame: NSRect(x: 0, y: 0, width: side, height: side), color: Theme.Color.soft)
            spinner.identifier = NSUserInterfaceItemIdentifier(ComposerID.dictateSpinner)
            statusSpinner = spinner
            addControl(spinner)
            let label = makeLabel(Self.transcribing, font: Theme.Font.ui(Look.controlSize), color: Theme.Color.mute, truncating: true)
            label.identifier = NSUserInterfaceItemIdentifier(ComposerID.dictateStatus)
            statusLabel = label
            addControl(label)
            return
        }
        let meter = DictationMeter()
        meter.identifier = NSUserInterfaceItemIdentifier(ComposerID.dictateLevel)
        meter.level = dictation.level
        levelMeter = meter
        addControl(meter)
        let time = makeLabel(
            Self.elapsedText(now().timeIntervalSince(dictation.startedAt)),
            font: NSFont.monospacedDigitSystemFont(ofSize: Look.controlSize, weight: .regular), color: Theme.Color.soft)
        time.identifier = NSUserInterfaceItemIdentifier(ComposerID.dictateTime)
        timeLabel = time
        addControl(time)
    }

    /// What the bar says after ✓, while the last words come.
    static let transcribing = "Transcribing…"

    /// The time since the tap, in whole seconds: "0:12", "1:05", "10:00".
    static func elapsedText(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// ✕ at the left and ✓ at the right always stay. Between them, the time
    /// before ✓, then the level in the room that is left; the level goes
    /// first, then the time, when the box is too narrow. After ✓: the
    /// spinner and "Transcribing…", cut with "…".
    private func layoutDictationBar(boxWidth: CGFloat) {
        let center = 1 + Look.controlRowBottom + Look.controlRowHeight / 2
        let gap = Look.dictationGap
        var left = Look.controlRowPaddingX
        if let cancel = dictateCancelButton {
            cancel.frame = NSRect(x: left, y: center - Look.attachButton / 2, width: Look.attachButton, height: Look.attachButton)
            left = cancel.frame.maxX + gap
        }
        var right = boxWidth - Look.controlRowPaddingX
        if let done = sendOrStop {
            done.frame = NSRect(x: right - done.diameter, y: center - done.diameter / 2, width: done.diameter, height: done.diameter)
            right = done.frame.minX - gap
        }
        if let spinner = statusSpinner {
            let side = spinner.frame.width
            spinner.frame.origin = NSPoint(x: left, y: (center - side / 2).rounded())
            let fits = spinner.frame.maxX <= right
            if spinner.isHidden == fits { spinner.isHidden = !fits }
            if let label = statusLabel {
                let x = spinner.frame.maxX + Look.dictationStatusGap
                let size = fittedSize(label)
                let width = min(size.width + 2, max(0, right - x))
                // A label of a few points would show only "…".
                let shows = fits && width >= size.width / 3
                if label.isHidden == shows { label.isHidden = !shows }
                label.frame = NSRect(x: x, y: center - size.height / 2, width: width, height: size.height)
            }
        }
        if let time = timeLabel {
            let size = fittedSize(time)
            let width = size.width + 2
            let fits = right - width >= left
            if time.isHidden == fits { time.isHidden = !fits }
            time.frame = NSRect(x: right - width, y: center - size.height / 2, width: width, height: size.height)
            if fits { right = time.frame.minX - gap }
        }
        if let meter = levelMeter {
            let width = right - left
            let shows = width >= Look.dictationLevelMinWidth
            if meter.isHidden == shows { meter.isHidden = !shows }
            meter.frame = NSRect(x: left, y: center - Look.controlRowHeight / 2, width: max(0, width), height: Look.controlRowHeight)
        }
    }

    /// While the mic listens, the time is said again at each whole second since the tap.
    private func countWhileDictating() {
        guard let dictation = storedModel.dictation, !dictation.isFinishing else {
            dictationTicker?.cancel()
            dictationTicker = nil
            return
        }
        refreshDictationTime()
        guard dictationTicker == nil else { return }
        dictationTicker = Task { [weak self] in
            while !Task.isCancelled, let wait = self?.untilNextDictationSecond() {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.refreshDictationTime()
            }
            if !Task.isCancelled { self?.dictationTicker = nil }
        }
    }

    /// The time until the count grows by one. `nil`: the mic does not listen.
    private func untilNextDictationSecond() -> TimeInterval? {
        guard let dictation = storedModel.dictation, !dictation.isFinishing else { return nil }
        let waited = max(0, now().timeIntervalSince(dictation.startedAt))
        return waited.rounded(.down) + 1 - waited
    }

    /// The time says the whole seconds since the tap, at the time of `now`.
    func refreshDictationTime() {
        guard let label = timeLabel, let dictation = storedModel.dictation else { return }
        let text = Self.elapsedText(now().timeIntervalSince(dictation.startedAt))
        guard label.stringValue != text else { return }
        label.stringValue = text
        // "9:59" to "10:00" is wider.
        needsLayout = true
    }

    /// The line under the text of a dictation that ended early, while the
    /// mic does not listen again.
    private func buildError() {
        guard storedModel.dictation == nil, let text = storedModel.dictationError, !text.isEmpty else {
            errorLabel?.removeFromSuperview()
            errorLabel = nil
            return
        }
        let label: NSTextField
        if let existing = errorLabel {
            label = existing
        } else {
            label = NSTextField(wrappingLabelWithString: "")
            label.identifier = NSUserInterfaceItemIdentifier(ComposerID.dictateError)
            label.font = Theme.Font.ui(Look.dictationErrorSize)
            label.textColor = Theme.Color.del
            label.isEditable = false
            label.isSelectable = false
            label.drawsBackground = false
            label.isBezeled = false
            label.maximumNumberOfLines = Look.dictationErrorMaxLines
            label.lineBreakMode = .byWordWrapping
            label.cell?.truncatesLastVisibleLine = true
            box.addSubview(label)
            errorLabel = label
        }
        if label.stringValue != text { label.stringValue = text }
    }

    /// The room of the line under the text, with the space above it, at
    /// the width of the text: 0 with no line.
    private func errorBlock(textWidth: CGFloat) -> CGFloat {
        guard let label = errorLabel, let cell = label.cell, let font = label.font else { return 0 }
        let line = ceil(font.ascender - font.descender + font.leading)
        let measured = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)).height)
        return Look.dictationErrorTop + min(max(line, measured), line * CGFloat(Look.dictationErrorMaxLines))
    }
}

extension ComposerView: NSMenuDelegate {
    /// The model menu opens: its owner asks the host for the list. A list
    /// that comes while it is open changes the items of the same menu in
    /// place (`refreshListMenu`).
    public func menuWillOpen(_ menu: NSMenu) {
        if menu === listMenu { onAction?(.modelMenuOpened) }
        if !storedModel.newChatModels.isEmpty { onAction?(.newChatMenuOpened) }
    }
}

extension ComposerView: NSTextViewDelegate {
    public func textDidChange(_ notification: Notification) {
        guard !isRendering else { return }
        updatePlaceholder()
        onAction?(.draftChanged(textView.string))
        buildControls()
        offerSlash()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    public func textDidBeginEditing(_ notification: Notification) {
        box.layer?.borderColor = border(typing: true).cgColor
    }

    public func textDidEndEditing(_ notification: Notification) {
        closeSlash()
        box.layer?.borderColor = border(typing: false).cgColor
    }
}

// MARK: - The text view

/// The text view of the composer. It gives Return to the composer first, and
/// it reads the pasteboard of the composer.
final class ComposerTextView: NSTextView {
    weak var composer: ComposerView?

    static func make() -> ComposerTextView {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        manager.addTextContainer(container)
        let view = ComposerTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.allowsUndo = true
        view.font = Theme.Font.ui(Look.composerTextSize)
        view.textColor = Theme.Color.text
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Look.composerLineHeight
        style.maximumLineHeight = Look.composerLineHeight
        view.defaultParagraphStyle = style
        view.typingAttributes = [
            .font: Theme.Font.ui(Look.composerTextSize),
            .foregroundColor: Theme.Color.text,
            .paragraphStyle: style,
        ]
        return view
    }

    override func keyDown(with event: NSEvent) {
        if composer?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let composer else { return }
        if let string = composer.pasteToInsert() {
            insertText(string, replacementRange: selectedRange())
        }
    }
}

// MARK: - The small views

/// A pill with a menu: the pointer over it shows `hoverWash` behind it, and a
/// click opens the menu. A pill is an `NSControl`, so `isEnabled` says if it
/// can be clicked.
@MainActor
private final class PickerPill: NSControl {
    /// As wide as the whole text.
    let preferredWidth: CGFloat
    /// Card A42: the narrowest the pill can be, its text then "…".
    let minimumWidth: CGFloat
    private let label: NSTextField
    private let chevron = NSImageView()

    init(text: String, weight: NSFont.Weight, color: NSColor) {
        label = NSTextField(labelWithString: text)
        label.font = Theme.Font.ui(Look.controlSize, weight)
        label.textColor = color
        label.isEditable = false
        label.isBezeled = false
        label.drawsBackground = false
        label.isSelectable = false
        label.maximumNumberOfLines = 1
        // Card A42: a pill narrower than its text cuts it at its end.
        label.lineBreakMode = .byTruncatingTail
        let chrome = Look.pillPaddingX + Look.pillPaddingRight + 2 + Look.pillGap + Look.pillChevron
        preferredWidth = chrome + ceil(label.fittingSize.width)
        minimumWidth = chrome + ceil(shellTextSize("…", font: Theme.Font.ui(Look.controlSize, weight)).width)
        super.init(frame: .zero)
        cell = NSCell()
        wantsLayer = true
        layer?.cornerRadius = Look.pillRadius
        addSubview(label)
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Look.pillChevron, weight: .regular))
        chevron.contentTintColor = Theme.Color.mute
        addSubview(chevron)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PickerPill is made in code")
    }

    override func layout() {
        super.layout()
        // Card A42: the text gets what the pill leaves it, and the whole
        // text is the tooltip of a pill that cuts it.
        let fullWidth = ceil(label.fittingSize.width) + 2
        let room = max(0, bounds.width - Look.pillPaddingX - Look.pillPaddingRight - Look.pillGap - Look.pillChevron)
        let labelWidth = min(fullWidth, room)
        // Set only when it changes: a new tooltip is work for AppKit.
        let tip = labelWidth < fullWidth ? label.stringValue : nil
        if toolTip != tip { toolTip = tip }
        let labelHeight = ceil(label.fittingSize.height)
        label.frame = NSRect(x: Look.pillPaddingX, y: (bounds.height - labelHeight) / 2, width: labelWidth, height: labelHeight)
        chevron.frame = NSRect(
            x: label.frame.maxX + Look.pillGap,
            y: (bounds.height - Look.pillChevron) / 2,
            width: Look.pillChevron,
            height: Look.pillChevron)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Card A912. In the web's look a click calls this in place of the
    /// system menu: the composer draws the menu.
    var onOpen: ((PickerPill) -> Void)?
    /// While its menu is open the pill keeps the wash behind it (686).
    var showsOpen = false {
        didSet { if showsOpen != oldValue { layer?.backgroundColor = (showsOpen ? Theme.Color.hoverWash : NSColor.clear).cgColor } }
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = (showsOpen ? Theme.Color.hoverWash : NSColor.clear).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let menu else { return }
        if let onOpen {
            onOpen(self)
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.minY), in: self)
    }
}

private final class ComposerMenuContent: NSView {
    override var isFlipped: Bool { true }
}

/// Card A912. The menu of a picker in the web's look (`Menu` and `MenuItem`,
/// 636 to 662): a panel on `raised` with corners of `menuRadius`, a line of
/// 1 in `line` and a deep shadow; the head of its group in `mute`; a row for
/// each item of `menu`: its title in `text`, its note in `mute`, a check at
/// the right end of the chosen one; a line for a separator. An item that is
/// a view (the models that load) shows that view. The items stay those of
/// the `NSMenu`: a pick is `performActionForItem(at:)` through `onPick`.
@MainActor
final class ComposerMenuView: NSView {
    /// The menu whose items the view shows.
    private(set) var source: NSMenu
    let menuWidth: CGFloat
    private let head: String?
    var onPick: ((Int) -> Void)?
    var onClose: (() -> Void)?
    private(set) var preferredHeight: CGFloat = 0
    private var rows: [ComposerMenuRow] = []
    private var highlighted: Int?
    private let scroll = NSScrollView()
    private let scrollContent = ComposerMenuContent()
    private let scrolling: Bool
    var scrolls: Bool { scrolling || source.items.contains { $0.representedObject is NewChatModel } }

    init(menu: NSMenu, head: String?, width: CGFloat, scrolling: Bool = false) {
        self.scrolling = scrolling
        source = menu
        self.head = head
        menuWidth = width
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ComposerID.menu)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Look.menuRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.Color.line.cgColor
        // The web's two shadows, as one: deep and soft, under the panel. Card A958: in the color and the
        // strength of the theme's deep shadow under a panel, which its depth sets.
        if let deep = Theme.style.panelShadow.last {
            layer?.shadowColor = deep.color.color().cgColor
            layer?.shadowOpacity = Float(deep.alpha)
        }
        layer?.shadowRadius = 22
        layer?.shadowOffset = CGSize(width: 0, height: -14)
        setAccessibilityRole(.menu)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ComposerMenuView is made in code") }

    override var isFlipped: Bool { true }

    /// A Claude menu is rebuilt when another agent's live catalog arrives.
    /// Keep both its rows and their click targets on that same menu.
    func replaceSource(_ menu: NSMenu) {
        source = menu
        reload()
    }

    /// Makes the rows again from the items of `source`.
    func reload() {
        subviews.forEach { $0.removeFromSuperview() }
        scrollContent.subviews.forEach { $0.removeFromSuperview() }
        let content: NSView = scrolls ? scrollContent : self
        if scrolls {
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.documentView = scrollContent
            addSubview(scroll)
        }
        rows = []
        highlighted = nil
        let pad = Look.menuPadding
        let inner = menuWidth - 2 * pad
        var y = pad
        if let head {
            let label = NSTextField(labelWithString: head)
            label.font = Theme.Font.ui(Look.menuHeadSize)
            label.textColor = Theme.Color.mute
            let height = ceil(label.fittingSize.height)
            y += Look.menuHeadTop
            label.frame = NSRect(x: pad + Look.menuRowPaddingX, y: y, width: inner - 2 * Look.menuRowPaddingX, height: height)
            content.addSubview(label)
            y += height + Look.menuHeadBottom
        }
        for (index, item) in source.items.enumerated() {
            if item.isSeparatorItem {
                let line = NSView(frame: NSRect(x: pad + Look.menuRowPaddingX, y: y + Look.menuSeparatorSpace, width: inner - 2 * Look.menuRowPaddingX, height: 1))
                line.wantsLayer = true
                line.layer?.backgroundColor = Theme.Color.line.cgColor
                content.addSubview(line)
                y += 2 * Look.menuSeparatorSpace + 1
                continue
            }
            if let view = item.view {
                // The row of the models that load: its text in line with the others'.
                view.removeFromSuperview()
                view.frame = NSRect(x: pad + Look.menuRowPaddingX - Look.pillPaddingX, y: y, width: inner, height: Look.menuRowHeight)
                content.addSubview(view)
                y += Look.menuRowHeight
                continue
            }
            let row = ComposerMenuRow(item: item, index: index, width: inner)
            row.frame = NSRect(x: pad, y: y, width: inner, height: Look.menuRowHeight)
            row.onPick = { [weak self] in self?.onPick?(index) }
            row.onHover = { [weak self, weak row] in
                guard let self, let row else { return }
                self.highlight(self.rows.firstIndex { $0 === row })
            }
            content.addSubview(row)
            rows.append(row)
            y += Look.menuRowHeight
        }
        preferredHeight = y + pad
        scrollContent.frame = NSRect(x: 0, y: 0, width: menuWidth, height: preferredHeight)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if scrolls { scroll.frame = bounds }
    }

    private func highlight(_ index: Int?) {
        highlighted = index
        for (place, row) in rows.enumerated() { row.isHighlighted = place == index }
        if scrolls, let index, rows.indices.contains(index) { rows[index].scrollToVisible(rows[index].bounds) }
    }

    /// The arrows move the highlight over the items that can be picked.
    func moveHighlight(by step: Int) {
        let enabled = rows.indices.filter { rows[$0].item.isEnabled }
        guard !enabled.isEmpty else { return }
        let current = highlighted.flatMap { enabled.firstIndex(of: $0) }
        let next = current.map { max(0, min(enabled.count - 1, $0 + step)) } ?? (step > 0 ? 0 : enabled.count - 1)
        highlight(enabled[next])
    }

    func pickHighlighted() {
        guard let highlighted, rows.indices.contains(highlighted), rows[highlighted].item.isEnabled else { return }
        onPick?(rows[highlighted].index)
    }

    // The keyboard, as in a system menu: the arrows move, Return picks,
    // Escape closes.
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onClose?()
        case 125: moveHighlight(by: 1)
        case 126: moveHighlight(by: -1)
        case 36, 76: pickHighlighted()
        default: super.keyDown(with: event)
        }
    }
}

/// One item of a `ComposerMenuView`.
@MainActor
final class ComposerMenuRow: NSView {
    let item: NSMenuItem
    let index: Int
    var onPick: (() -> Void)?
    var onHover: (() -> Void)?
    var isHighlighted = false {
        didSet { layer?.backgroundColor = (isHighlighted ? Theme.Color.hoverWash : NSColor.clear).cgColor }
    }

    init(item: NSMenuItem, index: Int, width: CGFloat) {
        self.item = item
        self.index = index
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Look.menuRowHeight))
        identifier = NSUserInterfaceItemIdentifier(ComposerID.menuItem(index))
        wantsLayer = true
        layer?.cornerRadius = Look.menuRowRadius
        let height = Look.menuRowHeight
        var x = Look.menuRowPaddingX
        var right = width - Look.menuRowPaddingX
        if item.state == .on {
            let check = NSImageView(frame: NSRect(x: right - Look.menuCheck, y: (height - Look.menuCheck) / 2, width: Look.menuCheck, height: Look.menuCheck))
            check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Chosen")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Look.menuCheck - 2, weight: .medium))
            check.contentTintColor = Theme.Color.text
            addSubview(check)
            right = check.frame.minX - Look.menuRowGap
        }
        let title = NSTextField(labelWithString: "")
        if item.attributedTitle != nil, let attributed = item.attributedTitle {
            title.attributedStringValue = attributed
        } else {
            title.stringValue = item.title
            title.font = Theme.Font.ui(Look.menuRowSize)
            title.textColor = item.isEnabled ? Theme.Color.text : Theme.Color.mute
        }
        title.lineBreakMode = .byTruncatingTail
        let titleSize = title.fittingSize
        let titleWidth = min(ceil(titleSize.width), right - x)
        title.frame = NSRect(x: x, y: ((height - titleSize.height) / 2).rounded(), width: titleWidth, height: titleSize.height)
        addSubview(title)
        x = title.frame.maxX + Look.menuRowGap
        var note = ""
        if #available(macOS 14.4, *) { note = item.subtitle ?? "" }
        if !note.isEmpty, x < right {
            let label = NSTextField(labelWithString: note)
            label.font = Theme.Font.ui(Look.menuNoteSize)
            label.textColor = Theme.Color.mute
            label.lineBreakMode = .byTruncatingTail
            let size = label.fittingSize
            label.frame = NSRect(x: x, y: ((height - size.height) / 2).rounded(), width: min(ceil(size.width), right - x), height: size.height)
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(item.title)
        setAccessibilityEnabled(item.isEnabled)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ComposerMenuRow is made in code") }

    override var isFlipped: Bool { true }

    /// The labels take no click: the row does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        if item.isEnabled { onHover?() }
    }

    /// The press waits for its release, as a menu's does.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard item.isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPick?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard item.isEnabled else { return false }
        onPick?()
        return true
    }
}

/// The popover of "Another model…" (card A39): a field for the name of a
/// model and the button "Use". A text field in an open menu does not take
/// keys reliably, so the field is here.
@MainActor
final class ModelNameForm: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    let popover = NSPopover()
    let field = NSTextField()
    let useButton = NSButton()
    var onUse: (@MainActor (String) -> Void)?

    override init() {
        super.init()
        let pad = Look.pillPaddingX
        let title = NSAttributedString(
            string: "Use",
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: Theme.Color.bg])
        let buttonWidth = ceil(title.size().width) + 2 * Theme.Sheet.buttonPaddingX
        let height = Theme.Sheet.fieldHeight

        field.identifier = NSUserInterfaceItemIdentifier(ComposerID.modelField)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = Theme.Font.ui(Look.controlSize)
        field.placeholderString = "Another model, by its name"
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.target = self
        field.action = #selector(use(_:))
        field.delegate = self
        let fieldWidth = Look.modelMenuWidth - 2 * pad - Look.pillGap - buttonWidth
        field.frame = NSRect(x: pad, y: pad, width: fieldWidth, height: height)

        useButton.isBordered = false
        useButton.attributedTitle = title
        useButton.keyEquivalent = "\r"
        useButton.wantsLayer = true
        useButton.layer?.backgroundColor = Theme.Color.text.cgColor
        useButton.layer?.cornerRadius = Theme.Sheet.buttonRadius
        useButton.target = self
        useButton.action = #selector(use(_:))
        useButton.frame = NSRect(
            x: field.frame.maxX + Look.pillGap, y: pad + (height - Theme.Sheet.buttonHeight) / 2,
            width: buttonWidth, height: Theme.Sheet.buttonHeight)

        let content = NSView(frame: NSRect(x: 0, y: 0, width: Look.modelMenuWidth, height: height + 2 * pad))
        content.addSubview(field)
        content.addSubview(useButton)
        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.contentSize = content.frame.size
        popover.behavior = .transient
        // A close is at once, so that a second "Another model…" does not meet a popover that is still closing.
        popover.animates = false
        popover.delegate = self
    }

    /// Shows the popover at the place of `pill` and puts the cursor in the
    /// field. It is anchored at the composer, with the frame of the pill:
    /// the pill is made again at each render, and a popover whose view
    /// leaves the window closes.
    func show(at pill: NSView, in composer: NSView) {
        if popover.isShown { popover.close() }
        field.stringValue = ""
        popover.show(relativeTo: pill.convert(pill.bounds, to: composer), of: composer, preferredEdge: .maxY)
        field.window?.makeFirstResponder(field)
    }

    func popoverDidShow(_ notification: Notification) {
        field.window?.makeFirstResponder(field)
    }

    /// Escape closes the popover and sends nothing.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        popover.close()
        return true
    }

    @objc func use(_ sender: Any?) {
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        field.stringValue = ""
        popover.close()
        onUse?(name)
    }
}

/// A round button of the control row.
@MainActor
private final class RoundButton: NSButton {
    let diameter: CGFloat
    var baseBackground: NSColor? {
        didSet { applyBackground() }
    }

    init(diameter: CGFloat, radius: CGFloat) {
        self.diameter = diameter
        super.init(frame: .zero)
        wantsLayer = true
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        layer?.cornerRadius = radius
        applyBackground()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RoundButton is made in code")
    }

    private func applyBackground() {
        layer?.backgroundColor = (baseBackground ?? NSColor.clear).cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard baseBackground == nil else { return }
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        applyBackground()
    }
}

/// The chip of an attachment.
@MainActor
private final class ChipView: NSView {
    let preferredWidth: CGFloat
    private let icon = NSImageView()
    private let name: NSTextField
    private let meta: NSTextField
    let closeButton = NSButton()

    init(attachment: ComposerAttachment, sentAsPath: Bool = false) {
        name = NSTextField(labelWithString: attachment.name)
        name.font = Theme.Font.ui(Look.chipNameSize)
        name.textColor = Theme.Color.body
        name.isEditable = false
        name.isBezeled = false
        name.drawsBackground = false
        name.isSelectable = false
        name.maximumNumberOfLines = 1
        name.lineBreakMode = .byTruncatingTail

        meta = NSTextField(labelWithString: "")
        meta.font = Theme.Font.ui(Look.chipMetaSize)
        meta.isEditable = false
        meta.isBezeled = false
        meta.drawsBackground = false
        meta.isSelectable = false
        meta.maximumNumberOfLines = 1
        meta.lineBreakMode = .byClipping

        switch attachment.state {
        case .ready:
            let size = ByteCountFormatter.string(fromByteCount: Int64(attachment.bytes), countStyle: .file)
            meta.stringValue = sentAsPath ? "\(size) · sent as a file path" : size
            meta.textColor = Theme.Color.mute
        case .uploading(let progress):
            meta.stringValue = "\(min(100, max(0, Int((progress * 100).rounded()))))%"
            meta.textColor = Theme.Color.mute
        case .failed(let text):
            meta.stringValue = text
            meta.textColor = Theme.Color.del
        }

        let nameWidth = min(ceil(name.fittingSize.width) + 2, Look.chipNameMaxWidth)
        let metaWidth = ceil(meta.fittingSize.width) + 2
        preferredWidth = Look.chipPaddingX * 2 + Look.chipIcon + Look.chipInnerGap * 3 + nameWidth + metaWidth + 16

        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Look.chipRadius
        identifier = NSUserInterfaceItemIdentifier(ComposerID.attachment(attachment.id))

        let symbol = attachment.dataSymbol ?? (attachment.isImage ? "photo" : "doc")
        if let description = attachment.dataDescription {
            toolTip = description
            setAccessibilityLabel(description)
            closeButton.setAccessibilityLabel("Remove \(attachment.name) from the message")
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Look.chipIcon, weight: .regular))
        icon.contentTintColor = Theme.Color.soft

        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Look.chipMetaSize, weight: .regular))
        closeButton.contentTintColor = Theme.Color.mute
        closeButton.identifier = NSUserInterfaceItemIdentifier(ComposerID.removeAttachment(attachment.id))

        addSubview(icon)
        addSubview(name)
        addSubview(meta)
        addSubview(closeButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChipView is made in code")
    }

    override func layout() {
        super.layout()
        let center = (bounds.height - Look.chipIcon) / 2
        icon.frame = NSRect(x: Look.chipPaddingX, y: center, width: Look.chipIcon, height: Look.chipIcon)
        let nameHeight = ceil(name.fittingSize.height)
        let nameWidth = min(ceil(name.fittingSize.width) + 2, Look.chipNameMaxWidth)
        name.frame = NSRect(x: icon.frame.maxX + Look.chipInnerGap, y: (bounds.height - nameHeight) / 2, width: nameWidth, height: nameHeight)
        let metaHeight = ceil(meta.fittingSize.height)
        let metaWidth = ceil(meta.fittingSize.width) + 2
        meta.frame = NSRect(x: name.frame.maxX + Look.chipInnerGap, y: (bounds.height - metaHeight) / 2, width: metaWidth, height: metaHeight)
        let closeSide: CGFloat = 16
        closeButton.frame = NSRect(x: meta.frame.maxX + Look.chipInnerGap, y: (bounds.height - closeSide) / 2, width: closeSide, height: closeSide)
    }
}

/// The row of a prompt that waits.
@MainActor
private final class QueueRowView: NSView {
    private let state: NSTextField
    private let text: NSTextField
    let cancelButton: NSButton
    /// Card A318. Only while the box can steer, and not while `sending`.
    let steerButton: NSButton?
    /// Card A3002 (CONTRACTS-30.md 10.3 rule 4): a prompt that the owner did
    /// not write names its author before why it waits: "Chief · Sends when
    /// this turn ends". Its text is without the engine's first line.
    private let author: PromptAuthor

    /// `stateText`: "Sending", or why the prompt waits (card A1701).
    /// `steers`: the box can steer (card A318).
    init(entry: ChatQueueRow, state stateText: String, steers: Bool) {
        author = entry.author
        state = NSTextField(labelWithString: Self.words(stateText, author: entry.author))
        state.font = Theme.Font.ui(Look.queueLabelSize)
        state.textColor = Theme.Color.mute
        state.isEditable = false
        state.isBezeled = false
        state.drawsBackground = false
        state.isSelectable = false
        state.maximumNumberOfLines = 1
        state.lineBreakMode = .byTruncatingTail

        let prompt = entry.text.isEmpty
            ? (entry.attachments == 1 ? "1 file" : "\(entry.attachments) files")
            : entry.text
        text = NSTextField(labelWithString: prompt)
        text.font = Theme.Font.ui(Look.queueTextSize)
        text.textColor = Theme.Color.body
        text.isEditable = false
        text.isBezeled = false
        text.drawsBackground = false
        text.isSelectable = false
        text.maximumNumberOfLines = 1
        text.lineBreakMode = .byTruncatingTail

        cancelButton = Self.iconButton("xmark", id: ComposerID.cancelQueued(entry.id))
        cancelButton.isEnabled = !entry.sending
        if steers, !entry.sending {
            let steer = Self.iconButton("arrow.up.to.line", id: ComposerID.steerQueued(entry.id))
            steer.toolTip = "Send into the turn that runs"
            steer.setAccessibilityLabel("Steer")
            steerButton = steer
        } else {
            steerButton = nil
        }

        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        layer?.cornerRadius = Look.queueRowRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.Color.line.cgColor
        identifier = NSUserInterfaceItemIdentifier(ComposerID.queueRow(entry.id))

        addSubview(state)
        addSubview(text)
        if let steerButton { addSubview(steerButton) }
        addSubview(cancelButton)
    }

    /// A button of the row: an SF Symbol of `queueCancelIcon` in `mute`, with no border.
    private static func iconButton(_ symbol: String, id: String) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Look.queueCancelIcon, weight: .regular))
        button.contentTintColor = Theme.Color.mute
        button.identifier = NSUserInterfaceItemIdentifier(id)
        return button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("QueueRowView is made in code")
    }

    /// Card A1701. The words before the prompt change in place: the count
    /// of a wait grows each second.
    func setState(_ text: String) {
        let words = Self.words(text, author: author)
        guard state.stringValue != words else { return }
        state.stringValue = words
        needsLayout = true
    }

    private static func words(_ state: String, author: PromptAuthor) -> String {
        author == .owner ? state : "\(author.name) · \(state)"
    }

    override func layout() {
        super.layout()
        let cancelSide: CGFloat = 20
        cancelButton.frame = NSRect(x: bounds.width - Look.queueRowPaddingX - cancelSide, y: (bounds.height - cancelSide) / 2, width: cancelSide, height: cancelSide)
        // Card A318: the Steer button just left of the "x", in a frame of the same size.
        steerButton?.frame = cancelButton.frame.offsetBy(dx: -cancelSide, dy: 0)
        let buttonsLeft = steerButton?.frame.minX ?? cancelButton.frame.minX
        // Card A1701: a reason is longer than "Queued". It gives way to the
        // prompt's text, down to half of the room.
        let room = max(0, buttonsLeft - Look.queueRowInnerGap - Look.queueRowPaddingX)
        let promptWidth = ceil(text.fittingSize.width) + 2
        let stateWidth = min(ceil(state.fittingSize.width) + 2, max((room / 2).rounded(.down), room - Look.queueRowInnerGap - promptWidth))
        let stateHeight = ceil(state.fittingSize.height)
        state.frame = NSRect(x: Look.queueRowPaddingX, y: (bounds.height - stateHeight) / 2, width: stateWidth, height: stateHeight)
        let textX = state.frame.maxX + Look.queueRowInnerGap
        let textWidth = max(0, buttonsLeft - Look.queueRowInnerGap - textX)
        let textHeight = ceil(text.fittingSize.height)
        text.frame = NSRect(x: textX, y: (bounds.height - textHeight) / 2, width: textWidth, height: textHeight)
    }
}
