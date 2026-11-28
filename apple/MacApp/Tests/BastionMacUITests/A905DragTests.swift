import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A905: the dock window, in a window that is never on the
// screen, driven by NSEvents as a person's mouse would drive it. Ported from
// the spike's `apple/DockSpike/Tests/A902DragTests.swift`.

/// The dock window of the fixture (or of `panels`) in a theme, with a style
/// model on defaults of its own. `finish()` removes them.
@MainActor
final class A905Scene {
    struct Failed: Error, CustomStringConvertible {
        let description: String
    }

    let suite = "a905-\(UUID().uuidString)"
    let style: StyleModel
    let controller: DockWindowController
    let window: NSWindow
    let root: NSView
    var dock: DockView { controller.dock }

    init(theme: String, panels: [DockPanel]? = nil, layout: DockLayout? = nil) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let panels, let layout {
            controller = DockWindowController(title: "Sample", branch: "sample", workspaceID: "w-sample", panels: panels, layout: layout, style: style)
        } else {
            controller = try Fixture.dockWindow(style: style)
        }
        window = try #require(controller.window)
        root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        // Card A920: design 15's colors back at once. The window would give
        // them back when it goes, but AppKit may keep it a moment longer,
        // and the next test (one of design 15's values) may start before.
        Theme.style = Theme.defaultStyle
    }

    /// The middle of the tab of `panel`, in the dock.
    func tab(_ panel: String) throws -> CGPoint {
        let rect = try tabRect(panel)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func tabRect(_ panel: String) throws -> CGRect {
        guard let group = dock.model.group(holding: panel), let index = group.tabs.firstIndex(of: panel) else { throw Failed(description: "\(panel) is not open") }
        let rects = dock.tabRects(of: group.id)
        guard rects.indices.contains(index) else { throw Failed(description: "\(panel) has no tab") }
        return rects[index]
    }

    /// The room of the group that holds `panel`, in the dock.
    func group(holding panel: String) throws -> CGRect {
        guard let id = dock.model.group(holding: panel)?.id, let rect = dock.placement.rect(of: id) else { throw Failed(description: "\(panel) is not shown") }
        return rect
    }

    func groupID(holding panel: String) throws -> String {
        try #require(dock.model.group(holding: panel)?.id)
    }

    /// The window drawn into a PNG, as `BastionApp --screenshot` draws it.
    func png() throws -> Data {
        try Snapshotter.png(of: root, size: root.bounds.size)
    }

    /// The color of the pixel at `point` of the dock, in a PNG of the window.
    func color(in png: Data, atDock point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: dock.convert(point, to: root)))
    }
}

/// Sends real mouse and key events to the views of a window as the window
/// would, with no screen and no real pointer: a press goes to the view under
/// it, and the drags and the release to that same view.
@MainActor
final class A905Pointer {
    private let window: NSWindow
    private var pressed: NSView?

    init(window: NSWindow) {
        self.window = window
    }

    private func event(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, clicks: Int) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1))
    }

    /// The pointer moves over `point` with no button down.
    func hover(at point: CGPoint, in view: NSView) throws {
        let moved = try event(.mouseMoved, at: point, in: view, clicks: 0)
        window.contentView?.superview?.hitTest(moved.locationInWindow)?.mouseMoved(with: moved)
    }

    /// `point` is in the coordinates of `view`, here and below.
    func press(at point: CGPoint, in view: NSView, clicks: Int = 1) throws {
        let down = try event(.leftMouseDown, at: point, in: view, clicks: clicks)
        let hit = try #require(window.contentView?.superview?.hitTest(down.locationInWindow))
        pressed = hit
        hit.mouseDown(with: down)
    }

    func move(to point: CGPoint, in view: NSView) throws {
        pressed?.mouseDragged(with: try event(.leftMouseDragged, at: point, in: view, clicks: 1))
    }

    func release(at point: CGPoint, in view: NSView, clicks: Int = 1) throws {
        pressed?.mouseUp(with: try event(.leftMouseUp, at: point, in: view, clicks: clicks))
        pressed = nil
    }

    func click(at point: CGPoint, in view: NSView) throws {
        try press(at: point, in: view)
        try release(at: point, in: view)
    }

    /// Presses at `from`, moves to `to` in `steps` drags, and releases there
    /// unless `drop` is false.
    func drag(from: CGPoint, to: CGPoint, in view: NSView, steps: Int = 8, drop: Bool = true) throws {
        try press(at: from, in: view)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            try move(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), in: view)
        }
        if drop { try release(at: to, in: view) }
    }

    func doubleClick(at point: CGPoint, in view: NSView) throws {
        try click(at: point, in: view)
        try press(at: point, in: view, clicks: 2)
        try release(at: point, in: view, clicks: 2)
    }

    /// The Escape key, sent to the first responder.
    func escape() throws {
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.firstResponder?.keyDown(with: key)
    }
}

