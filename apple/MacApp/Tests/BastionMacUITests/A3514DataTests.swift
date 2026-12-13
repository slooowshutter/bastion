import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3514Frame(_ content: some View, width: Int, inset: Int = 0) throws -> Bool {
    let view = NSHostingView(rootView: content)
    let size = NSSize(width: width, height: 460)
    let window = host(view, size: size)
    defer { window.close() }
    // Compare before converting to the screen's color profile or encoding an HDR PNG.
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: Int(size.height), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let edge = bitmap.colorAt(x: width - inset - 1, y: bitmap.pixelsHigh / 2)
    return close(edge, NSColor(DataLook.red))
}

@MainActor @Test func a3514_inspectorWarnsOnlyForTheVisibleProductionConnection() throws {
    let spy = DataRequests()
    let model = spy.model
    let home = DataHomeView(model: model)
    for c in [DataSample.production, DataSample.local, DataSample.preview] {
        model.select(c.connectionID)
        let expected = c.tag == .production
        #expect(try a3514Frame(home.inspector(c), width: 312) == expected)
        #expect(try a3514Frame(DataBrowserView(model: model), width: 1280, inset: 8) == expected)
    }
    // Narrowing the list can change the displayed connection without changing the model's selection.
    model.search = "production"
    #expect(model.selected == DataSample.preview)
    #expect(try a3514Frame(DataBrowserView(model: model), width: 1024, inset: 8))
    model.select(DataSample.production.connectionID)
    model.search = "neon"
    #expect(try !a3514Frame(DataBrowserView(model: model), width: 1024, inset: 8))
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a3514_browserWarnsUntilTheNewConnectionOpens() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.open(DataSample.production.connectionID)
    try await spy.settled()
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    for page: DataPage in [.rows, .structure, .console] {
        model.show(page)
        try await spy.settled()
        #expect(try a3514Frame(DataBrowserView(model: model), width: 740))
    }
    model.open(DataSample.local.connectionID)
    try await spy.settled()
    #expect(try !a3514Frame(DataBrowserView(model: model), width: 740))
    #expect(spy.bodies.count == 4)
}

@MainActor @Test func a3514_matchesFollowAppliedPagesAndCountStillMeansAllRows() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await spy.opened()
    let summary = DataTableSummary(model: model, object: DataSample.profiles)
    #expect(summary.rowSummary == "About 240 rows")
    let all = BNDataFilter.with { $0.column = "id"; $0.op = .notNull }
    spy.respond = { body in
        let answer = try DataSample.answer(body)
        if case .readDataRows(let read) = body, read.offset == 0, case .dataResult(var page) = answer, page.more {
            page.rows = Array(page.rows.prefix(3))
            return .dataResult(page)
        }
        return answer
    }
    model.apply([all])
    try await spy.settled()
    #expect(summary.rowSummary == "More than 3 match  ·  About 240 rows total")
    model.more()
    try await spy.settled()
    #expect(spy.reads.last?.offset == 3)
    model.more()
    try await spy.settled()
    #expect(summary.rowSummary == "240 rows match  ·  About 240 rows total")
    model.apply([.with { $0.column = "username"; $0.op = .equal; $0.value = "marc" }])
    try await spy.settled()
    #expect(summary.rowSummary == "1 row matches  ·  About 240 rows total")
    #expect(spy.bodies.count == spy.reads.count)
    model.requestCount()
    #expect(model.counting)
    try await spy.settled()
    #expect(!model.counting)
    #expect(summary.rowSummary == "1 row matches  ·  240 rows total")
    model.apply([.with { $0.column = "username"; $0.op = .isNull }])
    try await spy.settled()
    #expect(summary.rowSummary == "0 rows match  ·  240 rows total")
    model.apply([])
    try await spy.settled()
    #expect(summary.rowSummary == "240 rows")
    #expect(spy.bodies.count == spy.reads.count + 1)
}

@MainActor @Test func a3514_cutCountsAreRejectedAndCancelledCountsCannotReplaceAnotherTable() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    spy.respond = { body in
        guard case .dataResult(var result) = try DataSample.answer(body) else { throw DataModel.unexpected }
        result.rows[0].cells[0].cut = true
        return .dataResult(result)
    }
    model.requestCount()
    try await spy.settled()
    #expect(model.count == nil && model.error != nil && !model.counting)
    var pending: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .runDataQuery = body {
            await withCheckedContinuation { pending = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    model.requestCount()
    try await spy.wait { pending != nil }
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    pending?.resume()
    try await spy.wait { returned }
    #expect(model.object == DataSample.fights && model.count == nil && !model.counting)
}

@MainActor @Test func a3514_viewsAndTablesDescribeOnlyKnownFacts() async throws {
    let spy = DataRequests()
    try await spy.opened("fight_standings")
    let model = spy.model
    let view = DataTableSummary(model: model, object: try #require(model.object))
    #expect(view.kind == "View" && view.readOnlyReason.contains("view"))
    #expect(view.rowSummary.hasSuffix("rows shown"))
    model.rows?.more = true
    #expect(view.rowSummary.hasPrefix("More than "))
    model.rows = nil
    #expect(view.rowSummary.isEmpty)
    model.showTable(namespace: "public", name: "weekly_leaderboard")
    try await spy.settled()
    let materialized = DataTableSummary(model: model, object: try #require(model.object))
    #expect(materialized.kind == "Materialized view")
    #expect(materialized.readOnlyReason.contains("materialized view"))
    var table = DataSample.profiles
    table.columns.removeFirst()
    let keyless = DataTableSummary(model: model, object: table)
    #expect(keyless.kind == nil && keyless.readOnlyReason.contains("no primary key"))
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a3514_consoleShortPageReportsTheActualNumberShown() {
    var result = DataSample.result
    result.more = true
    let summary = DataConsoleView.summary(result)
    #expect(summary.contains("\(result.rows.count) shown"))
    #expect(summary.contains("at most"))
    result.more = false
    #expect(!DataConsoleView.summary(result).contains("at most"))
}
