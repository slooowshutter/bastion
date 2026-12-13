import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor
final class DataRequests {
    let model: DataModel
    var bodies: [BNCommand.OneOf_Body] = []
    var respond: DataModel.Request = { try DataSample.answer($0) }

    init() {
        model = DataModel(hostID: "host", hostName: "This Mac", workspaceID: "space", history: DataHistory(url: nil)) {
            try DataSample.answer($0)
        }
        DataSample.show("home", on: model)
        model.request = { [weak self] body in
            guard let self else { throw CancellationError() }
            bodies.append(body)
            return try await respond(body)
        }
    }

    var reads: [BNReadDataRows] { bodies.compactMap { if case .readDataRows(let r) = $0 { return r }; return nil } }

    func wait(for condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(5)
        while !condition() && clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    func settled() async throws { try await wait { !model.busy } }

    func openBrowser() async throws {
        model.open(DataSample.local.connectionID)
        try await settled()
        try #require(model.browsing)
        bodies.removeAll()
    }

    func opened(_ table: String = "profiles") async throws {
        try await openBrowser()
        model.showTable(namespace: "public", name: table)
        try await settled()
    }
}

@MainActor @Test func a1302_fixtureButtonOpensOneTabAndShowsProduction() throws {
    _ = NSApplication.shared
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { window.close() }
    let data = try #require(window.data)
    window.root.layoutSubtreeIfNeeded()
    #expect(!data.button.isHidden)
    #expect(data.button.title.contains("4"))
    #expect(data.button.frame.width > 0)
    #expect(window.dock.model.group(holding: "data") == nil)
    data.button.performClick(nil)
    #expect(!data.model.browsing)
    #expect(window.dock.model.group(holding: "data")?.active == "data")
    let other = try #require(window.dock.model.groups.first { !$0.tabs.contains("data") })
    window.dock.change { $0.maximize(other.id) }
    data.open()
    #expect(window.dock.model.maximized == nil)
    #expect(window.dock.model.panels.filter { $0 == "data" }.count == 1)
    window.showDataSample("production")
    #expect(data.model.browsing && data.model.selected?.tag == .production)
    let view = try #require(window.dock.panel("data")?.view)
    view.layoutSubtreeIfNeeded()
    let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: picture)
    let red = (0..<min(6, picture.pixelsWide)).contains { x in
        guard let c = picture.colorAt(x: x, y: picture.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return false }
        return c.redComponent > 0.6 && c.redComponent > 1.4 * c.greenComponent
    }
    #expect(red)
}

@MainActor @Test func a1302_refreshAndFilterDoNotReadTables() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.schemas.removeAll()
    model.refresh()
    try await spy.settled()
    #expect(spy.bodies == [.listDataConnections(.with { $0.workspaceID = "space" })])
    #expect(model.connections.map(model.kindName) == ["Supabase Postgres", "Neon", "Supabase Postgres", "SQLite"])
    model.tag = .local
    #expect(model.visibleConnections.count == 2)
    model.kind = "SQLite"
    #expect(model.selected == DataSample.sqlite)
    model.search = "NO MATCH"
    #expect(model.visibleConnections.isEmpty)
    model.search = ""
    model.kind = ""
    model.tag = .remote
    model.search = "PREVIEW"
    #expect(model.visibleConnections == [DataSample.preview])
    #expect(spy.bodies.count == 1)
    model.open(DataSample.preview.connectionID)
    try await spy.settled()
    #expect(model.browsing && model.namespace == "public")
    #expect(model.object == nil && model.rows == nil)
    #expect(spy.bodies.count == 2)
    model.home()
    model.open(DataSample.preview.connectionID)
    try await spy.settled()
    guard case .readDataSchema(let kept) = spy.bodies.last else { Issue.record("Missing schema"); return }
    #expect(!kept.refresh)
    model.refresh()
    try await spy.settled()
    guard case .readDataSchema(let fresh) = spy.bodies.last else { Issue.record("Missing refresh"); return }
    #expect(fresh.refresh && spy.bodies.count == 4)
}

