import AppKit
import PitwallKit

// Card A41. The views of a chat that cannot go on, beside the buttons
// under a notice (`ChatListView`): the confirmation of "Start anyway" with
// the files of the project's own config, the question of a checkpoint that
// cannot be restored as it is, and the line above the login terminal. The
// texts are `NoticeActions` (PitwallKit). Every size, font and color is in
// `Theme.Sheet`, `Theme.Chat` and `Theme.Color`. CONTRACTS-5.md 5.10, 18.5,
// 18.6 and section 16 rule 5.

// MARK: - "Start anyway"

/// What the confirmation of "Start anyway" shows. Its owner (card A42)
/// sends `read_project_config` and puts the answer here.
public struct ProjectConfigModel: Equatable, Sendable {
    /// The name of the agent whose config it is.
    public var agentName = ""
    /// The answer of `read_project_config`. `nil`: not there yet.
    public var config: PWProjectConfig?
    /// `allow_project_config` is on its way.
    public var isAllowing = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum ProjectConfigAction: Equatable, Sendable {
    /// "Start anyway": `allow_project_config` with this digest, then
    /// `retry_chat`.
    case allow(digest: String)
    case cancel
}

public enum ProjectConfigID {
    public static let heading = "projectConfig.heading"
    /// The sentence of 5.10 rule 5.
    public static let sentence = "projectConfig.sentence"
    /// "Reading the files…" while there is no config.
    public static let loading = "projectConfig.loading"
    /// One file, by its path: its block, its path, its size and its text.
    public static func file(_ path: String) -> String { "projectConfig.file.\(path)" }
    public static func path(_ path: String) -> String { "projectConfig.path.\(path)" }
    public static func size(_ path: String) -> String { "projectConfig.size.\(path)" }
    public static func text(_ path: String) -> String { "projectConfig.text.\(path)" }
    /// The note of a file whose text is cut, and of an answer that left
    /// files out.
    public static func cutNote(_ path: String) -> String { "projectConfig.cutNote.\(path)" }
    public static let leftOut = "projectConfig.leftOut"
    /// The text of `NoticeActions.tooLargeText` when there is no digest.
    public static let tooLarge = "projectConfig.tooLarge"
    public static let problem = "projectConfig.problem"
    public static let allow = "projectConfig.allow"
    public static let cancel = "projectConfig.cancel"
}

/// The confirmation of "Start anyway": a view of `ProjectConfigSheet.size`,
/// on `surface`, with `Theme.Sheet.padding` around. "Dumb": a click sends
/// an action and changes nothing. Every button is an `NSControl`. The view
/// lays out with no window on the screen. A label of one line is as wide
/// as its `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, from the top:
/// 1. The heading (`ProjectConfigID.heading`): "Start <agentName> anyway?",
///    as the title of a sheet. Then `titleBottom`.
/// 2. The sentence (`ProjectConfigID.sentence`):
///    `NoticeActions.projectConfigSentence(agentName:)` in
///    `Theme.Font.ui(textSize, .medium)`, `text`, the line height
///    `textLineHeight`, on as many lines as it needs. The owner must read
///    it above the files.
/// 3. `gap`, then, with no `config`: "Reading the files…"
///    (`ProjectConfigID.loading`) in `Theme.Font.ui(textSize)`, `mute`.
///    With a `config`: the files, in a scroll view (a vertical scroller of
///    the overlay style) that takes the height that is left, on `raised`
///    with corners of `fieldRadius`. For each file of `config.files`, in
///    order, a block (`ProjectConfigID.file(path)`) with `fieldPaddingX`
///    at each side and `configBlockPaddingY` above and under,
///    and a line of 1 in `line` between two blocks:
///    - one line, `labelHeight` high: the path (`ProjectConfigID.path`) in
///      `Theme.Font.mono(configPathSize)`, `text`, cut in its middle, and
///      at the right the size (`ProjectConfigID.size`):
///      `ByteCountFormatter.string(fromByteCount:countStyle: .file)` of
///      `bytes`, then " · plain" when `plain`, in `Theme.Font.ui(metaSize)`,
///      `mute`;
///    - `rowLineGap`, then the text (`ProjectConfigID.text`, an
///      `NSTextView` that is not editable and can be selected) in
///      `Theme.Font.mono(configTextSize)`, `soft`, the line height
///      `configTextLineHeight`, every line of `text` (no line is left out:
///      the host already cut it at `PROJECT_CONFIG_SHOW_BYTES`), wrapped at
///      the width of the block; an empty text has no text view;
///    - when `cut`: the note (`ProjectConfigID.cutNote(path)`) "The file
///      goes on after this." in `Theme.Font.ui(metaSize)`, `mute`, a line
///      of `labelHeight`.
/// 4. When `config.cut`: `labelGap` under the list, the note
///    (`ProjectConfigID.leftOut`) "Some files are left out: the answer
///    would be too large." in `Theme.Font.ui(metaSize)`, `amber`.
/// 5. When `config.digest` is empty: `gap`, the text
///    (`ProjectConfigID.tooLarge`) `NoticeActions.tooLargeText(agentName:)`
///    in `Theme.Font.ui(textSize)`, `amber`, on as many lines as it needs;
///    and "Start anyway" is not in the view.
/// 6. When `error` is not empty: the problem (`ProjectConfigID.problem`)
///    in `Theme.Font.ui(problemSize)`, `del`, cut with "…", `gap` above
///    the buttons.
/// 7. At the bottom right: "Start anyway" (`ProjectConfigID.allow`), a
///    button that destroys (`del` behind, its title in `bg`): it trusts
///    code. Enabled with a `config` whose digest is not empty, while
///    `isAllowing` is false; it reads "Starting…" while `isAllowing`. It
///    sends `.allow(digest: config.digest)`. `buttonGap` to its left,
///    "Cancel" (`ProjectConfigID.cancel`), which sends `.cancel`.
@MainActor
public final class ProjectConfigSheet: NSView {
    public static let size = NSSize(width: 640, height: 600)

