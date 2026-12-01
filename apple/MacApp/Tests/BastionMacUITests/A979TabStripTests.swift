import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A979: a narrow group's tabs scroll sideways under its bar, and every tab's X stays reachable. The
// dock lies in a window that is never on the screen (at the screen's origin, so a scroll event's place on the
// screen is its place in the window), driven by real NSEvents: mouse events as `A905Pointer` sends them, and
// scroll events made as the system makes them (a mouse's wheel in lines, a trackpad in pixels with its phases).
// The strip's glides and springs run on the test's own clock (`DockGroupView.now`, `tick()`).

private let shots = shotsDir

/// The owner's narrow left group (21 Nov): "Workspaces" in front and a terminal whose X hid under the "+".
@MainActor
private func ownersTabs() -> [DockPanel] {
    [
    DockPanel(id: "workspaces", title: "Workspaces", view: NSView()),
    DockPanel(id: "term:mac", title: "marclamy@Mac-14:~", monospaced: true, view: NSView()),
    ]
}

/// More tabs than the left group's 272 points hold, the terminal last.
@MainActor
private func manyTabs() -> [DockPanel] {
    [
    DockPanel(id: "workspaces", title: "Workspaces", view: NSView()),
    DockPanel(id: "changes", title: "Changes", view: NSView()),
    DockPanel(id: "files", title: "Files", view: NSView()),
    DockPanel(id: "checks", title: "Checks", view: NSView()),
    DockPanel(id: "search", title: "Search", view: NSView()),
    DockPanel(id: "term:mac", title: "marclamy@Mac-14:~", monospaced: true, view: NSView()),
    ]
}

/// A dock in `theme` with `left` in its left group (272 points wide), a chat in the middle and a tool at the right.
@MainActor
private final class A979Scene {
    let suite = "a979-\(UUID().uuidString)"
    let style: StyleModel
    let dock: DockView
    let window: NSWindow
    let pointer: A905Pointer
    /// The clock of every group's strip.
    var clock: TimeInterval = 1_000

    init(left: [DockPanel], middle: [DockPanel]? = nil, size: NSSize = NSSize(width: 1_100, height: 600), theme: String = "graphite") throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let middle = middle ?? [DockPanel(id: "chat", title: "Tie-break rule", isWork: true, view: NSView())]
        let tool = DockPanel(id: "tool", title: "Tool", view: NSView())
        let layout = DockLayout.standard(left: left.map(\.id), middle: middle.map(\.id), right: [tool.id], bottom: [])
        dock = DockView(panels: left + middle + [tool], layout: layout, style: style)
        window = host(dock, size: size)
        pointer = A905Pointer(window: window)
        try #require(window.frame.origin == .zero, "a scroll event's place on the screen is its place in the window")
        clocks()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        Theme.style = Theme.defaultStyle
    }

    /// Every group's strip on the test's clock (a group shown again is a new view).
    func clocks() {
        for case let view as DockGroupView in dock.subviews {
            view.now = { [unowned self] in self.clock }
        }
    }

    func group(holding panel: String) throws -> DockGroupView {
        let id = try #require(dock.model.group(holding: panel)?.id)
        return try #require(dock.groupView(id))
    }

    /// A point in the middle of the bar of `group`, `x` from its start.
    func bar(_ group: DockGroupView, x: CGFloat) -> CGPoint {
        CGPoint(x: x, y: (dock.tokens.tabBar / 2).rounded())
    }

    /// Lays the dock out, as the window does after a change.
    func layout() {
        dock.needsLayout = true
        dock.layoutSubtreeIfNeeded()
    }

    /// Moves the clock on by `seconds` and draws one frame of each strip that moves.
    func advance(_ seconds: TimeInterval) {
        clock += seconds
        for case let view as DockGroupView in dock.subviews { view.tick() }
    }

    /// A scroll event at `point` of `view`, sent as the window sends it: to the view under it. `lines`: a
    /// mouse's wheel (in lines), else a trackpad (in pixels). `phase` and `momentum` are the system's
    /// (`CGScrollPhase`: 1 began, 2 changed, 4 ended, 8 cancelled, 128 may begin; `CGMomentumScrollPhase`: 1 begin,
    /// 2 continue, 3 end); `time` is the event's time.
    func scroll(
        at point: CGPoint, in view: NSView, dx: Int32 = 0, dy: Int32 = 0, lines: Bool, shift: Bool = false, phase: Int64? = nil,
        momentum: Int64? = nil, time: TimeInterval = 0
    ) throws {
        let inWindow = view.convert(point, to: nil)
        let screen = try #require(NSScreen.screens.first)
        let made = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: lines ? .line : .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
        made.location = CGPoint(x: inWindow.x, y: screen.frame.height - inWindow.y)
        if shift { made.flags = .maskShift }
        if let phase { made.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase) }
        if let momentum { made.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum) }
        made.timestamp = UInt64(time * 1_000_000_000)
        let event = try #require(NSEvent(cgEvent: made))
        try #require(event.locationInWindow == inWindow)
        let hit = try #require(window.contentView?.superview?.hitTest(event.locationInWindow))
        hit.scrollWheel(with: event)
    }

    /// A trackpad's swipe with no momentum that puts the strip of `group` at `target` (between its ends).
    func swipe(_ group: DockGroupView, to target: CGFloat, time: TimeInterval) throws {
        let by = Int32((target - group.scroll).rounded())
        try scroll(at: bar(group, x: 100), in: group, dx: -by, lines: false, phase: 1, time: time)
        try scroll(at: bar(group, x: 100), in: group, lines: false, phase: 4, time: time + 0.016)
    }

    /// The window drawn into a PNG, at 2 pixels a point.
    func png() throws -> Data {
        try Snapshotter.png(of: dock, size: dock.bounds.size)
    }

    /// The color at `point` of `group`, in a PNG of the dock.
    func color(in png: Data, at point: CGPoint, of group: DockGroupView) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: group.convert(point, to: dock)))
    }
}

