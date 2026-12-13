import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3178_titleButtonShowsTheFullListAndKeepsTheConsoleDraft() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let model = data.model
    let requests = DataRequests()
    model.request = { command in
        requests.bodies.append(command)
        return try DataSample.answer(command)
    }
    #expect(data.button.toolTip == "Data: 4 connections found in this workspace")
    model.kind = "missing"
    model.tag = .production
    model.search = "no matches"
    #expect(model.visibleConnections.isEmpty)
    data.button.performClick(nil)
    #expect(model.visibleConnections == model.connections)
    owner.showDataSample("console")
    let draft = "SELECT 1"
    model.sql = draft
    let key = model.selectedID
    data.button.performClick(nil)
    #expect(!model.browsing && requests.bodies.isEmpty)
    #expect(owner.dock.model.panels.filter { $0 == DataController.panelID }.count == 1)
    model.open(key)
    try await requests.wait { !model.busy }
    #expect(model.browsing && model.sql == draft)
    model.connections = [DataSample.local]
    #expect(data.button.toolTip == "Data: 1 connection found in this workspace")
    model.connections = []
    #expect(data.button.isHidden)
}

@MainActor @Test func a3178_paletteDistinguishesRestoringTheTabFromReturningToAllConnections() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let search = SearchController()
    owner.search = search
    let selected = WorkSelection(hostID: "home", workspace: a959Workspace("one", "One"), project: nil)
    search.selection = { selected }
    search.follow()
    owner.showDataSample("console")
    let palette = owner.palette
    let commands = palette.commands()
    let show = try #require(commands.first { $0.title == "Data: Show every connection" })
    let open = try #require(commands.first { $0.title == "Data: Open the databases" })
    open.run()
    #expect(data.model.browsing)
    show.run()
    #expect(!data.model.browsing)
    owner.showDataSample("production")
    search.selection = { nil }
    search.follow()
    show.run()
    #expect(data.model.browsing)
    #expect(!palette.commands().contains { $0.id == "data.connections" })
}
