import AppKit
import PitwallKit
import QuartzCore

// Card A1711 (CONTRACTS-17.md 9, `docs/TODO.md` 35.5). Where a workspace is,
// where the owner already looks: the chip of its stage after its name in the
// list of workspaces (the row's tooltip says what comes next), one line above
// its chat ("In review · 3 left · next: you test /signup"), and under that
// line, on a click, the rows of "left before merge": a mark for each, its
// words, who does it and its link. The stage names, the amber of a workspace
// idle past `IDLE_AMBER_AFTER` and the line's words are those of "Needs you"
// (`NeedsYouStageWords`, card A1712), so the list, the chat and the page say
// the same. Nothing shows before a workspace's first progress, nor for one
// that is archived, not set up yet, or whose setup failed.

extension Theme {
    /// Card A1711. The lengths of the stage's chip, its line above the chat and its popover. The chip takes the
    /// machine chip's size, height, padding and corners (`Theme.List.chip…`); the popover the card, the title and
    /// the rows of the status bar's menus (`StatusBarLook.menu…`) and the marks of the dialogs' steps
    /// (`Theme.Dialog.mark…`).
    enum Stage {
        /// Between the end of a row's name and its chip.
        static let chipGap: CGFloat = 6
        /// A chip in the accent or in amber sits on its own color at this share, as the Dashboard's badges do
        /// (`DashboardLook.accentWash`); a grey one on the list's tint, as the machine chip.
        static let washAlpha: CGFloat = 0.16
        /// The line above the chat: the size of "Started by", 24 high, with 8 of room at each side of its words
        /// for the wash under the pointer, corners of 7, and a chevron of 8 in a box of 10, 6 after the words.
        static let lineHeight: CGFloat = 24
        static let linePaddingX: CGFloat = 8
        static let lineRadius: CGFloat = 7
        static let chevron: CGFloat = 8
        static let chevronBox: CGFloat = 10
        static let chevronGap: CGFloat = 6
        /// Between the line and "Started by" under it.
        static let lineGap: CGFloat = 2
        /// The top of the chat's list dissolves into the ground over this height under the line, so a row cut by
        /// the list's edge does not touch the line's words.
        static let fade: CGFloat = 18
        /// The popover: 380 wide, 6 under the line.
        static let popoverWidth: CGFloat = 380
        static let popoverGap: CGFloat = 6
        /// Who does a row, before its link; the link a button of 20 with an arrow of 11.
        static let whoGap: CGFloat = 8
        static let link: CGFloat = 20
        static let linkGlyph: CGFloat = 11
    }
}

/// The identifiers of the views of card A1711, for tests.
public enum StageID {
    /// The chip of a row of the list.
    public static func chip(_ workspaceID: String) -> String { "stage.chip.\(workspaceID)" }
    /// The line above the chat: a button, and its words.
    public static let line = "stage.line"
    public static let lineText = "stage.lineText"
    /// The popover, its title, who has the ball, and one row of it with its words, who does it and its link.
    public static let popover = "stage.popover"
    public static let popoverTitle = "stage.popoverTitle"
    public static let popoverWaits = "stage.popoverWaits"
    public static func row(_ rowID: String) -> String { "stage.row.\(rowID)" }
    public static func rowName(_ rowID: String) -> String { "stage.rowName.\(rowID)" }
    public static func rowText(_ rowID: String) -> String { "stage.rowText.\(rowID)" }
    public static func rowWho(_ rowID: String) -> String { "stage.rowWho.\(rowID)" }
    public static func rowLink(_ rowID: String) -> String { "stage.rowLink.\(rowID)" }
}

// MARK: - The words

/// The stage of a workspace as a chip: its word, and its tone (CONTRACTS-17.md 9.1).
struct StageChip: Equatable {
    enum Tone: Equatable {
        /// The theme's tertiary text.
        case plain
        /// "Ready to merge": the theme's accent.
        case ready
        /// An Idle workspace past `IDLE_AMBER_AFTER`: amber.
        case late
    }

    let word: String
    let tone: Tone

