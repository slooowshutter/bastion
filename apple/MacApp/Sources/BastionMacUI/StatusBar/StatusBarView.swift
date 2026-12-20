import AppKit
import BastionKit

// Card A932. The status bar along the bottom of the dock window, in the look
// "Classic" (testing-ui/app/variants/statusbar/v01-classic.tsx) with the
// parts of `items.tsx` that it uses: `Hit` (each item a button) and `Spread`
// (how the two sides give way). Card A933: only the items the settings
// turn on, a click on an item with a menu opens it above the item, and a
// right click opens the bar's own menu (`StatusBarMenuView`).
// Part 22, card A2203 (CONTRACTS-22.md section 2.3): the bar draws in the
// look picked in Settings (`Looks/`), and changes at once with it. The items,
// their order, their side, the clicks and the menus are the same in every
// look; the look draws the bar, spaces and decorates its sides, and draws
// each item.

/// The bar: the item at the left edge that the look puts there (Classic's
/// Mac on its block), the rest of the left side after it, and the right side
/// up to the right edge. When the window is too narrow for every item, both
/// sides give way from the middle in proportion to their length, each faded
/// where it is cut; the item at the left edge and the one at the right edge
/// stay.
@MainActor
final class StatusBarView: NSView {
    static let id = "dock.statusBar"

    let source: any StatusBarSource
    /// The Mac at the left edge, on its block, outside the two sides.
    private(set) var edge: StatusBarItemView?
    let left = StatusBarSideView(side: .left)
    let right = StatusBarSideView(side: .right)
    /// The view of each item drawn, kept across changes so an item under the
    /// pointer keeps its hover.
    private var views: [StatusBarItem.ID: StatusBarItemView] = [:]
    /// Card A933. The menu open now: an item's, or the right-click one.
    private(set) var shownMenu: StatusBarMenuView?
    /// Card A2203. The look picked in Settings → Status bar.
    private(set) var look: any StatusBarDrawing
    /// Card A2203. What the look reads of the bar now.
    private(set) var context: StatusBarContext
    /// Card A2203. The pointer over the bar, or an item's menu open, as the
    /// look's motion brings it (`StatusBarContext.focus`).
    private var focus = StatusBarFocus()
    private var pointerInside = false
    /// Card A2203. Draws again at each frame while something moves.
    private var ticker: Timer?

