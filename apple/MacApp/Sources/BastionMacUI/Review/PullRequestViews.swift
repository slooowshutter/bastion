import AppKit
import BastionKit
import QuartzCore

// Card A28b. The pull request in the header (its chip) and the body of the
// Checks drawer. Card A28c: one action button beside the chip, in place of
// "Create PR", "Push" and the confirmation of a push with force. Every
// size, font and color is in `Theme.Review` and `Theme.Color`.
// CONTRACTS-6.md 5.4 to 5.6, `design/reference/v15-drawer-checks.png`.

/// One check of a pull request (`Check` of the schema).
public struct CheckInfo: Equatable, Sendable, Identifiable {
    public enum State: String, Equatable, Sendable {
        case pending, passed, failed, skipped, cancelled

        /// The word at the right of a row: "running", "passed", "failed",
        /// "skipped", "cancelled".
        public var word: String {
            switch self {
            case .pending: "running"
            case .passed: "passed"
            case .failed: "failed"
            case .skipped: "skipped"
            case .cancelled: "cancelled"
            }
        }
    }

    public var name: String
    public var state: State
    /// Empty: the check has no page to open.
    public var url: String
    /// The drawer attaches the validated time to the row from the same observation.
    var duration: String?

    public var id: String { name }

    public init(name: String, state: State, url: String = "") {
        self.name = name
        self.state = state
        self.url = url
    }
}

/// The pull request of a branch (`PullRequest` of the schema).
public struct PullRequestInfo: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case open, draft, merged, closed
    }

    public var number: UInt32
    public var url: String
    public var state: State
    /// Sorted by name, at most `CHECKS_MAX`.
    public var checks: [CheckInfo]
    /// Counted by the host before the cut. Skipped and cancelled checks
    /// are in no count.
    public var passed: UInt32
    public var failed: UInt32
    public var pending: UInt32

    public init(number: UInt32, url: String, state: State, checks: [CheckInfo] = [], passed: UInt32 = 0, failed: UInt32 = 0, pending: UInt32 = 0) {
        self.number = number
        self.url = url
        self.state = state
        self.checks = checks
        self.passed = passed
        self.failed = failed
        self.pending = pending
    }
}

/// True for a URL that the app opens: it starts with "https://"
/// (CONTRACTS-6.md 5.4 rule 6). Every other text, the empty one included,
/// is never opened.
public func isOpenableURL(_ url: String) -> Bool {
    url.hasPrefix("https://")
}

// MARK: - The header

/// What the header shows about the branch on GitHub. Its owner (card A35)
/// makes it from the `git:` stream.
public struct PullRequestBarModel: Equatable, Sendable {
    /// `GitState.pull_request`. `nil`: the branch has none.
    public var pullRequest: PullRequestInfo?
    /// Card A28c. The step of the action button (CONTRACTS-6.md 5.6).
    /// `nil`: no button.
    public var action: WorkspaceAction?
    /// The button takes a click. False for "Merge" while a check runs.
    public var isEnabled = false
    /// The tooltip of the button: the first sentence of its prompt, or why
    /// it is off. `nil`: none.
    public var tooltip: String?
    /// The prompt of the button is on its way: it is off until then.
    public var isSending = false
    /// `GitState.pr_error`. Empty: the last ask worked.
    public var error = ""

    public init() {}
}

public enum PullRequestBarAction: Equatable, Sendable {
    /// A click on the chip: its URL. The owner of the view opens it in the
    /// browser.
    case openURL(String)
    /// A click on the action button: its step. The owner sends its prompt
    /// to the chat, or opens the archive sheet.
    case run(WorkspaceAction)
}

public enum PullRequestBarID {
    /// The chip "PR #<number>".
    public static let chip = "prbar.chip"
    /// Card A28c. The one action button.
    public static let action = "prbar.action"
    /// The warning mark of `error`.
    public static let error = "prbar.error"
}