    private var storedModel: ProjectConfigModel

    private let headingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let sentenceField = blockedWrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize, .medium), color: Theme.Color.text)
    private let loadingField = shellLabel("Reading the files…", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.mute)
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let leftOutField = shellLabel(
        "Some files are left out: the answer would be too large.", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.amber)
    private let tooLargeField = blockedWrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.amber)
    private let problemField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let allowButton = BlockedSheetButton()
    private let cancelButton = BlockedSheetButton()

    private var blocks: [ConfigBlockView] = []
    private var separators: [NSView] = []
    private var shownConfig: PWProjectConfig?

    /// What the view shows. A new value never sends an action.
    public var model: ProjectConfigModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
        }
    }

    public var onAction: (@MainActor (ProjectConfigAction) -> Void)?

    public init(model: ProjectConfigModel) {
        storedModel = model
        super.init(frame: NSRect(origin: .zero, size: ProjectConfigSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ProjectConfigSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle
        sentenceField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.sentence)
        loadingField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.loading)
        leftOutField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.leftOut)
        tooLargeField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.tooLarge)
        problemField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.problem)

        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.Color.raised
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = Theme.Sheet.fieldRadius
        scroll.layer?.masksToBounds = true
        scroll.documentView = document

        allowButton.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.allow)
        allowButton.onPress = { [weak self] in self?.allowPressed() }
        cancelButton.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.cancel)
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }

        for view in [headingField, sentenceField, loadingField, scroll, leftOutField, tooLargeField, problemField, allowButton, cancelButton] {
            addSubview(view)
        }
    }

    // MARK: Drawing from the model

    private func refresh() {
        let name = storedModel.agentName
        headingField.stringValue = "Start \(name) anyway?"
        blockedSetWrapped(sentenceField, NoticeActions.projectConfigSentence(agentName: name), lineHeight: Theme.Sheet.textLineHeight)
        blockedSetWrapped(tooLargeField, NoticeActions.tooLargeText(agentName: name), lineHeight: Theme.Sheet.textLineHeight)

        let config = storedModel.config
        let tooLarge = config.map { $0.digest.isEmpty } ?? false
        loadingField.isHidden = config != nil
        scroll.isHidden = config == nil
        leftOutField.isHidden = !(config?.cut ?? false)
        tooLargeField.isHidden = !tooLarge
        problemField.stringValue = storedModel.error
        problemField.isHidden = storedModel.error.isEmpty
        allowButton.isHidden = tooLarge
        cancelButton.show(title: "Cancel", style: .normal, enabled: true)

        let canAllow = config.map { !$0.digest.isEmpty } ?? false
        allowButton.show(title: storedModel.isAllowing ? "Starting…" : "Start anyway", style: .destructive, enabled: canAllow && !storedModel.isAllowing)

        if config != shownConfig {
            shownConfig = config
            rebuildBlocks(config)
        }
        needsLayout = true
    }

    private func rebuildBlocks(_ config: PWProjectConfig?) {
        for block in blocks { block.removeFromSuperview() }
        for line in separators { line.removeFromSuperview() }
        blocks = []
        separators = []
        guard let config else { return }
        for (index, file) in config.files.enumerated() {
            let block = ConfigBlockView(file: file)
            document.addSubview(block)
            blocks.append(block)
            if index < config.files.count - 1 {
                let line = blockedLine()
                document.addSubview(line)
                separators.append(line)
            }
        }
    }

    private func allowPressed() {
        guard let config = storedModel.config, !config.digest.isEmpty, !storedModel.isAllowing else { return }
        onAction?(.allow(digest: config.digest))
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let content = max(0, bounds.width - 2 * pad)

        var y = pad
        headingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
        let sentenceHeight = blockedWrappedHeight(sentenceField, width: content)
        sentenceField.frame = NSRect(x: pad, y: y, width: content, height: sentenceHeight)
        y += sentenceHeight + Theme.Sheet.gap

        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        // The parts under the list, placed from the buttons upwards.
        var floor = buttonsY
        if !problemField.isHidden {
            floor -= Theme.Sheet.gap + Theme.Sheet.textLineHeight
            problemField.frame = NSRect(x: pad, y: floor, width: content, height: Theme.Sheet.textLineHeight)
        }
        if !tooLargeField.isHidden {
            let height = blockedWrappedHeight(tooLargeField, width: content)
            floor -= Theme.Sheet.gap + height
            tooLargeField.frame = NSRect(x: pad, y: floor, width: content, height: height)
        }
        var listBottom = floor - Theme.Sheet.gap
        if !leftOutField.isHidden {
            floor -= Theme.Sheet.labelGap + Theme.Sheet.labelHeight
            leftOutField.frame = NSRect(x: pad, y: floor, width: content, height: Theme.Sheet.labelHeight)
            listBottom = floor - Theme.Sheet.labelGap
        }

        loadingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        scroll.frame = NSRect(x: pad, y: y, width: content, height: max(0, listBottom - y))
        layoutBlocks(width: content)

        let allowWidth = blockedButtonWidth(allowButton.title)
        let cancelWidth = blockedButtonWidth("Cancel")
        var right = bounds.width - pad
        if !allowButton.isHidden {
            allowButton.frame = NSRect(x: right - allowWidth, y: buttonsY, width: allowWidth, height: Theme.Sheet.buttonHeight)
            right = allowButton.frame.minX - Theme.Sheet.buttonGap
        }
        cancelButton.frame = NSRect(x: right - cancelWidth, y: buttonsY, width: cancelWidth, height: Theme.Sheet.buttonHeight)
    }

    private func layoutBlocks(width: CGFloat) {
        var y: CGFloat = 0
        for (index, block) in blocks.enumerated() {
            let height = block.fit(width: width)
            block.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height
            if index < separators.count {
                separators[index].frame = NSRect(x: 0, y: y, width: width, height: 1)
                y += 1
            }
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: y)
    }
}

