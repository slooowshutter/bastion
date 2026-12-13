import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

private let a3185Group = BNWorkspaceGroup.with { $0.groupID = "ui"; $0.name = "Design" }

@MainActor private func a3185Menu(_ view: SidebarView) throws -> NSMenu {
    view.layoutSubtreeIfNeeded()
    let menu = try #require(view.block("owner:ui")?.contextMenu?())
    return try #require(menu.item(withTitle: "New workspace here")?.submenu)
}

@MainActor @Test func a3185_repositoriesAndPlusOnlyForCurrentScope() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    var work = WorkState()
    work.workspaceGroups = [a3185Group]
    view.hostID = "h"
    view.owner = SidebarOwnerGroups(hostID: "h", work: work)
    view.sections = [OrganizationSection(id: "org", name: "One", projects: [
        ProjectSection(id: "app", name: "App", isGit: true, rows: []),
        ProjectSection(id: "api", name: "API", isGit: true, rows: []),
        ProjectSection(id: "folder", name: "Files", isGit: false, rows: []),
    ])]
    view.byOwner = true
    var sent: [BNCommand.OneOf_Body] = []
    view.onOwnerChange = { _, command in sent.append(command) }
    let menu = try a3185Menu(view)
    #expect(menu.items.map(\.title) == ["New workspace in Design", "App", "API"])
    let heading = try #require(view.block("owner:ui") as? SidebarOwnerHeading)
    let plus = try #require(heading.subviews.first { $0.identifier?.rawValue == "sidebar.group.create.ui" })
    #expect(plus.isHidden)
    heading.setHovered(true, animated: false)
    heading.layoutSubtreeIfNeeded()
    #expect(!plus.isHidden)
    let point = heading.convert(NSPoint(x: plus.frame.midX, y: plus.frame.midY), to: heading.superview)
    #expect(heading.hitTest(point) === plus)
    #expect(heading.newWorkspaceMenu?()?.items.map(\.title) == menu.items.map(\.title))
    view.projectMenu().performActionForItem(at: 3)
    menu.performActionForItem(at: 2)
    #expect(sent.isEmpty)
    let filtered = try a3185Menu(view)
    #expect(filtered.items.map(\.title) == ["New workspace in Design", "API"])
    view.ownerBusy = true
    filtered.performActionForItem(at: 1)
    view.ownerBusy = false
    #expect(sent.isEmpty)
    filtered.performActionForItem(at: 1)
    #expect(sent == [.createWorkspace(.with { $0.projectID = "api"; $0.groupID = "ui" })])
    work.workspaceGroups.removeAll()
    view.owner = SidebarOwnerGroups(hostID: "h", work: work)
    filtered.performActionForItem(at: 1)
    #expect(sent.count == 1 && view.ownerError != nil)
    work.workspaceGroups = [a3185Group]
    view.hostID = "other"
    view.owner = SidebarOwnerGroups(hostID: "other", work: work)
    view.projectMenu().performActionForItem(at: 3)
    filtered.performActionForItem(at: 1)
    #expect(sent.count == 1)
    view.projectMenu().performActionForItem(at: 4)
    let empty = try a3185Menu(view)
    #expect(empty.items.last?.title == "No repositories" && empty.items.last?.isEnabled == false)
}

@MainActor @Test func a3185_controllerCreatesOnceAndRequiresTheRightGroup() async throws {
    var snapshot = try A949AppBench.snapshot()
    snapshot.workspaceGroups = [a3185Group]
    let sent = Shared<[BNCreateWorkspace]>([])
    let wrong = Shared(true)
    let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .createWorkspace(let create) = command.body else { return nil }
        sent.change { $0.append(create) }
        return .workspace(.with {
            $0.workspaceID = "made"
            $0.projectID = create.projectID
            $0.groupID = wrong.value ? "" : create.groupID
            $0.state = .ready
        })
    }
    try await withFixApp(snapshot: snapshot, answer: answer) { app, dock in
        try await a35Until("Groups received") { app.work.hosts().first?.work.workspaceGroups == [a3185Group] }
        if !app.work.isListOpen { app.work.toggleList() }
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let view = panel.sidebar
        view.isHidden = false
        view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
        view.byOwner = true
        let first = try a3185Menu(view)
        let id = try #require(view.newWorkspaceProjects.first?.id)
        first.performActionForItem(at: 1)
        first.performActionForItem(at: 1)
        try await a35Until("Bad reply rejected") { !view.ownerBusy && view.ownerError != nil }
        #expect(sent.value == [.with { $0.projectID = id; $0.groupID = "ui" }])
        #expect(app.work.selectedWorkspaceID != "made")
        wrong.change { $0 = false }
        let second = try a3185Menu(view)
        second.performActionForItem(at: 1)
        try await a35Until("Created workspace selected") { !view.ownerBusy && app.work.selectedWorkspaceID == "made" }
        #expect(sent.value.count == 2 && view.ownerError == nil)
    }
}

@MainActor @Test func a3185_scrollAfterTheSnapshotArrives() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 440)
    view.hostID = "h"
    view.byOwner = true
    var state = WorkState()
    state.workspaceGroups = [a3185Group]
    let rows = (0..<45).map { index in
        WorkspaceRow(id: "w-\(index)", name: "Row \(index)", branch: "main", status: .ready, detail: "", portBase: 0)
    }
    func show(_ rows: [WorkspaceRow]) {
        state.workspaces = rows.map { row in
            .with { $0.workspaceID = row.id; $0.projectID = "git"; $0.groupID = "ui" }
        }
        view.owner = SidebarOwnerGroups(hostID: "h", work: state)
        view.sections = [OrganizationSection(id: "o", name: "Org", projects: [
            ProjectSection(id: "git", name: "App", isGit: true, rows: rows),
        ])]
        view.layoutSubtreeIfNeeded()
    }
    show(Array(rows.dropLast()))
    view.createdWorkspaceID = rows.last?.id
    view.selectedWorkspaceID = rows.last?.id
    view.layoutSubtreeIfNeeded()
    #expect(view.createdWorkspaceID != nil)
    show(rows)
    let id = try #require(rows.last?.id)
    let row = try #require(view.block("r:" + id))
    #expect(view.createdWorkspaceID == nil)
    #expect(row.visibleRect.height == row.frame.height && row.frame.height > 0)
}
