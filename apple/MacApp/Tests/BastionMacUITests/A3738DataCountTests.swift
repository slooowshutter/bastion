import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3738_oneExplicitCountGivesRowsAndStructureTheSameAccessibleDuration() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let size = NSSize(width: 1280, height: 760)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let next = queue.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == id { return next }
            queue += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func words(_ id: String) -> String {
        guard let item = node(id) else { return "" }
        let value: (() -> Any?)? = item.accessibilityValue
        return (item.accessibilityLabel?() ?? "") + " " + (value?() as? String ?? "")
    }
    try await a923Until("estimate") { words("data.rowSummary").contains("About 240 rows") }
    #expect(!words("data.rowSummary").contains(" ms") && spy.bodies.count == 1)
    try #require(node("data.count")?.accessibilityPerformPress?() == true)
    try await a923Until("exact rows with duration") { words("data.rowSummary").contains("Counted in 3 ms") }
    #expect(model.count == "240" && model.countElapsedMs == 3)
    guard case .runDataQuery(let query) = spy.bodies.last else { Issue.record("Missing explicit count"); return }
    #expect(query.sql == Connection.dataCountSQL(namespace: "public", name: "profiles"))
    model.apply([.with { $0.column = "username"; $0.op = .equal; $0.value = "marc" }])
    try await spy.settled()
    try await a923Until("duration belongs to the total") {
        let summary = words("data.rowSummary")
        return summary.contains("1 row matches") && summary.contains("240 rows total") && summary.contains("All rows counted in 3 ms")
    }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3738-filtered.png")
    model.show(.structure)
    try await a923Until("same count in Structure") {
        let summary = words("data.structure.count")
        return summary.contains("Exactly 240 rows") && summary.contains("Counted in 3 ms")
    }
    #expect(spy.bodies.count == 4 && model.statements.isEmpty)
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    #expect(model.count == nil && model.countElapsedMs == nil && spy.bodies.count == 5)
}

@MainActor @Test func a3738_onlyCompleteCountsOwnTimingAndAReplacedSchemaCannotInheritIt() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let malformed: [(inout BNDataResult) -> Void] = [
        { $0.more = true }, { $0.columns = [] }, { $0.rows[0].cells[0].cut = true },
        { $0.rows[0].cells[0].text = "-1" }, { $0.error.message = "Count unavailable" }
    ]
    for edit in malformed {
        spy.respond = { body in
            guard case .dataResult(var result) = try DataSample.answer(body) else { throw DataModel.unexpected }
            edit(&result)
            return .dataResult(result)
        }
        model.requestCount()
        try await spy.settled()
        #expect(model.error != nil && model.count == nil && model.countElapsedMs == nil)
    }
    spy.respond = { body in
        guard case .dataResult(var result) = try DataSample.answer(body) else { throw DataModel.unexpected }
        result.rows[0].cells[0].text = "0"
        result.elapsedMs = 47
        return .dataResult(result)
    }
    model.requestCount()
    try await spy.settled()
    #expect(model.count == "0" && model.countElapsedMs == 47)
    #expect(DataTableSummary(model: model, object: DataSample.profiles).rowSummary == "0 rows")
    model.schemas[model.selectedID] = DataSample.schema
    #expect(model.count == nil && model.countElapsedMs == nil)
}

@MainActor @Test func a3738_lateCountsCannotReplaceAFilteredLowerBoundOrFollowANewHost() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.apply([.with { $0.column = "id"; $0.op = .notNull }])
    try await spy.settled()
    let summary = DataTableSummary(model: model, object: DataSample.profiles)
    try #require(model.rows?.more == true)
    #expect(summary.rowSummary.hasPrefix("More than \(Limits.dataPageRows) match"))
    var held: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .runDataQuery = body {
            await withCheckedContinuation { held = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    defer { held?.resume() }
    model.requestCount()
    try await spy.wait { held != nil }
    model.hostID = "another-host"
    held?.resume()
    held = nil
    try await spy.wait { returned && !model.busy }
    #expect(model.count == nil && model.countElapsedMs == nil)
}

@MainActor @Test func a3738_viewsDoNotAcquireAStorageCountAndMaterializedViewsCanHaveOneRow() async throws {
    let spy = DataRequests()
    try await spy.opened("fight_standings")
    let model = spy.model
    model.show(.structure)
    try await spy.settled()
    model.requestCount()
    #expect(!model.busy && model.countElapsedMs == nil && spy.bodies.count == 2)
    model.showStructure(namespace: "public", name: "weekly_leaderboard", part: .columns, revision: model.structureID)
    try await spy.settled()
    model.requestCount()
    try await spy.settled()
    let object = try #require(model.object)
    #expect(model.countElapsedMs == 3)
    #expect(DataTableSummary(model: model, object: object).rowSummary == "1 row")
    model.home()
    #expect(model.count == nil && model.countElapsedMs == nil)
}