/// One file of the confirmation: its path, its size, its text and, when the
/// host cut it, a note.
@MainActor
private final class ConfigBlockView: FlippedView {
    private let pathField: NSTextField
    private let sizeField: NSTextField
    private let textView: NSTextView?
    private let noteField: NSTextField?
    private let layoutManager: NSLayoutManager?
    private let container: NSTextContainer?

    init(file: PWProjectConfigFile) {
        let path = file.path
        pathField = shellLabel(path, font: Theme.Font.mono(Theme.Sheet.configPathSize), color: Theme.Color.text)
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.path(path))
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(clamping: file.bytes), countStyle: .file)
        sizeField = shellLabel(file.plain ? "\(bytes) · plain" : bytes, font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
        sizeField.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.size(path))

        if file.text.isEmpty {
            textView = nil
            layoutManager = nil
            container = nil
        } else {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = Theme.Sheet.configTextLineHeight
            style.maximumLineHeight = Theme.Sheet.configTextLineHeight
            let attr = NSAttributedString(string: file.text, attributes: [
                .font: Theme.Font.mono(Theme.Sheet.configTextSize), .foregroundColor: Theme.Color.soft, .paragraphStyle: style,
            ])
            let storage = NSTextStorage(attributedString: attr)
            let manager = NSLayoutManager()
            let box = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
            box.lineFragmentPadding = 0
            box.widthTracksTextView = true
            manager.addTextContainer(box)
            storage.addLayoutManager(manager)
            let view = NSTextView(frame: .zero, textContainer: box)
            view.isEditable = false
            view.isSelectable = true
            view.drawsBackground = false
            view.textContainerInset = .zero
            view.isVerticallyResizable = false
            view.isHorizontallyResizable = false
            view.focusRingType = .none
            view.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.text(path))
            textView = view
            layoutManager = manager
            container = box
        }
        if file.cut {
            let note = shellLabel("The file goes on after this.", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
            note.identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.cutNote(path))
            noteField = note
        } else {
            noteField = nil
        }
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ProjectConfigID.file(path))
        for view in [pathField, sizeField, textView, noteField] {
            if let view { addSubview(view) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ConfigBlockView is made in code")
    }

    /// Places the parts for this width and gives the height of the block.
    func fit(width: CGFloat) -> CGFloat {
        let side = Theme.Sheet.fieldPaddingX
        let inner = max(0, width - 2 * side)
        var y = Theme.Sheet.configBlockPaddingY
        let sizeWidth = min(fittedSize(sizeField).width, inner)
        sizeField.frame = NSRect(x: width - side - sizeWidth, y: y, width: sizeWidth, height: Theme.Sheet.labelHeight)
        let pathWidth = max(0, inner - sizeWidth - Theme.Sheet.gap)
        pathField.frame = NSRect(x: side, y: y, width: min(pathWidth, fittedSize(pathField).width), height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight

        if let textView, let layoutManager, let container {
            y += Theme.Sheet.rowLineGap
            container.size = NSSize(width: max(1, inner), height: CGFloat.greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: container)
            // Line fragments, not the used rect: that one adds a blank line
            // after a final newline.
            var lines = 0
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, _, _, _, _ in
                lines += 1
            }
            let height = CGFloat(max(1, lines)) * Theme.Sheet.configTextLineHeight
            textView.frame = NSRect(x: side, y: y, width: inner, height: height)
            y += height
        }
        if let noteField {
            y += Theme.Sheet.rowLineGap
            noteField.frame = NSRect(x: side, y: y, width: inner, height: Theme.Sheet.labelHeight)
            y += Theme.Sheet.labelHeight
        }
        return y + Theme.Sheet.configBlockPaddingY
    }
}

