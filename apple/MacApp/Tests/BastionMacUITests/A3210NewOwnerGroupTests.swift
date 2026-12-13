import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor private func a3210Choose(_ menu: NSMenu, _ title: String) throws {
    let index = try #require(menu.items.firstIndex { $0.title == title && $0.isEnabled })
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3210_inlineNameFocusCancelReturnAndBlur() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 280, height: 640),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let view = SidebarView()
    window.contentView = view
    view.hostID = "host"
    var work = WorkState()
    work.workspaceGroups = [.with { $0.groupID = "existing"; $0.name = "Plans" }]
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    var sent: [BNCommand.OneOf_Body] = []
    view.onOwnerChange = { _, command in sent.append(command) }
    try a3210Choose(view.groupingMenu(), "New group…")
    let field = try #require(view.ownerForm?.rename)
    #expect(view.byOwner)
    #expect(field.field.currentEditor() != nil && window.firstResponder === field.field.currentEditor())
    for width: CGFloat in [228, 360] {
        let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 640))
        Attachment.record(png, named: "a3210-\(Int(width)).png")
        let form = try #require(view.ownerForm)
        let button = try #require(view.block("newGroup"))
        let heading = try #require(view.block("owner:existing"))
        #expect(button.isHidden && form.frame == button.frame)
        #expect(form.frame.minY >= heading.frame.maxY && form.frame.maxX < width)
        #expect(!form.visibleRect.isEmpty && field.field.frame.width > 0)
    }
    let end = Notification(name: NSControl.textDidEndEditingNotification)
    field.field.stringValue = "Do not create"
    #expect(field.control(field.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
    field.controlTextDidEndEditing(end)
    #expect(sent.isEmpty && view.ownerForm == nil && !view.byOwner)
    try a3210Choose(view.groupingMenu(), "My groups")
    func start(_ name: String) throws -> DockRenameField {
        view.layoutSubtreeIfNeeded()
        let button = try #require(view.block("newGroup"))
        #expect(!button.isHidden && button.isEnabled)
        button.performClick(nil)
        let field = try #require(view.ownerForm?.rename)
        field.field.stringValue = name
        return field
    }
    try start("  ").controlTextDidEndEditing(end)
    #expect(sent.isEmpty && view.ownerForm == nil)
    let create = try start("  Plans  ")
    let action = try #require(create.field.action)
    #expect(create.field.sendAction(action, to: create.field.target))
    create.controlTextDidEndEditing(end)
    #expect(sent.count == 1 && view.ownerForm == nil)
    guard case .upsertWorkspaceGroup(let request) = sent.first else { Issue.record("Expected creation"); return }
    #expect(request.group.name == "Plans" && UUID(uuidString: request.group.groupID) != nil)
    try start("Notes").controlTextDidEndEditing(end)
    #expect(sent.count == 2 && view.ownerForm == nil)
}

@MainActor @Test func a3210_staleMenuMembershipProjectAndWorkspace() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    let snapshot = try A949AppBench.snapshot()
    var work = WorkState()
    work.projects = snapshot.projects
    work.workspaces = snapshot.workspaces
    let row = WorkspaceRow(id: "w-o1", name: "Row", branch: "main", status: .ready, detail: "", portBase: 0)
    view.sections = [OrganizationSection(id: "o1", name: "Org", projects: [
        ProjectSection(id: "p-o1", name: "Project", isGit: true, rows: [row]),
    ])]
    view.byOwner = true
    view.hostID = "host"
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    view.onOwnerChange = { _, _ in Issue.record("Unexpected write for a stale target") }
    view.layoutSubtreeIfNeeded()
    let menu = try #require(view.block("r:w-o1")?.contextMenu?())
    #expect(menu.item(withTitle: "Move to group") == nil)
    let title = "New group with it"
    func changed(_ update: (inout WorkState) -> Void) throws {
        view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
        try a3210Choose(menu, title)
        let field = try #require(view.ownerForm?.rename)
        field.field.stringValue = "Should cancel"
        var other = work
        update(&other)
        view.owner = SidebarOwnerGroups(hostID: view.hostID, work: other)
        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        try a3210Choose(menu, title)
        #expect(view.ownerForm == nil)
    }
    try changed { $0.projects.removeAll() }
    try changed { $0.workspaces[0].state = .archived }
    try changed { $0.workspaces[0].groupID = "unknown" }
    try changed { $0.workspaces[0].createdMs += 1 }
    try changed { $0.workspaces.removeAll() }
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    view.ownerBusy = true
    try a3210Choose(menu, title)
    view.ownerBusy = false
    #expect(view.ownerForm == nil)
    try a3210Choose(view.projectMenu(), "Project · Org (1)")
    try a3210Choose(menu, title)
    #expect(view.ownerForm == nil)
    var before = view.owner
    before.creation = .init(projectID: view.projectID, workspaceID: "w-o1")
    let group = BNWorkspaceGroup.with { $0.groupID = "new"; $0.name = "Plans"; $0.createdMs = 8 }
    work.workspaceGroups.append(group)
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    #expect(before.permitsCreation(now: view.owner, projectID: view.projectID, created: group))
    view.createdGroupID = group.groupID
    view.layoutSubtreeIfNeeded()
    #expect(view.block("owner:new")?.isHidden == false)
    work.workspaceGroups[0].createdMs += 1
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    #expect(!before.permitsCreation(now: view.owner, projectID: view.projectID, created: group))
    view.hostID = "elsewhere"
    try a3210Choose(menu, title)
    #expect(view.ownerForm == nil)
}