    /// The chip of `progress` at `now`; `nil` with no progress, or for a stage this build does not know (an
    /// engine newer than the app).
    static func of(_ progress: PWWorkspaceProgress?, now: Date) -> StageChip? {
        guard let progress else { return nil }
        let word = NeedsYouStageWords.name(progress.stage)
        guard !word.isEmpty else { return nil }
        if NeedsYouStageWords.isLate(progress, nowMs: WorkspaceStages.ms(now)) { return StageChip(word: word, tone: .late) }
        return StageChip(word: word, tone: progress.stage == .readyToMerge ? .ready : .plain)
    }

    /// The color of its word in the list.
    @MainActor var color: NSColor {
        switch tone {
        case .plain: Theme.List.mute
        case .ready: Theme.style.accent.color()
        case .late: Theme.Color.amber
        }
    }

    /// The color of its stage word on the line above the chat: the line's headline, so `text` when plain.
    @MainActor var lineColor: NSColor {
        tone == .plain ? Theme.Color.text : color
    }

    /// The ground of the chip.
    @MainActor var wash: NSColor {
        switch tone {
        case .plain: Theme.Color.hoverWash
        case .ready, .late: color.withAlphaComponent(Theme.Stage.washAlpha)
        }
    }

    /// What VoiceOver adds after the name of a row: "In review", or "Ready for PR, idle".
    var spoken: String { tone == .late ? "\(word), idle" : word }
}

/// The progress the app shows, and its words.
enum WorkspaceStages {
    /// The progress of each workspace of `work` that shows a stage, by its ID: one the host lists, that is not
    /// archived, archiving, restoring or moved away (`NeedsYouWorkState.counts`: a progress can outlive its
    /// workspace's archive until the app connects again), and that is set up (not creating, not failed: its row
    /// and its bar say its step).
    static func shown(in work: WorkState?) -> [String: PWWorkspaceProgress] {
        guard let work else { return [:] }
        var shown: [String: PWWorkspaceProgress] = [:]
        for workspace in work.workspaces where shows(workspace) {
            if let progress = work.progress[workspace.workspaceID] { shown[workspace.workspaceID] = progress }
        }
        return shown
    }

    /// The progress of one workspace of `work`, when it shows (`shown`).
    static func progress(ofWorkspace workspaceID: String, in work: WorkState?) -> PWWorkspaceProgress? {
        guard let work, let workspace = work.workspaces.first(where: { $0.workspaceID == workspaceID }), shows(workspace) else { return nil }
        return work.progress[workspaceID]
    }

    static func shows(_ workspace: PWWorkspace) -> Bool {
        guard NeedsYouWorkState.counts(workspace) else { return false }
        switch workspace.state {
        case .creating, .failed: return false
        default: return true
        }
    }

    /// The line above the chat (CONTRACTS-17.md 9.2): "In review · 3 left · next: you test /signup", "Ready to merge ·
    /// nothing left"; an Idea with nothing left is "Idea" alone, as it has no PR and no merge to wait for. Empty for a
    /// stage this build does not know.
    static func line(_ progress: PWWorkspaceProgress) -> String {
        let stage = NeedsYouStageWords.name(progress.stage)
        guard !stage.isEmpty else { return "" }
        if progress.stage == .idea, NeedsYouStageWords.left(progress) == 0, progress.next.isEmpty { return stage }
        return NeedsYouStageWords.line(progress)
    }

    /// When an Idle workspace that is not amber yet turns amber: `idle_since_ms` plus `IDLE_AMBER_AFTER`. `nil` when
    /// it is not Idle, or is amber already.
    static func lateAt(_ progress: PWWorkspaceProgress, now: Date) -> Date? {
        guard progress.waitsOn == .idle, progress.idleSinceMs > 0, !NeedsYouStageWords.isLate(progress, nowMs: ms(now)) else { return nil }
        return Date(timeIntervalSince1970: Double(progress.idleSinceMs) / 1000 + Limits.idleAmberAfter)
    }

