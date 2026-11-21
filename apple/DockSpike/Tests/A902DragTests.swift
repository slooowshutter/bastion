import AppKit
import Testing
import DockModel
import DockUI

// The real dock in a window that is never on the screen, driven by NSEvents
// as a person's mouse would drive it (card A902).

@MainActor @Test func a902_draggingFilesOntoTheRightEdgeOfTheChatsMakesAGroupThere() throws {
    let scene = DockScene(theme: "graphite")
    var saved: [Layout] = []
    scene.dock.onChange = { saved.append($0) }
    let chats = try scene.group(holding: "chat:tie-break")
    let chatsID = try #require(scene.dock.model.group(holding: "chat:tie-break")?.id)

    try Pointer(window: scene.window).drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock)

    let files = try #require(scene.dock.model.group(holding: "files"))
    #expect(files.tabs == ["files"])
    #expect(files.id != chatsID)
    #expect(scene.dock.model.group(holding: "changes")?.tabs == ["changes", "checks", "search"])
    // The new group sits right of the chats, in the same row, each with half the room.
    let left = try scene.group(holding: "chat:tie-break")
    let right = try scene.group(holding: "files")
    #expect(right.minX > left.maxX)
    #expect(right.minY == left.minY && right.height == left.height)
    #expect(abs(left.width - right.width) <= 1)
    #expect(abs(right.maxX - chats.maxX) <= 8)
    #expect(scene.dock.draggedPanel == nil)
    #expect(saved.last == scene.dock.model)
}

@MainActor @Test func a902_whileDraggingTheTargetShowsAndEscapeCancels() throws {
    let scene = DockScene(theme: "cursor")
    let pointer = Pointer(window: scene.window)
    let before = scene.dock.model
    let chats = try scene.group(holding: "chat:tie-break")
    let chatsID = try #require(before.group(holding: "chat:tie-break")?.id)

    try pointer.drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock, drop: false)
    #expect(scene.dock.draggedPanel == "files")
    #expect(scene.dock.dropTarget == .edge(chatsID, .right))
    let lit = try #require(scene.dock.dropTarget.flatMap(scene.dock.highlight))
    #expect(lit.maxX == chats.maxX && abs(lit.width - chats.width / 2) <= 1 && lit.height == chats.height)

    try pointer.move(to: CGPoint(x: chats.midX, y: chats.midY), in: scene.dock)
    #expect(scene.dock.dropTarget == .center(chatsID))
    try pointer.move(to: CGPoint(x: chats.midX, y: chats.maxY - 20), in: scene.dock)
    #expect(scene.dock.dropTarget == .edge(chatsID, .bottom))

    try pointer.escape()
    #expect(scene.dock.draggedPanel == nil)
    try pointer.release(at: CGPoint(x: chats.midX, y: chats.maxY - 20), in: scene.dock)
    #expect(scene.dock.model == before)
}

@MainActor @Test func a902_aTabDroppedOnATabBarGoesBeforeTheTabUnderThePointer() throws {
    let scene = DockScene(theme: "graphite")
    try Pointer(window: scene.window).drag(from: scene.tab("chat:review"), to: scene.tab("files"), in: scene.dock)
    let tools = try #require(scene.dock.model.group(holding: "changes"))
    #expect(tools.tabs == ["changes", "chat:review", "files", "checks", "search"])
    #expect(tools.active == "chat:review")
}

@MainActor @Test func a902_aDoubleClickOnATabMaximizesItsGroupAndAnotherRestores() throws {
    let scene = DockScene(theme: "graphite")
    let pointer = Pointer(window: scene.window)
    try pointer.doubleClick(at: scene.tab("chat:tie-break"), in: scene.dock)
    #expect(scene.dock.model.maximized == scene.dock.model.group(holding: "chat:tie-break")?.id)
    #expect(try scene.group(holding: "chat:tie-break") == scene.dock.rootRect)
    try pointer.doubleClick(at: scene.tab("chat:tie-break"), in: scene.dock)
    #expect(scene.dock.model.maximized == nil)
}

@MainActor @Test func a902_aSashDragResizesAndAClickOnCloseCloses() throws {
    let scene = DockScene(theme: "graphite")
    let pointer = Pointer(window: scene.window)
    let left = try scene.group(holding: "workspaces")
    let sash = CGPoint(x: left.maxX + 4, y: left.midY)
    try pointer.drag(from: sash, to: CGPoint(x: sash.x + 60, y: sash.y), in: scene.dock)
    #expect(abs(try scene.group(holding: "workspaces").width - (left.width + 60)) <= 1)

    // The close button sits at the end of the tab in front.
    let tab = try scene.tab("workspaces")
    let groupID = try #require(scene.dock.model.group(holding: "workspaces")?.id)
    let rect = try #require(scene.dock.tabRects(of: groupID).first)
    let close = CGPoint(x: rect.maxX - 10, y: tab.y)
    try pointer.press(at: close, in: scene.dock)
    try pointer.release(at: close, in: scene.dock)
    #expect(!scene.dock.model.panels.contains("workspaces"))
    #expect(scene.dock.model.groups.count == 3)
}

@MainActor @Test func a902_theCloseOfATabNotInFrontWorksOnlyOnceItShows() throws {
    let scene = DockScene(theme: "graphite")
    let pointer = Pointer(window: scene.window)
    let tools = try #require(scene.dock.model.group(holding: "files")?.id)
    let files = try #require(scene.dock.tabRects(of: tools).dropFirst().first)
    let spot = CGPoint(x: files.maxX - 12, y: files.midY)
    // Unhovered, the end of the tab is the tab: a click brings it forward.
    try pointer.press(at: spot, in: scene.dock)
    try pointer.release(at: spot, in: scene.dock)
    #expect(scene.dock.model.group(tools)?.active == "files")
    scene.dock.change { $0.activate("changes") }
    // Hovered, its close button shows there and closes it.
    let moved = try #require(scene.dock.tabRects(of: tools).dropFirst().first)
    let close = CGPoint(x: moved.maxX - 12, y: moved.midY)
    try pointer.hover(at: close, in: scene.dock)
    try pointer.press(at: close, in: scene.dock)
    try pointer.release(at: close, in: scene.dock)
    #expect(!scene.dock.model.panels.contains("files"))
}