@MainActor @Test func a3210_hostMovesOnlyAfterCreateAndReportsPartialSuccess() async throws {
    var snapshot = try A949AppBench.snapshot()
    snapshot.workspaceGroups = [.with { $0.groupID = "existing"; $0.name = "Plans" }]
    let original = snapshot.workspaces[0]
    let sent = Shared<[BNCommand.OneOf_Body]>([])
    let stale = Shared(false)
    let rejectMove = Shared(false)
    let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard let body = command.body else { return nil }
        switch body {
        case .upsertWorkspaceGroup(let request):
            sent.change { $0.append(body) }
            if request.group.name == "Refuse" { return a35Error(.invalidArgument, "Not saved.") }
            if request.group.name == "Stale" { stale.value = true }
            var group = request.group
            group.createdMs = 42
            return .workspaceGroup(group)
        case .setWorkspaceGroup(let move):
            sent.change { $0.append(body) }
            if rejectMove.value { return a35Error(.notFound, "Missing workspace.") }
            var workspace = original
            workspace.groupID = move.groupID
            return .workspace(workspace)
        case .removeWorkspaceGroup:
            sent.change { $0.append(body) }
            return .done(BNDone())
        default:
            return nil
        }
    }
    try await withFixApp(snapshot: snapshot, answer: answer) { app, dock in
        try await a35Until("Host has workspace") { app.work.hosts().first?.work.workspaces.first?.workspaceID == "w-o1" }
        if !app.work.isListOpen { app.work.toggleList() }
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let view = panel.sidebar
        view.isHidden = false
        view.frame = CGRect(x: 0, y: 0, width: 280, height: 700)
        let selection = view.selectedWorkspaceID
        let hosts = app.work.hosts
        app.work.hosts = {
            var current = hosts()
            if stale.value, !current.isEmpty, !current[0].work.workspaces.isEmpty { current[0].work.workspaces[0].state = .moving }
            return current
        }
        @MainActor func create(_ name: String) async throws {
            view.layoutSubtreeIfNeeded()
            let menu = try #require(view.block("r:w-o1")?.contextMenu?())
            try a3210Choose(menu, "New group with it")
            let field = try #require(view.ownerForm?.rename)
            field.field.stringValue = name
            field.onEnd?(true)
            field.onEnd?(true)
            #expect(view.ownerBusy && view.byOwner)
            try a3210Choose(menu, "New group with it")
            #expect(view.ownerForm == nil)
            try await a35Until("Create and move finished") { !view.ownerBusy }
            #expect(view.selectedWorkspaceID == selection && view.owner.groups == snapshot.workspaceGroups)
        }
        try await create("Refuse")
        #expect(view.ownerError == "Not saved." && sent.value.count == 1)
        try await create("Plan")
        try #require(sent.value.count == 3)
        #expect(view.ownerError == nil)
        guard case .upsertWorkspaceGroup(let request) = sent.value[1] else { Issue.record("Expected creation"); return }
        #expect(view.createdGroupID == request.group.groupID)
        #expect(sent.value.last == .setWorkspaceGroup(.with { $0.workspaceID = "w-o1"; $0.groupID = request.group.groupID }))
        rejectMove.value = true
        try await create("Partial")
        #expect(view.ownerError == "Group created. Move failed. Missing workspace." && sent.value.count == 5)
        try await create("Stale")
        #expect(view.ownerError?.hasPrefix("Group created. Move failed.") == true && sent.value.count == 6)
    }
}