    init(source: any StatusBarSource) {
        self.source = source
        look = StatusBarLooks.look(source.settings.style)
        context = StatusBarContext(tokens: Theme.style, still: !Motion.moves)
        super.init(frame: .zero)
        // Card A2203. A look draws inside the bar only, as the web's looks (`overflow-hidden`).
        clipsToBounds = true
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Status bar")
        addSubview(left)
        addSubview(right)
        source.changed = { [weak self] in self?.reload() }
        // Card A933. A switch in Settings or in the right-click menu shows at once.
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: StatusBarSettings.didChange, object: source.settings)
        if !(source is StatusBarMirror) {
            NotificationCenter.default.addObserver(self, selector: #selector(previewChanged(_:)), name: StatusBarSettings.didPreviewStyle, object: source.settings)
        }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// What the owner chose to show.
    var settings: StatusBarSettings { source.settings }

    /// The items drawn, from the left edge to the right edge.
    var shown: [StatusBarItemView] {
        (edge.map { [$0] } ?? []) + left.items + right.items
    }

    /// Card A2203. The height of the bar in its look.
    var height: CGFloat { look.height(context) }

    /// Takes the source's items and the look again: one view for each item
    /// with words, in the order of `StatusBarItem.ID.allCases`, on its side
    /// or at the left edge as the look puts it.
    func reload() {
        let given = source.items
        let settings = self.settings
        let before = height
        let preview = canPreview ? settings.stylePreview?.style : nil
        let picked = displayedLook(preview ?? settings.style)
        let newLook = picked.style.id != look.style.id
        if newLook { look = picked }
        context.busy = given.contains { $0.id == .working && $0.tone == .busy }
        let drawn = StatusBarItem.ID.allCases.compactMap { id in given.first { $0.id == id } }.filter { !$0.text.isEmpty && settings.isOn($0.id) }
        var next: [StatusBarItem.ID: StatusBarItemView] = [:]
        for item in drawn {
            let view = views[item.id] ?? StatusBarItemView(item: item, look: look)
            view.item = item
            if newLook { view.look = look }
            view.context = context
            view.onPress = { [weak self] view in self?.press(view) }
            view.onFocus = { [weak self] in self?.tick() }
            next[item.id] = view
        }
        for (id, view) in views where next[id] == nil { view.removeFromSuperview() }
        views = next

        let lefts = drawn.filter { $0.id.side == .left }
        let rights = drawn.filter { $0.id.side == .right }
        let edgeID = look.edge(left: lefts, right: rights)
        let host = edgeID.flatMap { next[$0] }
        if edge !== host { edge?.isEdge = false }
        edge = host
        if let host {
            host.isEdge = true
            if host.superview !== self { addSubview(host) }
        }
        for side in [left, right] {
            side.look = look
            side.context = context
            let items = look.order((side.side == .left ? lefts : rights).filter { $0.id != edgeID })
            side.items = items.compactMap { next[$0.id] }
            // Each item's place from the outer edge of its side.
            let outward = side.side == .left ? side.items : side.items.reversed()
            for (index, view) in outward.enumerated() { view.spot = StatusBarSpot(side: side.side, index: index, count: outward.count) }
        }
        host?.spot = StatusBarSpot(side: .left, index: 0, count: 1)
        needsLayout = true
        needsDisplay = true
        // The window makes room for a bar of another height.
        if newLook || height != before { superview?.needsLayout = true }
        followMenu()
        tick()
    }

    // MARK: Card A933: the menus

    /// A click on an item: its menu opens above it (a second click closes
    /// it), or its action runs.
    func press(_ view: StatusBarItemView) {
        if let open = shownMenu, case .item(let id) = open.kind {
            open.close()
            if id == view.item.id { return }
        } else {
            shownMenu?.close()
        }
        if view.item.menu != nil {
            openMenu(of: view.item.id)
        } else {
            view.item.click?(view)
        }
    }

    /// Opens the menu of the item `id` above it. False when the item is not
    /// drawn, has no menu, or the bar is in no window.
    @discardableResult
    func openMenu(of id: StatusBarItem.ID, animated: Bool = true) -> Bool {
        guard let view = views[id], let rows = view.item.menu, let root = superview else { return false }
        shownMenu?.close(animated: false)
        let open = StatusBarMenuView(kind: .item(id), anchor: view, lines: Self.lines(of: rows))
        open.onClose = { [weak self, weak open, weak view] in
            view?.isOpen = false
            if let self, self.shownMenu === open {
                self.shownMenu = nil
                self.refocus()
            }
        }
        shownMenu = open
        view.isOpen = true
        open.show(in: root, animated: animated)
        refocus()
        return true
    }

    /// Opens the bar's own menu with its bottom left corner at `point` of
    /// the bar: every item by its group with a check for those shown, the
    /// sets of items, "Hide the status bar", and the page in Settings.
    @discardableResult
    func openContextMenu(at point: CGPoint, animated: Bool = true) -> Bool {
        guard let root = superview else { return false }
        shownMenu?.close(animated: false)
        let open = StatusBarMenuView(kind: .context(convert(point, to: root)), anchor: self, lines: contextLines())
        open.onClose = { [weak self, weak open] in
            if let self, self.shownMenu === open { self.shownMenu = nil }
        }
        shownMenu = open
        open.show(in: root, animated: animated)
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        openContextMenu(at: convert(event.locationInWindow, from: nil))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            shownMenu?.close(animated: false)
            stopTicking()
        } else {
            // Card A933. The settings show and hide this bar from now on.
            StatusBarPresenter.adopt(self)
            tick()
        }
    }

    @objc private func settingsChanged(_ note: Notification) {
        reload()
        if let open = shownMenu, case .context = open.kind { open.update(contextLines()) }
    }

    private var canPreview: Bool {
        window != nil && !isHiddenOrHasHiddenAncestor && !(source is StatusBarMirror) && settings.show
    }

    @objc private func previewChanged(_ note: Notification) {
        if canPreview || look.style.id != settings.style { reload() }
    }

