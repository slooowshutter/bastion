import AppKit
import BastionKit

// Card A26c. The editor: a file of the workspace that the owner reads,
// edits and saves, in the place of the chat. The code is a `CodeView`
// (card A26b); what a file is and what a save writes is `EditorDocument`
// (BastionKit). Every size, font and color is in `Theme.Review`,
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
    var fileState: EditorFileState?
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
    /// Card A936. The hint of ⌘-click in the path line.
    public static let hint = "editor.hint"
}

/// The editor: a file's tab of the dock, the web's `FilePanel` (card A916,
/// `Theme.Code`), on `bg`, with no lines. It takes the colors of a new
/// theme with `applyColors()`.
///
/// Card A936. The Editor page of Settings (`EditorSettings`) gives it the
/// size of its code, the columns of a tab, wrapping, the indent guides and
/// the hint of ⌘-click (`EditorID.hint`, "Hold ⌘ and click a name to open
/// its definition", `CodeLook.hintSize` in `Theme.List.mute`, at the right
/// of the path line, `CodeLook.hintGap` from the path and from "Save" or
/// the close button, only while a file is open and the editor is
/// `CodeLook.hintMinWidth` wide or more). A change of a setting shows at
/// once, in the code and in the two halves of a conflict; the owner's text,
/// cursor and undo stack stay.
///
/// The view is "dumb" except for its text: the text that the owner types
/// is the one state that it keeps (in its code view). Every click sends an
/// action through `onAction` and changes nothing else. Every button is an
/// `NSControl`. The view lays out with no window on the screen. A label of
/// one line is as wide as its `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, from the top:
///
/// 1. **The head**, `headHeight` high: the path (`EditorID.path`,
///    `headPaddingX` from the left, in `Theme.Font.ui(pathSize)`: each
///    folder in `Theme.List.mute`, each "/" `slashSpace` from its neighbors
///    in `Theme.List.faint`, the name in `text`, cut at its start). From the
///    right, `buttonRight` from the edge: the close button (`EditorID.close`,
///    `button` square, an X of `buttonIcon` in `Theme.List.mute`,
///    `hoverWash` with corners of `buttonRadius` under the pointer, sends
///    `.close`), `saveGap`, and "Save" (`EditorID.save`), only while it can
///    save or `isSaving`: `saveHeight` high, `savePaddingX` at each side,
///    corners of `saveRadius`, the title in `Theme.Font.ui(pathSize,
///    .medium)`: `text` behind and the title in `bg` while it can save,
///    else `raised` and `mute`, not enabled. Its title is "Saving…" while
///    `isSaving`.
/// 2. **The notice**, only when there is one: `Theme.Code.noticeHeight`
///    high, `raised` behind, a line of 1 in `line` under it, a label with
///    the identifier `EditorID.notice` at `headPaddingX` from the left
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
/// 4. **The foot**, the web's quiet status bar, `footHeight` high, its
///    words in `Theme.Font.ui(footSize)`, `footGap` apart, `headPaddingX`
///    from the sides: `language.name`
///    or "Plain text" (`EditorID.language`); the line ends
///    (`EditorID.lineEnds`): "LF", "CRLF" or "Mixed line ends"; "UTF-8"
///    (for a document that can be edited). At the right: the dot of the
///    machine (`footDot`, `footDotGap` before the label) and a label
///    (`EditorID.state`), all in `Theme.List.mute`: "Saving…"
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
///   `line` under it: at `headPaddingX` from the left the text "The file
///   changed on disk while you edited it. Nothing was written." in
///   `amber`; at the right, `headPaddingX` from the edge and
///   `Theme.Sheet.buttonGap` apart, the buttons "Take theirs"
///   (`EditorID.takeTheirs`, sends `.takeTheirs`) and "Keep mine"
///   (`EditorID.keepMine`, sends `.keepMine` with the text of the owner),
///   as chips of the header; "Keep mine" has `text` behind and its title
///   in `bg`. Both are off while `isSaving`.
/// - Under it two halves of the same width with a line of 1 in `line`
///   between them. Each has a title line of `Theme.Code.conflictTitleHeight`
///   (`Theme.Font.ui(conflictTitleSize)`, `mute`, `conflictTitlePaddingX`
///   from the left): "Yours" at the left and "On disk" at the right. Under each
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

    func bindImports(files: @escaping @MainActor () -> ChatFileListing?,
                     search: @escaping @MainActor (String, String) async -> CodeWorkspaceDefinition?,
                     open: @escaping @MainActor (ChatFileReference) -> Void) {
        codeView.importFiles = files
        codeView.searchDefinition = search
        codeView.onImport = open
    }

    /// Card A936. The store of the Editor page of Settings that this editor follows.
    let settings: EditorSettings

    /// An editor that follows the app's settings (`EditorSettings.shared`).
    public convenience init(model: EditorModel) {
        self.init(model: model, settings: .shared)
    }

    /// Card A936. An editor that follows `settings`: a test gives a store on defaults of its own.
    init(model: EditorModel, settings: EditorSettings) {
        self.settings = settings
        super.init(frame: .zero)
        wantsLayer = true
        build()
        applySettings()
        apply(model)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: EditorSettings.didChange, object: settings)
        NotificationCenter.default.addObserver(self, selector: #selector(fileLayoutChanged), name: AppearanceSettings.layoutDidChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingsChanged(_ note: Notification) {
        applySettings()
    }

    /// Card A936. The settings of now on the code views and the path line.
    private func applySettings() {
        let look = settings.look
        for code in [codeView, mineCode, theirsCode] { code.look = look }
        updateHint()
        needsLayout = true
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("EditorView is made in code")
    }

    /// The text of the code view now.
    public var text: String { codeView.text }

    /// The text is not `document.text`. False with no document.
    ///
    /// Read once for each change of the text (`CodeView.textGeneration`)
    /// and each model, and with no compare when the lengths differ: a key
    /// asks it several times, and the text can be 512 KB (fix wave, item 5).
    public var isDirty: Bool {
        guard let document = storedModel.document else { return false }
        let generation = codeView.textGeneration
        if let known = dirtiness, known.generation == generation { return known.dirty }
        let length = documentLength ?? document.text.utf16.count
        documentLength = length
        let dirty = codeView.textLength != length || codeView.text != document.text
        dirtiness = (generation, dirty)
        return dirty
    }

    /// `isDirty` for the text of a `textGeneration`, and the length of
    /// `document.text`; both forgotten with each new model.
    private var dirtiness: (generation: Int, dirty: Bool)?
    private var documentLength: Int?

    /// A key while the editor is open: the answer of `CodeView.handleKey`
    /// of the code view of the file (cmd-S, cmd-F, cmd-L, cmd-G, Escape
    /// with a bar). While a conflict shows, every key answers false.
    public func handleKey(_ event: NSEvent) -> Bool {
        guard storedModel.conflict == nil else { return false }
        return codeView.handleKey(event)
    }

    // MARK: - The parts

    private var storedModel = EditorModel()
    private var shownDocument: EditorDocument?
    /// Card A917. The line of a diff that opened the file, until its text is read.
    private var lineToShow: Int?
    private var hasAppliedDocument = false
    private var lastDirty = false

    private let backButton = NSButton()
    private let counts = DiffCountView(webAdded: 0, removed: 0)
    var changeCounts: EditorNavigationCounts? {
        didSet {
            guard oldValue != changeCounts else { return }
            if let changeCounts {
                counts.added = changeCounts.added
                counts.removed = changeCounts.removed
                counts.setAccessibilityLabel("\(changeCounts.added) lines added, \(changeCounts.removed) lines removed")
            } else {
                counts.isHidden = true
                counts.setAccessibilityLabel(nil)
            }
            needsLayout = true
        }
    }
    var onBack: (@MainActor () -> Void)? {
        didSet {
            backButton.isHidden = onBack == nil
            needsLayout = true
        }
    }
    var backEnabled: Bool {
        get { backButton.isEnabled }
        set { backButton.isEnabled = newValue }
    }
    private let pathLabel = NSTextField(labelWithString: "")
    private let fileGlyph = ReviewGlyphView()
    private let chatButton = EditorKeepOpenButton()
    private(set) var onChatReturn: (@MainActor () -> Void)?

    func setChatReturn(_ title: String?, action: (@MainActor () -> Void)? = nil) {
        onChatReturn = action
        let label = title.map { "Back to \($0)" }
        guard chatButton.toolTip != label else { return }
        chatButton.toolTip = label
        chatButton.setAccessibilityLabel(label)
        if label == nil { chatButton.isHidden = true }
        refreshChatButton()
        needsLayout = true
    }

    private func refreshChatButton() {
        chatButton.layer?.backgroundColor = Theme.Color.raised.cgColor
        setTitle(chatButton, chatButton.toolTip ?? "", font: Theme.Font.ui(Theme.Code.footSize, .medium), color: Theme.Color.text)
    }

    /// A sash or floating scrollbar can intersect the editor's edges.
    /// A queued press belongs to this button only while it is still reachable.
    var chatReturnVisible: Bool {
        guard chatButton.acceptsFirstResponder, !chatButton.visibleRect.isEmpty,
              let root = window?.contentView, let frame = root.superview else { return false }
        let point = NSPoint(x: chatButton.bounds.midX, y: chatButton.bounds.midY)
        guard let hit = root.hitTest(chatButton.convert(point, to: frame)) else { return false }
        return hit === chatButton || hit.isDescendant(of: chatButton)
    }
    /// Card A936. "Hold ⌘ and click a name to open its definition".
    private let hintLabel = NSTextField(labelWithString: CodeLook.hint)
    /// Card A916: the web's icon button.
    private let closeButton: NSButton = EditorCloseButton()
    private let saveButton = NSButton()
    private let keepButton = EditorKeepOpenButton()
    var onKeepOpen: (@MainActor () -> Void)? {
        didSet {
            if (oldValue == nil) != (onKeepOpen == nil) {
                keepButton.isHidden = onKeepOpen == nil
                needsLayout = true
            }
        }
    }

    private let noticeView = NSView()
    private let noticeLabel = NSTextField(labelWithString: "")
    private let noticeRule = NSView()
    private let reloadButton = NSButton()
    private let saveAsNewButton = NSButton()
    private let noticeCloseButton = NSButton()
    private let fileMessage = NSTextField(wrappingLabelWithString: "")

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

    private let languageLabel = NSTextField(labelWithString: "")
    private let lineEndsLabel = NSTextField(labelWithString: "")
    private let utf8Label = NSTextField(labelWithString: "UTF-8")
    private let hostDot = NSView()
    private let stateLabel = NSTextField(labelWithString: "")

    // MARK: - The model

    private func apply(_ new: EditorModel) {
        let documentChanged = !hasAppliedDocument || new.document != shownDocument
        storedModel = new
        dirtiness = nil
        documentLength = nil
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
        codeView.definitionPath = document.flatMap { EnvFile.isEnvFile($0.path) ? nil : $0.path }
        codeView.text = document?.text ?? ""
        codeView.language = CodeLanguage.of(path: document?.path ?? "")
        codeView.isEditable = document != nil && document?.readOnly == nil
        if document != nil, let line = lineToShow {
            lineToShow = nil
            codeView.show(line: line, flash: true)
        }
    }

    /// Card A922. The keyboard goes to the text, as after the command bar
    /// opened the file. False when the view is in no window.
    func takeKeyboard() -> Bool {
        codeView.takeKeyboard()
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
        pathLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.path)
        pathLabel.font = Theme.Font.ui(Theme.Code.pathSize)
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.cell?.isScrollable = false
        hintLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.hint)
        hintLabel.font = Theme.Font.ui(CodeLook.hintSize)
        hintLabel.lineBreakMode = .byClipping

        backButton.identifier = NSUserInterfaceItemIdentifier("editor.back")
        backButton.isBordered = false
        backButton.image = NSImage(systemSymbolName: "arrow.left", accessibilityDescription: "Go back")
        backButton.toolTip = "Go back to the previous file (⌃-)"
        backButton.setAccessibilityLabel("Go back to the previous file")
        backButton.target = self
        backButton.action = #selector(backPressed)
        backButton.isHidden = true
        backButton.isEnabled = false
        counts.identifier = NSUserInterfaceItemIdentifier("editor.changes")
        for field in counts.subviews {
            if let id = field.identifier { field.identifier = NSUserInterfaceItemIdentifier("editor." + id.rawValue) }
        }
        counts.setAccessibilityElement(true)
        counts.setAccessibilityRole(.staticText)
        counts.isHidden = true
        addSubview(counts)

        closeButton.identifier = NSUserInterfaceItemIdentifier(EditorID.close)
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.target = self
        closeButton.action = #selector(closePressed)

        configureChipButton(saveButton, id: EditorID.save, action: #selector(savePressed))
        configureChipButton(keepButton, id: "editor.keepOpen", action: #selector(keepOpenPressed))
        configureChipButton(chatButton, id: "editor.backToChat", action: #selector(chatPressed))
        chatButton.isHidden = true
        chatButton.cell?.lineBreakMode = .byTruncatingTail
        addSubview(chatButton)
        fileGlyph.identifier = .init("editor.fileGlyph")
        fileGlyph.size = DockMetrics.fileGlyph
        fileGlyph.stroke = DockMetrics.fileGlyphStroke
        fileGlyph.isHidden = true
        addSubview(fileGlyph)
        keepButton.isHidden = true
        keepButton.toolTip = "Keep this file open when opening another file"
        keepButton.setAccessibilityLabel("Keep Open")

        noticeView.wantsLayer = true
        noticeLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.notice)
        noticeLabel.font = Theme.Font.ui(Theme.Code.noticeSize)
        noticeLabel.lineBreakMode = .byTruncatingTail
        noticeLabel.cell?.isScrollable = false
        fileMessage.identifier = NSUserInterfaceItemIdentifier("editor.fileState")
        fileMessage.maximumNumberOfLines = 0
        addSubview(fileMessage)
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
        mineTitle.font = Theme.Font.ui(Theme.Code.conflictTitleSize)
        theirsTitle.font = Theme.Font.ui(Theme.Code.conflictTitleSize)
        mineCode.identifier = NSUserInterfaceItemIdentifier(EditorID.mine)
        mineCode.isEditable = false
        theirsCode.identifier = NSUserInterfaceItemIdentifier(EditorID.theirs)
        theirsCode.isEditable = false

        for label in [languageLabel, lineEndsLabel, utf8Label, stateLabel] {
            label.font = Theme.Font.ui(Theme.Code.footSize)
        }
        languageLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.language)
        lineEndsLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.lineEnds)
        stateLabel.identifier = NSUserInterfaceItemIdentifier(EditorID.state)
        stateLabel.lineBreakMode = .byTruncatingTail
        hostDot.wantsLayer = true
        hostDot.layer?.cornerRadius = Theme.Code.footDot / 2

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

        // The path line has no line under it, the foot no line above.
        for view in [pathLabel, hintLabel, backButton, closeButton, saveButton, keepButton, noticeView, codeView, conflictView, languageLabel, lineEndsLabel, utf8Label, hostDot, stateLabel] {
            addSubview(view)
        }
        conflictView.isHidden = true
        noticeView.isHidden = true
        saveButton.layer?.cornerRadius = Theme.Code.saveRadius
        keepButton.layer?.cornerRadius = Theme.Code.saveRadius
        paint()
    }

    /// The colors of the parts that `updateViews` does not draw again.
    private func paint() {
        layer?.backgroundColor = Theme.Color.bg.cgColor
        fileGlyph.color = Theme.Color.soft
        refreshChatButton()
        keepButton.layer?.backgroundColor = Theme.Color.raised.cgColor
        setTitle(keepButton, "Keep Open", font: Theme.Font.ui(Theme.Code.pathSize, .medium), color: Theme.Color.soft)
        for rule in [noticeRule, conflictRule, divider] {
            rule.layer?.backgroundColor = Theme.Color.line.cgColor
        }
        noticeView.layer?.backgroundColor = Theme.Color.raised.cgColor
        conflictBar.layer?.backgroundColor = Theme.Color.raised.cgColor
        conflictLabel.textColor = Theme.Color.amber
        // A chip on the notice's `raised` stands out on `hover`.
        for button in [reloadButton, noticeCloseButton, takeTheirsButton] {
            button.layer?.backgroundColor = Theme.Color.hover.cgColor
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
        for label in [languageLabel, lineEndsLabel, utf8Label, stateLabel, hintLabel] {
            label.textColor = Theme.List.mute
        }
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds
    /// already, for every part of the editor and its code views. The text
    /// of the owner, his cursor and his undo stack stay.
    func applyColors() {
        paint()
        for code in [codeView, mineCode, theirsCode] { code.applyColors() }
        updateViews()
        needsLayout = true
        needsDisplay = true
        closeButton.needsDisplay = true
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
        var path = storedModel.document?.path ?? ""
        if case .deleted(let missing, _) = storedModel.fileState, AppearanceSettings.current.layout == .notion { path = missing }
        pathLabel.attributedStringValue = Self.webPath(path)
        fileGlyph.glyph = .file(path)
        updateHint()
    }

    /// Card A936. The hint shows while the setting is on and a file is open
    /// (the width is `layout`'s to judge).
    private func updateHint() {
        hintLabel.isHidden = !settings.hint || storedModel.document == nil || storedModel.fileState != nil
    }

    /// Card A916. The web's path (819 to 834): each folder in `mute`, a
    /// "/" `slashSpace` from both its neighbors in `faint`, the name in
    /// `text`. Its characters are the path's own.
    static func webPath(_ path: String) -> NSAttributedString {
        let look = Theme.Code.self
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
        // Only while there is something to save; "Saving…" quiet until the host answers.
        let font = Theme.Font.ui(Theme.Code.pathSize, .medium)
        setTitle(saveButton, title, font: font, color: canSave ? Theme.Color.bg : Theme.Color.mute)
        saveButton.layer?.backgroundColor = (canSave ? Theme.Color.text : Theme.Color.raised).cgColor
        saveButton.isHidden = !canSave && !storedModel.isSaving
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
        noticeLabel.toolTip = noticeLabel.stringValue.isEmpty ? nil : noticeLabel.stringValue
        updateFileMessage()
    }

    @objc private func fileLayoutChanged() {
        needsLayout = true
        guard storedModel.fileState != nil else { return }
        updateHead()
        updateFileMessage()
        updateFoot()
    }

    private func updateFileMessage() {
        let notion = AppearanceSettings.current.layout == .notion
        let message = storedModel.fileState?.text(notion: notion)
        fileMessage.isHidden = message == nil || storedModel.conflict != nil
        codeView.isHidden = storedModel.conflict != nil || !fileMessage.isHidden
        guard let message else {
            if !fileMessage.stringValue.isEmpty {
                fileMessage.stringValue = ""
                fileMessage.setAccessibilityLabel(nil)
            }
            return
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = Theme.Review.quietGap
        let copy = NSMutableAttributedString(string: message, attributes: [
            .font: Theme.Font.ui(notion ? Theme.Review.quietDetailSize : Theme.Review.noteSize),
            .foregroundColor: notion ? Theme.Color.soft : Theme.Review.mute, .paragraphStyle: paragraph,
        ])
        if notion {
            let title = NSRange(location: 0, length: message.prefix { $0 != "\n" }.utf16.count)
            copy.addAttributes([.font: Theme.Font.ui(Theme.Review.quietTitleSize), .foregroundColor: Theme.Color.text], range: title)
        }
        fileMessage.attributedStringValue = copy
        fileMessage.setAccessibilityLabel(message)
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
        if model.isSaving {
            stateLabel.stringValue = "Saving…"
        } else if isDirty {
            stateLabel.stringValue = "Edited"
        } else if model.document?.readOnly != nil || !fileMessage.isHidden {
            stateLabel.stringValue = model.hostName
        } else {
            stateLabel.stringValue = model.hostName.isEmpty ? "Saved" : "Saved on \(model.hostName)"
        }
        hostDot.layer?.backgroundColor = (NSColor(hexString: model.hostColorHex) ?? Theme.Color.mute).cgColor
    }

    // MARK: - Layout

    /// Card A916. The web's `FilePanel`: the path line, the code, the quiet foot.
    public override func layout() {
        super.layout()
        let look = Theme.Code.self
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
        if onKeepOpen != nil {
            let size = chipWidth(keepButton.attributedTitle.string, font: Theme.Font.ui(look.pathSize, .medium), padding: look.savePaddingX)
            keepButton.isHidden = pathMaxX < look.headPaddingX + side + size
            if !keepButton.isHidden {
                keepButton.frame = NSRect(x: pathMaxX - size, y: height - (headHeight + look.saveHeight) / 2,
                                          width: size, height: look.saveHeight)
                pathMaxX = keepButton.frame.minX - look.saveGap
            }
        }
        // Card A936. The hint at the right of the path line, while the editor is wide enough for it.
        updateHint()
        if !hintLabel.isHidden, width >= CodeLook.hintMinWidth {
            let hint = hintLabel.fittingSize
            let hintMaxX = pathMaxX + look.saveGap - CodeLook.hintGap
            hintLabel.frame = NSRect(
                x: hintMaxX - ceil(hint.width), y: (height - (headHeight - hint.height) / 2 - hint.height).rounded(), width: ceil(hint.width),
                height: hint.height)
            pathMaxX = hintLabel.frame.minX - CodeLook.hintGap
        } else {
            hintLabel.isHidden = true
            hintLabel.frame = .zero
        }
        let pathSize = pathLabel.fittingSize
        let notion = AppearanceSettings.current.layout == .notion
        var pathMinX = look.headPaddingX
        let fitsBack = onBack != nil && pathMaxX > look.headPaddingX + side + look.saveGap
        backButton.isHidden = !fitsBack
        if fitsBack {
            backButton.contentTintColor = notion ? Theme.Color.soft : nil
            backButton.frame = NSRect(x: notion ? pathMinX : pathMaxX - side, y: closeButton.frame.minY, width: side, height: side)
            if notion {
                pathMinX = backButton.frame.maxX + look.saveGap
            } else {
                pathMaxX = backButton.frame.minX - look.saveGap
            }
        }
        let file = notion && storedModel.document.map { !EnvFile.isEnvFile($0.path) } == true && storedModel.fileState == nil
        let glyph = DockMetrics.fileGlyph
        fileGlyph.isHidden = !file || pathMaxX - pathMinX < glyph + look.saveGap + side
        if !fileGlyph.isHidden {
            fileGlyph.frame = NSRect(x: pathMinX, y: (height - (headHeight + glyph) / 2).rounded(), width: glyph, height: glyph)
            pathMinX = fileGlyph.frame.maxX + look.saveGap
        }
        let countSize = counts.intrinsicContentSize
        let room = pathMaxX - pathMinX - countSize.width - look.saveGap
        counts.isHidden = !notion || changeCounts == nil || room < look.button
        if !counts.isHidden {
            pathMaxX = pathMinX + min(ceil(pathSize.width), room)
            counts.frame = NSRect(x: pathMaxX + look.saveGap, y: (height - (headHeight + countSize.height) / 2).rounded(),
                                  width: countSize.width, height: countSize.height)
        }
        pathLabel.frame = NSRect(
            x: pathMinX, y: (height - (headHeight - pathSize.height) / 2 - pathSize.height).rounded(),
            width: max(0, pathMaxX - pathMinX), height: pathSize.height)

        layoutNotice(width: width, height: height, headHeight: headHeight)
        let codeTop = noticeView.isHidden ? headHeight : headHeight + Theme.Code.noticeHeight
        codeView.frame = NSRect(x: 0, y: footHeight, width: width, height: max(0, height - footHeight - codeTop))
        if !fileMessage.isHidden {
            let room = max(0, width - 2 * look.headPaddingX)
            let box = NSRect(x: 0, y: 0, width: room, height: .greatestFiniteMagnitude)
            let h = min(codeView.frame.height, ceil(fileMessage.cell?.cellSize(forBounds: box).height ?? Theme.Review.lineHeight))
            let y = max(footHeight, codeView.frame.maxY - look.headPaddingX - h)
            fileMessage.frame = NSRect(x: look.headPaddingX, y: y, width: room, height: h)
        }
        layoutConflict(width: width, height: height, headHeight: headHeight, footHeight: footHeight)

        // Keep save status readable first. Reconsider all metadata on every
        // resize, including labels that did not fit in the previous split.
        let available = max(0, width - 2 * look.headPaddingX)
        let dot = look.footDot
        let indicator = dot + look.footDotGap
        hostDot.isHidden = storedModel.hostName.isEmpty || available <= indicator
        let stateSize = stateLabel.fittingSize
        let stateWidth = min(ceil(stateSize.width), available - (hostDot.isHidden ? 0 : indicator))
        let stateX = width - look.headPaddingX - stateWidth
        stateLabel.frame = NSRect(x: stateX, y: ((footHeight - stateSize.height) / 2).rounded(), width: stateWidth, height: stateSize.height)
        stateLabel.toolTip = stateWidth < stateSize.width ? stateLabel.stringValue : nil
        hostDot.frame = NSRect(x: stateX - indicator, y: (footHeight - dot) / 2, width: dot, height: dot)

        var x = look.headPaddingX
        let edge = hostDot.isHidden ? stateX : hostDot.frame.minX
        let editable = storedModel.document != nil && storedModel.document?.readOnly == nil
        for label in [languageLabel, lineEndsLabel, utf8Label] {
            let size = label.fittingSize
            let end = x + ceil(size.width) + look.footGap
            label.isHidden = end > edge || (label === utf8Label && !editable)
            label.frame = NSRect(x: x, y: ((footHeight - size.height) / 2).rounded(), width: ceil(size.width), height: size.height)
            x = end
        }
        // Reuse the status bar's language label. The chat action takes only unoccupied space.
        languageLabel.drawsBackground = file
        if file { languageLabel.backgroundColor = Theme.Color.raised }
        let roomForChat = edge - look.footGap - x
        let font = Theme.Font.ui(look.footSize, .medium)
        let minimum = chipWidth("Back to …", font: font, padding: look.savePaddingX)
        chatButton.isHidden = !file || onChatReturn == nil || roomForChat < minimum
        if !chatButton.isHidden {
            let size = min(roomForChat, chipWidth(chatButton.attributedTitle.string, font: font, padding: look.savePaddingX))
            chatButton.frame = NSRect(x: edge - look.footGap - size, y: (footHeight - look.saveHeight) / 2, width: size, height: look.saveHeight)
        }
    }

    /// From the edge to the text of a notice: lined up with the path.
    private var noticePaddingX: CGFloat { Theme.Code.headPaddingX }

    private func layoutNotice(width: CGFloat, height: CGFloat, headHeight: CGFloat) {
        let h = Theme.Code.noticeHeight
        noticeView.frame = NSRect(x: 0, y: height - headHeight - h, width: width, height: h)
        let labelSize = noticeLabel.fittingSize
        let buttons = [reloadButton, saveAsNewButton, noticeCloseButton].filter { !$0.isHidden }
        let font = Theme.Font.ui(Theme.Review.chipSize, .medium)
        let widths = buttons.map { chipWidth($0.title, font: font, padding: Theme.Review.chipPaddingX) }
        let gaps = buttons.isEmpty ? 0 : Theme.Code.noticeGap + CGFloat(buttons.count - 1) * Theme.Review.chipGap
        let room = max(0, width - 2 * noticePaddingX - widths.reduce(0, +) - gaps)
        noticeLabel.frame = NSRect(
            x: noticePaddingX, y: (h - labelSize.height) / 2, width: min(room, ceil(labelSize.width)), height: labelSize.height)
        noticeRule.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        let chipH = Theme.Review.chipHeight
        var x = noticeLabel.frame.maxX + Theme.Code.noticeGap
        for (button, wide) in zip(buttons, widths) {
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
        let titleH = Theme.Code.conflictTitleHeight
        let codeTop = barH + titleH
        let codeHeight = max(0, total - codeTop)
        divider.frame = NSRect(x: halfWidth, y: 0, width: 1, height: total - barH)
        mineTitle.frame = NSRect(x: Theme.Code.conflictTitlePaddingX, y: total - barH - titleH, width: ceil(mineTitle.fittingSize.width), height: titleH)
        theirsTitle.frame = NSRect(
            x: halfWidth + 1 + Theme.Code.conflictTitlePaddingX, y: total - barH - titleH, width: ceil(theirsTitle.fittingSize.width), height: titleH)
        mineCode.frame = NSRect(x: 0, y: total - codeTop - codeHeight, width: halfWidth, height: codeHeight)
        theirsCode.frame = NSRect(x: halfWidth + 1, y: total - codeTop - codeHeight, width: width - halfWidth - 1, height: codeHeight)
    }

    // MARK: - The actions

    @objc private func backPressed() {
        if backEnabled { onBack?() }
    }

    @objc private func chatPressed() {
        if chatButton.acceptsFirstResponder { onChatReturn?() }
    }

    @objc private func keepOpenPressed() {
        let focused = window?.firstResponder === keepButton
        onKeepOpen?()
        if focused, keepButton.isHidden { _ = takeKeyboard() }
    }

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

private final class EditorKeepOpenButton: NSButton {
    override var acceptsFirstResponder: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

    override func keyDown(with event: NSEvent) {
        guard window?.firstResponder === self, window?.attachedSheet == nil, acceptsFirstResponder,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let key = event.charactersIgnoringModifiers, [" ", "\r", "\u{3}"].contains(key) else {
            return super.keyDown(with: event)
        }
        if !event.isARepeat { performClick(nil) }
    }
}

/// Card A916. The close button of the editor in the web's look: the web's
/// `IconButton`, the dock's X (`DockGlyph.close`) of
/// `Theme.Code.buttonIcon` in the web's `mute`, on `tint` under the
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
        let look = Theme.Code.self
        if hovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: look.buttonRadius, yRadius: look.buttonRadius).fill()
        }
        DockGlyph.close.draw(in: bounds, size: look.buttonIcon, color: Theme.List.mute)
    }
}
