import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3917_previewAndExplicitSelectionRevealOnlyLocalConnectionPages() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let model = data.model
    let requests = DataRequests()
    model.request = { command in
        requests.bodies.append(command)
        return try DataSample.answer(command)
    }
    DataSample.show("home", on: model)
    model.select(DataSample.production.connectionID)
    let before = owner.dock.model
    let bar = owner.palette
    bar.open("?show=data:home", animated: false)
    #expect(bar.items.map(\.label) == ["Open Data · Connections"])
    #expect(owner.dock.model == before && !model.browsing)
    bar.runSelected()
    let id = DataController.panelID
    let open = try #require(owner.dock.model.group(holding: id))
    #expect(open.active == id && !bar.isOpen)
    bar.open("> /?show=data:settings", animated: false)
    #expect(bar.items.map(\.label) == ["Open Data · Connection settings"])
    let settings = DataConnectionSettings.panelID
    #expect(owner.dock.panel(settings) == nil)
    bar.runSelected()
    let page = try #require(owner.dock.panel(settings)?.view as? NSHostingView<DataConnectionSettings>)
    #expect(page.rootView.current && page.rootView.initialID == DataSample.production.connectionID)
    #expect(owner.dock.model.group(open.id)?.active == settings)
    #expect(model.selected == DataSample.production && !model.browsing)
    for name in ["sql-rows", "sql-structure", "sql-console", "unavailable-store", "settings/other"] {
        bar.open("?show=data:" + name, animated: false)
        #expect(bar.items.isEmpty && bar.note != nil && bar.note?.contains(name) == false)
        bar.runSelected()
        #expect(bar.isOpen && owner.dock.model.group(open.id)?.active == settings)
    }
    bar.close()
    #expect(!model.busy && requests.bodies.isEmpty)
}

@MainActor @Test func a3917_onlyPreviouslyLoadedSQLPagesCanBeRevealed() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let model = data.model
    let requests = DataRequests()
    model.request = { command in
        requests.bodies.append(command)
        return try DataSample.answer(command)
    }
    owner.showDataSample("home")
    model.open(DataSample.local.connectionID)
    #expect(data.localDestination("home") == nil && data.localDestination("sql-console") == nil)
    try await a923Until("the requested schema") { model.browsing && !model.busy }
    model.showTable(namespace: "public", name: "profiles")
    try await a923Until("the requested rows") { model.rows != nil && !model.busy }
    #expect(data.localDestination("sql-structure") == nil && requests.bodies.count == 2)
    model.show(.structure)
    try await a923Until("the requested structure") { model.currentStructure != nil && !model.busy }
    #expect(requests.bodies.count == 3)
    let bar = owner.palette
    for (name, title, page) in [("sql-rows", "Rows", DataPage.rows), ("sql-structure", "Structure", .structure),
                                ("sql-console", "SQL console", .console)] {
        let previous = model.page
        bar.open("?show=data:" + name, animated: false)
        #expect(bar.items.map(\.label) == ["Open Data · " + title] && model.page == previous)
        bar.runSelected()
        #expect(!bar.isOpen && model.page == page && !model.busy)
    }
    model.sql = "SELECT 12"
    #expect(data.localDestination("home") == nil && data.localDestination("sql-rows") == nil)
    let console = try #require(data.localDestination("sql-console"))
    console.run()
    #expect(model.sql == "SELECT 12" && model.page == .console)
    await Task.yield()
    #expect(requests.bodies.count == 3 && !model.isRunning)
}

@MainActor @Test func a3917_changedSelectionPlacementCoverAndDiscoveryInvalidateThePreview() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    owner.showDataSample("home")
    let model = data.model
    let id = DataConnectionSettings.panelID
    let initial = try #require(data.localDestination("settings"))
    model.select(DataSample.preview.connectionID)
    initial.run()
    #expect(owner.dock.panel(id) == nil)
    let moved = try #require(data.localDestination("settings"))
    owner.dock.change { $0.restore() }
    moved.run()
    #expect(owner.dock.panel(id) == nil)
    let covered = try #require(data.localDestination("settings"))
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    #expect(data.localDestination("home") == nil)
    covered.run()
    cover.removeFromSuperview()
    #expect(owner.dock.panel(id) == nil)
    let refreshed = try #require(data.localDestination("settings"))
    model.connections = DataSample.connections
    refreshed.run()
    #expect(owner.dock.panel(id) == nil)
    model.connections.append(DataSample.preview)
    #expect(data.localDestination("settings") == nil)
    model.connections = DataSample.connections
    model.request = { _ in throw DataModel.unexpected }
    #expect(data.localDestination("home") == nil && !model.currentDiscovery)
}

@MainActor @Test func a3917_detachedNavigationUsesItsOwnWindowAndExpiresOnReturn() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.showDataSample("home")
    let data = try #require(owner.data)
    let before = owner.dock.model
    let docked = try #require(data.localDestination("settings"))
    data.openWindow()
    let detached = try #require(data.presentation)
    let browser = try #require(detached.window.contentView as? NSHostingView<DataBrowserView>)
    docked.run()
    #expect(browser.rootView.settingsPage == nil)
    let settings = try #require(data.localDestination("settings"))
    settings.run()
    #expect(browser.rootView.settingsPage?.current == true && data.presentation === detached)
    let home = try #require(data.localDestination("home"))
    home.run()
    #expect(browser.rootView.settingsPage == nil && detached.window.contentView === browser)
    let next = try #require(data.localDestination("settings"))
    detached.window.close()
    next.run()
    #expect(owner.dock.model == before && owner.dock.panel(DataConnectionSettings.panelID) == nil)
    #expect(data.presentation == nil && browser.window === owner.window)
}