/// The part of the title bar about the pull request, in the web's look
/// (card A916, `Theme.Review.bar…`): a row of chips, each `barHeight` high
/// with corners of `barRadius`, `barSpacing` apart, the words in
/// `Theme.Font.ui(barSize)`. The view is as high as a chip. It is "dumb":
/// a click sends an action and changes nothing. Every chip is an
/// `NSControl`. From the left, each only when its rule holds:
///
/// 1. **The warning** (`PullRequestBarID.error`), when `error` is not
///    empty: the SF Symbol `exclamationmark.triangle` of 12 in `amber`,
///    with `error` as its tooltip. It is an image view, no button.
/// 2. **The chip of the pull request** (`PullRequestBarID.chip`), when
///    there is one: a quiet chip, `quietPaddingX` at each side, nothing
///    behind until the pointer is over it (`hoverWash`): Lucide's
///    `git-pull-request` of `barGlyph` in the color of its state
///    (CONTRACTS-6.md 5.5: open `add`, draft `soft`, merged `blue`, closed
///    `mute`), `barGap`, then "PR #<number>" in `soft`. Its tooltip is
///    "Pull request #<number>, <state>" with the state as "open", "draft",
///    "merged" or "closed". A click sends `.openURL(url)`. With a URL that
///    `isOpenableURL` refuses, the chip is not enabled.
/// 3. **The action button** (`PullRequestBarID.action`, card A28c), when
///    `action` is set: drawn as the web's "Create PR", on `raised`
///    (`barHover` under the pointer), `barPaddingX` at each side, the glyph
///    of its step (`glyph(for:)`) in `soft` and `action.label` in `text`;
///    its tooltip is `tooltip`. Off (`isEnabled` false, or `isSending`),
///    the glyph and the words are in `mute` and the pointer lights
///    nothing. A click sends `.run(action)`.
///
/// With nothing to show the view is empty and its width is 0.
@MainActor
public final class PullRequestBarView: NSView {
    /// The width of the warning mark: the SF Symbol of 12.
    private static let warningWidth: CGFloat = 12
    private var storedModel: PullRequestBarModel
    private let errorView = NSImageView()
    private let chipButton = BarChipButton()
    private let actionButton = BarChipButton()

    /// What the view shows. A new value never sends an action. The view
    /// calls `invalidateIntrinsicContentSize()` when its width changes.
    public var model: PullRequestBarModel {
        get { storedModel }
        set {
            storedModel = newValue
            applyModel()
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (PullRequestBarAction) -> Void)?

    public init(model: PullRequestBarModel) {
        storedModel = model
        super.init(frame: .zero)

        errorView.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.error)
        errorView.imageScaling = .scaleProportionallyDown
        addSubview(errorView)

        chipButton.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.chip)
        chipButton.onClick = { [weak self] in
            guard let self, let pullRequest = self.storedModel.pullRequest else { return }
            self.onAction?(.openURL(pullRequest.url))
        }
        addSubview(chipButton)