/// `body` with "Motion" set to `choice` (Settings, Appearance), the app's own value back right after.
@MainActor
private func withMotion<T>(_ choice: Motion.Choice, _ body: () throws -> T) throws -> T {
    let suite = "a979-motion-\(UUID().uuidString)"
    let settings = AppearanceSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    settings.motion = choice
    let app = AppearanceSettings.current
    AppearanceSettings.current = settings
    defer {
        AppearanceSettings.current = app
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
    return try body()
}

/// The strip's end: where the "+" begins, less the space before it.
@MainActor
private func stripEnd(_ group: DockGroupView) -> CGFloat {
    group.plusRect.minX - DockMetrics.plusLead
}

/// True when the tab at `index` lies wholly between the strip's ends.
@MainActor
private func whole(_ group: DockGroupView, _ index: Int) -> Bool {
    let frame = group.tabFrames[index]
    return frame.minX >= 0 && frame.maxX <= stripEnd(group)
}

// MARK: - The owner's narrow group

@MainActor @Test func a979_theOwnersNarrowGroupScrollsSidewaysAndTheTerminalsXCloses() throws {
    let scene = try A979Scene(left: ownersTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "term:mac")
        let plus = group.plusRect
        // At the start: the terminal runs under the strip's end, its X out of reach; the "+" at the end of the bar.
        let overflow = group.maxScroll
        try #require(overflow > 0, "the two tabs do not fit before the \"+\"")
        #expect(group.scroll == 0 && group.tabFrames[1].maxX > stripEnd(group))
        #expect(plus.maxX == group.bounds.width - DockMetrics.plusLead)
        #expect(group.tabRects[1].maxX == stripEnd(group), "the terminal's room is cut where the strip ends")

        // A mouse's wheel with Shift, over the bar: the strip goes to its end, and no further.
        try scene.scroll(at: scene.bar(group, x: 120), in: group, dy: -2, lines: true, shift: true)
        #expect(group.scroll == min(2 * DockMetrics.wheelLine, overflow))
        try scene.scroll(at: scene.bar(group, x: 120), in: group, dy: -20, lines: true, shift: true)
        #expect(group.scroll == overflow && whole(group, 1), "the terminal is whole at the end")
        #expect(group.plusRect == plus, "the \"+\" does not move with the strip")
        #expect(group.tabSlot(at: CGPoint(x: plus.midX, y: plus.midY)) == 2)

        // The pointer on the terminal hovers it and shows its X; a click on the X, where it is now, closes it.
        let terminal = group.tabFrames[1]
        try scene.pointer.hover(at: CGPoint(x: terminal.minX + 20, y: terminal.midY), in: group)
        let close = DockTabArt(tokens: scene.dock.tokens).closeRect(in: terminal)
        try scene.pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: group)
        #expect(scene.dock.model.group(holding: "term:mac") == nil, "the terminal's tab is closed")
        // One tab left: it fits, nothing scrolls and nothing fades.
        let alone = try scene.group(holding: "workspaces")
        #expect(alone.maxScroll == 0 && alone.scroll == 0 && alone.fades == (0, 0))
    }
}

@MainActor @Test func a979_afterAScrollTheHitTestHitsTheTabAndTheXWhereTheyAreNow() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        try #require(group.maxScroll > 3 * DockMetrics.wheelLine)
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dy: -3, lines: true)
        #expect(group.scroll == 3 * DockMetrics.wheelLine, "a wheel turned down moves the strip too")
        for (index, frame) in group.tabFrames.enumerated() {
            #expect(frame == group.tabRects[index] || group.tabRects[index].width < frame.width, "a room is its frame, cut to the strip")
        }

        // A click on a tab where it is now brings that tab to the front (it was elsewhere before the scroll).
        let index = try #require(group.tabFrames.firstIndex { $0.minX > 60 })
        let id = group.group.tabs[index]
        let before = group.tabFrames[index].offsetBy(dx: 3 * DockMetrics.wheelLine, dy: 0)
        #expect(group.tabSlot(at: CGPoint(x: before.midX, y: before.midY)) != index, "the place of the tab before the scroll is another's")
        try scene.pointer.click(at: CGPoint(x: group.tabFrames[index].midX, y: group.tabFrames[index].midY), in: group)
        #expect(group.group.active == id)

        // The X of the tab in front, where it is now, closes it.
        let front = try #require(group.group.tabs.firstIndex(of: id))
        try #require(whole(group, front))
        let close = DockTabArt(tokens: scene.dock.tokens).closeRect(in: group.tabFrames[front])
        try scene.pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: group)
        #expect(scene.dock.model.group(holding: id) == nil)

        // A tab cut at the strip's start is hit on its part that shows: 20 points of it lie before the start.
        let place = group.tabFrames[1].minX + group.scroll
        try #require(place + 20 <= group.maxScroll)
        try scene.swipe(group, to: place + 20, time: 5)
        #expect(group.tabFrames[1].minX == -20)
        #expect(group.tabSlot(at: CGPoint(x: 4, y: group.tabFrames[1].midY)) == 1)
        #expect(group.tabRects[1].minX == 0 && group.tabRects[1].maxX == group.tabFrames[1].maxX, "its room is its part that shows")
    }
}

// MARK: - The tab in front