private let firstChat = "chat:chat-tie-rule"
private let secondChat = "chat:chat-review"

@MainActor @Test func a905_draggingFilesOntoTheRightEdgeOfTheChatsMakesAGroupThere() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    var saved: [DockLayout] = []
    scene.dock.onChange = { saved.append($0) }
    let chats = try scene.group(holding: firstChat)
    let chatsID = try scene.groupID(holding: firstChat)

    try A905Pointer(window: scene.window).drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock)

    let files = try #require(scene.dock.model.group(holding: "files"))
    #expect(files.tabs == ["files"])
    #expect(files.id != chatsID)
    #expect(scene.dock.model.group(holding: "changes")?.tabs == ["changes", "checks", "search"])
    // The new group sits right of the chats, in the same row, each with half the room.
    let left = try scene.group(holding: firstChat)
    let right = try scene.group(holding: "files")
    #expect(right.minX > left.maxX)
    #expect(right.minY == left.minY && right.height == left.height)
    #expect(abs(left.width - right.width) <= 1)
    #expect(abs(right.maxX - chats.maxX) <= 1)
    #expect(scene.dock.draggedPanel == nil)
    #expect(saved.last == scene.dock.model)
}

@MainActor @Test func a905_whileDraggingTheTargetShowsAndEscapeCancels() throws {
    let scene = try A905Scene(theme: "cursor")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let before = scene.dock.model
    let chats = try scene.group(holding: firstChat)
    let chatsID = try scene.groupID(holding: firstChat)

    try pointer.drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock, drop: false)
    #expect(scene.dock.draggedPanel == "files")
    #expect(scene.dock.dropTarget == .edge(chatsID, .right))
    let lit = try #require(scene.dock.dropTarget.flatMap(scene.dock.highlight))
    #expect(lit.maxX == chats.maxX && abs(lit.width - chats.width / 2) <= 1 && lit.height == chats.height)

    try pointer.move(to: CGPoint(x: chats.midX, y: chats.midY), in: scene.dock)
    #expect(scene.dock.dropTarget == .center(chatsID))
    try pointer.move(to: CGPoint(x: chats.midX, y: chats.maxY - 40), in: scene.dock)
    #expect(scene.dock.dropTarget == .edge(chatsID, .bottom))

    try pointer.escape()
    #expect(scene.dock.draggedPanel == nil)
    try pointer.release(at: CGPoint(x: chats.midX, y: chats.maxY - 40), in: scene.dock)
    #expect(scene.dock.model == before)
}

@MainActor @Test func a905_aTabDroppedOnATabBarGoesBeforeTheTabUnderThePointer() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    try A905Pointer(window: scene.window).drag(from: scene.tab(secondChat), to: scene.tab("files"), in: scene.dock)
    let tools = try #require(scene.dock.model.group(holding: "changes"))
    #expect(tools.tabs == ["changes", secondChat, "files", "checks", "search"])
    #expect(tools.active == secondChat)
}

@MainActor @Test func a905_aDoubleClickOnATabMaximizesItsGroupAndAnotherRestores() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    try pointer.doubleClick(at: scene.tab(firstChat), in: scene.dock)
    #expect(scene.dock.model.maximized == scene.dock.model.group(holding: firstChat)?.id)
    #expect(try scene.group(holding: firstChat) == scene.dock.rootRect)
    // The other groups are not shown, and their panels' views are out of the window.
    #expect(scene.dock.placement.groups.count == 1)
    #expect(scene.dock.panel("changes")?.view.window == nil)
    try pointer.doubleClick(at: scene.tab(firstChat), in: scene.dock)
    #expect(scene.dock.model.maximized == nil)
    #expect(scene.dock.panel("changes")?.view.window === scene.window)
}