        actionButton.identifier = NSUserInterfaceItemIdentifier(PullRequestBarID.action)
        actionButton.onClick = { [weak self] in
            guard let self, let action = self.storedModel.action else { return }
            self.onAction?(.run(action))
        }
        addSubview(actionButton)

        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PullRequestBarView is made in code")
    }

    /// The width of the chips with their gaps, and `barHeight`.
    public override var intrinsicContentSize: NSSize {
        var width: CGFloat = 0
        var first = true
        for part in parts() {
            if !first { width += gap }
            width += part.size.width
            first = false
        }
        return NSSize(width: width, height: Theme.Review.barHeight)
    }

    /// Between two chips.
    private var gap: CGFloat { Theme.Review.barSpacing }

    public override func layout() {
        super.layout()
        var x: CGFloat = 0
        for (index, part) in parts().enumerated() {
            if index > 0 { x += gap }
            part.view.frame = NSRect(
                x: x, y: (bounds.height - part.size.height) / 2, width: part.size.width, height: part.size.height)
            x += part.size.width
        }
    }

    /// The color of the chip of a pull request in this state.
    public static func color(for state: PullRequestInfo.State) -> NSColor {
        switch state {
        case .open: Theme.Color.add
        case .draft: Theme.Color.soft
        case .merged: Theme.Color.blue
        case .closed: Theme.Color.mute
        }
    }

    /// Card A28c. The glyph before the words of the action button: Lucide's
    /// shape of its step, so the eye reads the step before the words.
    static func glyph(for action: WorkspaceAction) -> DockGlyph {
        switch action {
        case .archive: .archive
        case .commitAndPush: .commit
        case .push: .push
        case .createPullRequest: .pullRequest
        case .resolveConflicts, .merge: .merge
        case .fixChecks: .failed
        }
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds already.
    func applyColors() {
        applyModel()
        needsLayout = true
    }

    /// Writes the model into the chips, their titles, colors, tooltips and
    /// enabled state, in the web's words and colors (card A916). Sends no
    /// action.
    private func applyModel() {
        let look = Theme.Review.self
        let font = Theme.Font.ui(look.barSize)
        let showsWarning = !storedModel.error.isEmpty
        errorView.isHidden = !showsWarning
        errorView.toolTip = showsWarning ? storedModel.error : nil
        errorView.image = warningImage()
        errorView.contentTintColor = Theme.Color.amber

        if let pullRequest = storedModel.pullRequest {
            chipButton.isHidden = false
            chipButton.toolTip = "Pull request #\(pullRequest.number), \(pullRequest.state.rawValue)"
            chipButton.setChipTitle("PR #\(pullRequest.number)", font: font, color: Theme.Color.soft)
            chipButton.useTheWebsLook(glyph: Self.color(for: pullRequest.state), fill: .clear, hover: Theme.Color.hoverWash, paddingX: look.quietPaddingX)
            chipButton.isEnabled = isOpenableURL(pullRequest.url)
        } else {
            chipButton.isHidden = true
            chipButton.isEnabled = false
        }

        if let action = storedModel.action {
            let on = storedModel.isEnabled && !storedModel.isSending
            actionButton.isHidden = false
            actionButton.isEnabled = on
            actionButton.toolTip = storedModel.tooltip
            actionButton.setChipTitle(action.label, font: font, color: on ? Theme.Color.text : Theme.Color.mute)
            actionButton.useTheWebsLook(
                glyph: on ? Theme.Color.soft : Theme.Color.mute, shape: Self.glyph(for: action), fill: Theme.Color.raised, hover: look.barHover,
                paddingX: look.barPaddingX)
        } else {
            actionButton.isHidden = true
            actionButton.isEnabled = false
            actionButton.toolTip = nil
        }
    }

    /// The shown parts from the left with the size each takes.
    private func parts() -> [(view: NSView, size: NSSize)] {
        [errorView, chipButton, actionButton].filter { !$0.isHidden }.map { view in
            (view, view === errorView ? NSSize(width: Self.warningWidth, height: Self.warningWidth) : (view as? BarChipButton)?.webSize ?? .zero)
        }
    }

    /// The SF Symbol of the warning, in the size of the contract.
    private func warningImage() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.warningWidth, weight: .regular)
        let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

/// The chip of the header. A click reports through `onClick` and changes
/// nothing. `raised` behind, and `hover` under the pointer. Its title is
/// drawn as it was set, also when the chip is off.
@MainActor
private final class BarChipButton: ShellButton {
    override class var cellClass: AnyClass? {
        get { BarChipCell.self }
        set {}
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .regularSquare
        layer?.cornerRadius = Theme.Review.chipRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
    }

    func setChipTitle(_ title: String, font: NSFont, color: NSColor) {
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
    }

    /// Card A916. The web's look of the title bar: `fill` behind, `hover`
    /// under the pointer, corners of `barRadius`, `paddingX` at each side;
    /// with a `glyph` color, `shape` in it before the title, `barGap`
    /// apart (Lucide's `git-pull-request` unless card A28c's button gives
    /// the shape of its step). `nil` until `applyModel` sets it.
    private(set) var web: (glyph: NSColor?, shape: DockGlyph, fill: NSColor, hover: NSColor, paddingX: CGFloat)?
    private var hovered = false

    func useTheWebsLook(glyph: NSColor?, shape: DockGlyph = .pullRequest, fill: NSColor, hover: NSColor, paddingX: CGFloat) {
        web = (glyph, shape, fill, hover, paddingX)
        layer?.cornerRadius = Theme.Review.barRadius
        layer?.backgroundColor = (hovered && isEnabled ? hover : fill).cgColor
        needsDisplay = true
    }