@MainActor @Test func a1302_pagingSortFilterAndCountOnlyOnClick() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    #expect(spy.bodies.count == 1)
    let first = try #require(spy.reads.first)
    #expect(first.name == "profiles" && first.namespace == "public" && first.offset == 0)
    #expect(first.workspaceID == "space" && first.connectionID == DataSample.local.connectionID)
    #expect(model.rows?.rows.count == Limits.dataPageRows)
    #expect(model.count == nil)
    model.more()
    model.more()
    try await spy.settled()
    #expect(spy.reads.map(\.offset) == [0, UInt64(Limits.dataPageRows)])
    #expect(model.rows?.rows.count == Int(DataSample.profiles.rowEstimate))
    model.more()
    #expect(!model.busy)
    model.sort("username")
    try await spy.settled()
    model.sort("username")
    try await spy.settled()
    let filter = BNDataFilter.with { $0.column = "city"; $0.op = .equal; $0.value = "Paris" }
    model.apply([filter])
    try await spy.settled()
    #expect(spy.reads.suffix(3).allSatisfy { $0.offset == 0 && $0.sortColumn == "username" })
    #expect(spy.reads.suffix(3).map(\.descending) == [false, true, true])
    #expect(spy.reads.last?.filters == [filter])
    #expect(Set(spy.reads.map(\.runID)).count == 5)
    #expect(spy.bodies.count == 5)
    model.requestCount()
    try await spy.settled()
    guard case .runDataQuery(let query) = spy.bodies.last else { Issue.record("Missing count"); return }
    #expect(query.sql == #"SELECT count(*) FROM "public"."profiles""#)
    #expect(model.count == String(DataSample.profiles.rowEstimate))
    #expect(model.history.statements(host: model.hostID, connection: model.selectedID).isEmpty)
}

@MainActor @Test func a1302_wideResultUsesReturnedRowCount() async throws {
    let spy = DataRequests()
    spy.respond = { body in
        if case .readDataRows(let read) = body, read.offset == 0, case .dataResult(var page) = try DataSample.answer(body) {
            page.rows = Array(page.rows.prefix(3))
            return .dataResult(page)
        }
        return try DataSample.answer(body)
    }
    try await spy.opened()
    spy.model.more()
    try await spy.settled()
    #expect(spy.reads.map(\.offset) == [0, 3])
}

@MainActor @Test func a1302_cutCellIsRequestedByPrimaryKeyOnlyOnClick() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.selectCell(row: 1, column: 4)
    #expect(model.cell?.cut == true)
    #expect(model.canShowAll)
    #expect(spy.bodies.count == 1)
    model.showAll()
    try await spy.settled()
    guard case .readDataCell(let request) = spy.bodies.last else { Issue.record("Missing Show all"); return }
    #expect(request.column == "bio")
    #expect(request.key == [model.rows?.rows[1].cells[0].text ?? ""])
    #expect(model.cell?.cut == false && !model.canShowAll)
    #expect(spy.bodies.count == 2)
    model.selectCell(row: 0, column: 4)
    #expect(model.cell?.isNull == true)
    model.selectCell(row: 1, column: 4)
    model.rows?.rows[1].cells[0].cut = true
    model.showAll()
    #expect(!model.canShowAll && !model.busy)
    let value = DataCellLabel.singleLine(.with { $0.text = "A\nB\tC\u{0}D"; $0.cut = true })
    #expect(value.hasSuffix("…"))
    #expect(value.rangeOfCharacter(from: .controlCharacters) == nil)
}

