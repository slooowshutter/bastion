import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

private let a3125Groups: [BNWorkspaceGroup] = [
    .with { $0.groupID = "ui"; $0.name = "Design"; $0.glyph = "paintpalette"; $0.color = "#A57BD9" },
    .with { $0.groupID = "empty"; $0.name = "Voice"; $0.glyph = "waveform"; $0.color = "#E99A5C"; $0.position = 2 },
    .with { $0.groupID = "api"; $0.name = "Engine"; $0.glyph = "cpu"; $0.color = "#64B886"; $0.position = 8 },
]

@MainActor private func a3125Pick(_ menu: NSMenu, _ title: String) throws {
    let index = try #require(menu.items.firstIndex { $0.title == title })
    #expect(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor private func a3125Menu(_ sidebar: SidebarView, _ key: String) throws -> NSMenu {
    sidebar.layoutSubtreeIfNeeded()
    return try #require(sidebar.block(key)?.contextMenu?())
}

@MainActor @Test func a3125_hostOrderEmptyUnknownGroupsProjectFocusAndArchive() throws {
    let appearance = AppearanceSettings.current
    let folds = SidebarFolds.current
    defer {
        AppearanceSettings.current = appearance
        SidebarFolds.current = folds
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.showSidebarSample()
    let work = try #require(scene.controller.work)
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    let sidebar = panel.sidebar
    var hosts = work.hosts()
    let host = try #require(hosts.firstIndex { $0.chip.id == Fixture.workHostID })
    hosts[host].work.workspaceGroups = a3125Groups
    for index in hosts[host].work.workspaces.indices {
        switch hosts[host].work.workspaces[index].workspaceID {
        case Fixture.chatWorkspaceID, "ws-f1": hosts[host].work.workspaces[index].groupID = "ui"
        case "ws-cap": hosts[host].work.workspaces[index].groupID = "missing"
        case "ws-admin": hosts[host].work.workspaces[index].groupID = "api"
        default: break
        }
    }
    work.hosts = { hosts }
    scene.controller.workShell?.render()
    scene.root.layoutSubtreeIfNeeded()
    #expect(sidebar.groupingMenu().item(withTitle: "Status")?.state == .on)
    #expect(sidebar.block("g:inProgress") != nil && sidebar.block("owner:ui") == nil)
    try a3125Pick(sidebar.groupingMenu(), "My groups")
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("g:inProgress") == nil)
    #expect(text(sidebar, SidebarID.groupCount("owner.ui")) == "2")
    #expect(text(sidebar, SidebarID.groupCount("owner.empty")) == "0")
    #expect(text(sidebar, SidebarID.groupCount("owner.api")) == "1")
    #expect(text(sidebar, SidebarID.groupCount("owner.")) == "8")
    #expect(text(sidebar, SidebarID.groupCount("archived")) == "2")
    let keys = ["owner:ui", "r:" + Fixture.chatWorkspaceID, "r:ws-f1", "owner:empty", "owner:api", "r:ws-admin", "owner:", "r:ws-cap", "g:archived"]
    let positions = try keys.map { key in try #require(sidebar.block(key)).frame.minY }
    #expect(positions == positions.sorted())
    let missing = try #require(a3125Menu(sidebar, "r:ws-cap").item(withTitle: "Move to group")?.submenu)
    #expect(missing.item(withTitle: "No group")?.state == .on)
    for width: CGFloat in [228, 360] {
        let png = try Snapshotter.png(of: sidebar, size: NSSize(width: width, height: 840))
        Attachment.record(png, named: "a3125-\(Int(width)).png")
        #expect(sidebar.footer.frame.maxX < width)
    }
    let projectMenu = sidebar.projectMenu()
    let pitlane = try #require(projectMenu.items.firstIndex { $0.title.hasPrefix("pitlane · ") })
    projectMenu.performActionForItem(at: pitlane)
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.projectID == "p-pitlane")
    #expect(sidebar.block("r:ws-f1") != nil && sidebar.block("r:ws-cap") == nil)
    #expect(text(sidebar, SidebarID.groupCount("owner.ui")) == "1")
    #expect(text(sidebar, SidebarID.groupCount("owner.api")) == "0")
    try a3125Pick(sidebar.groupingMenu(), "Status")
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.projectID == "p-pitlane")
    #expect(sidebar.block("g:inProgress") != nil && sidebar.block("owner:ui") == nil)
    #expect(sidebar.selectedWorkspaceID == Fixture.chatWorkspaceID)
}

