import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3214_reopeningHiddenDataReusesThePanelAndTheConsoleDraft() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    owner.showDataSample("console")
    let dock = owner.dock
    dock.change { $0.restore() }
    let id = DataController.panelID
    let pane = try #require(dock.panel(id)?.view)
    data.model.sql = "SELECT 12"
    let original = dock.model
    var writes = 0
    dock.onChange = { _ in writes += 1 }
    try #require(dock.toggleGroup(holding: id))
    data.follow()
    #expect(pane.window == nil)
    data.open()
    #expect(dock.panel(id)?.view === pane && pane.window === owner.window)
    #expect(dock.model == original && writes == 0)
    #expect(data.model.sql == "SELECT 12")
}

@MainActor @Test func a3214_feedFollowsSilentlyAndReopensInItsOriginalGroup() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let feed = scene.controller.feed
    let id = WorkspaceFeedPanel.id
    feed.open()
    let tools = try scene.groupID(holding: "changes")
    let saved = dock.model
    #expect(dock.model.group(tools)?.active == id)
    try #require(dock.toggleGroup(holding: "changes"))
    feed.follow()
    #expect(dock.groupView(tools) == nil)
    feed.open()
    #expect(dock.groupView(tools) != nil && dock.model == saved)
    #expect(dock.panel(id)?.view.window === scene.window)
}

@MainActor @Test func a3214_theDashboardTabCanBeRecalledWhenItsGroupIsHidden() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.attachDashboardSample()
    let dashboard = try #require(scene.controller.dashboard)
    let id = DashboardController.panelID
    dashboard.open(page: .overview)
    let dock = scene.dock
    let before = dock.model
    try #require(dock.toggleGroup(holding: id))
    #expect(dock.panel(id)?.view.window == nil)
    dashboard.open(page: .agents)
    #expect(dock.model == before && dashboard.model.page == .agents)
    #expect(dock.panel(id)?.view.window === scene.window)
}