@MainActor @Test func a979_theFrontTabScrollsIntoViewWhenItBecomesTheFront() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    let group = try scene.group(holding: "workspaces")
    try #require(group.maxScroll > 0)
    #expect(group.scroll == 0 && group.group.active == "workspaces")

    try withMotion(.less) {
        // The keyboard or a command brings the last tab forward: at once with less motion, wholly in view.
        scene.dock.change { $0.activate("term:mac") }
        let last = group.group.tabs.count - 1
        #expect(whole(group, last) && group.scroll == group.maxScroll, "the last tab sits at the end")
        // A tab in the middle: the strip moves just enough, and the tab stays clear of the fade at the end it nears.
        let index = try #require(group.group.tabs.firstIndex(of: "changes"))
        let start = group.scroll
        scene.dock.change { $0.activate("changes") }
        #expect(whole(group, index) && group.scroll < start)
        #expect(group.tabFrames[index].minX == DockMetrics.fade, "nearest edge, clear of the left fade")
    }

    try withMotion(.full) {
        // With motion, the strip glides there with the dock's ease, in `revealDuration`.
        let start = group.scroll
        scene.dock.change { $0.activate("term:mac") }
        #expect(group.scroll == start, "the glide starts where the strip is")
        scene.advance(DockMetrics.revealDuration / 2)
        let halfway = group.scroll
        #expect(halfway > start && halfway < group.maxScroll)
        #expect(halfway - start > (group.maxScroll - start) / 2, "the dock's ease: quick off the mark")
        scene.advance(DockMetrics.revealDuration / 2)
        #expect(group.scroll == group.maxScroll)
        scene.advance(0.1)
        #expect(group.scroll == group.maxScroll, "the glide is over")
    }

    try withMotion(.less) {
        // A click on the tab in front that a scroll cut brings it into view too: 30 points of it show.
        let last = group.group.tabs.count - 1
        let place = group.tabFrames[last].minX + group.scroll
        try scene.swipe(group, to: place - stripEnd(group) + 30, time: 5)
        #expect(group.tabFrames[last].minX == stripEnd(group) - 30 && !whole(group, last))
        try scene.pointer.click(at: CGPoint(x: group.tabFrames[last].minX + 10, y: group.tabFrames[last].midY), in: group)
        #expect(whole(group, last) && group.scroll == group.maxScroll)

        // A new tab ("+", or opened elsewhere into this group) comes in front, in view.
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dy: 20, lines: true)
        scene.dock.open(DockPanel(id: "notes", title: "Release notes", view: NSView()), in: group.group.id)
        let notes = try #require(group.group.tabs.firstIndex(of: "notes"))
        #expect(group.group.active == "notes" && whole(group, notes))

        // A tab dropped in from another group lands in front, in view.
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dy: 20, lines: true)
        let chat = try scene.group(holding: "chat")
        let from = chat.convert(CGPoint(x: chat.tabFrames[0].midX, y: chat.tabFrames[0].midY), to: scene.dock)
        let plus = group.convert(CGPoint(x: group.plusRect.midX, y: group.plusRect.midY), to: scene.dock)
        try scene.pointer.drag(from: from, to: plus, in: scene.dock)
        let dropped = try #require(group.group.tabs.firstIndex(of: "chat"))
        #expect(dropped == group.group.tabs.count - 1 && group.group.active == "chat" && whole(group, dropped))
    }
}

@MainActor @Test func a979_aResizeKeepsTheFrontTabInViewAndEachGroupKeepsItsScroll() throws {
    // The middle group takes the room that the window gives: many tabs there, the last in front.
    let left = [ownersTabs()[0], DockPanel(id: "term:other", title: "marclamy@Mac-14:~/Code", monospaced: true, view: NSView())]
    let scene = try A979Scene(left: left, middle: Array(manyTabs().dropFirst()), size: NSSize(width: 1_400, height: 600))
    defer { scene.finish() }
    try withMotion(.less) {
        let middle = try scene.group(holding: "term:mac")
        scene.dock.change { $0.activate("term:mac") }
        let last = middle.group.tabs.count - 1
        #expect(middle.maxScroll == 0, "wide: the tabs fit")
        // Narrower and narrower: the front tab stays whole at each width.
        for width in stride(from: 1_380, through: 1_000, by: -20) {
            scene.window.setContentSize(NSSize(width: CGFloat(width), height: 600))
            scene.layout()
            #expect(whole(middle, last), "front tab in view at \(width)")
        }
        try #require(middle.maxScroll > 0, "narrow: the tabs overflow")

        // Each group keeps its own scroll while the window lives, also through a maximized group and back.
        let left = try scene.group(holding: "workspaces")
        try scene.scroll(at: scene.bar(left, x: 60), in: left, dy: -1, lines: true)
        let kept = left.scroll
        try #require(kept > 0)
        try scene.scroll(at: scene.bar(middle, x: 60), in: middle, dy: 20, lines: true)
        #expect(middle.scroll == 0 && left.scroll == kept, "one strip moves, not the other")
        scene.dock.toggleMaximize(middle.group.id)
        #expect(scene.dock.groupView(left.group.id) == nil, "the left group is out of the window")
        scene.dock.toggleMaximize(middle.group.id)
        let again = try scene.group(holding: "workspaces")
        #expect(again !== left && again.scroll == kept, "a new view, the same scroll")
    }
}

// MARK: - The fades and the "+"

