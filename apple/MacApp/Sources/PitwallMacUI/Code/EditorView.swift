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
    /// The file is gone from the disk (card A35): a notice offers "Save as
    /// new file" and "Close". The text of the owner stays.
    public var deleted = false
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
    /// "Reload" of the line "Changed on disk", and "Try again" of a read
    /// that failed: read the file again.
    case reload
    /// "Save as new file" of a file that was deleted on disk: the text of
    /// the code view now. The owner of the view writes it with `create`.
    case saveAsNew(String)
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
    /// The two buttons of the notice of a file that was deleted on disk.
    public static let saveAsNew = "editor.saveAsNew"
    public static let noticeClose = "editor.noticeClose"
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
/// Card A916. An editor made while the dock's window lives is the web's
/// `FilePanel` (`Theme.Code.Web`): on `bg`, with no lines; the head is the
/// path alone (the folders in the web's `mute`, each "/" in its `faint`, the
/// name in `text`, in the interface's face), then "Save" only while there
/// is something to save and the close button as the web's `IconButton`; the
/// code at the web's size; the foot as the web's quiet status bar. Nothing
/// that a click, a key or a save does changes. It takes the colors of a new
/// theme with `applyColors()`.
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
        get { storedModel }
        set { apply(newValue) }
    }

    /// A save was written (card A35): `model.document` is what the host
    /// has now. The code view is not touched, so what the owner typed while
    /// the save was on its way stays, with his undo stack; `isDirty` then
    /// says whether it differs from what was saved. Sends no action.
    public func saved(_ model: EditorModel) {
        shownDocument = model.document
        hasAppliedDocument = true
        apply(model)
    }

    public var onAction: (@MainActor (EditorAction) -> Void)?

    public init(model: EditorModel) {
        super.init(frame: .zero)
        wantsLayer = true
        build()
        apply(model)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("EditorView is made in code")
    }

    /// The text of the code view now.
    public var text: String { codeView.text }

    /// The text is not `document.text`. False with no document.
    public var isDirty: Bool {
        guard let document = storedModel.document else { return false }
        return codeView.text != document.text
    }

    /// A key while the editor is open: the answer of `CodeView.handleKey`
    /// of the code view of the file (cmd-S, cmd-F, cmd-L, cmd-G, Escape
    /// with a bar). While a conflict shows, every key answers false.
    public func handleKey(_ event: NSEvent) -> Bool {
        guard storedModel.conflict == nil else { return false }
        return codeView.handleKey(event)
    }

    // MARK: - The parts

    /// Card A916. True for an editor made while the dock's window lives.
    private let web = Theme.Code.Web.isOn
    private var storedModel = EditorModel()
    private var shownDocument: EditorDocument?
    /// Card A917. The line of a diff that opened the file, until its text is read.
    private var lineToShow: Int?
    private var hasAppliedDocument = false
    private var lastDirty = false

    private let headRule = NSView()
    private let fileIcon = NSImageView()
    private let pathLabel = NSTextField(labelWithString: "")
    /// Card A916: the web's icon button in the dock, design 15's plain one else.
    private lazy var closeButton: NSButton = web ? EditorCloseButton() : NSButton()
    private let saveButton = NSButton()

    private let noticeView = NSView()
    private let noticeLabel = NSTextField(labelWithString: "")
    private let noticeRule = NSView()
    private let reloadButton = NSButton()
    private let saveAsNewButton = NSButton()
    private let noticeCloseButton = NSButton()

    private let codeView = CodeView()

    private let conflictView = NSView()
    private let conflictBar = NSView()
    private let conflictRule = NSView()
    private let conflictLabel = NSTextField(labelWithString: "")
    private let keepMineButton = NSButton()
    private let takeTheirsButton = NSButton()
    private let divider = NSView()
    private let mineTitle = NSTextField(labelWithString: "Yours")
    private let theirsTitle = NSTextField(labelWithString: "On disk")
    private let mineCode = CodeView()
    private let theirsCode = CodeView()

    private let footRule = NSView()
    private let languageLabel = NSTextField(labelWithString: "")
    private let lineEndsLabel = NSTextField(labelWithString: "")
    private let utf8Label = NSTextField(labelWithString: "UTF-8")
    private let hostDot = NSView()
    private let stateLabel = NSTextField(labelWithString: "")

    // MARK: - The model

    private func apply(_ new: EditorModel) {
        let documentChanged = !hasAppliedDocument || new.document != shownDocument
        storedModel = new
        if documentChanged {
            shownDocument = new.document
            hasAppliedDocument = true
            applyDocument(new.document)
        }
        lastDirty = isDirty
        updateViews()
        needsLayout = true
    }

    /// A new document only reaches the code view through here: the owner's
    /// undo stack, his cursor and his scroll place stay when the text is the
    /// same.
    private func applyDocument(_ document: EditorDocument?) {
        codeView.text = document?.text ?? ""
        codeView.language = CodeLanguage.of(path: document?.path ?? "")
        codeView.isEditable = document != nil && document?.readOnly == nil
        if document != nil, let line = lineToShow {
            lineToShow = nil
            codeView.show(line: line, flash: true)
        }
    }

    /// Card A917. Puts the cursor at the start of `line` (from 1), the line
    /// in the middle of the code with the flash of a line of a diff, as the
    /// peek does: the dock opens a clicked line of a diff in the editor, not
    /// in a peek. Before the file is read, the line waits for its text.
    func show(line: Int) {
        guard storedModel.document != nil else {
            lineToShow = line
            return
        }
        lineToShow = nil
        codeView.show(line: line, flash: true)
    }

    private var canSave: Bool {
        guard let document = storedModel.document, document.readOnly == nil else { return false }
        return storedModel.conflict == nil && !storedModel.isSaving && (isDirty || storedModel.diskChanged)
    }

    private func codeAction(_ action: CodeViewAction) {
        switch action {
        case .textChanged:
            codeTextChanged()
        case .save:
            if canSave { onAction?(.save(codeView.text)) }
        }
    }

    private func codeTextChanged() {
        updateViews()
        needsLayout = true
        let now = isDirty
        if now != lastDirty {
            lastDirty = now
            onAction?(.dirtyChanged(now))
        }
    }

    // MARK: - Build

    private func build() {
        headRule.wantsLayer = true

        fileIcon.imageScaling = .scaleProportionallyDown

        pathLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.path)
        pathLabel.font = Theme.Font.mono(Theme.Review.peekPathSize)
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.cell?.isScrollable = false

        configureIconButton(closeButton, id: EditorID.close, symbol: "xmark", action: #selector(closePressed))

        configureChipButton(saveButton, id: EditorID.save, action: #selector(savePressed))

        noticeView.wantsLayer = true
        noticeLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.notice)
        noticeLabel.font = Theme.Font.ui(Theme.Code.noticeSize)
        noticeRule.wantsLayer = true
        configureChipButton(reloadButton, id: EditorID.reload, action: #selector(reloadPressed))
        configureChipButton(saveAsNewButton, id: EditorID.saveAsNew, action: #selector(saveAsNewPressed))
        configureChipButton(noticeCloseButton, id: EditorID.noticeClose, action: #selector(closePressed))

        codeView.identifier = NSUserInterfaceItemIdentifier(EditorID.code)
        codeView.onAction = { [weak self] action in self?.codeAction(action) }

        conflictView.identifier = NSUserInterfaceItemIdentifier(EditorID.conflict)
        conflictBar.wantsLayer = true
        conflictRule.wantsLayer = true
        conflictLabel.font = Theme.Font.ui(Theme.Code.noticeSize)
        configureChipButton(keepMineButton, id: EditorID.keepMine, action: #selector(keepMinePressed))
        configureChipButton(takeTheirsButton, id: EditorID.takeTheirs, action: #selector(takeTheirsPressed))
        divider.wantsLayer = true
        mineTitle.font = Theme.Font.ui(Theme.Review.peekFootSize)
        theirsTitle.font = Theme.Font.ui(Theme.Review.peekFootSize)
        mineCode.identifier = NSUserInterfaceItemIdentifier(EditorID.mine)
        mineCode.isEditable = false
        theirsCode.identifier = NSUserInterfaceItemIdentifier(EditorID.theirs)
        theirsCode.isEditable = false

        footRule.wantsLayer = true
        for label in [languageLabel, lineEndsLabel, utf8Label, stateLabel] {
            label.font = Theme.Font.ui(web ? Theme.Code.Web.footSize : Theme.Review.peekFootSize)
        }
        languageLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.language)
        lineEndsLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.lineEnds)
        stateLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.state)
        hostDot.wantsLayer = true
        hostDot.layer?.cornerRadius = Theme.Review.peekFootDot / 2

        conflictView.addSubview(conflictBar)
        conflictView.addSubview(conflictLabel)
        conflictView.addSubview(keepMineButton)
        conflictView.addSubview(takeTheirsButton)
        conflictView.addSubview(conflictRule)
        conflictView.addSubview(divider)
        conflictView.addSubview(mineTitle)
        conflictView.addSubview(theirsTitle)
        conflictView.addSubview(mineCode)
        conflictView.addSubview(theirsCode)

        noticeView.addSubview(noticeLabel)
        noticeView.addSubview(reloadButton)
        noticeView.addSubview(saveAsNewButton)
        noticeView.addSubview(noticeCloseButton)
        noticeView.addSubview(noticeRule)

        for view in [headRule, fileIcon, pathLabel, closeButton, saveButton, noticeView, codeView, conflictView, footRule, languageLabel, lineEndsLabel, utf8Label, hostDot, stateLabel] {
            addSubview(view)
        }
        conflictView.isHidden = true
        noticeView.isHidden = true
        if web {
            // The web's path line has no glyph and no line under it; its foot no line above.
            for view in [headRule, fileIcon, footRule] { view.isHidden = true }
            saveButton.layer?.cornerRadius = Theme.Code.Web.saveRadius
        }
        paint()
    }

    /// The colors of the parts that `updateViews` does not draw again.
    private func paint() {
        layer?.backgroundColor = (web ? Theme.Color.bg : Theme.Color.surface).cgColor
        for rule in [headRule, noticeRule, conflictRule, divider, footRule] {
            rule.layer?.backgroundColor = Theme.Color.line.cgColor
        }
        fileIcon.contentTintColor = Theme.Color.soft
        closeButton.contentTintColor = Theme.Color.soft
        noticeView.layer?.backgroundColor = Theme.Color.raised.cgColor
        conflictBar.layer?.backgroundColor = Theme.Color.raised.cgColor
        conflictLabel.textColor = Theme.Color.amber
        // In the web's look a chip on the notice's `raised` stands out on `hover`.
        for button in [reloadButton, noticeCloseButton, takeTheirsButton] {
            button.layer?.backgroundColor = (web ? Theme.Color.hover : Theme.Color.raised).cgColor
        }
        let chipFont = Theme.Font.ui(Theme.Review.chipSize, .medium)
        setTitle(keepMineButton, "Keep mine", font: chipFont, color: Theme.Color.bg)
        keepMineButton.layer?.backgroundColor = Theme.Color.text.cgColor
        setTitle(takeTheirsButton, "Take theirs", font: chipFont, color: Theme.Color.text)
        setTitle(reloadButton, "Reload", font: chipFont, color: Theme.Color.text)
        setTitle(saveAsNewButton, "Save as new file", font: chipFont, color: Theme.Color.bg)
        saveAsNewButton.layer?.backgroundColor = Theme.Color.text.cgColor
        setTitle(noticeCloseButton, "Close", font: chipFont, color: Theme.Color.text)
        mineTitle.textColor = Theme.Color.mute
        theirsTitle.textColor = Theme.Color.mute
        for label in [languageLabel, lineEndsLabel, utf8Label, stateLabel] {
            label.textColor = web ? Theme.List.mute : Theme.Color.mute
        }
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds
    /// already, for every part of the editor and its code views. The text
    /// of the owner, his cursor and his undo stack stay. Design 15 never
    /// calls it.
    func applyColors() {
        paint()
        for code in [codeView, mineCode, theirsCode] { code.applyColors() }
        updateViews()
        needsLayout = true
        needsDisplay = true
        closeButton.needsDisplay = true
    }

    private func configureIconButton(_ button: NSButton, id: String, symbol: String, action: Selector) {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.contentTintColor = Theme.Color.soft
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Review.peekIcon, weight: .regular))
        button.target = self
        button.action = action
    }

    private func configureChipButton(_ button: NSButton, id: String, action: Selector) {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.wantsLayer = true
        button.layer?.cornerRadius = Theme.Review.chipRadius
        button.layer?.backgroundColor = Theme.Color.raised.cgColor
        button.target = self
        button.action = action
    }

    private func setTitle(_ button: NSButton, _ title: String, font: NSFont, color: NSColor) {
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
    }

    private func chipWidth(_ title: String, font: NSFont, padding: CGFloat) -> CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: font]).width) + 2 * padding
    }

    // MARK: - What shows

    private func updateViews() {
        updateHead()
        updateSaveButton()
        updateNotice()
        updateConflict()
        updateFoot()
    }

    private func updateHead() {
        let path = storedModel.document?.path ?? ""
        if web {
            pathLabel.attributedStringValue = Self.webPath(path)
            return
        }
        let lower = path.lowercased()
        let symbol = lower.hasSuffix(".md") ? "doc.text" : (lower.hasSuffix(".json") ? "curlybraces" : "doc")
        fileIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Review.peekIcon, weight: .regular))
        let font = Theme.Font.mono(Theme.Review.peekPathSize)
        let slash = path.lastIndex(of: "/")
        let folder = slash.map { String(path[...$0]) } ?? ""
        let name = slash.map { String(path[path.index(after: $0)...]) } ?? path
        let attributed = NSMutableAttributedString(string: folder, attributes: [.font: font, .foregroundColor: Theme.Color.mute])
        attributed.append(NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: Theme.Color.text]))
        pathLabel.attributedStringValue = attributed
    }

    /// Card A916. The web's path (819 to 834): each folder in `mute`, a
    /// "/" `slashSpace` from both its neighbors in `faint`, the name in
    /// `text`. Its characters are the path's own.
    static func webPath(_ path: String) -> NSAttributedString {
        let look = Theme.Code.Web.self
        let font = Theme.Font.ui(look.pathSize)
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let text = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                text.append(NSAttributedString(string: "/", attributes: [.font: font, .foregroundColor: Theme.List.faint, .kern: look.slashSpace]))
            }
            let last = index == parts.count - 1
            let piece = NSMutableAttributedString(string: String(part), attributes: [.font: font, .foregroundColor: last ? Theme.Color.text : Theme.List.mute])
            if !last, piece.length > 0 {
                piece.addAttribute(.kern, value: look.slashSpace, range: NSRange(location: piece.length - 1, length: 1))
            }
            text.append(piece)
        }
        return text
    }

    private func updateSaveButton() {
        let title = storedModel.isSaving ? "Saving…" : "Save"
        if web {
            // Only while there is something to save; "Saving…" quiet until the host answers.
            let font = Theme.Font.ui(Theme.Code.Web.pathSize, .medium)
            setTitle(saveButton, title, font: font, color: canSave ? Theme.Color.bg : Theme.Color.mute)
            saveButton.layer?.backgroundColor = (canSave ? Theme.Color.text : Theme.Color.raised).cgColor
            saveButton.isHidden = !canSave && !storedModel.isSaving
            saveButton.isEnabled = canSave
            return
        }
        let font = Theme.Font.ui(Theme.Review.peekButtonSize, .medium)
        if canSave {
            setTitle(saveButton, title, font: font, color: Theme.Color.bg)
            saveButton.layer?.backgroundColor = Theme.Color.text.cgColor
        } else {
            setTitle(saveButton, title, font: font, color: Theme.Color.mute)
            saveButton.layer?.backgroundColor = Theme.Color.raised.cgColor
        }
        saveButton.isEnabled = canSave
    }

    private func updateNotice() {
        let model = storedModel
        let chipFont = Theme.Font.ui(Theme.Review.chipSize, .medium)
        setTitle(reloadButton, "Reload", font: chipFont, color: Theme.Color.text)
        saveAsNewButton.isHidden = true
        noticeCloseButton.isHidden = true
        if model.deleted, model.conflict == nil {
            // No dead end: the text of the owner can become the file again.
            noticeLabel.stringValue = model.error.isEmpty ? "This file was deleted on disk." : model.error
            noticeLabel.textColor = model.error.isEmpty ? Theme.Color.amber : Theme.Color.del
            reloadButton.isHidden = true
            saveAsNewButton.isHidden = false
            saveAsNewButton.isEnabled = !model.isSaving
            noticeCloseButton.isHidden = false
        } else if !model.error.isEmpty {
            noticeLabel.stringValue = model.error
            noticeLabel.textColor = Theme.Color.del
            // A read that failed can be tried again.
            reloadButton.isHidden = model.document != nil
            setTitle(reloadButton, "Try again", font: chipFont, color: Theme.Color.text)
        } else if model.diskChanged, model.conflict == nil {
            noticeLabel.stringValue = "Changed on disk. Reload, or keep yours and save over it"
            noticeLabel.textColor = Theme.Color.amber
            reloadButton.isHidden = false
        } else if let readOnly = model.document?.readOnly {
            noticeLabel.stringValue = readOnly.text
            noticeLabel.textColor = Theme.Color.soft
            reloadButton.isHidden = true
        } else {
            noticeLabel.stringValue = ""
            reloadButton.isHidden = true
        }
        let hasNotice = model.deleted || !model.error.isEmpty || (model.diskChanged && model.conflict == nil) || model.document?.readOnly != nil
        noticeView.isHidden = !hasNotice || model.conflict != nil
        codeView.isHidden = model.conflict != nil
    }

    private func updateConflict() {
        guard let conflict = storedModel.conflict else {
            conflictView.isHidden = true
            return
        }
        conflictView.isHidden = false
        conflictLabel.stringValue = "The file changed on disk while you edited it. Nothing was written."
        let language = CodeLanguage.of(path: storedModel.document?.path ?? "")
        fillConflictCode(mineCode, codeView.text, language: language)
        fillConflictCode(theirsCode, conflict.theirs, language: language)
        keepMineButton.isEnabled = !storedModel.isSaving
        takeTheirsButton.isEnabled = !storedModel.isSaving
    }

    /// The text of a conflict half. The text view is set directly on purpose:
    /// `CodeView.text` clears the undo stack of the window, which is shared,
    /// and the code view of the file keeps its own stack while the conflict
    /// shows.
    private func fillConflictCode(_ code: CodeView, _ text: String, language: CodeLanguage?) {
        if let textView = findTextView(in: code) {
            if textView.string != text { textView.string = text }
        } else {
            code.text = text
        }
        // The language setter colors the text again, reading the text view.
        code.language = nil
        code.language = language ?? .swift
        code.language = language
        code.needsLayout = true
    }

    private func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for child in view.subviews {
            if let hit = findTextView(in: child) { return hit }
        }
        return nil
    }

    private func updateFoot() {
        let model = storedModel
        languageLabel.stringValue = model.document.flatMap { CodeLanguage.of(path: $0.path) }?.name ?? "Plain text"
        switch model.document?.lineEnds {
        case .lf: lineEndsLabel.stringValue = "LF"
        case .crlf: lineEndsLabel.stringValue = "CRLF"
        case .mixed: lineEndsLabel.stringValue = "Mixed line ends"
        case nil: lineEndsLabel.stringValue = ""
        }
        utf8Label.isHidden = !(model.document != nil && model.document?.readOnly == nil)
        if model.isSaving {
            stateLabel.stringValue = "Saving…"
        } else if isDirty {
            stateLabel.stringValue = "Edited"
        } else if model.document?.readOnly != nil {
            stateLabel.stringValue = model.hostName
        } else {
            stateLabel.stringValue = model.hostName.isEmpty ? "Saved" : "Saved on \(model.hostName)"
        }
        hostDot.isHidden = model.hostName.isEmpty
        hostDot.layer?.backgroundColor = (NSColor(hexString: model.hostColorHex) ?? Theme.Color.mute).cgColor
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        if web {
            layoutTheWebsWay()
            return
        }
        let width = bounds.width
        let height = bounds.height
        let headHeight = Theme.Review.peekHeadHeight
        let footHeight = Theme.Review.peekFootHeight

        let iconSide = Theme.Review.peekIcon
        fileIcon.frame = NSRect(x: Theme.Review.peekHeadPaddingLeft, y: height - (headHeight - iconSide) / 2 - iconSide, width: iconSide, height: iconSide)

        let closeSide = Theme.Review.peekIcon + 2 * Theme.Review.peekIconPadding
        let closeX = width - Theme.Review.peekHeadPaddingRight - closeSide
        closeButton.frame = NSRect(x: closeX, y: height - (headHeight - closeSide) / 2 - closeSide, width: closeSide, height: closeSide)

        let saveFont = Theme.Font.ui(Theme.Review.peekButtonSize, .medium)
        let saveTitle = storedModel.isSaving ? "Saving…" : "Save"
        let saveWidth = chipWidth(saveTitle, font: saveFont, padding: Theme.Review.peekButtonPaddingX)
        let saveMaxX = closeX - Theme.Review.peekButtonsGap
        saveButton.frame = NSRect(
            x: saveMaxX - saveWidth, y: height - (headHeight - Theme.Review.peekButtonHeight) / 2 - Theme.Review.peekButtonHeight,
            width: saveWidth, height: Theme.Review.peekButtonHeight)

        let pathX = fileIcon.frame.maxX + Theme.Review.peekHeadGap
        let pathMaxX = saveButton.frame.minX - Theme.Review.peekHeadGap
        let pathSize = pathLabel.fittingSize
        pathLabel.frame = NSRect(
            x: pathX, y: height - (headHeight - pathSize.height) / 2 - pathSize.height, width: max(0, pathMaxX - pathX), height: pathSize.height)

        headRule.frame = NSRect(x: 0, y: height - headHeight, width: width, height: 1)

        layoutNotice(width: width, height: height, headHeight: headHeight)
        let codeTop = noticeView.isHidden ? headHeight : headHeight + Theme.Code.noticeHeight
        codeView.frame = NSRect(x: 0, y: height - codeTop - (height - footHeight - codeTop), width: width, height: height - footHeight - codeTop)

        layoutConflict(width: width, height: height, headHeight: headHeight, footHeight: footHeight)
        layoutFoot(width: width, height: height, footHeight: footHeight)
    }

    /// Card A916. The web's `FilePanel`: the path line, the code, the quiet foot.
    private func layoutTheWebsWay() {
        let look = Theme.Code.Web.self
        let width = bounds.width
        let height = bounds.height
        let headHeight = look.headHeight
        let footHeight = look.footHeight

        let side = look.button
        let closeX = width - look.buttonRight - side
        closeButton.frame = NSRect(x: closeX, y: height - (headHeight - side) / 2 - side, width: side, height: side)
        var pathMaxX = closeX - look.saveGap
        if !saveButton.isHidden {
            let font = Theme.Font.ui(look.pathSize, .medium)
            let saveWidth = chipWidth(saveButton.attributedTitle.string, font: font, padding: look.savePaddingX)
            saveButton.frame = NSRect(
                x: closeX - look.saveGap - saveWidth, y: height - (headHeight - look.saveHeight) / 2 - look.saveHeight, width: saveWidth,
                height: look.saveHeight)
            pathMaxX = saveButton.frame.minX - look.saveGap
        }
        let pathSize = pathLabel.fittingSize
        pathLabel.frame = NSRect(
            x: look.headPaddingX, y: (height - (headHeight - pathSize.height) / 2 - pathSize.height).rounded(),
            width: max(0, pathMaxX - look.headPaddingX), height: pathSize.height)

        layoutNotice(width: width, height: height, headHeight: headHeight)
        let codeTop = noticeView.isHidden ? headHeight : headHeight + Theme.Code.noticeHeight
        codeView.frame = NSRect(x: 0, y: footHeight, width: width, height: max(0, height - footHeight - codeTop))
        layoutConflict(width: width, height: height, headHeight: headHeight, footHeight: footHeight)

        var x = look.headPaddingX
        for label in [languageLabel, lineEndsLabel, utf8Label] where !label.isHidden {
            let size = label.fittingSize
            label.frame = NSRect(x: x, y: ((footHeight - size.height) / 2).rounded(), width: ceil(size.width), height: size.height)
            x += ceil(size.width) + look.footGap
        }
        let stateSize = stateLabel.fittingSize
        let stateX = width - look.headPaddingX - ceil(stateSize.width)
        stateLabel.frame = NSRect(x: stateX, y: ((footHeight - stateSize.height) / 2).rounded(), width: ceil(stateSize.width), height: stateSize.height)
        let dot = Theme.Review.peekFootDot
        hostDot.frame = NSRect(x: stateX - Theme.Review.peekFootDotGap - dot, y: (footHeight - dot) / 2, width: dot, height: dot)
    }

    /// From the edge to the text of a notice: the web's look lines it up with the path.
    private var noticePaddingX: CGFloat { web ? Theme.Code.Web.headPaddingX : Theme.Code.noticePaddingX }

    private func layoutNotice(width: CGFloat, height: CGFloat, headHeight: CGFloat) {
        let h = Theme.Code.noticeHeight
        noticeView.frame = NSRect(x: 0, y: height - headHeight - h, width: width, height: h)
        let labelSize = noticeLabel.fittingSize
        noticeLabel.frame = NSRect(
            x: noticePaddingX, y: (h - labelSize.height) / 2, width: ceil(labelSize.width), height: labelSize.height)
        noticeRule.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        let chipH = Theme.Review.chipHeight
        let font = Theme.Font.ui(Theme.Review.chipSize, .medium)
        var x = noticeLabel.frame.maxX + Theme.Code.noticeGap
        for button in [reloadButton, saveAsNewButton, noticeCloseButton] where !button.isHidden {
            let wide = chipWidth(button.title, font: font, padding: Theme.Review.chipPaddingX)
            button.frame = NSRect(x: x, y: (h - chipH) / 2, width: wide, height: chipH)
            x += wide + Theme.Review.chipGap
        }
    }

    private func layoutConflict(width: CGFloat, height: CGFloat, headHeight: CGFloat, footHeight: CGFloat) {
        let total = height - footHeight - headHeight
        conflictView.frame = NSRect(x: 0, y: height - headHeight - total, width: width, height: total)
        let barH = Theme.Code.noticeHeight
        conflictBar.frame = NSRect(x: 0, y: total - barH, width: width, height: barH)
        conflictRule.frame = NSRect(x: 0, y: total - barH, width: width, height: 1)

        let labelSize = conflictLabel.fittingSize
        conflictLabel.frame = NSRect(
            x: noticePaddingX, y: total - (barH - labelSize.height) / 2 - labelSize.height, width: ceil(labelSize.width),
            height: labelSize.height)

        let chipH = Theme.Review.chipHeight
        let font = Theme.Font.ui(Theme.Review.chipSize, .medium)
        let keepWidth = chipWidth("Keep mine", font: font, padding: Theme.Review.chipPaddingX)
        let takeWidth = chipWidth("Take theirs", font: font, padding: Theme.Review.chipPaddingX)
        let keepX = width - noticePaddingX - keepWidth
        let takeX = keepX - Theme.Sheet.buttonGap - takeWidth
        keepMineButton.frame = NSRect(x: keepX, y: total - (barH - chipH) / 2 - chipH, width: keepWidth, height: chipH)
        takeTheirsButton.frame = NSRect(x: takeX, y: total - (barH - chipH) / 2 - chipH, width: takeWidth, height: chipH)

        let halfWidth = (width - 1) / 2
        let titleH = Theme.Review.peekFootHeight
        let codeTop = barH + titleH
        let codeHeight = max(0, total - codeTop)
        divider.frame = NSRect(x: halfWidth, y: 0, width: 1, height: total - barH)
        mineTitle.frame = NSRect(x: Theme.Review.peekFootPaddingX, y: total - barH - titleH, width: ceil(mineTitle.fittingSize.width), height: titleH)
        theirsTitle.frame = NSRect(
            x: halfWidth + 1 + Theme.Review.peekFootPaddingX, y: total - barH - titleH, width: ceil(theirsTitle.fittingSize.width), height: titleH)
        mineCode.frame = NSRect(x: 0, y: total - codeTop - codeHeight, width: halfWidth, height: codeHeight)
        theirsCode.frame = NSRect(x: halfWidth + 1, y: total - codeTop - codeHeight, width: width - halfWidth - 1, height: codeHeight)
    }

    private func layoutFoot(width: CGFloat, height: CGFloat, footHeight: CGFloat) {
        footRule.frame = NSRect(x: 0, y: height - footHeight, width: width, height: 1)
        var x = Theme.Review.peekFootPaddingX
        for label in [languageLabel, lineEndsLabel, utf8Label] where !label.isHidden {
            let size = label.fittingSize
            label.frame = NSRect(x: x, y: (footHeight - size.height) / 2, width: ceil(size.width), height: size.height)
            x += ceil(size.width) + Theme.Review.peekFootGap
        }
        let stateSize = stateLabel.fittingSize
        let stateX = width - Theme.Review.peekFootPaddingX - ceil(stateSize.width)
        stateLabel.frame = NSRect(x: stateX, y: (footHeight - stateSize.height) / 2, width: ceil(stateSize.width), height: stateSize.height)
        let dot = Theme.Review.peekFootDot
        hostDot.frame = NSRect(x: stateX - Theme.Review.peekFootDotGap - dot, y: (footHeight - dot) / 2, width: dot, height: dot)
    }

    // MARK: - The actions

    @objc private func closePressed() {
        onAction?(.close)
    }

    @objc private func savePressed() {
        if canSave { onAction?(.save(codeView.text)) }
    }

    @objc private func reloadPressed() {
        onAction?(.reload)
    }

    @objc private func saveAsNewPressed() {
        onAction?(.saveAsNew(codeView.text))
    }

    @objc private func keepMinePressed() {
        onAction?(.keepMine(codeView.text))
    }

    @objc private func takeTheirsPressed() {
        onAction?(.takeTheirs)
    }
}

/// Card A916. The close button of the editor in the web's look: the web's
/// `IconButton`, the dock's X (`DockGlyph.close`) of
/// `Theme.Code.Web.buttonIcon` in the web's `mute`, on `tint` under the
/// pointer.
private final class EditorCloseButton: NSButton {
    private var hovered = false {
        didSet { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let look = Theme.Code.Web.self
        if hovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: look.buttonRadius, yRadius: look.buttonRadius).fill()
        }
        DockGlyph.close.draw(in: bounds, size: look.buttonIcon, color: Theme.List.mute)
    }
}
