import AppKit
import BastionKit

/// One group: its tab bar, and the view of the panel in front under it. A
/// click on a tab brings it to the front; a press that moves starts a drag,
/// which the dock runs, and leaves the tab in front as it was (as Dockview
/// does). A double click on a tab maximizes the group, or restores it.
///
/// Card A979. When its tabs do not fit before the "+", the strip of tabs
/// scrolls sideways under the bar, as Safari's, Xcode's and VS Code's do: a
/// trackpad's sideways swipe moves it with the fingers, past an end with
/// resistance, and the system's momentum carries it on and bounces at an end;
/// a mouse's wheel steps it (down, sideways, or with Shift); a dragged tab held
/// near an end scrolls it. No scroller shows. The "+" stays at the end of the
/// bar; fades at the ends show the tabs beyond; the tab in front comes wholly
/// into view when it becomes the front.
@MainActor
final class DockGroupView: NSView {
    private enum Spot: Equatable {
        case tab(Int), close(Int), plus
        /// The quiet design: back from a tab of the tools to the overview.
        case back
    }

    private enum Press {
        case tab(panel: String, at: CGPoint, rect: CGRect)
        case close(String)
        case plus
        case back
    }

    /// Card A979. What moves the strip on its own, frame by frame.
    private enum StripMotion {
        /// Toward `to`, with the dock's ease, from `from` at `start`.
        case glide(from: CGFloat, to: CGFloat, start: TimeInterval, duration: TimeInterval)
        /// Back to `end`, as a spring with no bounce: `pull` past it (before the stretch), going at `speed` (points a second) at `start`.
        case spring(end: CGFloat, pull: CGFloat, speed: CGFloat, start: TimeInterval)
        /// A dragged tab held near an end (`dragSpeed`), since `last`.
        case drag(last: TimeInterval)
    }

    /// Card A979. A trackpad's swipe under way: not decided yet, the strip's (sideways, over the bar, while tabs
    /// overflow), or another's (a scroll mostly down, or elsewhere).
    private enum Swipe {
        case undecided, strip, other
    }

    private(set) var group: DockGroup
    private var tokens: StyleTokens
    weak var dock: DockView?
    /// Each tab's room in this view, where it shows (card A979): its place in
    /// the scrolled strip, cut to the strip. A tab scrolled out of the strip
    /// has an empty room at the end where it went. The drop marker of a drag
    /// lies there.
    private(set) var tabRects: [CGRect] = []
    /// Card A979. Each tab's whole room in this view, scrolled: where it is
    /// drawn and hit. It can reach past the strip's ends.
    private(set) var tabFrames: [CGRect] = []
    private(set) var plusRect = CGRect.zero
    /// Card A979. How far the strip is scrolled: 0 shows its start,
    /// `maxScroll` its end. Past them only while a trackpad stretches it.
    private(set) var scroll: CGFloat = 0
    /// Card A979. Each tab's place in the strip, not scrolled, and where the
    /// strip's tabs end with the margin of the last.
    private var stripRects: [CGRect] = []
    private var stripEnd: CGFloat = 0
    /// Card A979. The tab in front, its place, the width and the tokens at
    /// the last `update`; nil before the first.
    private var laid: DockStripMemory.Laid?
    private var motion: StripMotion?
    private var frames: FrameTimer?
    /// The clock of the strip's glides and springs. A test gives its own and calls `tick()`.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var swipe: Swipe?
    /// Where the fingers have pulled the strip in this swipe, before the stretch at an end.
    private var pull: CGFloat = 0
    /// The momentum after the last swipe is the strip's; `coasting`: it still moves it.
    private var ownsMomentum = false
    private var coasting = false
    /// When the last swipe or momentum event came (the event's clock), for the speed at an end.
    private var lastScrollEvent: TimeInterval = 0
    /// Where a dragged tab is over this bar, in this view.
    private var dragPoint: CGPoint?
    /// Card A979b. The tab that a click pressed last, until the next press: a
    /// second click of a double click maximizes the group, wherever the first
    /// click brought that tab (and its X) into view.
    private var firstClick: String?
    /// The view of the panel in front, while it is in this group.
    private(set) weak var shown: NSView?
    private let edges = DockGroupEdges()
    private var hover: Spot? { didSet { if hover != oldValue { needsDisplay = true } } }
    private var press: Press?
    private var middlePress: String?
    /// Card A925. The turning arc of each tab whose chat's agent works, by panel.
    private var spinners: [String: DockTabSpinner] = [:]
    /// Part 22, card A2206. The keyboard's moves in the window (`isInFront`), and whether the tabs were last drawn
    /// as the group in front.
    private var keyboardWatch: NSKeyValueObservation?
    private var drawnInFront = true