@MainActor @Test func a3125_changeOfHostOrTargetExpiresOpenMenusAndConfirmation() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    var state = WorkState()
    state.workspaceGroups = a3125Groups
    state.workspaces = [.with { $0.workspaceID = "row"; $0.projectID = "project"; $0.groupID = "ui" }]
    let row = WorkspaceRow(id: "row", name: "Row", branch: "main", status: .ready, detail: "", portBase: 0)
    view.sections = [OrganizationSection(id: "org", name: "Org", projects: [
        ProjectSection(id: "project", name: "Project", isGit: true, rows: [row]),
    ])]
    func show(_ id: String) {
        view.hostID = id
        view.owner = SidebarOwnerGroups(hostID: id, work: state)
        view.layoutSubtreeIfNeeded()
    }
    var sent: [BNCommand.OneOf_Body] = []
    view.onOwnerChange = { _, command in sent.append(command) }
    view.byOwner = true
    show("first")
    let move = try #require(a3125Menu(view, "r:row").item(withTitle: "Move to group")?.submenu)
    let group = try a3125Menu(view, "owner:ui")
    let grouping = view.groupingMenu()
    try a3125Pick(group, "Remove…")
    let confirm = try #require(view.ownerForm?.accept)
    show("second")
    #expect(view.ownerForm == nil)
    confirm.performClick(nil)
    try a3125Pick(move, "Voice")
    try a3125Pick(group, "Move down")
    try a3125Pick(grouping, "New group…")
    #expect(view.ownerForm == nil && sent.isEmpty)
    let old = try a3125Menu(view, "owner:ui")
    try a3125Pick(old, "Rename…")
    let form = try #require(view.ownerForm)
    state.workspaceGroups.removeFirst()
    show("second")
    form.name.stringValue = "Updated"
    form.accept.performClick(nil)
    try a3125Pick(old, "Move down")
    #expect(view.ownerError != nil && sent.isEmpty)
    let stale = try #require(a3125Menu(view, "r:row").item(withTitle: "Move to group")?.submenu)
    state.workspaces.removeAll()
    show("second")
    try a3125Pick(stale, "Voice")
    #expect(sent.isEmpty)
}

