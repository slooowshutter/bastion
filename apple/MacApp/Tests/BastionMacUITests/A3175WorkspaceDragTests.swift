import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private final class A3175Sidebar {
    let view = SidebarView()
    let window: NSWindow
    let pointer: A905Pointer
    var work = WorkState()
    var moves: [BNCommand.OneOf_Body] = []
    var actions: [WorkspaceListAction] = []

    init() {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 680), styleMask: .titled, backing: .buffered, defer: false)
        pointer = A905Pointer(window: window)
        window.contentView = view
        work.workspaceGroups = ["UI", "Voice", "Core"].map { id in
            .with {
                $0.groupID = id
                $0.name = id
            }
        }
        work.workspaces = [("one", "UI"), ("two", "Core"), ("done", "Core"), ("old", "Core")].map { id, group in
            .with {
                $0.workspaceID = id
                $0.projectID = "project"
                $0.groupID = group
                $0.state = id == "old" ? .archived : .ready
            }
        }
        let rows = ["one", "two", "done"].map { WorkspaceRow(id: $0, name: $0, branch: "main", status: .ready, detail: "", portBase: 0) }
        view.hostID = "first"
        view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
        view.sections = [
            OrganizationSection(
                id: "org", name: "Org",
                projects: [
                    ProjectSection(id: "project", name: "App", isGit: true, rows: rows)
                ])
        ]
        view.progress["done"] = .with { $0.stage = .merged }
        view.archived = [ArchivedRow(id: "old", name: "Old", date: "", state: .archived)]
        view.byOwner = true
        view.onOwnerChange = { [weak self] _, command in self?.moves.append(command) }
        view.onAction = { [weak self] action in self?.actions.append(action) }
        view.layoutSubtreeIfNeeded()
    }

    func point(_ key: String) throws -> CGPoint {
        view.layoutSubtreeIfNeeded()
        let block = try #require(view.block(key))
        return block.convert(CGPoint(x: block.bounds.midX, y: block.bounds.midY), to: view)
    }

    func start() throws {
        let source = try point("r:one")
        try pointer.press(at: source, in: view)
        try pointer.move(to: point("owner:Voice"), in: view)
        try #require(view.workspacePress?.dragging == true)
    }

    func release(_ key: String) throws {
        try pointer.release(at: point(key), in: view)
        view.layoutSubtreeIfNeeded()
    }

    func canPress(_ id: String) throws -> Bool {
        let location = try point("r:" + id)
        let row = try #require(view.block("r:" + id) as? SidebarWorkspaceRow)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: view.convert(location, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        defer { view.cancelWorkspacePress() }
        return view.beginWorkspacePress(row, event: event)
    }
}

@MainActor @Test
func a3175_liveUpdatesKeepTheOriginalRowUntilItsRelease() throws {
    let scene = A3175Sidebar()
    let view = scene.view
    try #require(try scene.canPress("one"))
    let row = try #require(view.block("r:one"))
    try scene.start()
    view.progress["one"] = .with { $0.linesAdded = 8 }
    view.layoutSubtreeIfNeeded()
    #expect(view.workspacePress?.dragging == true && view.block("r:one") === row)
    try scene.release("owner:Voice")
    #expect((view.block("r:one") as? SidebarWorkspaceRow)?.item.progress?.linesAdded == 8)
    #expect(view.workspacePress == nil && scene.actions.isEmpty)
    #expect(
        scene.moves == [
            .setWorkspaceGroup(
                .with {
                    $0.workspaceID = "one"
                    $0.groupID = "Voice"
                })
        ])
}

@MainActor @Test
func a3175_pointerMovesToEmptyGroupAnotherRowAndNoGroupWithoutSelecting() throws {
    let scene = A3175Sidebar()
    let view = scene.view
    try #require(try scene.canPress("one"))
    let row = try #require(view.block("r:one"))
    let list = try #require(row.superview as? SidebarListView)
    let loose = try #require(view.block("owner:"))
    #expect(loose.isHidden)
    try scene.start()
    #expect(row.alphaValue < 1 && !loose.isHidden)
    #expect(text(view, SidebarID.groupCount("owner.Voice")) == "Drop here")
    #expect(text(view, SidebarID.groupCount("owner.")) == "Drop here")
    #expect(list.dropFrame == view.block("owner:Voice")?.frame)
    Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3175-drag.png")
    try scene.release("owner:Voice")
    #expect(row.alphaValue == 1 && loose.isHidden && list.dropFrame == nil)
    #expect(text(view, SidebarID.groupCount("owner.Voice")) == "0")
    try scene.start()
    try scene.release("r:two")
    try scene.start()
    try scene.release("owner:")
    #expect(scene.actions.isEmpty)
    #expect(
        scene.moves
            == ["Voice", "Core", ""].map { target in
                .setWorkspaceGroup(
                    .with {
                        $0.workspaceID = "one"
                        $0.groupID = target
                    })
            })
    try scene.pointer.click(at: scene.point("r:one"), in: view)
    #expect(scene.actions == [.select(workspaceID: "one")])
}

@MainActor @Test
func a3175_escapeBusySameGroupAndClosedOrArchivedRowsDoNotMove() throws {
    let scene = A3175Sidebar()
    let view = scene.view
    try #require(try scene.canPress("one"))
    #expect(try !scene.canPress("done"))
    try scene.start()
    let escape = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: scene.window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    NSApp.sendEvent(escape)
    #expect(view.workspacePress == nil)
    try scene.release("owner:Voice")
    for key in ["owner:UI", "r:done", "g:archived"] {
        try scene.start()
        try scene.release(key)
    }
    try scene.start()
    view.ownerBusy = true
    try scene.release("owner:Voice")
    #expect(try !scene.canPress("one"))
    view.ownerBusy = false
    view.byOwner = false
    #expect(try !scene.canPress("one"))
    #expect(scene.moves.isEmpty && scene.actions.isEmpty)
}

@MainActor @Test
func a3175_hostFilterMembershipAndStageChangesCancelTheOriginalDrag() throws {
    let scene = A3175Sidebar()
    let view = scene.view
    try #require(try scene.canPress("one"))
    try scene.start()
    view.hostID = "other"
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: scene.work)
    try scene.release("owner:Voice")
    try scene.start()
    let menu = view.projectMenu()
    let index = try #require(menu.items.firstIndex { $0.title.hasPrefix("App ·") })
    menu.performActionForItem(at: index)
    #expect(view.projectID == "project")
    try scene.release("owner:Voice")
    try scene.start()
    scene.work.workspaces[0].groupID = "Core"
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: scene.work)
    try scene.release("owner:Voice")
    try scene.start()
    view.progress["one"] = .with { $0.stage = .closed }
    try scene.release("owner:Voice")
    #expect(scene.moves.isEmpty && scene.actions.isEmpty)
}