    /// The open menu of an item follows its newest rows; it closes when the
    /// item is gone or has no menu now.
    private func followMenu() {
        guard let open = shownMenu, case .item(let id) = open.kind else { return }
        guard let rows = views[id]?.item.menu else {
            open.close()
            return
        }
        open.update(Self.lines(of: rows))
    }

    /// The lines of an item's menu: its title, its rows (each with the slot
    /// of a dot, and its check), then its last row under a line.
    static func lines(of menu: StatusBarMenu) -> [StatusBarMenuLine] {
        var lines: [StatusBarMenuLine] = [.title(menu.title)]
        for row in menu.rows {
            lines.append(
                .row(StatusBarMenuRowSpec(id: row.id, text: row.text, detail: row.detail, leading: .dot(row.tone), selected: row.selected, run: row.run)))
        }
        if let footer = menu.footer { lines.append(.footer(footer.text, footer.run)) }
        return lines
    }

    /// The lines of the right-click menu, from the settings now.
    func contextLines() -> [StatusBarMenuLine] {
        let settings = self.settings
        var lines: [StatusBarMenuLine] = []
        for group in StatusBarGroup.allCases {
            if !lines.isEmpty { lines.append(.separator) }
            for entry in StatusBarCatalog.entries where entry.group == group {
                let on = settings.isOn(entry.id)
                lines.append(
                    .row(
                        StatusBarMenuRowSpec(
                            id: "item.\(entry.id.rawValue)", text: entry.name, leading: .check(on), compact: true, tooltip: entry.description,
                            run: { [weak settings] in settings?.set(entry.id, on: !on) }, closes: false)))
            }
        }
        lines.append(.separator)
        lines.append(.title("Sets of items"))
        let current = settings.preset?.id
        for preset in StatusBarCatalog.presets {
            lines.append(
                .row(
                    StatusBarMenuRowSpec(
                        id: "preset.\(preset.id)", text: preset.label, leading: .check(preset.id == current), compact: true, tooltip: preset.note,
                        run: { [weak settings] in settings?.apply(preset) }, closes: false)))
        }
        lines.append(.separator)
        lines.append(
            .row(
                StatusBarMenuRowSpec(
                    id: "hide", text: "Hide the status bar", leading: .symbol("eye.slash"), compact: true,
                    run: { [weak settings] in settings?.show = false })))
        if let open = StatusBarPresenter.openSettings(for: window?.windowController as? DockWindowController) {
            lines.append(
                .row(StatusBarMenuRowSpec(id: "settings", text: "Status bar settings", leading: .symbol("slider.horizontal.3"), compact: true, run: open)))
        }
        return lines
    }

    private func displayedLook(_ id: String) -> any StatusBarDrawing {
        // The quiet design has its own bar in the place of the first look.
        if Quiet.on, id == StatusBarLooks.all[0].style.id { return QuietBar() }
        return StatusBarLooks.look(id)
    }

    /// The colors and the face of a new theme, which `Theme.style` holds
    /// already.
    func applyColors() {
        let before = height
        context.tokens = Theme.style
        share(context)
        for view in shown { view.invalidateText() }
        left.applyColors()
        right.applyColors()
        shownMenu?.applyColors()
        needsLayout = true
        needsDisplay = true
        // A look as tall as the theme's gap (A2204's Glass and Well) changes its height with it.
        if height != before { superview?.needsLayout = true }
    }

    override func layout() {
        super.layout()
        let content = look.content(of: bounds, context)
        let edgeWidth = edge?.naturalWidth ?? 0
        if let edge { edge.frame = edge.frame(x: content.minX, width: edgeWidth, in: content) }
        let widths = Self.spread(left: left.naturalWidth, right: right.naturalWidth, room: content.width - edgeWidth)
        left.frame = CGRect(x: content.minX + edgeWidth, y: content.minY, width: widths.left, height: content.height)
        right.frame = CGRect(x: content.maxX - widths.right, y: content.minY, width: widths.right, height: content.height)
    }