    /// The size of the chip in the web's look: its glyph, its title, its paddings.
    var webSize: NSSize {
        guard let web else { return .zero }
        let look = Theme.Review.self
        let glyph = web.glyph == nil ? 0 : look.barGlyph + look.barGap
        return NSSize(width: 2 * web.paddingX + glyph + ceil(attributedTitle.size().width), height: look.barHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        // Card A28c: a button that is off does not light up under the pointer.
        guard isEnabled else { return }
        layer?.backgroundColor = (web?.hover ?? Theme.Color.hover).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        layer?.backgroundColor = (web?.fill ?? Theme.Color.raised).cgColor
    }
}

/// Draws the attributed title as it is, centered, in every state, and
/// nothing else: the background of a chip is its layer.
private final class BarChipCell: NSButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        if let web = (controlView as? BarChipButton)?.web {
            // Card A916: the glyph, then the title, from the left padding.
            let look = Theme.Review.self
            var x = cellFrame.minX + web.paddingX
            if let glyph = web.glyph {
                let box = NSRect(x: x, y: cellFrame.midY - look.barGlyph / 2, width: look.barGlyph, height: look.barGlyph)
                web.shape.draw(in: box, size: look.barGlyph, color: glyph)
                x = box.maxX + look.barGap
            }
            let size = attributedTitle.size()
            attributedTitle.draw(in: NSRect(x: x, y: cellFrame.midY - size.height / 2, width: size.width, height: size.height))
            return
        }
        _ = drawTitle(attributedTitle, withFrame: cellFrame, in: controlView)
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {}

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

// MARK: - The Checks drawer

/// What the Checks drawer shows. Its owner (card A35) makes it with `make`.
public struct ChecksDrawerModel: Equatable, Sendable {
    public var checks: [CheckInfo] = []
    /// The small text of the head of the drawer.
    public var meta = ""
    /// A line under the list, in `mute`. Empty: none.
    public var note = ""
    /// Shown in place of the list while `checks` is empty.
    public var emptyText = ""

    public init() {}

    /// The model of a branch.
    /// - `checks`: those of the pull request, in their order. With no pull
    ///   request: none.
    /// - `meta`: with checks that count, "<passed> of <n> passed", where
    ///   `n` is `passed` + `failed` + `pending`; with a pull request and
    ///   `n` 0: "no checks"; with no pull request: empty.
    /// - `emptyText`: with no pull request "This branch has no pull
    ///   request."; with one that has no check "This pull request has no
    ///   check."; else empty.
    /// - `note`: `error` when it is not empty (`GitState.pr_error`: the
    ///   list is then the last one that the host got).
    public static func make(pullRequest: PullRequestInfo?, error: String) -> ChecksDrawerModel {
        var model = ChecksDrawerModel()
        guard let pullRequest else {
            model.emptyText = "This branch has no pull request."
            return model
        }
        model.checks = pullRequest.checks
        let counted = pullRequest.passed + pullRequest.failed + pullRequest.pending
        model.meta = counted == 0 ? "no checks" : "\(pullRequest.passed) of \(counted) passed"
        if pullRequest.checks.isEmpty {
            model.emptyText = "This pull request has no check."
        }
        model.note = error
        return model
    }
}

public enum ChecksDrawerAction: Equatable, Sendable {
    /// A click on a check: its URL.
    case openURL(String)
}

public enum ChecksID {
    /// The row of a check, the label of its name and the label of its
    /// word, by the name of the check.
    public static func row(_ name: String) -> String { "checks.row.\(name)" }
    public static func name(_ name: String) -> String { "checks.name.\(name)" }
    public static func word(_ name: String) -> String { "checks.word.\(name)" }
    /// Card A915. The mark of the state of a check, in the web's look.
    public static func mark(_ name: String) -> String { "checks.mark.\(name)" }
    public static let note = "checks.note"
    public static let empty = "checks.empty"
}

/// The body of the Checks drawer. The shell draws the drawer around it
/// (the head with "Checks" and `model.meta`). The view is "dumb" and lays
/// out with no window on the screen.
///
/// **The list** (card A915, the web's `ChecksPanel`, `Theme.Review`): one
/// row for each check, from the top, `listInset` from each side, on the
/// panel's own ground, in a scroll view with a vertical scroller of the
/// overlay style, down to the note or to the bottom. A row is a button (an
/// `NSControl`) with the identifier `ChecksID.row(name)`, `checkRowHeight`
/// high, with corners of `rowRadius` and `hoverWash` behind it while the
/// pointer is over it. A click sends `.openURL(url)`; with a URL that
/// `isOpenableURL` refuses, the row is not enabled. Its tooltip is the
/// word of its state. From the left, `rowPaddingX` from the edge and
/// `checkGap` apart:
/// - the mark of the state (`ChecksID.mark(name)`) in a slot of
///   `checkSlot`: a check or a cross of `checkIcon` with a line of
///   `checkStroke` in the web's green or red, the arc of `Working` for a
///   running check, a circle with a minus in the web's `faint` for a
///   skipped or cancelled one;
/// - the name (`ChecksID.name(name)`) in `Theme.Font.ui(textSize)`: `text`,
///   and the web's `mute` for a skipped or cancelled check; cut with "…".
///
/// At the right, `rowPaddingX` from the edge, for a running, skipped or
/// cancelled check: the word of the state (`ChecksID.word(name)`:
/// `state.word`, drawn with a capital) in `metaFont`, the web's `mute`. A
/// passed or failed check says its state by its mark alone. A measured
/// time follows “Running” or stands alone for a finished run. The name ends
/// `checkGap` before the word.
///
/// **The note** (`ChecksID.note`), when not empty: `noteHeight` high at
/// the bottom, `listInset` + `rowPaddingX` from the left,
/// `Theme.Font.ui(metaSize)`, `amber`, cut with "…".
///
/// **With no check**, a label with the identifier `ChecksID.empty` shows
/// `model.emptyText` as the web's `Quiet` (`quietLabel`, `placeQuiet`).
@MainActor
public final class ChecksDrawerView: NSView {
    private var storedModel: ChecksDrawerModel