@MainActor @Test func a3125_realCommandsBusyRejectionsAndConfirmedRemoval() async throws {
    var snapshot = try A949AppBench.snapshot()
    snapshot.workspaceGroups = a3125Groups
    snapshot.workspaces[0].groupID = "ui"
    let sent = Shared<[BNCommand.OneOf_Body]>([])
    let refuse = Shared(false)
    let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard let body = command.body else { return nil }
        switch body {
        case .setWorkspaceGroup(let move):
            sent.change { $0.append(body) }
            return .workspace(.with { $0.workspaceID = move.workspaceID; $0.groupID = move.groupID })
        case .upsertWorkspaceGroup(let edit):
            sent.change { $0.append(body) }
            return .workspaceGroup(edit.group)
        case .reorderWorkspaceGroups, .removeWorkspaceGroup:
            sent.change { $0.append(body) }
            if refuse.value { return a35Error(.notFound, "Group no longer exists.") }
            return .done(BNDone())
        default: return nil
        }
    }
    try await withFixApp(snapshot: snapshot, answer: answer) { app, dock in
        try await a35Until("Box sent the groups") { app.work.hosts().first?.work.workspaceGroups == a3125Groups }
        if !app.work.isListOpen { app.work.toggleList() }
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let view = panel.sidebar
        view.isHidden = false
        view.frame = CGRect(x: 0, y: 0, width: 280, height: 700)
        try a3125Pick(view.groupingMenu(), "My groups")
        let group = try a3125Menu(view, "owner:ui")
        let middle = try a3125Menu(view, "owner:empty")
        let toVoice = try #require(a3125Menu(view, "r:w-o1").item(withTitle: "Move to group")?.submenu)
        #expect(toVoice.items.map(\.title) == ["Design", "Voice", "Engine", "No group"])
        #expect(toVoice.item(withTitle: "Design")?.state == .on)
        try a3125Pick(toVoice, "Voice")
        #expect(view.ownerBusy)
        #expect(view.groupingMenu().item(withTitle: "New group…")?.isEnabled == false)
        try a3125Pick(toVoice, "Engine")
        @MainActor func saved() async throws {
            try await a35Until("group change completed") { !view.ownerBusy }
            #expect(view.ownerError == nil)
        }
        try await saved()
        #expect(sent.value == [.setWorkspaceGroup(.with { $0.workspaceID = "w-o1"; $0.groupID = "empty" })])
        try a3125Pick(toVoice, "No group")
        try await saved()
        #expect(sent.value.last == .setWorkspaceGroup(.with { $0.workspaceID = "w-o1" }))
        try a3125Pick(middle, "Move up")
        try await saved()
        #expect(sent.value.last == .reorderWorkspaceGroups(.with { $0.groupIds = ["empty", "ui", "api"] }))
        try a3125Pick(middle, "Move down")
        try await saved()
        #expect(sent.value.last == .reorderWorkspaceGroups(.with { $0.groupIds = ["ui", "api", "empty"] }))
        try a3125Pick(view.groupingMenu(), "New group…")
        let create = try #require(view.ownerForm)
        create.name.stringValue = String(repeating: "a", count: Limits.workspaceGroupNameMax + 1)
        create.accept.performClick(nil)
        #expect(view.ownerError != nil && sent.value.count == 4)
        create.name.stringValue = "  Notes  "
        create.accept.performClick(nil)
        try await saved()
        guard case .upsertWorkspaceGroup(let made) = sent.value.last else { Issue.record("Create sent the wrong command"); return }
        #expect(made.group.name == "Notes" && UUID(uuidString: made.group.groupID) != nil)
        try a3125Pick(group, "Rename…")
        let edit = try #require(view.ownerForm)
        edit.name.stringValue = "Visuals"
        edit.accept.performClick(nil)
        try await saved()
        var renamed = a3125Groups[0]
        renamed.name = "Visuals"
        #expect(sent.value.last == .upsertWorkspaceGroup(.with { $0.group = renamed }))
        try a3125Pick(try #require(group.item(withTitle: "Icon")?.submenu), "Book")
        try await saved()
        var icon = a3125Groups[0]
        icon.glyph = "book"
        #expect(sent.value.last == .upsertWorkspaceGroup(.with { $0.group = icon }))
        try a3125Pick(try #require(group.item(withTitle: "Color")?.submenu), "Orange")
        try await saved()
        var color = a3125Groups[0]
        color.color = "#E99A5C"
        #expect(sent.value.last == .upsertWorkspaceGroup(.with { $0.group = color }))
        try a3125Pick(group, "Remove…")
        #expect(press(view, "sidebar.group.cancel"))
        #expect(view.ownerForm == nil && sent.value.count == 8)
        try a3125Pick(group, "Remove…")
        #expect(sent.value.count == 8)
        #expect(press(view, "sidebar.group.save"))
        try await saved()
        #expect(sent.value.count == 9)
        #expect(sent.value.last == .removeWorkspaceGroup(.with { $0.groupID = "ui" }))
        #expect(view.owner.members.count == snapshot.workspaces.count)
        refuse.value = true
        try a3125Pick(group, "Move down")
        try await a35Until("the host refusal is reported") { !view.ownerBusy }
        #expect(text(view, "sidebar.owner.error") == "Group no longer exists.")
        app.work.connection = { _ in nil }
        try a3125Pick(group, "Move down")
        try await a35Until("missing connection is reported") { !view.ownerBusy }
        #expect(text(view, "sidebar.owner.error") == "No connection to this host.")
        #expect(sent.value.count == 10)
    }
}