@MainActor @Test func a979_fadesShowWhereMoreTabsLieAndThePlusStaysAtTheEnd() throws {
    let many = manyTabs()
    let scene = try A979Scene(left: [many[5], many[0], many[1], many[2]])
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "term:mac")
        let tokens = scene.dock.tokens
        let frame = tokens.frame.color()
        let raised = tokens.raised.color()
        try #require(!close(raised, frame, tolerance: 6), "the tab in front stands out of the bar")
        try #require(group.maxScroll > 2 * DockMetrics.wheelLine + DockMetrics.fade)
        let plus = group.plusRect
        let y = group.tabFrames[0].midY

        // At the start: a fade on the right only.
        #expect(group.scroll == 0 && group.fades == (0, 1))
        let start = try scene.png()
        try start.write(to: shots.appendingPathComponent("a979-strip-start.png"))

        // Two lines on: the terminal in front (raised) runs under the left end, which fades it into the bar.
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dy: -2, lines: true)
        #expect(group.fades == (1, 1), "scrolled, with more beyond: both ends fade")
        try #require(group.tabFrames[0].minX < 0 && group.tabFrames[0].maxX > DockMetrics.fade + 10)
        let middle = try scene.png()
        try middle.write(to: shots.appendingPathComponent("a979-strip-middle.png"))
        // (Inside the group's outline, and above the title.)
        #expect(close(try scene.color(in: middle, at: CGPoint(x: 1.5, y: y), of: group), frame, tolerance: 6), "the left end is the bar's")
        #expect(close(try scene.color(in: middle, at: CGPoint(x: DockMetrics.fade + 6, y: y - 10), of: group), raised, tolerance: 6), "past the fade, the tab")
        #expect(close(try scene.color(in: start, at: CGPoint(x: DockMetrics.fade / 2, y: y - 10), of: group), raised, tolerance: 6), "unscrolled, no fade there")

        // At the end: a fade on the left only.
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dx: -30, lines: true)
        #expect(group.scroll == group.maxScroll && group.fades == (1, 0), "a sideways wheel moves it too")
        let end = try scene.png()
        try end.write(to: shots.appendingPathComponent("a979-strip-end.png"))

        // The "+" never moves with the strip: the same place, drawn the same, in each.
        #expect(group.plusRect == plus)
        for point in [CGPoint(x: plus.midX, y: plus.midY), CGPoint(x: plus.midX - 3, y: plus.midY), CGPoint(x: plus.midX, y: plus.midY + 3)] {
            let first = try scene.color(in: start, at: point, of: group)
            #expect(close(try scene.color(in: middle, at: point, of: group), first, tolerance: 1))
            #expect(close(try scene.color(in: end, at: point, of: group), first, tolerance: 1))
        }

        // The right end over the front tab: the user scrolls the terminal back under it.
        scene.dock.change { $0.activate("files") }
        scene.dock.change { $0.move("term:mac", to: group.group.id, at: Int.max) }
        #expect(group.scroll == group.maxScroll && whole(group, 3))
        try scene.scroll(at: scene.bar(group, x: 100), in: group, dy: 2, lines: true)
        #expect(group.fades == (1, 1))
        let right = try scene.png()
        try right.write(to: shots.appendingPathComponent("a979-strip-front-under-the-right-fade.png"))
        let end1 = stripEnd(group)
        try #require(group.tabFrames[3].minX < end1 - DockMetrics.fade - 10 && group.tabFrames[3].maxX > end1)
        #expect(close(try scene.color(in: right, at: CGPoint(x: end1 - 0.25, y: y), of: group), frame, tolerance: 6), "the right end is the bar's")
        #expect(close(try scene.color(in: right, at: CGPoint(x: end1 - DockMetrics.fade - 6, y: y - 10), of: group), raised, tolerance: 6))

        // Everything fits: no fade at all.
        for id in ["term:mac", "changes", "files"] { scene.dock.change { $0.close(id) } }
        let alone = try scene.group(holding: "workspaces")
        #expect(alone.maxScroll == 0 && alone.fades == (0, 0))
    }
}

// MARK: - The wheel and the trackpad

@MainActor @Test func a979_aWheelWithShiftASidewaysWheelAndASidewaysSwipeScrollIt() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.full) {
        let group = try scene.group(holding: "files")
        try #require(group.maxScroll > 160)
        let point = scene.bar(group, x: 120)

        // A mouse's wheel: with Shift, sideways, and down, one step a line; up goes back.
        try scene.scroll(at: point, in: group, dy: -1, lines: true, shift: true)
        #expect(group.scroll == DockMetrics.wheelLine)
        try scene.scroll(at: point, in: group, dx: -1, lines: true)
        #expect(group.scroll == 2 * DockMetrics.wheelLine)
        try scene.scroll(at: point, in: group, dy: 2, lines: true)
        #expect(group.scroll == 0)
        // Over the panel under the bar, or over the bar of a group whose tabs fit, a wheel does nothing here.
        try scene.scroll(at: CGPoint(x: 120, y: scene.dock.tokens.tabBar + 40), in: group, dy: -3, lines: true, shift: true)
        let tool = try scene.group(holding: "tool")
        try scene.scroll(at: scene.bar(tool, x: 40), in: tool, dy: -3, lines: true, shift: true)
        #expect(group.scroll == 0 && tool.scroll == 0)

        // A trackpad's sideways swipe: the strip follows the fingers point for point.
        try scene.scroll(at: point, in: group, dx: -10, lines: false, phase: 1, time: 10)
        try scene.scroll(at: point, in: group, dx: -30, lines: false, phase: 2, time: 10.016)
        #expect(group.scroll == 40)
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 10.032)
        // Its momentum, which the system sends, carries the strip on.
        try scene.scroll(at: point, in: group, dx: -16, lines: false, momentum: 1, time: 10.048)
        try scene.scroll(at: point, in: group, dx: -8, lines: false, momentum: 2, time: 10.064)
        try scene.scroll(at: point, in: group, lines: false, momentum: 3, time: 10.08)
        #expect(group.scroll == 64)

        // A swipe that goes down more than sideways is not the strip's.
        try scene.scroll(at: point, in: group, dx: -4, dy: -20, lines: false, phase: 1, time: 11)
        try scene.scroll(at: point, in: group, dx: -4, dy: -20, lines: false, phase: 2, time: 11.016)
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 11.032)
        #expect(group.scroll == 64)

        // Card A979b. A mouse with smooth scrolling (a utility's) sends points with no phase: each is a step.
        try scene.scroll(at: point, in: group, dy: -30, lines: false)
        #expect(group.scroll == 94)
        try scene.scroll(at: point, in: group, dx: 10, lines: false)
        #expect(group.scroll == 84)
        try scene.scroll(at: point, in: group, dy: 500, lines: false)
        #expect(group.scroll == 0, "to the start, and no further")
    }
}

