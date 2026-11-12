import AppKit
import PitwallKit

// Card A26c. The editor: a file of the workspace that the owner reads,
// edits and saves, in the place of the chat. The code is a `CodeView`
// (card A26b); what a file is and what a save writes is `EditorDocument`
// (PitwallKit). Every size, font and color is in `Theme.Review`,
// `Theme.Code` and `Theme.Color`. CONTRACTS-6.md 3.4 and 3.6.

/// What the editor shows. Its owner (card A35) makes it from `read_file`
/// and from the answers of `write_file`.
public struct EditorModel: Equatable, Sendable {
    /// The file on disk has another text than the one of the owner.
    public struct Conflict: Equatable, Sendable {
        /// The text on disk now ("theirs").
        public var theirs: String
        /// The revision of that text. "Keep mine" writes with it.
        public var revision: String

        public init(theirs: String, revision: String) {
            self.theirs = theirs
            self.revision = revision
        }
    }

    /// The file as it was read or last saved. `nil`: not read yet.
    public var document: EditorDocument?
    /// The poll of the revision saw that the file changed on disk
    /// (CONTRACTS-6.md 3.5 and 3.6). The text of the owner is not replaced.
    public var diskChanged = false
    /// A save answered `written` false: the editor shows both texts.
    public var conflict: Conflict?
    /// A `write_file` is on its way.
    public var isSaving = false
    /// Why the last read or save failed. Empty: it did not.
    public var error = ""
    /// The machine of the workspace, for the foot. Empty: not shown.
    public var hostName = ""
    /// "#rrggbb", the color of the machine. Any other text: `Theme.Color.mute`.
    public var hostColorHex = ""

    public init() {}
}

/// What the owner did in the editor.
public enum EditorAction: Equatable, Sendable {
    /// cmd-S and the button "Save": the text of the code view now. The
    /// owner of the view writes `document.data(for:)` of it with
    /// `document.revision` as `base_revision`.
    case save(String)
    /// "Keep mine": the text of the owner. The owner of the view writes it
    /// again with `conflict.revision`.
    case keepMine(String)
    /// "Take theirs": the owner of the view reads the file again.
    case takeTheirs
    /// "Reload" of the line "Changed on disk": read the file again.
    case reload
    /// The close button.
    case close
    /// The text became different from `document.text` (true), or the same
    /// again (false).
    case dirtyChanged(Bool)
}

/// The identifiers of the views of the editor.
public enum EditorID {
    /// The label of the path.
    public static let path = "editor.path"
    public static let save = "editor.save"
    public static let close = "editor.close"
    /// The line above the code, and its button "Reload".
    public static let notice = "editor.notice"
    public static let reload = "editor.reload"
    /// The `CodeView` of the file.
    public static let code = "editor.code"
    /// The view of a conflict, its two `CodeView`s and its two buttons.
    public static let conflict = "editor.conflict"
    public static let mine = "editor.mine"
    public static let theirs = "editor.theirs"
    public static let keepMine = "editor.keepMine"
    public static let takeTheirs = "editor.takeTheirs"
    /// The labels of the foot.
    public static let language = "editor.language"
    public static let lineEnds = "editor.lineEnds"
    public static let state = "editor.state"
}