    /// The soonest of `lateAt` over `progress`.
    static func nextLate(_ progress: some Sequence<PWWorkspaceProgress>, now: Date) -> Date? {
        progress.compactMap { lateAt($0, now: now) }.min()
    }

    /// `date` in ms since 1970, as the engine counts: never below 0, and a clock out of any sense never traps.
    static func ms(_ date: Date) -> UInt64 {
        let ms = date.timeIntervalSince1970 * 1000
        guard ms.isFinite, ms > 0 else { return 0 }
        return UInt64(min(ms, Double(UInt64.max / 2)))
    }

    // MARK: The rows of the popover

    /// The name of a row of "left before merge" (`docs/TODO.md` 35.4), the same done or not; a row this build does
    /// not know by its ID gets its words.
    static func name(of row: PWLeftRow) -> String {
        switch row.id {
        case "agent_done": "The agent is done"
        case "committed": "Committed and pushed"
        case "questions": "Approvals answered"
        case "pr_open": "PR open"
        case "ci": "CI checks"
        case "preview": "Preview deploy"
        case "tested": "Tested by you"
        case "reviews": "Review"
        case "up_to_date": "Up to date"
        case "merge": "Merged"
        default: row.text.isEmpty ? row.id.replacingOccurrences(of: "_", with: " ") : row.text
        }
    }

    /// The mark of a row (CONTRACTS-17.md 9.2): done is ok; not done by GitHub runs; a failed check of CI or of the
    /// preview fails; anything else not done waits (pending); unknown is a warning, never a tick.
    static func mark(of row: PWLeftRow) -> StepMark {
        switch row.state {
        case .done: return .ok
        case .notDone:
            switch row.who {
            case .github: return .run
            case .agent where row.id == "ci" || row.id == "preview": return .fail
            default: return .pending
            }
        case .unknown, .unspecified, .UNRECOGNIZED: return .warn
        }
    }

    /// Who does a row that is not done: "you", "the agent" or "GitHub"; empty for one that is done or unknown.
    static func who(of row: PWLeftRow) -> String {
        guard row.state == .notDone else { return "" }
        switch row.who {
        case .you: return "you"
        case .agent: return "the agent"
        case .github: return "GitHub"
        case .unspecified, .UNRECOGNIZED: return ""
        }
    }

    /// The link of a row: its `url` when it is a full http(s) address, else none.
    static func link(of row: PWLeftRow) -> URL? {
        let lower = row.url.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://"), let url = URL(string: row.url), url.host() != nil else { return nil }
        return url
    }
}

// MARK: - The chip in the list

/// The chip of a stage after the name of a row: its word in the tone's color on its wash, as the machine chip.
@MainActor
final class StageChipView: FlippedView {
    let chip: StageChip
    let field: NSTextField

    init(chip: StageChip, id: String) {
        self.chip = chip
        field = shellLabel(chip.word, font: Theme.Font.ui(Theme.List.chipSize, .medium), color: chip.color)
        field.lineBreakMode = .byClipping
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        wantsLayer = true
        layer?.backgroundColor = chip.wash.cgColor
        layer?.cornerRadius = Theme.List.chipRadius
        // The row says the stage to VoiceOver.
        setAccessibilityElement(false)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("StageChipView is made in code")
    }

    /// Its word and its padding: a chip is never cut, the name gives way.
    var width: CGFloat { fittedSize(field).width + 2 * Theme.List.chipPaddingX }