    /// The widths of the two sides in `room`: their own when both fit;
    /// else each gives way in proportion to its length, as the web's two
    /// `shrink` boxes do, so the room between them is never below 0.
    static func spread(left: CGFloat, right: CGFloat, room: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let total = left + right
        let over = total - max(0, room)
        guard over > 0, total > 0 else { return (left, right) }
        return ((left - over * left / total).rounded(.down), (right - over * right / total).rounded(.down))
    }

    override func draw(_ dirtyRect: NSRect) {
        look.drawBar(in: bounds, items: shown.map(\.item), context)
    }

    /// Card A2203. The bar as its look draws it under `view`, in the
    /// coordinates of `view`: the sides fade into it.
    func drawBar(under view: NSView) {
        let origin = convert(bounds.origin, to: view)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let move = NSAffineTransform()
        move.translateX(by: origin.x, yBy: origin.y)
        move.concat()
        look.drawBar(in: bounds, items: shown.map(\.item), context)
    }

    // MARK: Card A2203: the pointer over the bar, and what moves

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        refocus()
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        refocus()
    }

    /// The bar's focus goes to 1 while the pointer is over it or an item's
    /// menu is open (the web's `:hover` and `data-open`), else to 0.
    private func refocus() {
        var open = false
        if let shownMenu, case .item = shownMenu.kind { open = true }
        let wanted: CGFloat = pointerInside || open ? 1 : 0
        guard wanted != focus.target else { return }
        focus.go(to: wanted, Motion.moves ? look.focusMotion : .none, at: CACurrentMediaTime())
        tick()
    }

    /// Brings what moves to this moment: the bar's focus, each item's, and
    /// a look that moves on its own. Keeps a timer while anything moves.
    func tick() {
        let now = CACurrentMediaTime()
        let before = height
        var next = context
        next.focus = focus.value(at: now)
        next.still = !Motion.moves
        var moving = focus.isMoving(at: now)
        if next != context {
            context = next
            share(context)
            needsLayout = true
            needsDisplay = true
            if height != before { superview?.needsLayout = true }
        }
        for view in shown where view.step(at: now) { moving = true }
        if !context.still, look.moves(context) {
            needsDisplay = true
            moving = true
        }
        if moving, window != nil {
            startTicking()
        } else {
            stopTicking()
        }
    }

    /// Gives the bar's context to its sides and items.
    private func share(_ context: StatusBarContext) {
        left.context = context
        right.context = context
        for view in shown { view.context = context }
    }

    private func startTicking() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: StatusBarMotion.frame, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }
}

/// One side of the bar. Its items sit from its outer edge: the left side's
/// from its left, the right side's up to its right, as far apart as the look
/// says. It keeps `fade` of room at its inner edge; when it is narrower than
/// its items, what passes its inner edge is cut and fades there. The items
/// nearer the middle of the bar lie over their outer neighbours (Powerline's
/// segments overlap so).
@MainActor
final class StatusBarSideView: NSView {
    let side: StatusBarItem.Side
    private let fadeView: StatusBarFadeView
    /// Card A2203. The bar's look and what it reads now.
    var look: any StatusBarDrawing = StatusBarLooks.all[0] {
        didSet { needsLayout = true }
    }
    var context = StatusBarContext(tokens: Theme.style) {
        didSet { if context != oldValue { applyColors() } }
    }

    var items: [StatusBarItemView] = [] {
        didSet {
            // The inner items over the outer ones, the fade over them all.
            let stack = (side == .left ? items : items.reversed()) + [fadeView]
            if subviews != stack { subviews = stack }
            needsLayout = true
        }
    }

