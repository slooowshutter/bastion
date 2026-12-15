import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func manage83(_ menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == SidebarID.manageProjects })
    let item = menu.items[index]
    try #require(index == menu.items.count - 1 && item.title == "Manage projects")
    #expect(item.image != nil)
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3683_managementUsesTheDisplayedFilterAndNeverChangesSelection() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        scene.controller.showSidebarSample()
        let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        let work = try #require(scene.controller.work)
        let sidebar = panel.sidebar
        let workspace = sidebar.selectedWorkspaceID
        var opened = [SettingsPageID]()
        work.openSettings = { opened.append($0) }
        let all = sidebar.projectMenu()
        try manage83(all)
        #expect(opened == [.projects])
        let index = try #require(all.items.firstIndex { $0.title.hasPrefix("pitlane · ") })
        all.performActionForItem(at: index)
        try manage83(all)
        #expect(opened == [.projects])
        let pitlane = sidebar.projectMenu()
        try manage83(pitlane)
        #expect(opened == [.projects, .projects])
        #expect(work.settingsProject?.projectID == "p-pitlane")
        #expect(work.settingsProject?.hostID == sidebar.hostID)
        #expect(workspace == sidebar.selectedWorkspaceID && sidebar.projectID == "p-pitlane")
        let current = work.hosts()
        var duplicate = current
        if let first = current.first(where: { $0.chip.id == sidebar.hostID }) { duplicate.append(first) }
        work.hosts = { duplicate }
        try manage83(pitlane)
        work.hosts = { current }
        sidebar.hostID = "elsewhere"
        try manage83(pitlane)
        #expect(opened.count == 2)
        sidebar.hostID = work.currentHostID
        let beforeClose = sidebar.projectMenu()
        // The dock normally opens the list again on every change.
        work.changed = { [weak work] in work?.render() }
        work.toggleList()
        try #require(!work.isListOpen)
        try manage83(beforeClose)
        #expect(opened.count == 2)
    }
}

@MainActor @Test func a3683_noProjectsDoesNotHideTheManagementRoute() throws {
    let sidebar = SidebarView()
    let choices = sidebar.projectMenu()
    #expect(choices.items.count == 1)
    var calls = 0
    sidebar.onManageProjects = { calls += 1 }
    let menu = sidebar.projectMenu()
    try manage83(menu)
    #expect(calls == 1 && sidebar.projectID == nil)
    sidebar.isHidden = true
    try manage83(menu)
    #expect(calls == 1)
    sidebar.isHidden = false
    sidebar.onManageProjects = nil
    try manage83(menu)
    #expect(calls == 1)
}