@MainActor @Test func a979_aSwipePastAnEndStretchesAndSpringsBackAndMomentumBouncesThere() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.full) {
        let group = try scene.group(holding: "files")
        let point = scene.bar(group, x: 120)
        let end = group.maxScroll
        try #require(end > 100)

        // Pulled 120 points past the start: the strip goes less far, with resistance, and springs back when let go.
        try scene.scroll(at: point, in: group, dx: 60, lines: false, phase: 1, time: 20)
        try scene.scroll(at: point, in: group, dx: 60, lines: false, phase: 2, time: 20.016)
        let stretched = group.scroll
        #expect(stretched < -10 && stretched > -60, "stretched, not \(stretched)")
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 20.032)
        scene.advance(0.05)
        #expect(group.scroll < 0 && group.scroll > stretched, "on its way back")
        scene.advance(1)
        #expect(group.scroll == 0, "at rest at the start")
        // The momentum of a swipe let go past an end is not followed.
        try scene.scroll(at: point, in: group, dx: 30, lines: false, momentum: 1, time: 20.05)
        #expect(group.scroll == 0)

        // A flick toward the end: the momentum reaches it, bounces past and comes back.
        try scene.scroll(at: point, in: group, dx: -Int32((end - 20).rounded()), lines: false, phase: 1, time: 30)
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 30.016)
        let near = group.scroll
        #expect(near > end - 22 && near < end - 18)
        try scene.scroll(at: point, in: group, dx: -12, lines: false, momentum: 1, time: 30.032)
        #expect(group.scroll == near + 12)
        try scene.scroll(at: point, in: group, dx: -12, lines: false, momentum: 2, time: 30.048)
        #expect(group.scroll == end, "the momentum stops at the end")
        scene.advance(1 / DockMetrics.springRate)
        #expect(group.scroll > end + 4, "and bounces past it")
        try scene.scroll(at: point, in: group, dx: -12, lines: false, momentum: 2, time: 30.064)
        scene.advance(1)
        #expect(group.scroll == end, "then rests at the end")
        // However hard the flick, the bounce goes no farther than `bounce`.
        try scene.scroll(at: point, in: group, dx: 40, lines: false, phase: 1, time: 31)
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 31.016)
        try scene.scroll(at: point, in: group, dx: -400, lines: false, momentum: 1, time: 31.02)
        scene.advance(1 / DockMetrics.springRate)
        #expect(group.scroll > end + DockMetrics.bounce - 2 && group.scroll <= end + DockMetrics.bounce + 0.5, "at most `bounce` past the end")
        scene.advance(1)
        #expect(group.scroll == end)

        // Fingers that rest on the trackpad stop a glide where it is.
        scene.dock.change { $0.activate("changes") }
        scene.advance(DockMetrics.revealDuration / 3)
        let held = group.scroll
        #expect(held > 0 && held < end)
        try scene.scroll(at: point, in: group, lines: false, phase: 128, time: 40)
        scene.advance(DockMetrics.revealDuration)
        #expect(group.scroll == held)
    }
}

// MARK: - Dragging a tab near an end

@MainActor @Test func a979_aTabDraggedNearAnEndScrollsTheStripAndItsMarkerStaysInIt() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.full) {
        let group = try scene.group(holding: "files")
        let chat = try scene.group(holding: "chat")
        try #require(group.scroll == 0 && group.maxScroll > 60)
        @MainActor func inDock(_ point: CGPoint) -> CGPoint { group.convert(point, to: scene.dock) }
        let groupRect = group.convert(group.bounds, to: scene.dock)
        @MainActor func markerStaysInTheBar() throws {
            let target = try #require(scene.dock.dropTarget)
            let marker = try #require(scene.dock.highlight(for: target))
            #expect(marker.minX >= groupRect.minX && marker.maxX <= groupRect.maxX, "the marker \(marker) stays in \(groupRect)")
        }

        // The chat's tab, held over the strip's end, a few points before the "+".
        let from = chat.convert(CGPoint(x: chat.tabFrames[0].midX, y: chat.tabFrames[0].midY), to: scene.dock)
        let near = inDock(scene.bar(group, x: stripEnd(group) - 4))
        try scene.pointer.drag(from: from, to: near, in: scene.dock, drop: false)
        let before = scene.dock.dropTarget
        #expect(group.scroll == 0, "it waits for the clock")
        scene.advance(0.1)
        let speed = DockMetrics.dragScrollSpeed * (1 - 4 / DockMetrics.dragScrollZone)
        #expect(abs(group.scroll - speed * 0.1) <= 1, "\(group.scroll) at \(speed) a second")
        scene.advance(0.1)
        #expect(scene.dock.dropTarget != before, "the target follows the tabs that pass under the pointer")
        try markerStaysInTheBar()
        // To the end, and no further.
        scene.advance(2)
        #expect(group.scroll == group.maxScroll)

        // In the middle of the strip it stops; near the start it goes back.
        try scene.pointer.move(to: inDock(scene.bar(group, x: 120)), in: scene.dock)
        let stopped = group.scroll
        scene.advance(0.2)
        #expect(group.scroll == stopped)
        try scene.pointer.move(to: inDock(scene.bar(group, x: 2)), in: scene.dock)
        scene.advance(0.1)
        #expect(group.scroll < stopped)
        try markerStaysInTheBar()

        // Let go: the tab lands where the marker was, in front and wholly in view; the strip stops.
        guard case .tabs(let id, let index)? = scene.dock.dropTarget else {
            Issue.record("a slot in the bar")
            return
        }
        #expect(id == group.group.id)
        try scene.pointer.release(at: inDock(scene.bar(group, x: 2)), in: scene.dock)
        #expect(group.group.tabs.firstIndex(of: "chat") == index && group.group.active == "chat")
        scene.advance(DockMetrics.revealDuration)
        let landed = try #require(group.group.tabs.firstIndex(of: "chat"))
        #expect(whole(group, landed))
        let rest = group.scroll
        scene.advance(0.5)
        #expect(group.scroll == rest)
    }
}