@MainActor @Test func a1302_dropOldAnswerAndStopItsRun() async throws {
    let spy = DataRequests()
    var delayed: CheckedContinuation<Void, Never>?
    var resumed = false
    spy.respond = { body in
        if case .readDataRows(let read) = body, read.name == "profiles" {
            await withCheckedContinuation { delayed = $0 }
            resumed = true
        }
        return try DataSample.answer(body)
    }
    let model = spy.model
    try await spy.openBrowser()
    model.showTable(namespace: "public", name: "profiles")
    try await spy.wait { delayed != nil }
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    let latest = model.rows
    delayed?.resume()
    try await spy.wait { resumed }
    #expect(latest != nil && model.rows == latest)
    let first = try #require(spy.reads.first)
    #expect(spy.bodies.contains(.stopDataRun(.with { $0.runID = first.runID })))
}

@MainActor @Test func a1302_refusalKeepsPreviousPageAndSort() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let page = model.rows
    spy.respond = { _ in throw CommandError(code: .invalidArgument, message: "Column no longer exists") }
    model.sort("lost")
    try await spy.settled()
    #expect(model.rows == page && model.sortColumn.isEmpty)
    #expect(model.error == "Column no longer exists")
    model.home()
    model.open(DataSample.preview.connectionID)
    try await spy.settled()
    #expect(!model.browsing && model.failures[DataSample.preview.connectionID] == model.error)
}

@MainActor @Test func a1302_secondClickReversesAnInflightSortAndCancelsTheWaiter() async throws {
    let spy = DataRequests()
    try await spy.opened()
    var cancelled = false
    spy.respond = { body in
        if case .readDataRows(let read) = body, !read.descending {
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                cancelled = Task.isCancelled
                throw error
            }
        }
        return try DataSample.answer(body)
    }
    spy.model.sort("city")
    try await spy.wait { spy.reads.count == 2 }
    spy.model.sort("city")
    try await spy.settled()
    try await spy.wait { cancelled }
    #expect(spy.reads.last?.descending == true)
    #expect(spy.model.error == nil && spy.model.descending)
}

@MainActor @Test func a1302_switchingConnectionsRestoresOnlyTheirOwnDraft() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    spy.model.show(.console)
    spy.model.sql = "SELECT 12"
    spy.model.open(DataSample.production.connectionID)
    try await spy.settled()
    #expect(spy.model.sql.isEmpty)
    spy.model.sql = "SELECT 34"
    spy.model.home()
    try await spy.openBrowser()
    #expect(spy.model.sql == "SELECT 12")
    #expect(spy.model.history.statements(host: spy.model.hostID, connection: spy.model.selectedID).isEmpty)
}

@MainActor @Test func a1302_liveDockCachesDiscoveryAndHidesTheButtonOnProtocolOne() async throws {
    _ = NSApplication.shared
    for version: UInt32 in [1, 2] {
        let host = A923Host(version: version)
        let first = DataSample.local
        await host.set { command in
            guard case .listDataConnections = command.body else { return nil }
            return .dataConnections(.with { $0.connections = [first] })
        }
        let connection = try await a923Connect(host)
        let style = StyleModel(defaults: MemoryDefaults())
        let source = try Fixture.dockWindow(style: style)
        let owner = DockWindowController(title: "Data", branch: "", workspaceID: "", panels: [],
                                         layout: .standard(left: [], middle: [], right: [], bottom: []), style: style)
        defer { owner.close(); source.close() }
        owner.search = source.search
        owner.work = source.work
        let review = try #require(source.review)
        review.isReady = { _ in true }
        review.connection = { _ in connection }
        owner.review = review
        let data = try #require(owner.data)
        if version == 1 {
            try await a923Until("the host update message") { data.model.error?.hasPrefix("Update Bastion on ") == true }
            #expect(data.button.isHidden)
            #expect(await host.commands.isEmpty)
        } else {
            try await a923Until("the host's connection list") { data.model.connections == [first] }
            #expect(!data.button.isHidden)
            for _ in 0..<3 { data.follow() }
            #expect(await host.commands.count == 1)
            data.model.refresh()
            try await a923Until("the explicit refresh") { !data.model.busy }
            #expect(await host.commands.count == 2)
        }
        await connection.stop()
    }
}