/// The editor. The view covers the whole middle pane, on `surface`.
///
/// The view is "dumb" except for its text: the text that the owner types
/// is the one state that it keeps (in its code view). Every click sends an
/// action through `onAction` and changes nothing else. Every button is an
/// `NSControl`. The view lays out with no window on the screen. A label of
/// one line is as wide as its `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, from the top:
///
/// 1. **The head**, as the head of the peek (`Theme.Review.peekHead…`):
///    `peekHeadHeight` high, a line of 1 in `line` under it. From the
///    left, `peekHeadPaddingLeft` from the edge and `peekHeadGap` apart:
///    the icon of the file (`peekIcon`, in `soft`: the SF Symbol
///    `doc.text` for a path that ends in ".md", `curlybraces` for ".json",
///    else `doc`) and the path (`EditorID.path`,
///    `Theme.Font.mono(peekPathSize)`, the folder with its "/" in `mute`
///    and the name in `text`, cut at its start). From the right,
///    `peekHeadPaddingRight` from the edge: the close button
///    (`EditorID.close`, the SF Symbol `xmark` of `peekIcon` in `soft`
///    with `peekIconPadding` around it, sends `.close`), `peekButtonsGap`,
///    and "Save" (`EditorID.save`): `peekButtonHeight` high,
///    `peekButtonPaddingX` at each side, corners of 6, the title in
///    `Theme.Font.ui(peekButtonSize, .medium)`. While it can save: `text`
///    behind and the title in `bg`. Else: `raised` behind, the title in
///    `mute`, not enabled. Its title is "Saving…" while `isSaving`.
/// 2. **The notice**, only when there is one: `Theme.Code.noticeHeight`
///    high, `raised` behind, a line of 1 in `line` under it, a label with
///    the identifier `EditorID.notice` at `noticePaddingX` from the left
///    in `Theme.Font.ui(Theme.Code.noticeSize)`. The first of these:
///    - `error` is not empty: the error, in `del`.
///    - `diskChanged` (and no conflict): "Changed on disk. Reload, or keep
///      yours and save over it" (CONTRACTS-6.md 3.6, with no full stop),
///      in `amber`, and `noticeGap` after it a button "Reload"
///      (`EditorID.reload`, the look of a chip of the header:
///      `Theme.Review.chip…`, the title medium in `text`) that sends
///      `.reload`.
///    - The document is read-only: `document.readOnly.text`, in `soft`.
/// 3. **The code**: a `CodeView` with the identifier `EditorID.code`, down
///    to the foot. Its text is `document.text`, its language
///    `CodeLanguage.of(path:)`, and it can be edited when the document has
///    no `readOnly`. With no document it is empty and cannot be edited.
/// 4. **The foot**, as the foot of the peek (`peekFoot…`): `language.name`
///    or "Plain text" (`EditorID.language`); the line ends
///    (`EditorID.lineEnds`): "LF", "CRLF" or "Mixed line ends"; "UTF-8"
///    (for a document that can be edited). At the right: the dot of the
///    machine and a label (`EditorID.state`), all in `mute`: "Saving…"
///    while `isSaving`; else "Edited" while the text is dirty; else "Saved
///    on <hostName>" (with no host name: "Saved"). With no host name
///    there is no dot. A read-only document shows the host name alone.
///
/// **Dirty.** The text is dirty when the text of the code view is not
/// `document.text`. Each time that this becomes true or false by the hand
/// of the owner, the view sends `.dirtyChanged`.
///
/// **Save.** The view can save when the document can be edited, there is
/// no conflict, `isSaving` is false, and the text is dirty or
/// `diskChanged` is true (the owner saves his text over the change on
/// disk; the host then answers with a conflict). cmd-S (the `.save` of the
/// code view) and the button "Save" then send `.save(text)`. When the
/// view cannot save, they send nothing.
///
/// **A conflict.** While `conflict` is set, the notice and the code are
/// replaced by a view with the identifier `EditorID.conflict`:
/// - A bar of `Theme.Code.noticeHeight`, `raised` behind, a line of 1 in
///   `line` under it: at `noticePaddingX` from the left the text "The file
///   changed on disk while you edited it. Nothing was written." in
///   `amber`; at the right, `noticePaddingX` from the edge and
///   `Theme.Sheet.buttonGap` apart, the buttons "Take theirs"
///   (`EditorID.takeTheirs`, sends `.takeTheirs`) and "Keep mine"
///   (`EditorID.keepMine`, sends `.keepMine` with the text of the owner),
///   as chips of the header; "Keep mine" has `text` behind and its title
///   in `bg`. Both are off while `isSaving`.
/// - Under it two halves of the same width with a line of 1 in `line`
///   between them. Each has a title line of `Theme.Review.peekFootHeight`
///   (`Theme.Font.ui(peekFootSize)`, `mute`, `peekFootPaddingX` from the
///   left): "Yours" at the left and "On disk" at the right. Under each
///   title a `CodeView` that cannot be edited, with the language of the
///   file: `EditorID.mine` with the text of the owner, `EditorID.theirs`
///   with `conflict.theirs`.
///
/// The code view of the file is hidden meanwhile, and keeps its text, its
/// undo stack and its cursor: when the conflict goes away with no new
/// document, the owner is where he was.
@MainActor
public final class EditorView: NSView {
    /// What the view shows. A new value never sends an action.
    ///
    /// The code view gets `document.text` only when the document of the
    /// new value is not equal to the document of the value before (another
    /// file, a reload, a save that was written). A new value that only
    /// changes `isSaving`, `diskChanged`, `conflict` or `error` does not
    /// touch what the owner typed.
    public var model: EditorModel {
        get { notBuilt("A26c") }
        set { notBuilt("A26c") }
    }

    public var onAction: (@MainActor (EditorAction) -> Void)?

    public init(model: EditorModel) {
        notBuilt("A26c")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("EditorView is made in code")
    }

    /// The text of the code view now.
    public var text: String { notBuilt("A26c") }

    /// The text is not `document.text`. False with no document.
    public var isDirty: Bool { notBuilt("A26c") }

    /// A key while the editor is open: the answer of `CodeView.handleKey`
    /// of the code view of the file (cmd-S, cmd-F, cmd-L, cmd-G, Escape
    /// with a bar). While a conflict shows, every key answers false.
    public func handleKey(_ event: NSEvent) -> Bool {
        notBuilt("A26c")
    }
}