@MainActor @Test func a979_escapeEndsTheDragAndItsScroll() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.full) {
        let group = try scene.group(holding: "files")
        let chat = try scene.group(holding: "chat")
        let from = chat.convert(CGPoint(x: chat.tabFrames[0].midX, y: chat.tabFrames[0].midY), to: scene.dock)
        let plus = group.convert(CGPoint(x: group.plusRect.midX, y: group.plusRect.midY), to: scene.dock)
        try scene.pointer.drag(from: from, to: plus, in: scene.dock, drop: false)
        scene.advance(0.05)
        let moved = group.scroll
        #expect(moved > 0, "over the \"+\", at full speed")
        try scene.pointer.escape()
        #expect(scene.dock.draggedPanel == nil)
        scene.advance(0.5)
        #expect(group.scroll == moved && scene.dock.model.group(holding: "chat")?.id == chat.group.id)
    }
}

// MARK: - What sits on a tab

@MainActor @Test func a979_theRenameFieldAndTheTurningArcFollowTheStrip() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        scene.dock.renameText = { $0 == "search" ? "Search" : nil }
        let index = try #require(group.group.tabs.firstIndex(of: "search"))
        try #require(!whole(group, index), "the tab runs under the strip's end")

        // "Rename…" from its menu: the tab comes wholly into view, and the field lies over it.
        let menu = try #require(group.tabMenu(for: "search"))
        #expect(menu.items.first?.identifier == DockTabMenuID.rename)
        menu.performActionForItem(at: 0)
        let field = try #require(scene.dock.renameField)
        #expect(whole(group, index))
        #expect(field.superview === group && field.frame.minX == group.tabFrames[index].minX)
        // The strip moves under it: the field goes with its tab.
        try scene.scroll(at: scene.bar(group, x: 60), in: group, dy: 1, lines: true)
        #expect(field.frame.minX == group.tabFrames[index].minX)
        scene.dock.endRename(commit: false)

        // An agent at work: its arc turns over its tab where the tab shows clear of the fades, and not elsewhere.
        @MainActor func arcs() -> [NSView] {
            group.viewWillDraw()
            return group.subviews.filter { $0 is DockTabSpinner && !$0.isHidden }
        }
        scene.dock.setMark(.working, of: "workspaces")
        try scene.scroll(at: scene.bar(group, x: 60), in: group, dy: 20, lines: true)
        try #require(group.scroll == 0 && whole(group, 0))
        let arc = try #require(arcs().first)
        #expect(arcs().count == 1 && group.tabFrames[0].contains(CGPoint(x: arc.frame.midX, y: arc.frame.midY)))
        // On until the arc lies under the left fade: the tab draws it still there.
        try scene.swipe(group, to: arc.frame.minX - 10, time: 7)
        #expect(group.fades.left > 0 && arcs().isEmpty, "under the left end's fade")
        try scene.scroll(at: scene.bar(group, x: 60), in: group, dy: -20, lines: true)
        #expect(group.tabFrames[0].maxX < 0 && arcs().isEmpty, "scrolled out of the strip")
    }
}

// MARK: - Card A979b

/// The bar as the dock drew it before card A979 (`DockGroupView` at d4f0d76e): the tabs laid out from the start, the
/// "+" after them or pinned at the end, and a fade where a tab runs under it. With its group's outline over it.
@MainActor
private final class A979BarBefore: NSView {
    let tokens: StyleTokens
    let panels: [DockPanel]
    let active: String

