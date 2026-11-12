import AppKit
import PitwallKit

// Card A21. The composer: the box under the chat where the owner writes,
// with the prompts that wait above it. Every size, font and color is in
// `Theme.Chat` and `Theme.Color`. CONTRACTS-3.md sections 7.2, 7.4 and 15.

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
    /// The text of the box, as the owner of the view knows it. See
    /// `ComposerView.model` for when the view takes it.
    public var draft = ""
    /// `Chat.model`. Empty: the default.
    public var modelID = ""
    /// `Chat.effort`. Empty: the default.
    public var effort = ""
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
    /// False: the owner cannot write or send (the host is not connected).
    public var isEnabled = true
    /// Shown in the box while it has no text.
    public var placeholder = "Ask for a change, @ for files, / for skills"

    public init() {}

    /// What the model picker shows.
    public var modelLabel: String { AgentModels.name(modelID) }
    /// What the effort picker shows.
    public var effortLabel: String { AgentModels.effortName(effort) }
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
    /// The text of the box changed by the hand of the owner. The whole new text.
    case draftChanged(String)
    /// Send a prompt with this text (without the white space and the line
    /// ends at its two ends) and the attachments that are ready.
    case send(String)
    /// Stop the turn that runs.
    case stop
    /// A choice of the model picker: an `id` of `AgentModels.models`.
    case pickModel(String)
    /// A choice of the effort picker: an `id` of `AgentModels.efforts`.
    case pickEffort(String)
    /// The attach button: the owner of the view opens a file picker.
    case attach
    /// A paste of files or pictures.
    case paste([PastedItem])
    /// The "x" of an attachment (its `id`).
    case removeAttachment(String)
    /// The "x" of a prompt that waits (its `id`).
    case cancelQueued(String)
    /// The microphone. The owner of the view makes the text view the first
    /// responder and calls `NSApp.sendAction(Selector(("startDictation:")),
    /// to: nil, from: nil)`.
    case dictate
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
    public static let attach = "composer.attach"
    public static let dictate = "composer.dictate"
    public static let send = "composer.send"
    public static let stop = "composer.stop"
    /// The label "Runs on <machine>".
    public static let host = "composer.host"
    /// The chip of an attachment, and its "x".
    public static func attachment(_ id: String) -> String { "composer.attachment.\(id)" }
    public static func removeAttachment(_ id: String) -> String { "composer.removeAttachment.\(id)" }
    /// The row of a prompt that waits, and its "x".
    public static func queueRow(_ id: String) -> String { "composer.queueRow.\(id)" }
    public static func cancelQueued(_ id: String) -> String { "composer.cancelQueued.\(id)" }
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
///    is editable when `model.isEnabled`.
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
///
///    From the right: the send button or the stop button; `controlGap`; the
///    dictation button (`ComposerID.dictate`: round, `micButton` wide, the
///    SF Symbol `mic` of `micIcon` in `mute`; it sends `.dictate`);
///    `micLeft`; and, when `model.hostName` is not empty, the label
///    `ComposerID.host` with the text "Runs on <hostName>" in
///    `Theme.Font.ui(runsOnSize)`, `mute`, and before it, `runsOnGap` to its
///    left, a round dot of `runsOnDot` in the color of the host.
///
///    While the pointer is over a pill or a round button of the row,
///    `Theme.Color.hoverWash` is behind it. With `model.isEnabled` false,
///    no control of the row is enabled.
///
/// **The pickers.** Each is an `NSPopUpButton`, or a button with a `menu`
/// that it opens. Beside what AppKit adds, the menu has one item for each
/// choice of `AgentModels.models` (or `AgentModels.efforts`), in order: its
/// title is the name of the choice, its `representedObject` is the `id` of
/// the choice (a `String`), and its `state` is `.on` for the choice whose
/// `id` is `model.modelID` (or `model.effort`). Each item has its own
/// `target` and `action`, so `menu.performActionForItem(at:)` picks it as a
/// click does. On macOS 14.4 and newer the
/// `subtitle` of an item is the note of the choice, when it has one. A
/// choice sends `.pickModel(id)` or `.pickEffort(id)`. The view shows the
/// new choice only when its owner sets a new `model`.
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
/// prompt in the queue.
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
/// left, `queueRowInnerGap` apart: the word "Queued", or "Sending" when
/// `sending` (`Theme.Font.ui(queueLabelSize)`, `mute`); the text of the
/// prompt on one line (`Theme.Font.ui(queueTextSize)`, `body`, cut with "…"
/// when it does not fit; with no text and `attachments` above 0: "1 file",
/// "<n> files"); and at the right end a button with the SF Symbol `xmark`
/// of `queueCancelIcon` in `mute`, the identifier
/// `ComposerID.cancelQueued(id)`, which sends `.cancelQueued(id)`. That
/// button is not enabled while the row is `sending`: the host does not
/// have the prompt yet.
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
        get { notBuilt("A21") }
        set { notBuilt("A21") }
    }

    /// Every click, every change of the text and every paste of files.
    public var onAction: (@MainActor (ComposerAction) -> Void)?

    /// Where a paste reads from. A test gives its own.
    public var pasteboard: NSPasteboard = .general

    /// The text of `model.draft` is in the box from the start.
    public init(model: ComposerModel) {
        notBuilt("A21")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ComposerView is made in code")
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
    public var preferredHeight: CGFloat { notBuilt("A21") }

    /// A key that goes to the text view. The text view (a subclass) calls
    /// it first in `keyDown(with:)`, and passes the event on to `super`
    /// only when the answer is false. A test calls it with an event that
    /// it made.
    ///
    /// Return and the Enter of the number pad (the key codes 36 and 76)
    /// with none of Shift, Option and Control held:
    /// - While the text view has marked text (`hasMarkedText()`: an input
    ///   method, or the dictation of macOS, still composes): false. The
    ///   Return ends the marking and sends nothing.
    /// - Else true, and when send is on, the prompt is sent as the send
    ///   button sends it. When send is off, nothing happens: no line is
    ///   added.
    ///
    /// Every other key, and Return with Shift, Option or Control: false.
    /// (The text view then adds a line for Shift+Return.)
    public func handleKey(_ event: NSEvent) -> Bool {
        notBuilt("A21")
    }
}