    init(group: DockGroup, tokens: StyleTokens) {
        self.group = group
        self.tokens = tokens
        super.init(frame: .zero)
        // The corners of the group also cut the panel's view on the screen.
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(edges)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The quiet design. This group lies in the window's top row, where its bar is the title bar too.
    private var inTopRow: Bool { Quiet.on && frame.minY < 1 }
    private var isSidebarOnly: Bool { group.tabs == [DockWorkShell.panelID] }
    private var isOverview: Bool { dock?.coversWithOverview(group.id) == true }
    private var bare: Bool {
        isOverview || dock?.openingChat == group.active || (isSidebarOnly && (Quiet.on || dock?.fixedPanels == true))
    }

    private func canClose(_ id: String) -> Bool {
        guard let dock, dock.fixedPanels else { return true }
        if id == DockWorkShell.panelID || dock.workspaceTools.contains(id) { return false }
        if id.hasPrefix("chat:") { return group.tabs.contains { $0 != id && $0.hasPrefix("chat:") } }
        return true
    }

    private var creationItem: NSUserInterfaceItemIdentifier? {
        guard !bare, dock?.fixedPanels == true else { return nil }
        if group.tabs.contains(where: { $0.hasPrefix("chat:") }) { return DockPlusID.newChat }
        if group.tabs.contains(where: { $0.hasPrefix("term:") }) { return DockPlusID.newTerminal }
        return nil
    }
    /// The quiet design. Back to the overview, before the tabs of the tools.
    private var backRect = CGRect.zero

    private var stripStart: CGFloat = 0

    /// The room of the panel's view: all of the group under the tab bar.
    var contentRect: CGRect {
        let top = bare && !inTopRow && !isOverview ? 0 : tokens.tabBar
        return CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }

    /// Card A918. The room that a terminal in this group has: the content
    /// under the paddings of a terminal (`DockSurfaceView.place`).
    var terminalRoom: CGSize? {
        let room = CGSize(
            width: contentRect.width - 2 * Theme.Metric.terminalPaddingX,
            height: contentRect.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom)
        return room.width > 0 && room.height > 0 ? room : nil
    }

    /// Takes the group and the tokens as they are now, and shows `front`,
    /// the view of the tab in front. Card A979: the tab in front comes wholly
    /// into view when it became the front or moved (gliding), and when the
    /// group changed its width or its theme (at once); a front tab in view
    /// stays in view as the tabs around it change.
    func update(_ group: DockGroup, tokens: StyleTokens, front: NSView?) {
        let before = laid
        let frontWasShown = self.group.tabs.firstIndex(of: self.group.active).map(isWhole) ?? false
        self.group = group
        self.tokens = tokens
        guard let dock else { return }
        let art = DockTabArt(tokens: tokens)
        let spec = tokens.spec
        let block = tokens.tabBlock
        let height = tokens.tabBar - DockMetrics.line - block * 2
        var x = block
        stripRects = group.tabs.map { id in
            x += spec.tabMarginInline
            let width = dock.panel(id).map { art.width(of: $0, front: id == group.active && canClose(id)) } ?? 0
            let rect = CGRect(x: x, y: block, width: width, height: height)
            x = rect.maxX + spec.tabMarginInline
            return rect
        }
        stripStart = 0
        var limit = bounds.width
        backRect = .zero
        if Quiet.on {
            var lead = frame.minX < 1 && inTopRow ? dock.topLead : 0
            if dock.overviewGroup?.id == group.id, !isOverview {
                let side = Quiet.button
                backRect = CGRect(x: lead + block, y: ((tokens.tabBar - DockMetrics.line - side) / 2).rounded(), width: side, height: side)
                lead = backRect.maxX - block + DockMetrics.plusLead
            }
            if lead > 0 {
                stripStart = lead
                stripRects = stripRects.map { $0.offsetBy(dx: lead, dy: 0) }
                x += lead
            }
            if let trail = dock.topTrail, trail.group == group.id, inTopRow { limit = max(stripStart, bounds.width - trail.width) }
        }
        stripEnd = x
        // Tabs that do not fit scroll under the strip; the "+" stays at the end of the bar.
        let side = DockMetrics.plusButton
        let plusX = min(x + DockMetrics.plusLead, limit - side - DockMetrics.plusLead)
        if bare || (dock.fixedPanels && creationItem == nil) {
            plusRect = .zero
            tabsEnd = limit
        } else {
            plusRect = CGRect(x: plusX, y: ((tokens.tabBar - DockMetrics.line - side) / 2).rounded(), width: side, height: side)
            tabsEnd = plusX - DockMetrics.plusLead
        }
        let index = group.tabs.firstIndex(of: group.active)
        // A group shown again (after another was maximized) starts where its strip was, as it was laid out then.
        let kept = before == nil ? dock.strips.kept[group.id] : nil
        if let kept { scroll = kept.scroll }
        laid = DockStripMemory.Laid(front: group.active, index: index, width: bounds.width, tokens: tokens)
        if !isStretched { scroll = clamped(scroll) }
        scrolled()
        if let index {
            if let last = before ?? kept?.laid, last.width == bounds.width, last.tokens == tokens {
                if last.front != group.active || last.index != index {
                    scrollTo(revealScroll(index, inset: fadeWidth), animated: true)
                } else if frontWasShown, !isWhole(index) {
                    scrollTo(revealScroll(index, inset: 0), animated: true)
                }
            } else {
                scrollTo(revealScroll(index, inset: fadeWidth), animated: false)
            }
        }
        show(isOverview ? dock.overviewView : front)
        layer?.cornerRadius = tokens.panelRadius
        edges.frame = bounds
        edges.tokens = tokens
        edges.needsDisplay = true
        needsDisplay = true
        placeSpinners()
    }

    /// Card A925. Where the arc of the tab at `index` turns, as a view over
    /// the tab. `nil` when its chat's agent does not work, and where the
    /// tab cannot show a view: its close button covers its mark (a hovered
    /// tab not in front), or the "+" cuts it. The art draws a still arc in
    /// the second case.
    private func turningRect(_ index: Int) -> CGRect? {
        guard let dock, tabFrames.indices.contains(index), let panel = dock.panel(group.tabs[index]), panel.mark == .working,
            let box = DockTabArt(tokens: tokens).markRect(of: panel, in: tabFrames[index])
        else { return nil }
        let front = group.tabs[index] == group.active
        let covered = !front && (hover == .tab(index) || hover == .close(index))
        // Card A979: out of the strip, or under a fade at either end.
        let fades = fades
        let start = stripStart + (fades.left > 0 ? fadeWidth : 0)
        let end = fades.right > 0 ? tabsEnd - fadeWidth : tabsEnd
        return covered || box.minX < start || box.maxX > end ? nil : box
    }

    /// Card A925. An arc for each tab whose chat's agent works, none for
    /// the others.
    private func placeSpinners() {
        var working: Set<String> = []
        for (index, id) in group.tabs.enumerated() where tabRects.indices.contains(index) && dock?.panel(id)?.mark == .working {
            working.insert(id)
            guard spinners[id] == nil else { continue }
            let spinner = DockTabSpinner(tokens: tokens)
            spinners[id] = spinner
            addSubview(spinner, positioned: .below, relativeTo: edges)
        }
        for (id, spinner) in spinners where !working.contains(id) {
            spinner.removeFromSuperview()
            spinners[id] = nil
        }
        showSpinners()
    }

    /// Card A925. Each arc over its tab where it can turn (`turningRect`),
    /// as quiet as its tab while it is dragged; hidden elsewhere.
    private func showSpinners() {
        for (index, id) in group.tabs.enumerated() {
            guard let spinner = spinners[id] else { continue }
            let box = bare ? nil : turningRect(index)
            spinner.isHidden = box == nil
            if let box { spinner.frame = box }
            spinner.tokens = tokens
            spinner.alphaValue = id == dock?.draggedPanel ? DockMetrics.draggedTabAlpha : 1
        }
    }

    struct TabHint: Equatable {
        let rect: CGRect
        let text: String
    }

    private(set) var tabHints: [TabHint] = []

    /// Stop at the visible strip. The X sits over the end of a background tab on hover.
    private func hints() -> [TabHint] {
        guard !bare, let dock, dock.draggedPanel == nil, dock.renameField?.superview !== self else { return [] }
        var result: [TabHint] = []
        func add(_ rect: CGRect, _ text: String) {
            let clipped = rect.intersection(bounds)
            if !clipped.isEmpty { result.append(TabHint(rect: clipped, text: text)) }
        }
        let art = DockTabArt(tokens: tokens)
        for (index, rect) in tabRects.enumerated() where !rect.isEmpty {
            guard let panel = dock.panel(group.tabs[index]) else { continue }
            if panel.isProjectTab {
                add(rect, DockProjectTab.help)
                continue
            }
            let close = art.closeRect(in: tabFrames[index])
            if canClose(panel.id) { add(rect.intersection(close), "Close") }
            if let label = panel.filePath ?? panel.mark?.label {
                var title = rect
                if canClose(panel.id) { title.size.width = max(0, min(rect.maxX, close.minX) - rect.minX) }
                add(title, label)
            }
        }
        if let creationItem {
            add(plusRect, creationItem == DockPlusID.newChat ? "New chat" : "New terminal")
        } else if !plusRect.isEmpty {
            add(plusRect, "New chat, or open a tool or a closed tab")
        }
        return result
    }

    /// The arcs follow the pointer and a drag, which draw the bar again.
    override func viewWillDraw() {
        showSpinners()
        let next = hints()
        if next != tabHints {
            removeAllToolTips()
            tabHints = next
            for hint in tabHints { addToolTip(hint.rect, owner: hint.text as NSString, userData: nil) }
        }
        super.viewWillDraw()
    }

    /// Puts `view` under the tab bar, and takes the view shown before out
    /// of the window. That one stays alive: the dock holds it. A field being
    /// edited in it ends its editing and keeps its text (AppKit does that).
    /// Part 22, card A2206: the Dashboard's view stays in Home while Home
    /// holds it (`HomeStage`), so its pages never show twice; the tab is
    /// behind Home then, and takes its view back when Home goes.
    func show(_ view: NSView?) {
        if let shown, shown !== view, shown.superview === self { shown.removeFromSuperview() }
        if let view, !(view.superview is HomeStage) {
            if view.superview !== self { addSubview(view, positioned: .below, relativeTo: edges) }
            view.frame = contentRect
        }
        shown = view
    }

    /// The color of what the panel in front shows: the work is lit, the tools sit back.
    private var surface: NSColor {
        // The quiet design has two grounds: the Sidebar's, and one for everything else.
        if Quiet.on { return (isSidebarOnly ? tokens.frame : tokens.work).color() }
        return (dock?.panel(group.active)?.isWork == true ? tokens.work : tokens.frame).color()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let radius = tokens.panelRadius
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        surface.setFill()
        bounds.fill()
        if Quiet.on {
            drawQuietBar()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        if bare {
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        tokens.frame.color().setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: tokens.tabBar).fill()
        if tokens.tabLine {
            tokens.lineColor.setFill()
            CGRect(x: 0, y: tokens.tabBar - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
        }
        drawTabs()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The quiet design. The bar on the ground of what it shows, a hairline under it, and in it the tabs,
    /// the overview's title, or nothing (the Sidebar's, which holds the window's buttons).
    private func drawQuietBar() {
        // A picture of the window has no buttons of its own: it gets the three lights.
        if inTopRow, frame.minX < 1, window?.isVisible != true { DockRootView.drawWindowButtons(bar: tokens.tabBar) }
        guard !bare || isOverview else { return }
        if tokens.tabLine {
            tokens.lineColor.setFill()
            CGRect(x: 0, y: tokens.tabBar - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
        }
        guard isOverview, let dock else {
            drawTabs()
            return
        }
        let lead: CGFloat = frame.minX < 1 && inTopRow ? dock.topLead + 8 : 16
        // Beside a chat, the bar still ends with the button that chooses the blocks.
        let trail = dock.topTrail.flatMap { $0.group == group.id && inTopRow ? $0.width : nil } ?? (inTopRow ? Quiet.button + 4 : 0)
        let room = bounds.width - lead - trail - 12
        let name = NSAttributedString(string: dock.overviewTitle.name, attributes: [.font: tokens.font(Quiet.text, .medium), .foregroundColor: tokens.text.color()])
        let detail = NSAttributedString(string: dock.overviewTitle.detail, attributes: [.font: tokens.font(Quiet.text), .foregroundColor: Theme.List.mute])
        let mid = (tokens.tabBar - DockMetrics.line) / 2
        let nameWidth = min(ceil(name.size().width), room)
        QuietPaint.line(name, in: CGRect(x: lead, y: 0, width: nameWidth, height: tokens.tabBar - DockMetrics.line), ground: surface)
        let rest = room - nameWidth - 8
        if rest > 24, detail.length > 0 {
            let height = ceil(detail.size().height)
            QuietPaint.line(detail, in: CGRect(x: lead + nameWidth + 8, y: (mid - height / 2).rounded(), width: min(rest, ceil(detail.size().width)), height: height), ground: surface)
        }
    }

    private func drawTabs() {
        guard let dock else { return }
        let art = DockTabArt(tokens: tokens)
        let inFront = isInFront
        drawnInFront = inFront
        let dragged = dock.draggedPanel
        let surface = surface
        NSGraphicsContext.saveGraphicsState()
        // The strip, up to the "+": the tabs scroll under its ends. The
        // underline of a tab in front lies on the line of the bar.
        CGRect(x: stripStart, y: 0, width: max(0, tabsEnd - stripStart), height: tokens.tabBar).clip()
        for (index, rect) in tabFrames.enumerated() where rect.maxX > stripStart && rect.minX < tabsEnd {
            let id = group.tabs[index]
            guard let panel = dock.panel(id) else { continue }
            let front = id == group.active
            let hovered = hover == .tab(index) || hover == .close(index)
            NSGraphicsContext.saveGraphicsState()
            // The tab on its way elsewhere stays, quieter, until it lands.
            if id == dragged { NSGraphicsContext.current?.cgContext.setAlpha(DockMetrics.draggedTabAlpha) }
            art.draw(
                panel, in: rect, front: front, hover: hovered, close: canClose(id) && ((front && !Quiet.on) || hovered),
                closeHover: hover == .close(index), surface: surface, turning: turningRect(index) != nil, groupInFront: inFront,
                fixed: dock.fixedPanels && dock.workspaceTools.contains(id))
            NSGraphicsContext.restoreGraphicsState()
        }
        // Tabs cut by an end of the strip dissolve into the bar, as long text does on the web.
        let fades = fades
        let frame = Quiet.on ? surface : tokens.frame.color()
        let height = tokens.tabBar - DockMetrics.line
        if fades.left > 0 {
            NSGradient(starting: frame.withAlphaComponent(fades.left), ending: frame.withAlphaComponent(0))?
                .draw(in: CGRect(x: stripStart, y: 0, width: fadeWidth, height: height), angle: 0)
        }
        if fades.right > 0 {
            NSGradient(starting: frame.withAlphaComponent(0), ending: frame.withAlphaComponent(fades.right))?
                .draw(in: CGRect(x: tabsEnd - fadeWidth, y: 0, width: fadeWidth, height: height), angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()
        if !backRect.isEmpty {
            if hover == .back {
                tokens.text.color(tokens.tintAlpha).setFill()
                NSBezierPath(roundedRect: backRect, xRadius: Quiet.radius, yRadius: Quiet.radius).fill()
            }
            StatusBarLook.drawSymbol("chevron.left", in: backRect, color: (hover == .back ? tokens.text : tokens.soft).color())
        }
        guard !plusRect.isEmpty else { return }
        if hover == .plus {
            let corner = tokens.corner(tokens.spec.buttonRadius, height: plusRect.height)
            tokens.text.color(tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: plusRect, xRadius: corner, yRadius: corner).fill()
        }
        DockGlyph.plus.draw(in: plusRect, size: DockMetrics.plusGlyph, color: (hover == .plus ? tokens.text : tokens.soft).color())
    }

    // MARK: The pointer

    /// Where the visible tabs end: before the "+". The strip runs from the
    /// bar's start to here.
    private var tabsEnd: CGFloat = 0

    /// The place in the tab bar for a tab dropped at `point`: before the tab
    /// under it, or at the end over the "+". Nil off the tabs and the "+".
    func tabSlot(at point: CGPoint) -> Int? {
        guard !bare, point.y >= 0, point.y < tokens.tabBar else { return nil }
        if plusRect.contains(point) { return group.tabs.count }
        guard point.x < tabsEnd else { return nil }
        return tabFrames.firstIndex { point.x < $0.maxX }
    }

    /// What is under `point`. The close button of a tab counts only where it
    /// shows: on the tab in front and on the hovered one. `hovering` is for
    /// the pointer that moves, which hovers the tab it is on. Only the strip
    /// shows tabs: none is hit past its ends.
    private func spot(at point: CGPoint, hovering: Bool = false) -> Spot? {
        guard !bare else { return nil }
        if backRect.contains(point) { return .back }
        if plusRect.contains(point) { return .plus }
        guard point.x >= stripStart, point.x < tabsEnd, let index = tabFrames.firstIndex(where: { $0.contains(point) }) else { return nil }
        if group.tabs[index] == DockProjectTab.id || !canClose(group.tabs[index]) { return .tab(index) }
        let shows = hovering || (!Quiet.on && group.tabs[index] == group.active) || hover == .tab(index) || hover == .close(index)
        return shows && DockTabArt(tokens: tokens).closeRect(in: tabFrames[index]).contains(point) ? .close(index) : .tab(index)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        hover = dock?.draggedPanel == nil ? spot(at: convert(event.locationInWindow, from: nil), hovering: true) : nil
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // The quiet design. The empty part of a bar of the top row is the window's title bar.
        if inTopRow, point.y < tokens.tabBar, spot(at: point) == nil, window?.isVisible == true {
            if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
            return
        }
        window?.makeFirstResponder(self)
        press = nil
        let first = firstClick
        firstClick = nil
        let hit = spot(at: point)
        // Card A979b. The first click may have brought its tab into view, under the pointer or with its X there: the
        // second maximizes, and a second click never closes a tab.
        if event.clickCount == 2, dock?.fixedPanels != true, first != nil, hit != .plus, hit != .back {
            dock?.toggleMaximize(group.id)
            return
        }
        switch hit {
        case .back:
            press = .back
        case .plus:
            press = .plus
        case .close(let index):
            guard event.clickCount < 2 else { return }
            press = .close(group.tabs[index])
        case .tab(let index):
            if event.clickCount == 2, dock?.fixedPanels != true {
                dock?.toggleMaximize(group.id)
                return
            }
            // The tab's whole room: the one that follows the pointer is whole too.
            press = .tab(panel: group.tabs[index], at: point, rect: tabFrames[index])
            firstClick = group.tabs[index]
        case nil:
            return
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dock else { return }
        let point = convert(event.locationInWindow, from: nil)
        if dock.draggedPanel != nil {
            dock.moveDrag(to: convert(point, to: dock))
            dragOverBars(at: convert(point, to: dock))
            return
        }
        guard case .tab(let panel, let start, let rect) = press, hypot(point.x - start.x, point.y - start.y) >= DockMetrics.dragThreshold else { return }
        // The press is a drag now, not a click: a release after Escape does nothing.
        press = nil
        firstClick = nil
        // The quiet design keeps its columns where they are: a tab does not leave its bar.
        guard !Quiet.on, !dock.fixedPanels else { return }
        dock.beginDrag(panel: panel, from: group.id, grab: CGPoint(x: start.x - rect.minX, y: start.y - rect.minY), size: rect.size, at: convert(point, to: dock))
        dragOverBars(at: convert(point, to: dock))
    }

    override func mouseUp(with event: NSEvent) {
        guard let dock else { return }
        let point = convert(event.locationInWindow, from: nil)
        let pressed = press
        press = nil
        if dock.draggedPanel != nil {
            dragOverBars(at: nil)
            dock.endDrag(at: convert(point, to: dock))
            return
        }
        switch pressed {
        case .close(let panel) where spot(at: point) == .close(group.tabs.firstIndex(of: panel) ?? -1):
            close(panel)
        case .tab(let panel, _, _):
            if panel == DashboardController.panelID, let dashboard = homeOwner?.dashboard, dashboard.isDetached {
                dashboard.returnToDock()
                guard !dashboard.isDetached else { return }
            }
            dock.change(using: panel) { $0.activate(panel) }
            // Card A979. A click on the tab already in front, cut by an end of the strip, brings it into view too.
            reveal(panel, animated: true)
        case .plus where plusRect.contains(point):
            showMenu()
        case .back where backRect.contains(point):
            dock.setOverview(true)
        default:
            return
        }
    }

    private func close(_ panel: String) {
        guard canClose(panel) else { return }
        dock?.change { $0.close(panel) }
    }

    /// A3171. A press on an inactive tab must leave focus in the active one.
    /// Hit-test again on release in case a sheet, a popup, or another tab took its place.
    private func middleTab(_ event: NSEvent) -> String? {
        guard let window, event.window === window, window.attachedSheet == nil,
            (window.contentView as? DockRootView)?.hasSheet != true,
            window.contentView?.superview?.hitTest(event.locationInWindow) === self,
            let dock, dock.draggedPanel == nil
        else { return nil }
        switch spot(at: convert(event.locationInWindow, from: nil)) {
        case .tab(let index), .close(let index): return dock.panel(group.tabs[index])?.id
        default: return nil
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == CGMouseButton.center.rawValue else { return super.otherMouseDown(with: event) }
        middlePress = event.clickCount < 2 ? middleTab(event) : nil
        if middlePress == nil { super.otherMouseDown(with: event) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == CGMouseButton.center.rawValue, let middlePress else { return super.otherMouseDragged(with: event) }
        if middleTab(event) != middlePress { self.middlePress = nil }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == CGMouseButton.center.rawValue, let middlePress else { return super.otherMouseUp(with: event) }
        self.middlePress = nil
        if middleTab(event) == middlePress { close(middlePress) }
    }

    override func keyDown(with event: NSEvent) {
        // Escape cancels a drag, as in Dockview and VS Code.
        if event.keyCode == 53, let dock, dock.draggedPanel != nil {
            dock.cancelDrag()
            dragOverBars(at: nil)
        } else {
            super.keyDown(with: event)
        }
    }

    /// Card A979. Tells each group's bar where a dragged tab is now (`point`,
    /// in the dock), or that the drag is over (`nil`): the bar under it
    /// scrolls while the tab is held near an end of its strip.
    private func dragOverBars(at point: CGPoint?) {
        guard let dock else { return }
        for case let view as DockGroupView in dock.subviews {
            let local = point.map { view.convert($0, from: dock) }
            view.dragMoved(to: local.flatMap { view.bounds.contains($0) ? $0 : nil })
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A group taken out of the window (behind a maximized one) stops moving: its strip is kept (`DockStripMemory`).
        if window == nil { stopMotion() }
        keyboardWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.keyboardMoved() }
        }
        keyboardMoved()
    }

    // MARK: The group in front (part 22, card A2206)

    /// True while this group is the one in front, the web's focused group: the one that holds the keyboard, or held
    /// it last while the keyboard is outside every group (the title bar, Home, the command bar). Every group is in
    /// front until one has held the keyboard, and again once that one is gone. The Notion tab's line is in the text
    /// color in the group in front, in the quiet text in the others (CONTRACTS-22.md 2.2).
    var isInFront: Bool {
        guard let dock, let front = dock.strips.front, dock.model.group(front) != nil else { return true }
        return front == group.id
    }

    /// The keyboard moved: into a group of this dock, that group is in front now. Each group draws again when its
    /// own state changed.
    private func keyboardMoved() {
        guard let dock else { return }
        if let responder = window?.firstResponder as? NSView,
            let holder = sequence(first: responder, next: \.superview).first(where: { $0 is DockGroupView }) as? DockGroupView,
            holder.dock === dock
        {
            dock.strips.front = holder.group.id
            if holder === self, let panel = dock.panel(group.active), panel.filePath != nil,
               responder.isDescendant(of: panel.view), let owner = window?.windowController as? DockWindowController,
               owner.dock === dock {
                owner.reviewHost?.editorFocused(panel)
            }
        }
        if drawnInFront != isInFront { needsDisplay = true }
    }

    /// Home borrows the Dashboard's view. It must still belong to this window when the menu item runs.
    private var homeOwner: DockWindowController? {
        guard let window, let owner = window.windowController as? DockWindowController, owner.dock === dock,
              let dashboard = owner.dashboard, dashboard.view.window == nil || DashboardWindow.owner(of: dashboard.view.window) === owner
        else { return nil }
        return owner
    }

    /// The tab and Home borrow the same dashboard. Check its owner even
    /// between presentations, when its view has no window to check.
    private func dashboardCheck(_ visit: (@MainActor (String?) -> Bool)?) -> @MainActor () -> Bool {
        guard let owner = homeOwner, let dashboard = owner.dashboard, let window else { return { false } }
        let dock = owner.dock
        let layout = dock.model
        let selection = owner.work?.selected
        let host = owner.work?.currentHostID
        let placement = dashboard.placement
        let forward = dashboard.model.forward
        let pages = dashboard.model.layout()
        let home = owner.home.isOn
        let chief = owner.chief.isOn
        let current: @MainActor () -> Bool = { [weak self, weak owner, weak window, weak dashboard] in
            guard let self, let owner, let window, let dashboard, self.window === window,
                  self.homeOwner === owner, window.contentView === owner.root, dashboard.belongs(to: owner),
                  dashboard.placement == placement, dashboard.model.forward == forward, dashboard.model.layout() == pages,
                  owner.home.isOn == home, owner.chief.isOn == chief, owner.work?.selected == selection,
                  owner.work?.currentHostID == host, owner.dock.model == layout,
                  owner.dock.groupView(self.group.id) === self, self.superview === owner.dock,
                  !owner.root.hasSheet, window.attachedSheet == nil, !owner.palette.isOpen, NSApp.modalWindow == nil,
                  owner.dock.draggedPanel == nil, owner.dock.renaming == nil, visit?(nil) != false else { return false }
            if let panel = owner.dock.panel(DashboardController.panelID), panel.view !== dashboard.panel.view { return false }
            return !dashboard.isDetached || dashboard.canOpenWindow
        }
        guard current() else { return { false } }
        return current
    }

    private var menuData: DataController? {
        guard let owner = homeOwner, owner.dock.openDashboard != nil, owner.dock.groupView(group.id) === self,
              let data = owner.data, owner.root.data === data, data.button.window === window
        else { return nil }
        return data
    }

    /// The menu of the "+" (card A913). A new tab opens in this group, in front.
    func plusMenu() -> NSMenu {
        guard let dock else { return NSMenu() }
        let id = group.id
        let source = dock.plusSource
        let agents = source?.agents()
        let machines = source?.machines()
        let check = DockToolMenu.actionCheck(self, machines: machines)
        let currentDashboard = dashboardCheck(check)
        // Card A955. "Dashboard", in a window that has one.
        var dashboard: (@MainActor () -> Void)?
        if dock.openDashboard != nil {
            dashboard = { [weak dock] in
                guard currentDashboard() else { return }
                dock?.openDashboard?(id)
            }
        }
        var home: (@MainActor () -> Void)?
        if let owner = homeOwner {
            home = { [weak owner] in
                guard currentDashboard() else { return }
                owner?.showHome(nil)
            }
        }
        let tools = homeOwner.flatMap { DockToolMenu(owner: $0, group: self, data: menuData) }
        var data: (@MainActor () -> Void)?
        if let controller = menuData, let window {
            data = { [weak self, weak window, weak controller, weak model = controller.model] in
                guard let window, self?.window === window, window.attachedSheet == nil,
                      tools?.current() != false,
                      let controller, self?.menuData === controller, controller.model === model
                else { return }
                controller.open()
            }
        }
        var settings: (@MainActor () -> Void)?
        if let tab = homeOwner?.projectTab, let target = tab.target {
            settings = { [weak self, weak tab] in
                guard let self, self.group.id == id else { return }
                tab?.show(target, in: self)
            }
        }
        return DockPlusMenu.make(
            tokens: tokens, closed: dock.closedPanels.filter {
                !$0.isProjectTab && $0.id != WorkspaceFeedPanel.id && tools?.lists($0.id) != true
            },
            agents: agents, machines: machines,
            newChat: { [weak dock] agent in
                guard let dock, check?(nil) != false, check == nil || dock.plusSource?.agents() == agents else { return }
                dock.expectTab(in: id, matching: DockChatHost.panelID(""))
                source?.newChat(agent)
            },
            newTerminal: { [weak dock, weak self] machine in
                guard let dock, check?(machine) != false, check == nil || dock.plusSource?.machines() == machines else { return }
                dock.expectTab(in: id, matching: DockAppHost.terminalPanelID(""))
                if let sized = source?.newTerminalSized, let room = self?.terminalRoom {
                    sized(machine, room)
                } else {
                    source?.newTerminal(machine)
                }
            },
            reopen: { [weak dock] panel in
                guard let dock, check?(nil) != false, dock.panel(panel.id)?.view === panel.view,
                      dock.model.group(holding: panel.id) == nil, panel.view.superview == nil else { return }
                dock.change(using: panel.id) { $0.add(panel.id, to: id) }
            },
            reset: { [weak dock] in
                guard check?(nil) != false else { return }
                dock?.reset()
            },
            dashboard: dashboard, home: home, data: data, projectSettings: settings,
            feed: homeOwner?.root.feed?.menuAction(in: self), tools: tools)
    }

    func creationMenu() -> NSMenu {
        guard !plusRect.isEmpty else { return NSMenu() }
        let menu = plusMenu()
        if let creationItem {
            for item in menu.items where item.identifier != creationItem { menu.removeItem(item) }
        }
        return menu
    }

    private func showMenu() {
        creationMenu().popUp(positioning: nil, at: CGPoint(x: plusRect.minX, y: plusRect.maxY + DockMetrics.plusLead), in: self)
    }

    /// Card A919. The menu of a tab: "Rename…" on a chat's, which shows
    /// the field over its title. `nil` for a tab that has none.
    func tabMenu(for panel: String) -> NSMenu? {
        if let dock, let file = dock.panel(panel), let path = file.filePath, let editor = file.view as? EditorView,
           let keep = editor.onKeepOpen, file.id.utf8.elementsEqual(panel.utf8) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(DockMenuAction.item("Keep Open") { [weak dock, weak editor] in
                guard let dock, let editor, let current = dock.panel(panel), current.view === editor,
                      current.filePath?.utf8.elementsEqual(path.utf8) == true,
                      dock.model.group(holding: panel) != nil else { return }
                keep()
            })
            return menu
        }
        guard let dock, dock.canRename(panel) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        // Card A979. The field lies over the whole tab: a tab cut by an end of the strip comes into view first.
        let rename = DockMenuAction.item("Rename…") { [weak dock, weak self] in
            self?.reveal(panel, animated: false)
            dock?.beginRename(panel)
        }
        rename.identifier = DockTabMenuID.rename
        menu.addItem(rename)
        return menu
    }

    /// A right click (or a click with Control) on a tab opens its menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        switch spot(at: convert(event.locationInWindow, from: nil), hovering: true) {
        case .tab(let index), .close(let index): tabMenu(for: group.tabs[index])
        case .plus, .back, nil: nil
        }
    }

    // MARK: Scrolling (card A979)

    /// How far the strip scrolls: 0 when its tabs fit before the "+". The
    /// last tab's own margin may run under the "+", as before card A979: an
    /// overflow no wider than it (to a hundredth of a point, as a layout's
    /// widths come) scrolls nothing.
    var maxScroll: CGFloat {
        let over = stripEnd - tabsEnd
        return over > tokens.spec.tabMarginInline + 0.01 ? over : 0
    }

    /// How much each end of the strip fades, 0 to 1: the left while the
    /// strip is scrolled, the right while tabs lie past the "+". Each comes in
    /// over the last `fadeWidth` of the way, so it never pops on or off.
    var fades: (left: CGFloat, right: CGFloat) {
        let width = max(1, fadeWidth)
        return (min(1, max(0, scroll) / width), min(1, max(0, maxScroll - scroll) / width))
    }

    /// Card A979b. How wide each fade is: `DockMetrics.fade`, narrower in a
    /// strip too short to keep a tab's X clear of both.
    var fadeWidth: CGFloat {
        let reach = DockMetrics.tabPadding - DockMetrics.closeOverlap + DockMetrics.closeButton
        return min(DockMetrics.fade, max(0, (tabsEnd - stripStart - reach) / 2))
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(0, value), maxScroll)
    }

    /// True while the strip lies past an end on purpose: fingers pull it, or it springs back.
    private var isStretched: Bool {
        if case .spring? = motion { return true }
        return swipe == .strip
    }

    /// True when the tab at `index` lies wholly in the strip.
    private func isWhole(_ index: Int) -> Bool {
        guard tabFrames.indices.contains(index) else { return false }
        let frame = tabFrames[index]
        return frame.minX >= stripStart - 0.5 && frame.maxX <= tabsEnd + 0.5
    }

    private func inBar(_ point: CGPoint) -> Bool {
        !bare && point.y >= 0 && point.y < tokens.tabBar && point.x >= stripStart && point.x < bounds.width
    }

    /// The scroll nearest to the one now that shows the tab at `index`
    /// whole, `inset` clear of an end with tabs beyond (where a fade lies).
    /// Its end, with its X, comes first (card A979b): a tab too wide for both
    /// insets keeps its X `inset` clear of the right end, and its start gives
    /// way on the left.
    private func revealScroll(_ index: Int, inset: CGFloat) -> CGFloat {
        guard stripRects.indices.contains(index) else { return clamped(scroll) }
        let tab = stripRects[index]
        let room = tabsEnd
        let left = stripStart + min(inset, max(0, room - stripStart - tab.width - inset))
        var target = clamped(scroll)
        if tab.minX - target < left { target = tab.minX - left }
        if tab.maxX - target > room - inset { target = tab.maxX - room + inset }
        return clamped(target)
    }

    /// Brings the tab of `panel` wholly into view, moving the strip as little
    /// as it can: gliding with the dock's ease, or at once (`animated` false,
    /// or with less motion).
    func reveal(_ panel: String, animated: Bool) {
        guard let index = group.tabs.firstIndex(of: panel) else { return }
        scrollTo(revealScroll(index, inset: fadeWidth), animated: animated)
    }

    /// Moves the strip to `target`. Fingers on the strip keep it.
    private func scrollTo(_ target: CGFloat, animated: Bool) {
        guard swipe != .strip else { return }
        if case .glide(_, let to, _, _)? = motion, to == target { return }
        guard target != scroll else {
            if case .glide? = motion { stopMotion() }
            return
        }
        coasting = false
        if animated, Motion.moves, window != nil {
            run(.glide(from: scroll, to: target, start: now(), duration: DockMetrics.revealDuration))
        } else {
            stopMotion()
            setScroll(target)
        }
    }

    /// Puts the strip at `value`, on whole pixels, and everything on its tabs with it.
    private func setScroll(_ value: CGFloat) {
        let pixel = 1 / max(1, window?.backingScaleFactor ?? 2)
        let next = (value / pixel).rounded() * pixel
        guard next != scroll else { return }
        scroll = next
        scrolled()
        hoverAgain()
    }

    /// After the strip moved: the tabs' rooms, the strip kept for the group,
    /// the bar drawn again, the rename field over its tab, and the target of
    /// a drag over this bar (the tabs moved under the pointer).
    private func scrolled() {
        tabFrames = stripRects.map { $0.offsetBy(dx: -scroll, dy: 0) }
        let strip = CGRect(x: stripStart, y: 0, width: max(0, tabsEnd - stripStart), height: tokens.tabBar)
        tabRects = tabFrames.map { frame in
            let seen = frame.intersection(strip)
            guard seen.isNull || seen.width <= 0 else { return seen }
            return CGRect(x: frame.maxX <= strip.minX ? strip.minX : strip.maxX, y: frame.minY, width: 0, height: frame.height)
        }
        guard let dock else { return }
        if let laid { dock.strips.kept[group.id] = (clamped(scroll), laid) }
        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: tokens.tabBar))
        if let panel = dock.renaming, let field = dock.renameField, field.superview === self, let index = group.tabs.firstIndex(of: panel),
            let rect = renameRect(index)
        {
            field.frame = rect
        }
        if let dragPoint, dock.draggedPanel != nil {
            dock.moveDrag(to: convert(dragPoint, to: dock))
        }
    }

    /// Card A979b. Where the field that renames the tab at `index` lies, for
    /// the dock and as the strip moves: over the whole tab where the strip
    /// puts it, as wide as a longer title needs inside the group.
    func renameRect(_ index: Int) -> CGRect? {
        guard !bare, tabFrames.indices.contains(index) else { return nil }
        let tab = tabFrames[index]
        let room = bounds.width - tokens.tabBlock - tab.minX
        return CGRect(x: tab.minX, y: tab.minY, width: max(tab.width, min(DockMetrics.renameMinWidth, room)), height: tab.height)
    }

    /// The tab under a pointer that stays still while the strip moves under
    /// it: at `point`, or where the pointer is. Only in the key window, as
    /// the tracking area (`activeInKeyWindow`), which clears it elsewhere.
    private func hoverAgain(at point: CGPoint? = nil) {
        guard dock?.draggedPanel == nil, let window, window.isKeyWindow else { return }
        let pointer = point ?? convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hover = bounds.contains(pointer) ? spot(at: pointer, hovering: true) : nil
    }

    private func run(_ next: StripMotion) {
        motion = next
        if frames == nil { frames = FrameTimer { [weak self] in self?.tick() } }
    }

    private func stopMotion() {
        motion = nil
        frames?.stop()
        frames = nil
    }

    /// One frame of the strip's glide, spring or drag scroll.
    func tick() {
        guard let motion else { return stopMotion() }
        let time = now()
        switch motion {
        case .glide(let from, let to, let start, let duration):
            let progress = duration > 0 ? (time - start) / duration : 1
            // The tabs may have changed on the way: the glide stays between the strip's ends.
            if progress >= 1 {
                stopMotion()
                setScroll(clamped(to))
            } else {
                setScroll(clamped(from + (to - from) * CGFloat(DockEase.value(progress))))
            }
        case .spring(let end, let pull, let speed, let start):
            // A critically damped spring: `(pull + (speed + rate * pull) * t) * e^(-rate * t)` past the end.
            let rate = DockMetrics.springRate
            let elapsed = max(0, time - start)
            let past = (pull + (speed + rate * pull) * elapsed) * exp(-rate * elapsed)
            if elapsed > 1 / rate, abs(past) < 0.25 {
                stopMotion()
                setScroll(clamped(end))
            } else {
                setScroll(end + stretch(past))
            }
        case .drag(let last):
            let speed = dragSpeed
            guard speed != 0, dock?.draggedPanel != nil else {
                if dock?.draggedPanel == nil { dragPoint = nil }
                return stopMotion()
            }
            self.motion = .drag(last: time)
            setScroll(clamped(scroll + speed * CGFloat(max(0, time - last))))
        }
    }

    /// What the strip shows of a pull `past` an end: less and less as it
    /// goes, never more than the strip's width.
    private func stretch(_ past: CGFloat) -> CGFloat {
        let width = max(1, tabsEnd - stripStart)
        let shown = (1 - 1 / (abs(past) * DockMetrics.rubber / width + 1)) * width
        return past < 0 ? -shown : shown
    }

    /// The pull that shows `shown` past an end: the inverse of `stretch`.
    private func unstretch(_ shown: CGFloat) -> CGFloat {
        let width = max(1, tabsEnd - stripStart)
        let part = min(abs(shown), width * 0.99)
        let past = part / (DockMetrics.rubber * (1 - part / width))
        return shown < 0 ? -past : past
    }

    /// The strip for a pull to `position`: as it is between the ends,
    /// stretched past them (held at them with less motion).
    private func elastic(_ position: CGFloat) -> CGFloat {
        guard Motion.moves else { return clamped(position) }
        if position < 0 { return stretch(position) }
        if position > maxScroll { return maxScroll + stretch(position - maxScroll) }
        return position
    }

    /// The pull that puts the strip where it is now.
    private func inelastic(_ shown: CGFloat) -> CGFloat {
        if shown < 0 { return unstretch(shown) }
        if shown > maxScroll { return maxScroll + unstretch(shown - maxScroll) }
        return shown
    }

    /// A strip left past an end springs back to it (at once with less motion).
    private func settle() {
        guard scroll < 0 || scroll > maxScroll else { return }
        let end = scroll < 0 ? 0 : maxScroll
        guard Motion.moves else { return setScroll(end) }
        run(.spring(end: end, pull: inelastic(scroll) - end, speed: 0, start: now()))
    }

    /// A trackpad, a Magic Mouse, or a mouse's wheel. What is not the strip's
    /// goes on to the next responder.
    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let moved: Bool
        if !event.hasPreciseScrollingDeltas {
            moved = step(event, at: point, by: DockMetrics.wheelLine)
        } else if event.phase.isEmpty, event.momentumPhase.isEmpty {
            // Card A979b. A mouse with smooth scrolling (a utility's) sends points with no gesture around them.
            moved = step(event, at: point, by: 1)
        } else {
            moved = trackpad(event, at: point)
        }
        if !moved { super.scrollWheel(with: event) }
    }

    /// A mouse's wheel over the bar while tabs overflow: a step of the strip,
    /// `unit` points for each of the event's (a line of a wheel, a point of a
    /// smooth one). AppKit gives a wheel turned with Shift as sideways; a
    /// wheel turned down moves the strip too, as VS Code's and the web's
    /// (Dockview's) do: down and right go to the end.
    private func step(_ event: NSEvent, at point: CGPoint, by unit: CGFloat) -> Bool {
        guard inBar(point), maxScroll > 0 else { return false }
        let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        stopMotion()
        coasting = false
        setScroll(clamped(scroll - delta * unit))
        hoverAgain(at: point)
        return true
    }

    /// A trackpad's scroll. A swipe that starts over the bar while tabs
    /// overflow, and goes more sideways than down, moves the strip with the
    /// fingers, stretched past an end; its momentum carries on (`coast`).
    /// Fingers that rest on the trackpad hold a glide or a spring where it is,
    /// as in a scroll view.
    private func trackpad(_ event: NSEvent, at point: CGPoint) -> Bool {
        if !event.momentumPhase.isEmpty { return coast(event) }
        let phase = event.phase
        let ends = !phase.isDisjoint(with: [.ended, .cancelled])
        if phase.contains(.mayBegin) {
            ownsMomentum = false
            guard inBar(point), motion != nil else { return false }
            stopMotion()
            return true
        }
        if phase.contains(.began) {
            swipe = inBar(point) && maxScroll > 0 ? .undecided : .other
            ownsMomentum = false
            coasting = false
        }
        if swipe == .undecided, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            swipe = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? .strip : .other
            if swipe == .strip {
                stopMotion()
                pull = inelastic(scroll)
            }
        }
        let state = swipe
        if ends { swipe = nil }
        switch state {
        case .strip?:
            if ends {
                ownsMomentum = true
                coasting = scroll >= 0 && scroll <= maxScroll
                lastScrollEvent = event.timestamp
                settle()
            } else {
                pull -= event.scrollingDeltaX
                lastScrollEvent = event.timestamp
                setScroll(elastic(pull))
                hoverAgain(at: point)
            }
            return true
        case .undecided?:
            if ends { settle() }
            return true
        case nil:
            // Fingers that held the strip past an end let go.
            if ends { settle() }
            return false
        case .other?:
            return false
        }
    }

    /// The momentum after a swipe that moved the strip: the system's own
    /// slowing down, followed point for point. At an end the strip bounces
    /// (with motion) at the speed it had, and the rest is let go.
    private func coast(_ event: NSEvent) -> Bool {
        guard ownsMomentum else { return false }
        if !event.momentumPhase.isDisjoint(with: [.ended, .cancelled]) { ownsMomentum = false }
        guard coasting, event.scrollingDeltaX != 0 else { return true }
        let interval = min(max(event.timestamp - lastScrollEvent, 1.0 / 240), 1.0 / 20)
        lastScrollEvent = event.timestamp
        let next = scroll - event.scrollingDeltaX
        if next < 0 || next > maxScroll {
            coasting = false
            let end = next < 0 ? 0 : maxScroll
            setScroll(end)
            // The spring from the end at that speed peaks at `speed / (rate * e)`; no farther than `bounce` shows.
            let most = unstretch(DockMetrics.bounce) * CGFloat(DockMetrics.springRate) * CGFloat(M_E)
            let speed = min(max(-event.scrollingDeltaX / CGFloat(interval), -most), most)
            if Motion.moves { run(.spring(end: end, pull: 0, speed: speed, start: now())) }
        } else {
            setScroll(next)
        }
        hoverAgain(at: convert(event.locationInWindow, from: nil))
        return true
    }

    /// How fast a dragged tab held near an end scrolls the strip, in points a
    /// second: toward that end, faster deeper in, at full speed at the end
    /// itself and over the "+". 0 elsewhere, and at an end already reached.
    private var dragSpeed: CGFloat {
        guard let point = dragPoint, maxScroll > 0, dock?.draggedPanel != nil else { return 0 }
        let zone = DockMetrics.dragScrollZone
        if point.x < zone, scroll > 0 {
            return -DockMetrics.dragScrollSpeed * (1 - max(0, point.x) / zone)
        }
        let fromEnd = tabsEnd - point.x
        if fromEnd < zone, scroll < maxScroll {
            return DockMetrics.dragScrollSpeed * min(1, 1 - fromEnd / zone)
        }
        return 0
    }

    /// A dragged tab is over this bar at `point` (in this view), or elsewhere
    /// (`nil`): held near an end of the strip, it scrolls the strip until it
    /// leaves, the end comes, or the drag ends.
    func dragMoved(to point: CGPoint?) {
        dragPoint = point.flatMap { inBar($0) ? $0 : nil }
        if dragSpeed == 0 {
            if case .drag? = motion { stopMotion() }
        } else if case .drag? = motion {
            return
        } else {
            run(.drag(last: now()))
        }
    }
}

/// Card A979. The scroll of each group's strip, which its dock holds for as
/// long as it lives: a group shown again (after another was maximized)
/// starts where its strip was.
@MainActor
final class DockStripMemory {
    /// What a strip was laid out for: the tab in front and its place, the group's width, the theme.
    struct Laid {
        var front: String
        var index: Int?
        var width: CGFloat
        var tokens: StyleTokens
    }

    /// Each group's scroll, and what its strip was laid out for, by the group's id.
    var kept: [String: (scroll: CGFloat, laid: Laid)] = [:]
    /// Part 22, card A2206. The id of the group that held the keyboard last (`DockGroupView.isInFront`).
    var front: String?
}

/// Drawn over the panel's view and never hit: the outline of a group apart
/// and its lit top edge (the inset items of `panelShadow`).
@MainActor
final class DockGroupEdges: NSView {
    var tokens = StyleTokens.of(Themes.all[0].id)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !tokens.flush else { return }
        let radius = tokens.panelRadius
        Depth.inner(tokens.panelShadow, of: bounds, radius: radius)
        Depth.band(of: bounds, radius: radius, inset: DockMetrics.line, color: tokens.lineColor)
    }
}

/// A menu item that runs a closure. The item keeps it alive.
@MainActor
final class DockMenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc private func runAction() {
        run()
    }

    static func item(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = DockMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(runAction), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}