    init(size: CGSize, tokens: StyleTokens, panels: [DockPanel], active: String) {
        self.tokens = tokens
        self.panels = panels
        self.active = active
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = tokens.panelRadius
        let edges = DockGroupEdges()
        edges.frame = bounds
        edges.tokens = tokens
        addSubview(edges)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let art = DockTabArt(tokens: tokens)
        let spec = tokens.spec
        let block = tokens.tabBlock
        let height = tokens.tabBar - DockMetrics.line - block * 2
        var x = block
        let rects = panels.map { panel in
            x += spec.tabMarginInline
            let rect = CGRect(x: x, y: block, width: art.width(of: panel, front: panel.id == active), height: height)
            x = rect.maxX + spec.tabMarginInline
            return rect
        }
        let side = DockMetrics.plusButton
        let plus = CGRect(
            x: min(x + DockMetrics.plusLead, bounds.width - side - DockMetrics.plusLead), y: ((tokens.tabBar - DockMetrics.line - side) / 2).rounded(),
            width: side, height: side)
        let tabsEnd = plus.minX - DockMetrics.plusLead
        let surface = (panels.first { $0.id == active }?.isWork == true ? tokens.work : tokens.frame).color()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: tokens.panelRadius, yRadius: tokens.panelRadius).addClip()
        surface.setFill()
        bounds.fill()
        tokens.frame.color().setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: tokens.tabBar).fill()
        if tokens.tabLine {
            tokens.lineColor.setFill()
            CGRect(x: 0, y: tokens.tabBar - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
        }
        NSGraphicsContext.saveGraphicsState()
        CGRect(x: 0, y: 0, width: tabsEnd, height: tokens.tabBar).clip()
        for (panel, rect) in zip(panels, rects) where rect.minX < tabsEnd {
            let front = panel.id == active
            art.draw(panel, in: rect, front: front, hover: false, close: front, closeHover: false, surface: surface)
        }
        if let last = rects.last, last.maxX > tabsEnd {
            let frame = tokens.frame.color()
            NSGradient(starting: frame.withAlphaComponent(0), ending: frame)?
                .draw(in: CGRect(x: tabsEnd - DockMetrics.fade, y: 0, width: DockMetrics.fade, height: tokens.tabBar - DockMetrics.line), angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()
        DockGlyph.plus.draw(in: plus, size: DockMetrics.plusGlyph, color: tokens.soft.color())
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The pixels of the bar of `group` that differ from the bar as drawn before card A979, out of those compared (the
/// bar's opaque pixels, 2 a point). A pixel differs by more than 1 in a channel (0 to 255).
@MainActor
private func a979DiffersFromBefore(_ scene: A979Scene, _ group: DockGroupView, panels: [DockPanel]) throws -> (differ: Int, compared: Int) {
    let tokens = scene.dock.tokens
    let before = A979BarBefore(size: group.bounds.size, tokens: tokens, panels: panels, active: group.group.active)
    let now = try #require(NSBitmapImageRep(data: try scene.png()))
    let then = try #require(NSBitmapImageRep(data: try Snapshotter.png(of: before, size: before.bounds.size)))
    let origin = group.convert(CGPoint.zero, to: scene.dock)
    try #require(origin.x == origin.x.rounded() && origin.y == origin.y.rounded(), "the group lies on whole points")
    var differ = 0
    var compared = 0
    var a = [Int](repeating: 0, count: 4)
    var b = [Int](repeating: 0, count: 4)
    for y in 0..<Int(tokens.tabBar * 2) {
        for x in 0..<Int(group.bounds.width * 2) {
            then.getPixel(&b, atX: x, y: y)
            // Past the group's round corners there is nothing before: the window shows there.
            guard b[3] == 255 else { continue }
            now.getPixel(&a, atX: Int(origin.x) * 2 + x, y: Int(origin.y) * 2 + y)
            compared += 1
            if zip(a.prefix(3), b.prefix(3)).contains(where: { abs($0 - $1) > 1 }) { differ += 1 }
        }
    }
    return (differ, compared)
}

@MainActor @Test func a979_tabsThatFitAreDrawnAsBeforeCardA979AndSoIsTheBandOfTheLastMargin() throws {
    for theme in ["graphite", "ember"] {
        let left = [DockPanel(id: "workspaces", title: "Workspaces", view: NSView()), DockPanel(id: "files", title: "Files", view: NSView())]
        let scene = try A979Scene(left: left, theme: theme)
        defer { scene.finish() }
        try withMotion(.less) {
            let group = try scene.group(holding: "files")
            #expect(group.maxScroll == 0 && group.scroll == 0 && group.fades == (0, 0))
            var result = try a979DiffersFromBefore(scene, group, panels: left)
            #expect(result.compared > 10_000 && result.differ == 0, "\(theme), few tabs: \(result.differ) of \(result.compared) pixels differ")

            // The group just narrow enough that only the last tab's own margin runs under the "+" (a shape with no
            // margin: just wide enough): nothing scrolls, nothing fades, drawn as before.
            let margin = scene.dock.tokens.spec.tabMarginInline
            let end = group.plusRect.minX - DockMetrics.plusLead
            let width = end + DockMetrics.plusButton + 2 * DockMetrics.plusLead - margin
            scene.dock.change { $0.resize(at: [], sash: 0, by: width - group.bounds.width, minimum: DockLayout.minimumGroup) }
            try #require(abs(group.bounds.width - width) < 0.01)
            #expect(group.maxScroll == 0 && group.scroll == 0 && group.fades == (0, 0), "\(theme): the band of the last margin")
            result = try a979DiffersFromBefore(scene, group, panels: left)
            #expect(result.differ == 0, "\(theme), band: \(result.differ) of \(result.compared) pixels differ")
            // One point narrower than the band: the tabs overflow, and scroll.
            scene.dock.change { $0.resize(at: [], sash: 0, by: -1 - margin, minimum: DockLayout.minimumGroup) }
            #expect(group.maxScroll > 0 && group.fades.right > 0, "\(theme): past the band")
        }
    }
}

@MainActor @Test func a979_aDoubleClickOnACutTabMaximizesTheGroupAndNeverClosesTheTab() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        let index = try #require(group.group.tabs.firstIndex(of: "search"))
        // 60 points of "Search" show before the strip's end.
        let place = group.tabFrames[index].minX + group.scroll
        try scene.swipe(group, to: place - stripEnd(group) + 60, time: 5)
        try #require(group.tabFrames[index].minX == stripEnd(group) - 60)
        let point = CGPoint(x: stripEnd(group) - 42, y: group.tabFrames[index].midY)

        // The first click brings it to the front, whole: its X comes under the pointer.
        try scene.pointer.click(at: point, in: group)
        #expect(group.group.active == "search" && whole(group, index))
        try #require(DockTabArt(tokens: scene.dock.tokens).closeRect(in: group.tabFrames[index]).contains(point), "the X is under the pointer now")
        // The second click of the double click maximizes the group; the tab stays.
        try scene.pointer.press(at: point, in: group, clicks: 2)
        try scene.pointer.release(at: point, in: group, clicks: 2)
        #expect(scene.dock.model.group(holding: "search") != nil, "the tab is not closed")
        #expect(scene.dock.model.maximized == group.group.id)

        // A single click on that X still closes the tab.
        scene.dock.toggleMaximize(group.group.id)
        let again = try scene.group(holding: "search")
        let close = DockTabArt(tokens: scene.dock.tokens).closeRect(in: again.tabFrames[try #require(again.group.tabs.firstIndex(of: "search"))])
        try scene.pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: again)
        #expect(scene.dock.model.group(holding: "search") == nil)
    }
}

@MainActor @Test func a979_aFrontTabWiderThanTheStripKeepsItsXClearOfTheFades() throws {
    let wide = DockPanel(id: "term:wide", title: "marclamy@Mac-14:~/Documents/Code/bastion", monospaced: true, view: NSView())
    let left = [DockPanel(id: "workspaces", title: "Workspaces", view: NSView()), wide] + manyTabs().dropFirst().dropLast()
    let scene = try A979Scene(left: left)
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "term:wide")
        let art = DockTabArt(tokens: scene.dock.tokens)
        // The smallest group, then wider ones: the tab in front is wider than the strip in each, with tabs after it.
        for width in [DockLayout.minimumGroup, 140, 200, DockLayout.leftWidth] {
            scene.dock.change { $0.resize(at: [], sash: 0, by: width - group.bounds.width, minimum: DockLayout.minimumGroup) }
            try #require(abs(group.bounds.width - width) < 0.01)
            scene.dock.change { $0.activate("workspaces") }
            scene.dock.change { $0.activate("term:wide") }
            let index = try #require(group.group.tabs.firstIndex(of: "term:wide"))
            let end = stripEnd(group)
            try #require(group.tabFrames[index].width > end && index < group.group.tabs.count - 1, "wider than the strip, with tabs after it")
            let fades = group.fades
            #expect(fades.right == 1, "\(width): more tabs lie past the \"+\"")
            let close = art.closeRect(in: group.tabFrames[index])
            let start = fades.left > 0 ? group.fadeWidth : 0
            #expect(close.minX >= start && close.maxX <= end - group.fadeWidth, "\(width): the X \(close) is clear of both fades in 0...\(end)")
            #expect(group.fadeWidth > 0, "\(width): the ends still fade")
            // The pointer on that X closes nothing but its tab: it is the X of the tab in front.
            #expect(group.tabSlot(at: CGPoint(x: close.midX, y: close.midY)) == index)
        }
    }
}

@MainActor @Test func a979_theRenameFieldStaysOverItsScrolledTabThroughALayout() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        scene.dock.renameText = { $0 == "checks" ? "Checks" : nil }
        let index = try #require(group.group.tabs.firstIndex(of: "checks"))
        let menu = try #require(group.tabMenu(for: "checks"))
        menu.performActionForItem(at: 0)
        let field = try #require(scene.dock.renameField)
        // The strip moves on until 20 points of the tab lie before its start: the field goes with the whole tab.
        let place = group.tabFrames[index].minX + group.scroll
        try #require(place + 20 <= group.maxScroll)
        try scene.swipe(group, to: place + 20, time: 5)
        let placed = field.frame
        #expect(placed.minX == -20 && placed == group.renameRect(index))
        // The dock lays out again (as on any change): the field stays where it is.
        scene.layout()
        #expect(field.frame == placed)
        // A tab before it grows (a mark): the tab moves in the strip, and its field with it.
        scene.dock.setMark(.unread, of: "workspaces")
        scene.layout()
        #expect(group.tabFrames[index].minX > -20 && field.frame == group.renameRect(index))
        scene.dock.endRename(commit: false)
    }
}

