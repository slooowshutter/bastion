import AppKit
import BastionKit
import QuartzCore

// Card A3002 (CONTRACTS-30.md 10.3 rule 5, section 3, docs/TODO.md 97.2).
// How much Chief does in a workspace, one click above its chat: a chip on
// the row of the stage's line, at the right of the column: "You steer",
// "Chief drafts" with Chief's mark outlined, or "Chief steers" with the
// mark filled, as the Sidebar marks a row (10.2 rule 4). A click opens a
// menu of the three levels with their one-line meaning, in the look and
// with the keys of the stage's popover (`StagePopover`): over the window,
// under the chip, closed by a click outside, Escape or the window going to
// the back; ↑ and ↓ move, Return picks. At "Chief steers" its first row is
// "Take back", which sets "You steer". A pick sends `set_workspace_level`;
// the chip is off until the host answers. Not in Chief's own workspace,
// not for a plain folder, and not on a host that knows no level.

/// The IDs that the tests and the pictures find the chip and its menu by.
enum LevelChipID {
    static let chip = "chief.level.chip"
    static let chipText = "chief.level.chipText"
    static let menu = "chief.level.menu"
    static let menuTitle = "chief.level.menuTitle"
    static let takeBack = "chief.level.takeBack"
    /// The row of a level: "youSteer", "chiefDrafts" or "chiefSteers".
    static func row(_ level: BNWorkspaceLevel) -> String { "chief.level.row.\(word(level))" }

    private static func word(_ level: BNWorkspaceLevel) -> String {
        switch WorkspaceLevels.level(level) {
        case .chiefDrafts: "chiefDrafts"
        case .chiefSteers: "chiefSteers"
        default: "youSteer"
        }
    }
}

/// What the chip shows.
struct LevelChipModel: Equatable {
    /// The workspace's level, as `WorkspaceLevels.level` reads it.
    var level: BNWorkspaceLevel
    /// A pick is on its way to the host: the chip takes no click.
    var sending = false

    /// The menu's title.
    static let title = "Who steers this workspace"
    /// The line under "Take back".
    static let takeBackMeaning = "You steer from now on. A turn that runs goes on, and Chief's drafts stay."
}

// MARK: - The chip

@MainActor
final class LevelChipButton: ShellButton {
    private let mark = ChiefMarkGlyph(side: Theme.ChiefChat.chipMark)
    private let field = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var pointed = false
    private(set) var model = LevelChipModel(level: .youSteer)