// MARK: - A checkpoint that cannot be restored as it is

public struct CheckpointCheckModel: Equatable, Sendable {
    public var problem: CheckpointProblem
    /// The owner pressed "Restore without the check": the sheet asks to
    /// confirm.
    public var isConfirmingNoCheck = false
    /// The restore is on its way.
    public var isWorking = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init(problem: CheckpointProblem) {
        self.problem = problem
    }

    /// The number of the checkpoint.
    public var n: UInt32 {
        switch problem {
        case .checkNeeded(let n, _), .gone(let n), .damaged(let n): n
        }
    }

    /// What a press of "Restore without the check" sends; `nil`: nothing.
    /// While the sheet confirms, only a press of one click restores: the
    /// button moves under the pointer when the confirmation shows, so the
    /// second click of a double click would skip the confirmation that
    /// CONTRACTS-5.md section 16 asks for. A press by a key or by
    /// accessibility counts as one click.
    func noCheckAction(clickCount: Int) -> CheckpointCheckAction? {
        guard isConfirmingNoCheck else { return .askNoCheck }
        return clickCount > 1 ? nil : .restoreNoCheck(n: n)
    }
}

public enum CheckpointCheckAction: Equatable, Sendable {
    /// "Check, then restore": `restore_checkpoint` with `check` `FULL`.
    case checkThenRestore(n: UInt32)
    /// "Restore without the check", the first time: the owner of the view
    /// sets `isConfirmingNoCheck`.
    case askNoCheck
    /// "Restore without the check" of the confirmation:
    /// `restore_checkpoint` with `check` `NONE`.
    case restoreNoCheck(n: UInt32)
    /// "Choose another checkpoint": the list of the checkpoints of the
    /// workspace.
    case chooseAnother
    case cancel
}