@MainActor @Test func a979_aTabsMenuAfterAScrollIsTheMenuOfTheTabNowUnderThePointer() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        scene.dock.renameText = { $0 == "checks" ? "Checks" : nil }
        func rightClick(at point: CGPoint) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: .rightMouseDown, location: group.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let point = scene.bar(group, x: 100)
        #expect(group.menu(for: try rightClick(at: point)) == nil, "\"Workspaces\" is there, which has no menu")
        let index = try #require(group.group.tabs.firstIndex(of: "checks"))
        let place = group.tabFrames[index].midX + group.scroll
        try scene.swipe(group, to: place - 100, time: 5)
        #expect(group.tabSlot(at: point) == index)
        #expect(group.menu(for: try rightClick(at: point))?.items.first?.identifier == DockTabMenuID.rename, "the menu of \"Checks\", there now")
    }
}

@MainActor @Test func a979_aCutTabsMarkIsReadFromItsWholeRoomNotItsVisiblePart() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.less) {
        let group = try scene.group(holding: "files")
        scene.dock.setMark(.working, of: "changes")
        let index = try #require(group.group.tabs.firstIndex(of: "changes"))
        let panel = try #require(scene.dock.panel("changes"))
        // "Changes" cut by 20 points at the strip's start; its arc still shows, clear of the fade.
        let place = group.tabFrames[index].minX + group.scroll
        try scene.swipe(group, to: place + 20, time: 5)
        try #require(group.tabFrames[index].minX == -20)
        group.viewWillDraw()
        let arc = try #require(group.subviews.first { $0 is DockTabSpinner && !$0.isHidden })
        let art = DockTabArt(tokens: scene.dock.tokens)
        // The arc lies where the art places the mark in the tab's whole room; the visible part would put it 20 points off
        // (what A925's helper read before card A979b).
        #expect(arc.frame == art.markRect(of: panel, in: group.tabFrames[index]))
        let fromVisible = try #require(art.markRect(of: panel, in: group.tabRects[index]))
        #expect(fromVisible.minX - arc.frame.minX == 20)
    }
}

@MainActor @Test func a979_noFrameTimerIsLeftAfterAGlideASpringOrAGroupThatLeavesTheWindow() throws {
    let scene = try A979Scene(left: manyTabs())
    defer { scene.finish() }
    try withMotion(.full) {
        let group = try scene.group(holding: "files")
        // Timers of other tests may run: this test counts its own.
        let base = FrameTimer.running
        scene.dock.change { $0.activate("term:mac") }
        #expect(FrameTimer.running == base + 1, "the glide's")
        scene.advance(DockMetrics.revealDuration + 0.01)
        #expect(FrameTimer.running == base, "the glide ended")

        // A swipe let go past the end: the spring's, until it rests.
        let point = scene.bar(group, x: 100)
        try scene.scroll(at: point, in: group, dx: -80, lines: false, phase: 1, time: 50)
        try scene.scroll(at: point, in: group, lines: false, phase: 4, time: 50.016)
        #expect(group.scroll > group.maxScroll && FrameTimer.running == base + 1, "the spring's")
        scene.advance(1)
        #expect(group.scroll == group.maxScroll && FrameTimer.running == base, "the spring ended")

        // A glide under way when its group leaves the window (another is maximized): its timer stops with it.
        scene.dock.change { $0.activate("workspaces") }
        #expect(FrameTimer.running == base + 1)
        let chat = try #require(scene.dock.model.group(holding: "chat")?.id)
        scene.dock.toggleMaximize(chat)
        #expect(group.window == nil && FrameTimer.running == base, "out of the window, nothing moves")
    }
}
