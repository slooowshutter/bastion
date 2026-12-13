import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

private func sidebarSections() -> [OrganizationSection] {
    func workspace(_ id: String) -> WorkspaceRow {
        WorkspaceRow(id: id, name: id, branch: "main", status: .ready, detail: "", portBase: 0)
    }
    return [
        OrganizationSection(id: "one", name: "One", projects: [
            ProjectSection(id: "app", name: "App", isGit: true, rows: [workspace("a")]),
            ProjectSection(id: "empty", name: "Empty", isGit: true, rows: []),
        ]),
        OrganizationSection(id: "two", name: "Two", projects: [
            ProjectSection(id: "api", name: "App", isGit: true, rows: [workspace("b"), workspace("c")]),
            ProjectSection(id: "folder", name: "Files", isGit: false, rows: [workspace("f")]),
        ]),
    ]
}

@MainActor @Test func a3115_filterGroupsArchiveAndMenusWithoutSelectingAWorkspace() throws {
    _ = NSApplication.shared
    let folds = SidebarFolds.current
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    defer { SidebarFolds.current = folds }
    SidebarFolds.current.toggle(.archived)
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    view.hostID = "mac"
    view.sections = sidebarSections()
    view.archived = ["past", "other", "unknown"].map { ArchivedRow(id: $0, name: $0, date: "") }
    view.archivedProjects = ["past": "api", "other": "app"]
    view.progress = ["b": .with { $0.stage = .inReview }]
    view.selectedWorkspaceID = "a"
    view.needsYouCount = 5
    view.chiefCount = 2
    var actions: [WorkspaceListAction] = []
    var archive: [ArchivedListAction] = []
    view.onAction = { actions.append($0) }
    view.onArchivedAction = { archive.append($0) }
    view.layoutSubtreeIfNeeded()
    let menu = view.projectMenu()
    #expect(menu.items.map(\.title) == ["All projects (7)", "", "App · One (2)", "Empty · One (0)", "App · Two (3)", "Files · Two (1)"])
    #expect(menu.items.first?.state == .on)
    menu.performActionForItem(at: 4)
    view.layoutSubtreeIfNeeded()
    #expect(actions.isEmpty && archive.isEmpty)
    #expect(view.selectedWorkspaceID == "a")
    #expect(view.needsYouRow.count == 5 && view.chiefRow.count == 2)
    #expect(view.projectID == "api")
    #expect(text(view, SidebarID.footerName) == "Two")
    #expect(text(view, SidebarID.footerProject) == "App")
    #expect(text(view, SidebarID.groupCount("inProgress")) == "1")
    #expect(text(view, SidebarID.groupCount("inReview")) == "1")
    #expect(text(view, SidebarID.groupCount("archived")) == "1")
    #expect(view.block("r:a") == nil && view.block("r:f") == nil)
    #expect(view.block("r:b") != nil && view.block("r:c") != nil)
    #expect(view.block("a:past") != nil && view.block("a:other") == nil && view.block("a:unknown") == nil)
    #expect(press(view, SidebarID.restore("past")))
    #expect(archive == [.restore("past")])
    let create = view.newWorkspaceMenu()
    #expect(create.items.map(\.title) == ["App", "", "Add a project…"])
    create.performActionForItem(at: 0)
    let row = try #require(view.block("r:b"))
    let settings = try #require(row.contextMenu?())
    settings.performActionForItem(at: 0)
    #expect(actions == [.newWorkspace(projectID: "api"), .projectSettings(projectID: "api")])
    view.projectMenu().performActionForItem(at: 5)
    #expect(view.newWorkspaceMenu().items.map(\.title) == ["Add a project…"])
    view.projectMenu().performActionForItem(at: 3)
    view.layoutSubtreeIfNeeded()
    #expect(view.block("g:inProgress") == nil && view.block("g:archived") == nil)
    #expect(!view.footer.isHidden)
    #expect(view.projectMenu().items[3].state == .on)
    view.projectMenu().performActionForItem(at: 0)
    view.layoutSubtreeIfNeeded()
    #expect(view.projectID == nil)
    #expect(view.block("r:a") != nil && view.block("a:unknown") != nil)
}

@MainActor @Test func a3115_hostChangesExpireMenusAndExternalNavigationRevealsTheWorkspace() {
    _ = NSApplication.shared
    let panel = WorkPanelView()
    let view = panel.sidebar
    var sent: [WorkspaceListAction] = []
    view.onAction = { sent.append($0) }
    let sections = sidebarSections()
    func show(_ host: String, _ selected: String) {
        panel.show(hosts: [], currentHostID: host, sections: sections, selectedWorkspaceID: selected)
    }
    show("first", "a")
    let stale = view.projectMenu()
    stale.performActionForItem(at: 4)
    let create = view.newWorkspaceMenu()
    show("first", "a")
    #expect(view.projectID == "api")
    show("second", "a")
    #expect(view.projectID == nil)
    stale.performActionForItem(at: 4)
    create.performActionForItem(at: 0)
    create.performActionForItem(at: 2)
    #expect(view.projectID == nil && sent.isEmpty)
    view.projectMenu().performActionForItem(at: 4)
    show("second", "c")
    #expect(view.projectID == "api")
    show("second", "a")
    #expect(view.projectID == nil)
    let menu = view.projectMenu()
    menu.performActionForItem(at: 4)
    view.sections = Array(sections.prefix(1))
    #expect(view.projectID == nil)
    menu.performActionForItem(at: 4)
    #expect(view.projectID == nil)
    #expect(sent.isEmpty)
}

@MainActor @Test func a3115_dockSidebarAtTwoWindowSizes() throws {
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
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    let sidebar = panel.sidebar
    let menu = sidebar.projectMenu()
    let index = try #require(menu.items.firstIndex { $0.title.hasPrefix("pitlane · ") })
    menu.performActionForItem(at: index)
    for size in [NSSize(width: 940, height: 680), NSSize(width: 1512, height: 945)] {
        scene.window.setContentSize(size)
        scene.root.layoutSubtreeIfNeeded()
        #expect(!sidebar.isHiddenOrHasHiddenAncestor)
        #expect(sidebar.hostID == Fixture.workHostID)
        #expect(sidebar.projectID == "p-pitlane")
        #expect(sidebar.selectedWorkspaceID == Fixture.chatWorkspaceID)
        #expect(sidebar.block("r:ws-f1") != nil && sidebar.block("r:ws-cap") == nil)
        #expect(text(sidebar, SidebarID.footerProject) == "pitlane")
        #expect(text(sidebar, SidebarID.footerName) == "Fitfight")
        #expect(text(sidebar, SidebarID.footerUsage) == "21% used")
        #expect(sidebar.footer.frame.maxY <= sidebar.bounds.maxY)
        Attachment.record(try scene.png(), named: "a3115-\(Int(size.width)).png")
    }
}