    init(side: StatusBarItem.Side) {
        self.side = side
        fadeView = StatusBarFadeView(side: side)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(fadeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Card A2203. The room before each item, then after the last.
    private var gaps: [CGFloat] {
        let ends = [nil] + items.map(\.item) + [nil]
        return zip(ends, ends.dropFirst()).map { look.gap(side, between: $0, and: $1) }
    }

    /// Its items side by side, the room between them, and the room for the fade.
    var naturalWidth: CGFloat {
        guard !items.isEmpty else { return StatusBarLook.fade }
        return items.reduce(StatusBarLook.fade + gaps.reduce(0, +)) { $0 + $1.naturalWidth }
    }

    override func layout() {
        super.layout()
        let widths = items.map(\.naturalWidth)
        let gaps = items.isEmpty ? [] : self.gaps
        var x = side == .left ? 0 : bounds.width - widths.reduce(0, +) - gaps.reduce(0, +)
        for (index, view) in items.enumerated() {
            x += gaps[index]
            view.frame = view.frame(x: x, width: widths[index], in: bounds)
            // An item wholly cut away is not under the pointer nor read aloud.
            view.isHidden = view.frame.maxX <= 0 || view.frame.minX >= bounds.width
            x += widths[index]
        }
        let fade = StatusBarLook.fade
        fadeView.frame = CGRect(x: side == .left ? bounds.width - fade : 0, y: 0, width: fade, height: bounds.height)
        needsDisplay = true
    }

    /// Card A2203. What the look draws under the items: capsules, lines between them.
    override func draw(_ dirtyRect: NSRect) {
        look.drawSide(side, items.filter { !$0.isHidden }.map { ($0.item, $0.frame) }, in: bounds, context)
    }

    /// The colors of a new theme on the fade and under the items.
    func applyColors() {
        fadeView.needsDisplay = true
        needsDisplay = true
    }
}

/// The fade at the inner edge of a side: the bar itself, as its look draws
/// it there, from clear to whole toward the middle of the bar. It reads as
/// the web's mask, which makes the cut items clear over the bar, its lines
/// and its colors whole.
@MainActor
final class StatusBarFadeView: NSView {
    private let side: StatusBarItem.Side

    init(side: StatusBarItem.Side) {
        self.side = side
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The pointer goes through to the item under the fade.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let bar = superview?.superview as? StatusBarView, let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)
        bar.drawBar(under: self)
        // Keeps of the bar a share that grows toward the middle of the bar.
        context.setBlendMode(.destinationIn)
        let whole = StatusBarLook.shade.color()
        let clear = whole.withAlphaComponent(0)
        let gradient = side == .left ? NSGradient(starting: clear, ending: whole) : NSGradient(starting: whole, ending: clear)
        gradient?.draw(in: bounds, angle: 0)
        context.endTransparencyLayer()
    }
}

/// Card A2203. An item's side, and its place from the outer edge of that side.
struct StatusBarSpot: Equatable {
    var side = StatusBarItem.Side.left
    var index = 0
    var count = 1
}

/// One item, drawn by the bar's look, a button when it has a click (the
/// web's `Hit`): its wash under the pointer and while pressed or open, as
/// the look draws them.
@MainActor
final class StatusBarItemView: NSView {
    var item: StatusBarItem {
        didSet { apply() }
    }
    /// Card A2203. The look that draws it, and what the bar reads now.
    var look: any StatusBarDrawing {
        didSet { invalidateText() }
    }
    var context = StatusBarContext(tokens: Theme.style) {
        didSet { if context != oldValue { invalidateText() } }
    }
    /// Card A2203. Its side and its place there.
    var spot = StatusBarSpot() {
        didSet { if spot != oldValue { invalidateText() } }
    }
    /// At the left edge, outside the two sides (Classic's Mac on its block).
    var isEdge = false {
        didSet { if isEdge != oldValue { invalidateText() } }
    }
    private(set) var hovered = false {
        didSet { if hovered != oldValue { refocus() } }
    }
    private(set) var pressed = false {
        didSet { if pressed != oldValue { refocus() } }
    }
    /// Card A933. Its menu is open: the pressed wash stays.
    var isOpen = false {
        didSet { if isOpen != oldValue { refocus() } }
    }
    /// Card A933. A click: the bar opens the item's menu or runs its action.
    var onPress: (@MainActor (StatusBarItemView) -> Void)?
    /// Card A2203. Its focus starts to move: the bar keeps time for it.
    var onFocus: (@MainActor () -> Void)?
    /// Card A2203. Hovered, pressed or open, as the look's motion brings it.
    private var focus = StatusBarFocus()
    private var focusNow: CGFloat = 0
    /// What the look draws, made once for each value, state and theme.
    private var made: StatusBarCell?