public enum CheckpointCheckID {
    public static let heading = "checkpointCheck.heading"
    public static let text = "checkpointCheck.text"
    public static let problem = "checkpointCheck.problem"
    public static let checkThenRestore = "checkpointCheck.checkThenRestore"
    public static let noCheck = "checkpointCheck.noCheck"
    public static let chooseAnother = "checkpointCheck.chooseAnother"
    public static let cancel = "checkpointCheck.cancel"
}

/// The question of a restore that needs the owner: a view of
/// `CheckpointCheckSheet.size`, on `surface`, with `Theme.Sheet.padding`
/// around, "dumb" as `ProjectConfigSheet`.
///
/// From the top: the heading (`CheckpointCheckID.heading`) as the title of
/// a sheet, `titleBottom`, the text (`CheckpointCheckID.text`) in
/// `Theme.Font.ui(textSize)`, `body`, the line height `textLineHeight`, on
/// as many lines as it needs; when `error` is not empty, `gap` and the
/// problem (`CheckpointCheckID.problem`) in `Theme.Font.ui(problemSize)`,
/// `del`, cut with "…". At the bottom right the buttons, from the right,
/// `buttonGap` apart; the first is the main button. By the state:
///
/// | State | Heading | Text | Buttons, from the right |
/// |---|---|---|---|
/// | `.checkNeeded(n, ms)` | "Restore checkpoint <n>?" | `NoticeActions.checkNeededText(n:estimatedMs:)` | "Check, then restore" (`checkThenRestore`, main, `.checkThenRestore(n:)`), "Restore without the check" (`noCheck`, `.askNoCheck`), "Cancel" |
/// | `.gone(n)` | "Checkpoint <n> is gone" | "Checkpoint <n> is gone from the repository. Choose another checkpoint." | "Choose another checkpoint" (`chooseAnother`, main, `.chooseAnother`), "Cancel" |
/// | `.damaged(n)` | "Checkpoint <n> is damaged" | "Checkpoint <n> is damaged in the repository. Choose another checkpoint." | "Choose another checkpoint" (main), "Restore without the check" (`.askNoCheck`), "Cancel" |
/// | any, with `isConfirmingNoCheck` | "Restore without the check?" | `NoticeActions.noCheckConfirmation` | "Restore without the check" (`noCheck`, a button that destroys, `del` behind, `.restoreNoCheck(n:)` from a press of one click only: `CheckpointCheckModel.noCheckAction(clickCount:)`), "Cancel" |
///
/// "Cancel" (`CheckpointCheckID.cancel`) sends `.cancel`. While
/// `isWorking`, every button but "Cancel" is not enabled, and the main one
/// reads "Restoring…".
@MainActor
public final class CheckpointCheckSheet: NSView {
    public static let size = Theme.Sheet.checkpointCheckSize

    private var storedModel: CheckpointCheckModel

    private let headingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let textField = blockedWrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let problemField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let checkButton = BlockedSheetButton()
    private let noCheckButton = BlockedSheetButton()
    private let chooseButton = BlockedSheetButton()
    private let cancelButton = BlockedSheetButton()
    /// The buttons that the state shows, from the right.
    private var shownButtons: [BlockedSheetButton] = []

