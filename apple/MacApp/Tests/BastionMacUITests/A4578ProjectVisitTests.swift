import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func sidebar4578() -> SidebarView {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    sidebar.hostID = "mac"
    let row = WorkspaceRow(id: "desk", name: "Desk", branch: "", status: .ready, detail: "", portBase: 0)
    sidebar.sections = [.init(id: "studio", name: "Studio", projects: [
        .init(id: "notes", name: "Notes", isGit: false, rows: [row]),
        .init(id: "app", name: "App", isGit: true, rows: []),
    ])]
    sidebar.selectedWorkspaceID = row.id
    return sidebar
}

@MainActor @Test func a4578_oldFilterAndManageCannotSurviveAVisitAwayAndBack() throws {
    let view = sidebar4578()
    var managed = 0
    var changed = 0
    view.onManageProjects = { managed += 1 }
    view.onProjectChange = { changed += 1 }
    let first = view.projectMenu()
    let folder = try #require(first.items.firstIndex { $0.title.hasPrefix("Notes · ") })
    let all = try #require(first.items.firstIndex { $0.title.hasPrefix("All projects ") })
    let manage = try #require(first.items.firstIndex { $0.identifier?.rawValue == SidebarID.manageProjects })
    view.hostID = "other"
    view.hostID = "mac"
    first.performActionForItem(at: all)
    first.performActionForItem(at: manage)
    first.performActionForItem(at: folder)
    #expect(view.projectID == nil && managed == 0 && changed == 0)

    view.projectMenu().performActionForItem(at: folder)
    let filtered = view.projectMenu()
    view.projectMenu().performActionForItem(at: all)
    view.projectMenu().performActionForItem(at: folder)
    try #require(view.projectID == "notes" && changed == 3)
    filtered.performActionForItem(at: folder)
    filtered.performActionForItem(at: manage)
    filtered.performActionForItem(at: all)
    #expect(view.projectID == "notes" && changed == 3 && managed == 0)

    let beforeSelection = view.projectMenu()
    view.selectedWorkspaceID = nil
    view.selectedWorkspaceID = "desk"
    beforeSelection.performActionForItem(at: manage)
    beforeSelection.performActionForItem(at: all)
    #expect(view.projectID == "notes" && changed == 3 && managed == 0)
    view.projectMenu().performActionForItem(at: folder)
    view.projectMenu().performActionForItem(at: manage)
    view.projectMenu().performActionForItem(at: all)
    #expect(view.projectID == nil && changed == 5 && managed == 1)
}

@MainActor @Test func a4578_rowAndMenuRejectReconnectAndReplacedProjectButAcceptProgress() throws {
    let view = sidebar4578()
    var actions = [WorkspaceListAction]()
    view.onAction = { actions.append($0) }
    var managed = 0
    view.onManageProjects = { managed += 1 }
    let link = NSObject()
    view.workspaceConnection = ObjectIdentifier(link)
    view.layoutSubtreeIfNeeded()
    let row = try #require(view.block("r:desk"))
    let menu = try #require(row.contextMenu?())
    let settings = try #require(menu.items.firstIndex { $0.identifier?.rawValue == SidebarID.projectSettingsItem })
    let filter = view.projectMenu()
    let folder = try #require(filter.items.firstIndex { $0.title.hasPrefix("Notes · ") })
    let manage = try #require(filter.items.firstIndex { $0.identifier?.rawValue == SidebarID.manageProjects })
    view.workspaceConnection = nil
    view.workspaceConnection = ObjectIdentifier(link)
    menu.performActionForItem(at: settings)
    filter.performActionForItem(at: manage)
    filter.performActionForItem(at: folder)
    #expect(view.projectID == nil && managed == 0 && actions.isEmpty)

    let beforeMove = view.projectMenu()
    let oldSettings = try #require(row.contextMenu?())
    view.sections[0].id = "other"
    oldSettings.performActionForItem(at: settings)
    beforeMove.performActionForItem(at: folder)
    #expect(view.projectID == nil && actions.isEmpty)
    let beforeRename = view.projectMenu()
    view.sections[0].projects[0].name = "Personal"
    beforeRename.performActionForItem(at: folder)
    #expect(view.projectID == nil)
    view.layoutSubtreeIfNeeded()
    let current = view.projectMenu()
    let live = try #require(view.block("r:desk")?.contextMenu?())
    view.sections[0].projects[0].rows[0].detail = "Updated"
    live.performActionForItem(at: settings)
    current.performActionForItem(at: folder)
    #expect(actions == [.projectSettings(projectID: "notes")] && view.projectID == "notes")
}

@MainActor @Test func a4578_liveControllerRejectsSameNameAndIDWithNewCreationTime() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        scene.controller.showSidebarSample()
        let work = try #require(scene.controller.work)
        let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        let view = panel.sidebar
        var opened = [SettingsPageID]()
        work.openSettings = { opened.append($0) }
        let menu = view.projectMenu()
        let index = try #require(menu.items.firstIndex { $0.title.hasPrefix("pitlane · ") })
        menu.performActionForItem(at: index)
        try #require(view.projectID == "p-pitlane")
        let filtered = view.projectMenu()
        let manage = try #require(filtered.items.firstIndex { $0.identifier?.rawValue == SidebarID.manageProjects })
        var replacement = work.hosts()
        let host = try #require(replacement.firstIndex { $0.chip.id == view.hostID })
        let project = try #require(replacement[host].work.projects.firstIndex { $0.projectID == "p-pitlane" })
        replacement[host].work.projects[project].createdMs += 1
        work.hosts = { replacement }
        filtered.performActionForItem(at: manage)
        #expect(opened.isEmpty)
        work.render()
        filtered.performActionForItem(at: manage)
        #expect(opened.isEmpty)
        view.projectMenu().performActionForItem(at: manage)
        #expect(opened == [.projects] && work.settingsProject?.projectID == "p-pitlane")
    }
}