    init(item: StatusBarItem, look: any StatusBarDrawing = StatusBarLooks.all[0]) {
        self.item = item
        self.look = look
        super.init(frame: .zero)
        setAccessibilityElement(true)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The tooltip, the name for VoiceOver and the words of `item`.
    private func apply() {
        toolTip = item.tooltip
        identifier = NSUserInterfaceItemIdentifier("statusBar.\(item.id.rawValue)")
        setAccessibilityLabel(item.tooltip)
        setAccessibilityRole(item.isClickable ? .button : .staticText)
        if item.id == .usage {
            focusRingType = acceptsFirstResponder ? .exterior : .none
            setAccessibilityHelp(acceptsFirstResponder ? "Press Space to see reset times. Press Return again to open Usage." : nil)
        }
        if !item.isClickable { pressed = false }
        invalidateText()
    }

    override var acceptsFirstResponder: Bool { item.id == .usage && item.menu != nil }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }

    override func keyDown(with event: NSEvent) {
        guard acceptsFirstResponder, window?.firstResponder === self, window?.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let key = event.charactersIgnoringModifiers, [" ", "\r", "\u{3}"].contains(key)
        else { return super.keyDown(with: event) }
        guard !event.isARepeat else { return }
        // The footer is the only action. Take it from the current menu,
        // since a new reading can arrive while the panel is open.
        let run = isOpen ? item.menu?.footer?.run : nil
        activate()
        run?()
    }

    /// Card A2203. Where it stands and in what state, for its look.
    var place: StatusBarPlace {
        StatusBarPlace(
            side: spot.side, index: spot.index, count: spot.count, isEdge: isEdge, hovered: hovered, active: pressed || isOpen,
            clickable: item.isClickable, focus: focusNow)
    }

    /// What its look draws for it now.
    var cell: StatusBarCell {
        if let made { return made }
        let cell = look.cell(item, place, context)
        made = cell
        return cell
    }

    /// The words of its value, as its look draws them.
    var text: NSAttributedString { cell.value(in: bounds)?.text ?? NSAttributedString() }

    /// Where the words of its value stand.
    var textRect: CGRect { cell.value(in: bounds)?.frame ?? .zero }

    /// The value, the state or the theme changed: make and draw again.
    func invalidateText() {
        made = nil
        needsDisplay = true
        superview?.needsLayout = true
    }

    /// The width the item takes with its words whole.
    var naturalWidth: CGFloat { cell.width }

    /// Card A2203. Its frame at `x`, `width` wide, in `band`: the band's
    /// height, or the middle of it at the height of its cell.
    func frame(x: CGFloat, width: CGFloat, in band: CGRect) -> CGRect {
        let height = cell.height ?? band.height
        return CGRect(x: x, y: band.minY + ((band.height - height) / 2).rounded(), width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        cell.draw(in: bounds)
    }

    /// Card A2203. The pointer reaches the item inside its look's outline only.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard let outline = cell.outline, let superview else { return hit }
        return outline(bounds).contains(convert(point, from: superview)) ? hit : nil
    }

    /// Card A2203. Its focus goes to 1 while hovered, pressed or open; the
    /// washes follow at once.
    private func refocus() {
        let wanted: CGFloat = hovered || pressed || isOpen ? 1 : 0
        let now = CACurrentMediaTime()
        if wanted != focus.target { focus.go(to: wanted, Motion.moves ? look.focusMotion : .none, at: now) }
        focusNow = focus.value(at: now)
        invalidateText()
        onFocus?()
    }

    /// Card A2203. Brings its focus to `now`; true while it still moves.
    func step(at now: TimeInterval) -> Bool {
        let value = focus.value(at: now)
        if value != focusNow {
            focusNow = value
            invalidateText()
        }
        return focus.isMoving(at: now)
    }

    // The pointer.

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

    override func mouseDown(with event: NSEvent) {
        // Card A933. A click with Control is a right click: the bar's menu.
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        guard item.isClickable else { return super.mouseDown(with: event) }
        pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard item.isClickable else { return super.mouseDragged(with: event) }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard item.isClickable else { return super.mouseUp(with: event) }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { activate() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard item.isClickable else { return false }
        activate()
        return true
    }

    /// The click: the bar's when the item is on one, else the item's own action.
    private func activate() {
        if let onPress {
            onPress(self)
        } else {
            item.click?(self)
        }
    }
}