    private let scroll = NSScrollView()
    private let content = FlippedView()
    private let noteLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.amber)
    private let emptyLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.quietTitleSize), color: Theme.Color.soft)
    private var rows: [CheckRowButton] = []
    let activity = ReviewActivityView()

    public var model: ChecksDrawerModel {
        get { storedModel }
        set {
            // A live status or duration change keeps the same controls and scroll position.
            let sameTargets = storedModel.checks.elementsEqual(newValue.checks) {
                $0.name == $1.name && $0.url.utf8.elementsEqual($1.url.utf8)
            }
            storedModel = newValue
            applyModel(reuseRows: sameTargets)
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (ChecksDrawerAction) -> Void)?

    public init(model: ChecksDrawerModel) {
        storedModel = model
        super.init(frame: .zero)

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        // The web's `ChecksPanel` (1075): the list on the panel's own ground.
        scroll.documentView = content
        addSubview(scroll)

        noteLabel.identifier = NSUserInterfaceItemIdentifier(ChecksID.note)
        addSubview(noteLabel)

        emptyLabel.identifier = NSUserInterfaceItemIdentifier(ChecksID.empty)
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        quietLabel(emptyLabel, detail: false)
        content.addSubview(activity)
        activity.onResize = { [weak self] in self?.needsLayout = true }
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshRows), name: AppearanceSettings.layoutDidChange, object: nil)
        applyModel()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChecksDrawerView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// Card A915. The list `px-2` with rows `h-8`; the note at the bottom.
    public override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        let contentWidth = max(0, width - 2 * look.listInset)
        let noteHeight = storedModel.note.isEmpty ? 0 : Theme.Review.noteHeight
        let areaHeight = max(0, height - noteHeight)
        let rowsHeight = CGFloat(rows.count) * look.checkRowHeight
        let extra = activity.place(width: contentWidth, top: rowsHeight)
        scroll.isHidden = rows.isEmpty && activity.isHidden
        emptyLabel.isHidden = !rows.isEmpty || activity.expanded
        scroll.frame = NSRect(x: look.listInset, y: 0, width: contentWidth, height: areaHeight)
        content.frame = NSRect(x: 0, y: 0, width: contentWidth, height: max(rowsHeight + extra, areaHeight))
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * look.checkRowHeight, width: contentWidth, height: look.checkRowHeight)
        }
        if noteHeight > 0 {
            noteLabel.frame = NSRect(
                x: look.listInset + look.rowPaddingX, y: height - noteHeight, width: max(0, contentWidth - look.rowPaddingX), height: noteHeight)
        }
        var emptyArea = bounds
        if rows.isEmpty, extra > 0 {
            emptyArea.origin.y += extra
            emptyArea.size.height = max(0, areaHeight - extra)
        }
        placeQuiet(title: emptyLabel, in: emptyArea)
    }

    /// Card A908. The colors of `Theme.Color` again, after a change of the
    /// theme: the ground of the list, the labels, and the rows.
    func applyColors() {
        noteLabel.textColor = Theme.Color.amber
        emptyLabel.textColor = Theme.Color.soft
        activity.redraw()
        refreshRows()
        needsLayout = true
    }

    /// Writes the model into the rows, the note and the empty text. Sends
    /// no action.
    private func applyModel(reuseRows: Bool = false) {
        noteLabel.stringValue = storedModel.note
        noteLabel.isHidden = storedModel.note.isEmpty
        emptyLabel.stringValue = storedModel.emptyText
        emptyLabel.isHidden = !storedModel.checks.isEmpty || activity.expanded
        scroll.isHidden = storedModel.checks.isEmpty && activity.isHidden
        if !reuseRows {
            for row in rows {
                row.onClick = nil
                row.removeFromSuperview()
            }
            rows = storedModel.checks.map { check in
                let row = CheckRowButton()
                row.onClick = { [weak self] in self?.onAction?(.openURL(check.url)) }
                content.addSubview(row)
                return row
            }
        }
        refreshRows()
    }

    @objc private func refreshRows() {
        let notion = AppearanceSettings.current.layout == .notion
        for (row, check) in zip(rows, storedModel.checks) {
            row.configure(check: check, notion: notion)
        }
    }
}