@MainActor @Test func a905_aSashDragResizesAndAClickOnCloseCloses() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let left = try scene.group(holding: "workspaces")
    let sash = CGPoint(x: left.maxX + 4, y: left.midY)
    try pointer.drag(from: sash, to: CGPoint(x: sash.x + 60, y: sash.y), in: scene.dock)
    #expect(abs(try scene.group(holding: "workspaces").width - (left.width + 60)) <= 1)

    // The close button sits at the end of the tab in front.
    let rect = try scene.tabRect("workspaces")
    let close = CGPoint(x: rect.maxX - 10, y: rect.midY)
    try pointer.click(at: close, in: scene.dock)
    #expect(!scene.dock.model.panels.contains("workspaces"))
    #expect(scene.dock.model.groups.count == 3)
    #expect(scene.dock.closedPanels.map(\.id) == ["workspaces"])
}

@MainActor @Test func a905_theCloseOfATabNotInFrontWorksOnlyOnceItShows() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let tools = try scene.groupID(holding: "files")
    let files = try scene.tabRect("files")
    let spot = CGPoint(x: files.maxX - 12, y: files.midY)
    // Unhovered, the end of the tab is the tab: a click brings it forward.
    try pointer.click(at: spot, in: scene.dock)
    #expect(scene.dock.model.group(tools)?.active == "files")
    scene.dock.change { $0.activate("changes") }
    // Hovered, its close button shows there and closes it.
    let moved = try scene.tabRect("files")
    let close = CGPoint(x: moved.maxX - 12, y: moved.midY)
    try pointer.hover(at: close, in: scene.dock)
    try pointer.click(at: close, in: scene.dock)
    #expect(!scene.dock.model.panels.contains("files"))
}

@MainActor @Test(arguments: DockEdge.allCases)
func a905_aDropOnAnEdgeOfTheWholeDockMakesAGroupAlongThatWholeEdge(_ edge: DockEdge) throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let root = scene.dock.rootRect
    let chats = try scene.group(holding: firstChat)
    // Ten points inside the band of each edge; on top, past the tabs and
    // the "+" of the chats' bar, which take a drop into the bar.
    let point =
        switch edge {
        case .left: CGPoint(x: root.minX + 10, y: root.midY)
        case .right: CGPoint(x: root.maxX - 10, y: root.midY)
        case .top: CGPoint(x: chats.maxX - 40, y: root.minY + 10)
        case .bottom: CGPoint(x: root.midX, y: root.maxY - 10)
        }

    try pointer.drag(from: scene.tab("files"), to: point, in: scene.dock, drop: false)
    #expect(scene.dock.dropTarget == .dockEdge(edge))
    let lit = try #require(scene.dock.dropTarget.flatMap(scene.dock.highlight))
    try pointer.release(at: point, in: scene.dock)

    let group = try #require(scene.dock.model.group(holding: "files"))
    #expect(group.tabs == ["files"])
    let rect = try scene.group(holding: "files")
    // The band along that edge lit, on the side of the new group.
    #expect(rect.contains(lit))
    #expect(min(lit.width, lit.height) == DockMetrics.dockEdgeBand)
    #expect(max(lit.width, lit.height) == (edge.axis == .row ? root.height : root.width))
    switch edge {
    case .left, .right:
        #expect(abs((edge == .left ? rect.minX - root.minX : root.maxX - rect.maxX)) <= 1)
        #expect(rect.minY == root.minY && rect.height == root.height)
        #expect(abs(rect.width - DockLayout.dockEdgeWidth) <= 1)
    case .top, .bottom:
        #expect(abs((edge == .top ? rect.minY - root.minY : root.maxY - rect.maxY)) <= 1)
        #expect(rect.minX == root.minX && rect.width == root.width)
        #expect(abs(rect.height - DockLayout.dockEdgeHeight) <= 1)
    }
}

@MainActor @Test func a905_overTheTabsTheBarWinsOverTheBandOfTheDocksEdge() throws {
    let scene = try A905Scene(theme: "cursor")
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let chatsID = try scene.groupID(holding: firstChat)
    // The first tab of the chats lies in the band of the top edge.
    try pointer.drag(from: scene.tab("files"), to: scene.tab(firstChat), in: scene.dock, drop: false)
    #expect(scene.dock.dropTarget == .tabs(group: chatsID, index: 0))
    try pointer.escape()
}