    /// The menu is open under the chip.
    var isOpen = false {
        didSet { if isOpen != oldValue { applyColors() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier(LevelChipID.chip)
        field.identifier = NSUserInterfaceItemIdentifier(LevelChipID.chipText)
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byClipping
        chevron.imageScaling = .scaleNone
        layer?.cornerRadius = Theme.ChiefChat.chipRadius
        addSubview(mark)
        addSubview(field)
        addSubview(chevron)
        setAccessibilityRole(.popUpButton)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LevelChipButton is made in code")
    }

    func show(_ model: LevelChipModel) {
        guard model != self.model else { return }
        self.model = model
        applyColors()
    }

    private var level: BNWorkspaceLevel { WorkspaceLevels.level(model.level) }
    private var hasMark: Bool { WorkspaceLevels.showsMark(level) }

    /// The mark, the words, the chevron and the padding.
    var naturalWidth: CGFloat {
        let look = Theme.ChiefChat.self
        return 2 * look.chipPaddingX + (hasMark ? look.chipMark + look.chipGap : 0) + fittedSize(field).width + Theme.Stage.chevronGap
            + Theme.Stage.chevronBox
    }

    /// The colors of `Theme`, after a change of the level, the pointer, the menu or the theme.
    func applyColors() {
        let accent = ChiefChatColors.accent
        let chief = hasMark
        let color = model.sending ? Theme.Color.mute : (chief ? accent : Theme.Color.soft)
        field.attributedStringValue = NSAttributedString(
            string: WorkspaceLevels.name(level), attributes: [.font: Theme.Font.ui(Theme.Chat.approvalDetailSize, .medium), .foregroundColor: color])
        mark.isHidden = !chief
        mark.outlined = level == .chiefDrafts
        mark.color = model.sending ? Theme.Color.mute : accent
        chevron.image = NSImage(systemSymbolName: isOpen ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Stage.chevron, weight: .semibold))
        chevron.contentTintColor = chief && !model.sending ? accent.withAlphaComponent(0.8) : (pointed || isOpen ? Theme.Color.soft : Theme.List.mute)
        // Chief's levels sit on the accent's wash, as a chip in the accent does (`StageChip`); "You steer" only under the pointer.
        let wash: NSColor? =
            if chief && !model.sending {
                accent.withAlphaComponent(pointed || isOpen ? Theme.Stage.washAlpha + 0.08 : Theme.Stage.washAlpha)
            } else {
                pointed || isOpen ? Theme.Color.hoverWash : nil
            }
        layer?.backgroundColor = wash?.cgColor
        isEnabled = !model.sending
        toolTip = WorkspaceLevels.meaning(level)
        setAccessibilityLabel("Level: \(WorkspaceLevels.name(level))")
        setAccessibilityHelp("Shows who steers this workspace, and changes it")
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func layout() {
        super.layout()
        let look = Theme.ChiefChat.self
        var x = look.chipPaddingX
        if hasMark {
            mark.frame = NSRect(x: x, y: ((bounds.height - look.chipMark) / 2).rounded(), width: look.chipMark, height: look.chipMark)
            x = mark.frame.maxX + look.chipGap
        }
        let size = fittedSize(field)
        let side = Theme.Stage.chevronBox
        let room = max(0, bounds.width - x - look.chipPaddingX - Theme.Stage.chevronGap - side)
        field.frame = NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: min(size.width, room), height: size.height)
        chevron.frame = NSRect(x: field.frame.maxX + Theme.Stage.chevronGap, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
    }

    /// Its words, for the tests.
    var text: String { field.stringValue }
}

// MARK: - The menu

/// One choice of the menu.
struct LevelMenuChoice: Equatable {
    /// The level it sets.
    var level: BNWorkspaceLevel
    var title: String
    var meaning: String
    /// The level of the workspace now: a check at the right.
    var current: Bool
    /// "Take back".
    var takesBack: Bool

    /// The rows of the menu at `level`: at "Chief steers" "Take back" first, then the three levels from the least
    /// that Chief does to the most.
    static func choices(at level: BNWorkspaceLevel) -> [LevelMenuChoice] {
        let now = WorkspaceLevels.level(level)
        var choices = WorkspaceLevels.all.map { level in
            LevelMenuChoice(
                level: level, title: WorkspaceLevels.name(level), meaning: WorkspaceLevels.meaning(level), current: level == now, takesBack: false)
        }
        if now == .chiefSteers {
            choices.insert(
                LevelMenuChoice(
                    level: .youSteer, title: WorkspaceLevels.takeBack, meaning: LevelChipModel.takeBackMeaning, current: false, takesBack: true),
                at: 0)
        }
        return choices
    }
}

/// The menu over the whole window, as the stage's popover: transparent, and
/// the pointer goes through it but on its card.
@MainActor
final class LevelMenu: NSView, DockRootOverlay {
    private weak var anchor: NSView?
    let card: LevelMenuCard
    /// Called once, when it closes.
    var onClose: (@MainActor () -> Void)?
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?
    private(set) var isClosing = false

    init(anchor: NSView, level: BNWorkspaceLevel, pick: @escaping @MainActor (BNWorkspaceLevel) -> Void) {
        self.anchor = anchor
        card = LevelMenuCard(choices: LevelMenuChoice.choices(at: level))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(LevelChipID.menu)
        addSubview(card)
        card.onPick = { [weak self] choice in
            self?.close()
            pick(choice.level)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard card.cardRect.contains(card.convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    /// Puts it over `root`, under its chip, and listens for a click outside and for the keys.
    func show(in root: NSView, animated: Bool) {
        root.addSubview(self)
        place(in: root.bounds)
        // Its rows in place at once: a picture taken now, or a key, finds them.
        layoutSubtreeIfNeeded()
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

    /// Under the chip, its right on the chip's right; inside the window, and as high as its rows.
    func place(in bounds: CGRect) {
        frame = bounds
        guard let anchor, let root = superview, anchor.window === root.window || anchor.window == nil else { return }
        let chip = anchor.convert(anchor.bounds, to: root)
        let margin = StatusBarLook.menuMargin
        let width = min(Theme.ChiefChat.menuWidth, max(0, bounds.width - 2 * margin))
        let x = max(margin, min(chip.maxX - width, bounds.width - width - margin))
        let top = chip.maxY + Theme.Stage.popoverGap
        let height = min(card.naturalHeight, max(0, bounds.height - margin - top))
        let room = StatusBarMenuPanel.margin
        card.cardSize = CGSize(width: width, height: height)
        card.frame = CGRect(x: x.rounded() - room.width, y: top.rounded() - room.width, width: width + 2 * room.width, height: height + room.width + room.height)
        card.needsLayout = true
        card.needsDisplay = true
    }

    func applyColors() {
        card.applyColors()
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

    /// A key while the menu is open: Escape closes it, ↑ and ↓ move the
    /// highlight, Return and Enter pick the highlighted row. True: the menu
    /// took the key.
    func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case StatusBarLook.escapeKey:
            close()
        case 125:
            card.moveHighlight(by: 1)
        case 126:
            card.moveHighlight(by: -1)
        case 36, 76:
            card.pickHighlighted()
        default:
            return false
        }
        return true
    }

    private func installMonitors() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .keyDown { return self.handleKey(event.keyCode) ? nil : event }
            if self.card.cardRect.contains(self.card.convert(event.locationInWindow, from: nil)) { return event }
            // A click on the chip is the chip's: it closes the menu itself.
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

/// The card of the menu, with the room around it for its shadow: its title,
/// then a row for each choice.
@MainActor
final class LevelMenuCard: NSView {
    let choices: [LevelMenuChoice]
    var onPick: (@MainActor (LevelMenuChoice) -> Void)?
    var cardSize = CGSize.zero
    private let titleField = shellLabel(LevelChipModel.title, font: Theme.Font.ui(StatusBarLook.menuTitleFont), color: Theme.Color.soft)
    private(set) var rows: [LevelMenuRow] = []
    /// The row that Return picks: the pointer's, or the keys'. At first the level in use.
    private(set) var highlighted: Int?

    init(choices: [LevelMenuChoice]) {
        self.choices = choices
        super.init(frame: .zero)
        titleField.identifier = NSUserInterfaceItemIdentifier(LevelChipID.menuTitle)
        addSubview(titleField)
        rows = choices.enumerated().map { index, choice in
            let row = LevelMenuRow(choice: choice)
            row.onPick = { [weak self] in self?.onPick?(choice) }
            row.onHover = { [weak self] in self?.highlight(index) }
            addSubview(row)
            return row
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
        setAccessibilityLabel(LevelChipModel.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var cardRect: CGRect {
        CGRect(origin: CGPoint(x: StatusBarMenuPanel.margin.width, y: StatusBarMenuPanel.margin.width), size: cardSize)
    }

    var naturalHeight: CGFloat {
        2 * StatusBarLook.menuPadding + StatusBarLook.titleHeight + rows.reduce(0) { $0 + $1.height }
    }

    func applyColors() {
        titleField.textColor = Theme.Color.soft
        for row in rows { row.needsDisplay = true }
        needsDisplay = true
    }

    func highlight(_ index: Int?) {
        highlighted = index
        for (place, row) in rows.enumerated() { row.highlighted = place == index }
    }

    func moveHighlight(by step: Int) {
        guard !rows.isEmpty else { return }
        let start = highlighted ?? (step > 0 ? -1 : rows.count)
        highlight(min(rows.count - 1, max(0, start + step)))
    }

    func pickHighlighted() {
        guard let highlighted, choices.indices.contains(highlighted) else { return }
        onPick?(choices[highlighted])
    }

    override func layout() {
        super.layout()
        let card = cardRect
        let padding = StatusBarLook.menuPadding
        let inner = card.insetBy(dx: padding + StatusBarLook.rowPaddingX, dy: padding)
        let line = StatusBarLook.menuTitleFont * StatusBarLook.menuTitleLeading
        let title = fittedSize(titleField)
        titleField.frame = NSRect(
            x: inner.minX, y: inner.minY + StatusBarLook.titleTop + ((line - title.height) / 2).rounded(), width: min(title.width, inner.width),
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
        Theme.style.text.color(StatusBarLook.menuRingAlpha).setStroke()
        let ring = NSBezierPath(roundedRect: card.insetBy(dx: -0.5, dy: -0.5), xRadius: radius + 0.5, yRadius: radius + 0.5)
        ring.lineWidth = 1
        ring.stroke()
    }
}

/// A row of the menu: Chief's mark (filled at "Chief steers", outlined at
/// "Chief drafts", none at "You steer"; the arrow back for "Take back"), the
/// level's name and its meaning under it, a check at the right on the level
/// in use, and the menu's wash under the pointer.
@MainActor
final class LevelMenuRow: NSView {
    let choice: LevelMenuChoice
    var onPick: (@MainActor () -> Void)?
    var onHover: (@MainActor () -> Void)?
    var highlighted = false {
        didSet { if highlighted != oldValue { needsDisplay = true } }
    }
    private let mark: ChiefMarkGlyph?
    private let nameField: NSTextField
    private let meaningField: NSTextField

    init(choice: LevelMenuChoice) {
        self.choice = choice
        let level = WorkspaceLevels.level(choice.level)
        mark = !choice.takesBack && WorkspaceLevels.showsMark(level) ? ChiefMarkGlyph(side: Theme.ChiefChat.menuMark, outlined: level == .chiefDrafts) : nil
        nameField = shellLabel(choice.title, font: Theme.Font.ui(StatusBarLook.menuFont, .medium), color: Theme.Color.text)
        meaningField = NSTextField(wrappingLabelWithString: choice.meaning)
        meaningField.font = Theme.Font.ui(StatusBarLook.menuDetailFont)
        meaningField.textColor = Theme.Color.soft
        meaningField.isSelectable = false
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(choice.takesBack ? LevelChipID.takeBack : LevelChipID.row(choice.level))
        if let mark { addSubview(mark) }
        addSubview(nameField)
        addSubview(meaningField)
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel("\(choice.title), \(choice.meaning)")
        if choice.current { setAccessibilityValue("checked") }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var textX: CGFloat { StatusBarLook.rowPaddingX + StatusBarLook.checkSlot + StatusBarLook.rowGap }
    private var textWidth: CGFloat { Theme.ChiefChat.menuWidth - 2 * StatusBarLook.menuPadding - textX - StatusBarLook.rowPaddingX - StatusBarLook.checkSlot - StatusBarLook.rowGap }

    /// Its name on a line, its meaning on as many lines as it needs, at the menu's width.
    var height: CGFloat {
        let meaning = ceil(meaningField.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 1000)).height ?? StatusBarLook.rowDetailLeading)
        return 2 * StatusBarLook.rowPaddingY + StatusBarLook.rowTextLeading + max(StatusBarLook.rowDetailLeading, meaning) + 1
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onPick?()
        return true
    }

    override func layout() {
        super.layout()
        let top = StatusBarLook.rowPaddingY
        let line = StatusBarLook.rowTextLeading
        let slot = StatusBarLook.checkSlot
        mark?.frame = NSRect(
            x: StatusBarLook.rowPaddingX + (slot - Theme.ChiefChat.menuMark) / 2, y: top + ((line - Theme.ChiefChat.menuMark) / 2).rounded(),
            width: Theme.ChiefChat.menuMark, height: Theme.ChiefChat.menuMark)
        let width = max(0, bounds.width - textX - StatusBarLook.rowPaddingX - slot - StatusBarLook.rowGap)
        let name = fittedSize(nameField)
        nameField.frame = NSRect(x: textX, y: top + ((line - name.height) / 2).rounded(), width: min(name.width, width), height: name.height)
        let meaning = ceil(meaningField.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 0)
        meaningField.frame = NSRect(x: textX, y: top + line, width: width, height: meaning)
    }

    override func draw(_ dirtyRect: NSRect) {
        if highlighted {
            StatusBarLook.menuWash.color(StatusBarLook.menuHoverAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: StatusBarLook.rowRadius, yRadius: StatusBarLook.rowRadius).fill()
        }
        let slot = StatusBarLook.checkSlot
        let middle = StatusBarLook.rowPaddingY + StatusBarLook.rowTextLeading / 2
        if choice.takesBack {
            StatusBarLook.drawSymbol(
                "arrow.uturn.backward", in: CGRect(x: StatusBarLook.rowPaddingX, y: middle - slot / 2, width: slot, height: slot),
                color: Theme.Color.soft)
        }
        if choice.current {
            StatusBarLook.drawSymbol(
                "checkmark", in: CGRect(x: bounds.width - StatusBarLook.rowPaddingX - slot, y: middle - slot / 2, width: slot, height: slot),
                color: Theme.Color.text)
        }
    }
}