    override func layout() {
        super.layout()
        let size = fittedSize(field)
        field.frame = NSRect(x: Theme.List.chipPaddingX, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

// MARK: - The line above the chat

/// "In review · 3 left · next: you test /signup", above a chat: the stage in its tone and medium, the rest in
/// `soft`, cut at its end when the column is too narrow, and a chevron. A click opens the rows (`StagePopover`);
/// under the pointer and while they are open, it sits on the list's tint.
@MainActor
final class StageLineButton: ShellButton {
    private let field = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var pointed = false
    private(set) var text = ""
    private var chip: StageChip?

    /// The rows are open under the line.
    var isOpen = false {
        didSet { if isOpen != oldValue { applyColors() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier(StageID.line)
        field.identifier = NSUserInterfaceItemIdentifier(StageID.lineText)
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        chevron.imageScaling = .scaleNone
        layer?.cornerRadius = Theme.Stage.lineRadius
        toolTip = "Show what is left before merge"
        addSubview(field)
        addSubview(chevron)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("StageLineButton is made in code")
    }

    /// Shows the line of `progress` at `now`.
    func show(_ progress: PWWorkspaceProgress, now: Date) {
        let text = WorkspaceStages.line(progress)
        let chip = StageChip.of(progress, now: now)
        guard text != self.text || chip != self.chip else { return }
        self.text = text
        self.chip = chip
        applyColors()
    }

    /// The words, the chevron and the padding: as wide as the line wants to be.
    var naturalWidth: CGFloat {
        2 * Theme.Stage.linePaddingX + fittedSize(field).width + Theme.Stage.chevronGap + Theme.Stage.chevronBox
    }

    /// The colors of `Theme`, after a change of the pointer, of the popover or of the theme.
    func applyColors() {
        let stage = chip?.word ?? ""
        let words = NSMutableAttributedString(
            string: String(text.dropFirst(stage.count)),
            attributes: [.font: Theme.Font.ui(Theme.Chat.approvalDetailSize), .foregroundColor: Theme.Color.soft])
        words.insert(
            NSAttributedString(
                string: stage,
                attributes: [.font: Theme.Font.ui(Theme.Chat.approvalDetailSize, .medium), .foregroundColor: chip?.lineColor ?? Theme.Color.text]),
            at: 0)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
        field.attributedStringValue = words
        chevron.image = NSImage(systemSymbolName: isOpen ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Stage.chevron, weight: .semibold))
        chevron.contentTintColor = pointed || isOpen ? Theme.Color.soft : Theme.List.mute
        layer?.backgroundColor = pointed || isOpen ? Theme.Color.hoverWash.cgColor : nil
        setAccessibilityLabel(text)
        setAccessibilityHelp("Shows what is left before merge")
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        pointed = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        pointed = false
        applyColors()
    }

    override func layout() {
        super.layout()
        let side = Theme.Stage.chevronBox
        let room = max(0, bounds.width - 2 * Theme.Stage.linePaddingX - Theme.Stage.chevronGap - side)
        let size = fittedSize(field)
        field.frame = NSRect(
            x: Theme.Stage.linePaddingX, y: ((bounds.height - size.height) / 2).rounded(), width: min(size.width, room), height: size.height)
        chevron.frame = NSRect(x: field.frame.maxX + Theme.Stage.chevronGap, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
    }
}

/// The top of the chat's list under the line: the pane's ground, then clear, over `Theme.Stage.fade`. The pointer
/// goes through it.
@MainActor
final class StageFadeView: NSView {
    private let gradient = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(gradient)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The ground of `Theme` again, after a change of the theme.
    func applyColors() {
        // The view is flipped, and so are its layer's sublayers: the first color is at the top.
        gradient.colors = [Theme.Color.bg.cgColor, Theme.Color.bg.withAlphaComponent(0).cgColor]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - The popover

/// The rows of "left before merge" under the line above a chat, over the whole window as the status bar's menus
/// are: transparent, the pointer goes through but on its card. A click outside it (but on its line, which closes it
/// itself), Escape, or the window going to the back closes it.
@MainActor
final class StagePopover: NSView, DockRootOverlay {
    /// The line it opened under.
    private weak var anchor: NSView?
    let card: StagePopoverCard
    /// Called once, when it closes.
    var onClose: (@MainActor () -> Void)?
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?
    private(set) var isClosing = false

    init(anchor: NSView, progress: PWWorkspaceProgress, now: Date, open: @escaping @MainActor (URL) -> Void) {
        self.anchor = anchor
        card = StagePopoverCard(progress: progress, now: now, open: open)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(StageID.popover)
        addSubview(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard card.cardRect.contains(card.convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    /// Puts it over `root`, under its line, and listens for a click outside and for Escape. `animated` false draws
    /// it at once, as the owner's choice of less motion and a window off the screen (a picture) do.
    func show(in root: NSView, animated: Bool) {
        root.addSubview(self)
        place(in: root.bounds)
        installMonitors()
        guard animated, Motion.moves, root.window?.isVisible == true else { return }
        card.alphaValue = 0
        let target = card.frame.origin
        card.setFrameOrigin(CGPoint(x: target.x, y: target.y - StatusBarLook.menuRise))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = StatusBarLook.menuIn
            context.timingFunction = StatusBarLook.menuEase
            card.animator().alphaValue = 1
            card.animator().setFrameOrigin(target)
        }
    }

    /// The newest progress of its workspace, in place.
    func update(_ progress: PWWorkspaceProgress, now: Date) {
        card.show(progress, now: now)
        if let root = superview { place(in: root.bounds) }
    }

    /// Under the line, its left on the line's words; inside the window, and as high as its rows.
    func place(in bounds: CGRect) {
        frame = bounds
        guard let anchor, let root = superview, anchor.window === root.window || anchor.window == nil else { return }
        let line = anchor.convert(anchor.bounds, to: root)
        let margin = StatusBarLook.menuMargin
        let width = min(Theme.Stage.popoverWidth, max(0, bounds.width - 2 * margin))
        let x = max(margin, min(line.minX, bounds.width - width - margin))
        let top = line.maxY + Theme.Stage.popoverGap
        let height = min(card.naturalHeight, max(0, bounds.height - margin - top))
        let room = StatusBarMenuPanel.margin
        card.cardSize = CGSize(width: width, height: height)
        card.frame = CGRect(x: x.rounded() - room.width, y: top.rounded() - room.width, width: width + 2 * room.width, height: height + room.width + room.height)
        card.needsLayout = true
        card.needsDisplay = true
    }

    /// The colors of a new theme, which `Theme.style` holds already.
    func applyColors() {
        card.build()
    }

    /// Closes it: it fades out and goes. `animated` false: at once.
    func close(animated: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        removeMonitors()
        onClose?()
        onClose = nil
        guard animated, Motion.moves, window?.isVisible == true else {
            removeFromSuperview()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = StatusBarLook.menuOut
            card.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
    }

    private func installMonitors() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .keyDown {
                guard event.keyCode == StatusBarLook.escapeKey else { return event }
                self.close()
                return nil
            }
            if self.card.cardRect.contains(self.card.convert(event.locationInWindow, from: nil)) { return event }
            // A click on the line is the line's: it closes the popover itself.
            if let anchor = self.anchor, anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return event }
            self.close()
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func removeMonitors() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}

/// The card of the popover, with the room around it for its shadow: "Left before merge" and who has the ball at the
/// right (`NeedsYouStageWords.waits`: "Waits on you", "Idle for 2 h"), then each row of the progress in its order.
@MainActor
final class StagePopoverCard: NSView {
    private(set) var progress: PWWorkspaceProgress
    private var now: Date
    private let open: @MainActor (URL) -> Void
    /// The card's size; the view is bigger by `StatusBarMenuPanel.margin` for the shadow.
    var cardSize = CGSize.zero
    private let titleField = shellLabel("Left before merge", font: Theme.Font.ui(StatusBarLook.menuTitleFont), color: Theme.Color.soft)
    private let waitsField = shellLabel("", font: Theme.Font.ui(StatusBarLook.menuTitleFont), color: Theme.Color.soft)
    private(set) var rows: [StagePopoverRow] = []

    init(progress: PWWorkspaceProgress, now: Date, open: @escaping @MainActor (URL) -> Void) {
        self.progress = progress
        self.now = now
        self.open = open
        super.init(frame: .zero)
        titleField.identifier = NSUserInterfaceItemIdentifier(StageID.popoverTitle)
        waitsField.identifier = NSUserInterfaceItemIdentifier(StageID.popoverWaits)
        waitsField.alignment = .right
        addSubview(titleField)
        addSubview(waitsField)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Left before merge")
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The card in its own coordinates.
    var cardRect: CGRect {
        CGRect(origin: CGPoint(x: StatusBarMenuPanel.margin.width, y: StatusBarMenuPanel.margin.width), size: cardSize)
    }

    func show(_ progress: PWWorkspaceProgress, now: Date) {
        guard progress != self.progress || NeedsYouStageWords.waits(progress, nowMs: WorkspaceStages.ms(now)) != waitsField.stringValue else {
            return
        }
        self.progress = progress
        self.now = now
        build()
    }

    /// Its rows again, in the colors of `Theme`.
    func build() {
        let nowMs = WorkspaceStages.ms(now)
        waitsField.stringValue = NeedsYouStageWords.waits(progress, nowMs: nowMs)
        let late = NeedsYouStageWords.isLate(progress, nowMs: nowMs)
        waitsField.textColor = progress.waitsOn == .you || late ? Theme.Color.amber : Theme.Color.soft
        titleField.textColor = Theme.Color.soft
        for row in rows { row.removeFromSuperview() }
        rows = progress.left.map { left in
            let row = StagePopoverRow(row: left, open: open)
            addSubview(row)
            return row
        }
        needsLayout = true
        needsDisplay = true
    }

    /// Its padding, its title and every row.
    var naturalHeight: CGFloat {
        2 * StatusBarLook.menuPadding + StatusBarLook.titleHeight + rows.reduce(0) { $0 + $1.height }
    }

    override func layout() {
        super.layout()
        let card = cardRect
        let padding = StatusBarLook.menuPadding
        let inner = card.insetBy(dx: padding + StatusBarLook.rowPaddingX, dy: padding)
        // The title's line, as the status bar's menus have it (`StatusBarMenuTitle`).
        let line = StatusBarLook.menuTitleFont * StatusBarLook.menuTitleLeading
        let waits = fittedSize(waitsField)
        waitsField.frame = NSRect(
            x: inner.maxX - waits.width, y: inner.minY + StatusBarLook.titleTop + ((line - waits.height) / 2).rounded(), width: waits.width,
            height: waits.height)
        let title = fittedSize(titleField)
        titleField.frame = NSRect(
            x: inner.minX, y: waitsField.frame.minY, width: max(0, min(title.width, waitsField.frame.minX - Theme.Stage.whoGap - inner.minX)),
            height: title.height)
        var y = card.minY + padding + StatusBarLook.titleHeight
        for row in rows {
            row.frame = NSRect(x: card.minX + padding, y: y, width: card.width - 2 * padding, height: row.height)
            y += row.height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = cardRect
        guard !card.isEmpty else { return }
        let radius = StatusBarLook.menuRadius
        let ground = Theme.style.raised.color()
        Depth.outer(StatusBarLook.menuShadow, of: card, radius: radius, fill: ground)
        ground.setFill()
        NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius).fill()
        // The ring just outside the card, in the theme's text at the menu's share.
        Theme.style.text.color(StatusBarLook.menuRingAlpha).setStroke()
        let ring = NSBezierPath(roundedRect: card.insetBy(dx: -0.5, dy: -0.5), xRadius: radius + 0.5, yRadius: radius + 0.5)
        ring.lineWidth = 1
        ring.stroke()
    }
}

/// One row of "left before merge": its mark, its name (in `text` while it is left, quiet once done), the row's own
/// words under it, who does it at the right, and the button of its link.
@MainActor
final class StagePopoverRow: FlippedView {
    let row: PWLeftRow
    private let mark: NSView
    private let nameField: NSTextField
    private let textField: NSTextField?
    private let whoField: NSTextField?
    private let linkButton: IconButton?

    init(row: PWLeftRow, open: @escaping @MainActor (URL) -> Void) {
        self.row = row
        let name = WorkspaceStages.name(of: row)
        let state = WorkspaceStages.mark(of: row)
        if let dialog = state.dialog {
            mark = DialogMark(dialog, name: name)
        } else {
            mark = StepPendingMark(name: name)
        }
        let done = row.state == .done
        nameField = shellLabel(name, font: Theme.Font.ui(StatusBarLook.menuFont), color: done ? Theme.Color.soft : Theme.Color.text)
        nameField.identifier = NSUserInterfaceItemIdentifier(StageID.rowName(row.id))
        if done || row.text.isEmpty {
            textField = nil
        } else {
            let field = shellLabel(row.text, font: Theme.Font.ui(StatusBarLook.menuDetailFont), color: state == .fail ? Theme.Color.del : Theme.Color.soft)
            field.identifier = NSUserInterfaceItemIdentifier(StageID.rowText(row.id))
            field.toolTip = row.text
            textField = field
        }
        let who = WorkspaceStages.who(of: row)
        if who.isEmpty {
            whoField = nil
        } else {
            // The owner's own rows stand out: the rest is someone else's to do.
            let field = shellLabel(
                who, font: Theme.Font.ui(StatusBarLook.menuDetailFont, row.who == .you ? .medium : .regular),
                color: row.who == .you ? Theme.Color.text : Theme.List.mute)
            field.identifier = NSUserInterfaceItemIdentifier(StageID.rowWho(row.id))
            whoField = field
        }
        if let url = WorkspaceStages.link(of: row) {
            let button = IconButton(frame: .zero)
            button.identifier = NSUserInterfaceItemIdentifier(StageID.rowLink(row.id))
            button.configure(symbol: "arrow.up.right", size: Theme.Stage.linkGlyph, color: Theme.List.mute)
            button.layer?.cornerRadius = StatusBarLook.rowRadius
            button.toolTip = url.absoluteString
            button.setAccessibilityLabel("Open the link of \(name)")
            button.onClick = { open(url) }
            linkButton = button
        } else {
            linkButton = nil
        }
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(StageID.row(row.id))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        let said = done ? "done" : (row.state == .notDone ? "not done" : "not known")
        setAccessibilityLabel([name, said, done ? "" : row.text, who].filter { !$0.isEmpty }.joined(separator: ", "))
        for view in [mark, nameField] { addSubview(view) }
        if let textField { addSubview(textField) }
        if let whoField { addSubview(whoField) }
        if let linkButton { addSubview(linkButton) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// One line, or two with its words under its name.
    var height: CGFloat {
        2 * StatusBarLook.rowPaddingY + StatusBarLook.rowTextLeading + (textField == nil ? 0 : StatusBarLook.rowDetailLeading)
    }

    override func layout() {
        super.layout()
        let top = StatusBarLook.rowPaddingY
        let line = StatusBarLook.rowTextLeading
        let slot = Theme.Dialog.markSlot
        let left = StatusBarLook.rowPaddingX
        mark.frame = NSRect(x: left, y: top + ((line - slot) / 2).rounded(), width: slot, height: slot)
        var right = bounds.width - StatusBarLook.rowPaddingX
        if let linkButton {
            let side = Theme.Stage.link
            // The arrow's own edge on the card's padding, as the right of the words.
            linkButton.frame = NSRect(x: right - side + (side - Theme.Stage.linkGlyph) / 2, y: top + ((line - side) / 2).rounded(), width: side, height: side)
            right = linkButton.frame.minX - Theme.Stage.whoGap / 2
        }
        if let whoField {
            let size = fittedSize(whoField)
            whoField.frame = NSRect(x: right - size.width, y: top + ((line - size.height) / 2).rounded(), width: size.width, height: size.height)
            right = whoField.frame.minX - Theme.Stage.whoGap
        }
        let x = left + slot + Theme.Dialog.markGap
        let name = fittedSize(nameField)
        nameField.frame = NSRect(x: x, y: top + ((line - name.height) / 2).rounded(), width: max(0, min(name.width, right - x)), height: name.height)
        if let textField {
            let size = fittedSize(textField)
            let detail = StatusBarLook.rowDetailLeading
            textField.frame = NSRect(
                x: x, y: top + line + ((detail - size.height) / 2).rounded(), width: max(0, min(size.width, bounds.width - StatusBarLook.rowPaddingX - x)),
                height: size.height)
        }
    }
}