    /// What the view shows. A new value never sends an action.
    public var model: CheckpointCheckModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
        }
    }

    public var onAction: (@MainActor (CheckpointCheckAction) -> Void)?

    public init(model: CheckpointCheckModel) {
        storedModel = model
        super.init(frame: NSRect(origin: .zero, size: CheckpointCheckSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("CheckpointCheckSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle
        textField.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.text)
        problemField.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.problem)
        checkButton.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.checkThenRestore)
        noCheckButton.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.noCheck)
        chooseButton.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.chooseAnother)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(CheckpointCheckID.cancel)
        checkButton.onPress = { [weak self] in
            guard let self else { return }
            self.onAction?(.checkThenRestore(n: self.storedModel.n))
        }
        noCheckButton.onPress = { [weak self] in
            guard let self, let action = self.storedModel.noCheckAction(clickCount: self.noCheckButton.pressClickCount) else { return }
            self.onAction?(action)
        }
        chooseButton.onPress = { [weak self] in self?.onAction?(.chooseAnother) }
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }
        for view in [headingField, textField, problemField] { addSubview(view) }
    }

    // MARK: Drawing from the model

    private func refresh() {
        let n = storedModel.n
        let heading: String
        let text: String
        // The buttons that the state shows, from the right; the first is the main one.
        var buttons: [BlockedSheetButton]
        if storedModel.isConfirmingNoCheck {
            heading = "Restore without the check?"
            text = NoticeActions.noCheckConfirmation
            buttons = [noCheckButton, cancelButton]
        } else {
            switch storedModel.problem {
            case .checkNeeded(_, let estimatedMs):
                heading = "Restore checkpoint \(n)?"
                text = NoticeActions.checkNeededText(n: n, estimatedMs: estimatedMs)
                buttons = [checkButton, noCheckButton, cancelButton]
            case .gone:
                heading = "Checkpoint \(n) is gone"
                text = "Checkpoint \(n) is gone from the repository. Choose another checkpoint."
                buttons = [chooseButton, cancelButton]
            case .damaged:
                heading = "Checkpoint \(n) is damaged"
                text = "Checkpoint \(n) is damaged in the repository. Choose another checkpoint."
                buttons = [chooseButton, noCheckButton, cancelButton]
            }
        }
        headingField.stringValue = heading
        blockedSetWrapped(textField, text, lineHeight: Theme.Sheet.textLineHeight)
        problemField.stringValue = storedModel.error
        problemField.isHidden = storedModel.error.isEmpty

        let working = storedModel.isWorking
        checkButton.show(title: "Check, then restore", style: .main, enabled: !working)
        noCheckButton.show(title: "Restore without the check", style: storedModel.isConfirmingNoCheck ? .destructive : .normal, enabled: !working)
        chooseButton.show(title: "Choose another checkpoint", style: .main, enabled: !working)
        cancelButton.show(title: "Cancel", style: .normal, enabled: true)
        if working, let main = buttons.first {
            main.show(title: "Restoring…", style: main === noCheckButton && storedModel.isConfirmingNoCheck ? .destructive : .main, enabled: false)
        }

        // A button that this state does not show is not in the view at all.
        for button in shownButtons where !buttons.contains(where: { $0 === button }) { button.removeFromSuperview() }
        for button in buttons where button.superview == nil { addSubview(button) }
        shownButtons = buttons
        needsLayout = true
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let content = max(0, bounds.width - 2 * pad)
        var y = pad
        headingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
        let height = blockedWrappedHeight(textField, width: content)
        textField.frame = NSRect(x: pad, y: y, width: content, height: height)
        y += height
        if !problemField.isHidden {
            y += Theme.Sheet.gap
            problemField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.textLineHeight)
        }

        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        var right = bounds.width - pad
        for button in shownButtons {
            let width = blockedButtonWidth(button.title)
            button.frame = NSRect(x: right - width, y: buttonsY, width: width, height: Theme.Sheet.buttonHeight)
            right -= width + Theme.Sheet.buttonGap
        }
    }
}

// MARK: - The line above the login terminal

public enum LoginTerminalBarID {
    /// The text of the bar: a label.
    public static let text = "loginBar.text"
}