/// One row of a check: the icon of its state, its name and the word of the
/// state.
@MainActor
private final class CheckRowButton: ShellButton {
    private let nameField = shellLabel("", font: Theme.Font.ui(Theme.Review.textSize), color: Theme.Color.text)
    private let wordField: NSTextField
    /// Card A915. The web's row (1081): Lucide's marks, or its `Working`.
    private let markView = CheckMarkView()

    override init(frame frameRect: NSRect) {
        // The word keeps its text (`state.word`) and is drawn as the web writes it: "Skipped".
        let word = TypesetLabel.make("", font: Theme.Review.metaFont, color: Theme.Review.mute)
        word.shown = { $0.prefix(1).uppercased() + $0.dropFirst() }
        wordField = word
        super.init(frame: frameRect)
        layer?.cornerRadius = Theme.Review.rowRadius
        addSubview(markView)
        addSubview(nameField)
        addSubview(wordField)
    }

    func configure(check: CheckInfo, notion: Bool) {
        identifier = NSUserInterfaceItemIdentifier(ChecksID.row(check.name))
        isEnabled = isOpenableURL(check.url)
        markView.configure(check.state, notion: notion)
        wordField.textColor = Theme.Review.mute
        configureTheWebsWay(check)
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    /// Card A915. The mark of the state in `checkSlot`; the name in `text`
    /// (`mute` when skipped or cancelled); at the right, in `mute`, the word
    /// of a state that the mark does not say alone ("Running", "Skipped",
    /// "Cancelled"). A run with a known duration also reports it to VoiceOver.
    private func configureTheWebsWay(_ check: CheckInfo) {
        markView.identifier = NSUserInterfaceItemIdentifier(ChecksID.mark(check.name))
        nameField.stringValue = check.name
        nameField.identifier = NSUserInterfaceItemIdentifier(ChecksID.name(check.name))
        nameField.textColor = check.state == .skipped || check.state == .cancelled ? Theme.Review.mute : Theme.Color.text
        let state = check.state.word
        let status = state.prefix(1).uppercased() + state.dropFirst()
        wordField.identifier = NSUserInterfaceItemIdentifier(ChecksID.word(check.name))
        if let duration = check.duration {
            wordField.stringValue = check.state == .pending ? "\(state), \(duration)" : duration
            wordField.isHidden = false
            toolTip = "\(status), \(duration)"
        } else {
            wordField.stringValue = state
            wordField.isHidden = check.state == .passed || check.state == .failed
            toolTip = status
        }
        setAccessibilityLabel("\(check.name), \(toolTip ?? status)")
    }

    override func layout() {
        super.layout()
        let look = Theme.Review.self
        let width = bounds.width
        let height = bounds.height
        var x = look.rowPaddingX
        markView.frame = NSRect(x: x, y: ((height - look.checkSlot) / 2).rounded(), width: look.checkSlot, height: look.checkSlot)
        x += look.checkSlot + look.checkGap
        var right = width - look.rowPaddingX
        if !wordField.isHidden {
            let wordSize = fittedSize(wordField)
            let wordWidth = min(wordSize.width, max(0, right - x))
            wordField.frame = NSRect(x: right - wordWidth, y: ((height - wordSize.height) / 2).rounded() + 1, width: wordWidth, height: wordSize.height)
            right -= wordWidth + look.checkGap
        }
        let nameSize = fittedSize(nameField)
        nameField.frame = NSRect(x: x, y: ((height - nameSize.height) / 2).rounded(), width: max(0, min(nameSize.width, right - x)), height: nameSize.height)
    }
}

/// Card A915. The mark of a check in the web's `ChecksPanel` (1083 to
/// 1086): a check of 14 with a line of 2 in green, a cross in red, the
/// web's `Working` (the list's arc, which turns) for a check that runs, a
/// circle with a minus in `faint` for a skipped or cancelled one. Its
/// accessibility label says the state.
@MainActor
private final class CheckMarkView: FlippedView {
    private var notion = false
    private var state: CheckInfo.State = .pending
    private var arc: CALayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CheckMarkView is made in code")
    }