/// The line above the terminal of `open_agent_login` (18.5): a view
/// `loginBarHeight` high and as wide as it is given, `surface` behind, a
/// line of 1 in `line` at its bottom edge, and the text
/// (`LoginTerminalBarID.text`) at `loginBarPaddingX` from the left,
/// centered in the height, in `Theme.Font.ui(loginBarSize)`, `soft`, on
/// one line, cut with "…" at its end, with the whole text as its tooltip.
/// The owner (card A42) sets `text` to `NoticeActions.loginLine(agent:status:)`.
@MainActor
public final class LoginTerminalBar: NSView {
    private let label = shellLabel("", font: Theme.Font.ui(Theme.Chat.loginBarSize), color: Theme.Color.soft)

    public var text: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            label.toolTip = newValue
            needsLayout = true
        }
    }

    public init(text: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: Theme.Chat.loginBarHeight))
        label.identifier = NSUserInterfaceItemIdentifier(LoginTerminalBarID.text)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        self.text = text
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("LoginTerminalBar is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
        Theme.Color.line.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    public override func layout() {
        super.layout()
        let height = fittedSize(label).height
        let side = Theme.Chat.loginBarPaddingX
        label.frame = NSRect(x: side, y: ((bounds.height - height) / 2).rounded(), width: max(0, bounds.width - 2 * side), height: height)
    }
}

// MARK: - Shared by the sheets

/// A label that wraps on as many lines as it needs. Its text is set with
/// `blockedSetWrapped`.
@MainActor
private func blockedWrapLabel(font: NSFont, color: NSColor) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: "")
    field.font = font
    field.textColor = color
    field.isSelectable = false
    return field
}

@MainActor
private func blockedSetWrapped(_ field: NSTextField, _ text: String, lineHeight: CGFloat) {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = lineHeight
    style.maximumLineHeight = lineHeight
    style.lineBreakMode = .byWordWrapping
    field.attributedStringValue = NSAttributedString(string: text, attributes: [
        .font: field.font ?? Theme.Font.ui(Theme.Sheet.textSize), .foregroundColor: field.textColor ?? Theme.Color.body, .paragraphStyle: style,
    ])
}

/// The height that a wrapped label needs at this width.
@MainActor
private func blockedWrappedHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
    guard width > 0, let cell = field.cell else { return Theme.Sheet.textLineHeight }
    return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height)
}

@MainActor
private func blockedButtonWidth(_ title: String) -> CGFloat {
    shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + 2 * Theme.Sheet.buttonPaddingX
}

@MainActor
private func blockedLine() -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.Color.line.cgColor
    return view
}

/// A button of a sheet: the main one has `text` behind and its word in
/// `bg`; one that destroys has `del` behind and its word in `bg`; else
/// `raised` behind and `text` (`mute` when off). A press calls `onPress`.
@MainActor
private final class BlockedSheetButton: NSButton {
    enum Style { case main, destructive, normal }

    var onPress: (@MainActor () -> Void)?
    /// The click count of the mouse-down of the press that runs now; 1 for
    /// a press by a key or by accessibility, which has no mouse-down.
    private(set) var pressClickCount = 1

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BlockedSheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        switch style {
        case .main:
            background = enabled ? Theme.Color.text : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .destructive:
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .normal:
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: foreground,
        ])
    }

    override func mouseDown(with event: NSEvent) {
        // The button tracks the click and sends its action in here.
        pressClickCount = event.clickCount
        defer { pressClickCount = 1 }
        super.mouseDown(with: event)
    }

    @objc private func fire() {
        onPress?()
    }
}

// MARK: - Card A945b: what a workspace that moves or moved holds

extension NoticeButtonAction {
    /// True for a button under a notice that sends to the host for its chat
    /// or its workspace, which a workspace that moves or moved refuses
    /// (CONTRACTS-8.md 7.12): it is off there, and sends nothing. "Log in…"
    /// is off: it ends with `retry_chat`. "Copy the install command", "Open a
    /// terminal on <host>" (the agent's own terminal, not the workspace's),
    /// "Manage agents…", "Open the file", "Show the folder" and "Keep it"
    /// stay on: they send nothing for the workspace.
    var sendsForTheWorkspace: Bool {
        switch self {
        case .checkAgain, .logIn, .startNewSession, .chooseModel, .openTerminalThere, .startAnyway, .removeNestedRepo, .retry, .stopThenRetry:
            true
        case .copyInstall, .openAgentTerminal, .manageAgents, .openFile, .showFolder, .keepNestedRepo:
            false
        }
    }
}