    func configure(_ state: CheckInfo.State, notion: Bool) {
        self.notion = notion
        self.state = state
        setAccessibilityLabel(state.word)
        arc?.removeFromSuperlayer()
        arc = nil
        if state == .pending { addArc() }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if state == .pending { addArc() }
    }

    /// The web's `Working`, as the list of workspaces draws it: a ring at
    /// 28 percent with a quarter in `soft` that turns, still when the
    /// person asked for less motion.
    private func addArc() {
        arc?.removeFromSuperlayer()
        let side = notion ? Theme.Review.checkIcon : Theme.List.arc
        let line = notion ? NotionMetrics.spinnerLine : Theme.List.arcLine
        let box = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        let holder = CALayer()
        holder.frame = box
        let path = CGPath(ellipseIn: CGRect(x: line / 2, y: line / 2, width: side - line, height: side - line), transform: nil)
        let track = CAShapeLayer()
        track.frame = holder.bounds
        track.path = path
        track.fillColor = nil
        track.lineWidth = line
        let alpha = notion ? CGFloat(NotionMetrics.spinnerRingAlpha) : Theme.List.arcTrackAlpha
        track.strokeColor = Theme.Color.soft.withAlphaComponent(alpha).cgColor
        let head = CAShapeLayer()
        head.frame = holder.bounds
        head.path = path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = (notion ? Theme.Color.text : Theme.Color.soft).cgColor
        head.strokeStart = 0
        head.strokeEnd = NotionMetrics.spinnerArc
        head.lineCap = .round
        if Motion.moves {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = notion ? NotionMetrics.spinnerTurn : Theme.List.arcTurn
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        holder.addSublayer(track)
        holder.addSublayer(head)
        layer?.addSublayer(holder)
        arc = holder
    }

    override func draw(_ dirtyRect: NSRect) {
        if notion { return drawTask() }
        let look = Theme.Review.self
        switch state {
        case .passed: ReviewGlyph.check.draw(in: bounds, size: look.checkIcon, stroke: look.checkStroke, color: look.green)
        case .failed: ReviewGlyph.cross.draw(in: bounds, size: look.checkIcon, stroke: look.checkStroke, color: look.red)
        case .skipped, .cancelled: ReviewGlyph.circleMinus.draw(in: bounds, size: look.checkIcon, stroke: look.iconStroke, color: look.faint)
        case .pending: break
        }
    }

    // The square and its rounded strokes in notion-layout/tools.tsx, CheckBox.
    private enum TaskMetrics {
        static let radius: CGFloat = 3
        static let stroke: CGFloat = 3
    }

    private func drawTask() {
        let radius = TaskMetrics.radius
        switch state {
        case .passed, .failed:
            let passed = state == .passed
            (passed ? Theme.style.accent : NotionTone.red.dot.rgb).color().setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            let glyph: ReviewGlyph = passed ? .check : .cross
            glyph.draw(in: bounds, size: Theme.Review.checkIcon, stroke: TaskMetrics.stroke,
                       color: (passed ? Theme.style.window : NotionMetrics.white).color())
        case .skipped, .cancelled:
            let line = NotionMetrics.spinnerLine
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), xRadius: radius, yRadius: radius)
            box.lineWidth = line
            Theme.style.faint.color().setStroke()
            box.stroke()
            let dash = NSBezierPath()
            dash.move(to: NSPoint(x: bounds.width / 4, y: bounds.midY))
            dash.line(to: NSPoint(x: bounds.maxX - bounds.width / 4, y: bounds.midY))
            dash.lineWidth = Theme.Review.checkStroke
            dash.lineCapStyle = .round
            Theme.Color.soft.setStroke()
            dash.stroke()
        case .pending: break
        }
    }
}
