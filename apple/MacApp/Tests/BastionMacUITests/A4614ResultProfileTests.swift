import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4614Result(_ values: [String]) -> BNDataResult {
    func cell(_ value: String) -> BNDataCell {
        .with { $0.text = value; $0.bytes = UInt64(value.utf8.count) }
    }
    return .with { result in
        result.columns = ["text", "integer"].map { type in .with { $0.name = "n"; $0.type = type } }
        result.rows = values.map { value in .with { $0.cells = [cell(value), cell("1")] } }
        result.tag = "SELECT"
    }
}

@Test func a4614_countsExactObservedBytesWithinOneColumnAndRetainsOnlyAnonymousCounts() throws {
    var result = a4614Result(["1", "1.0", "01", "é", "e\u{301}", "é", "", "NULL", "[masked]", "•••", "x'1234'"])
    let other = try DataResultProfile(result, column: 1)
    #expect(other.distinct == 1 && other.frequencies == [result.rows.count: 1])
    result.rows.append(.with { $0.cells = [.with { $0.isNull = true }] })
    result.rows.append(.with { $0.cells = [.with { $0.cut = true; $0.text = "1"; $0.bytes = 3 }] })
    result.rows.append(.with { $0.cells = [.with { $0.text = "size mismatch" }] })
    result.rows.append(BNDataRow())
    result.more = true
    let profile = try DataResultProfile(result, column: 0)
    #expect(profile.loaded == 15 && profile.partial)
    #expect(profile.nulls == 1 && profile.cut == 1 && profile.masked == 3 && profile.missing == 2)
    #expect(profile.distinct == 7 && profile.frequencies == [2: 1, 1: 6])
    result.columns[1].type = "bytea"
    let hidden = try DataResultProfile(result, column: 1)
    #expect(hidden.masked == 11 && hidden.distinct == 0 && hidden.frequencies.isEmpty)
}

@Test func a4614_emptyResultsAreDistinctFromUnboundedFailedOrPlanResults() throws {
    let empty = try DataResultProfile(a4614Result([]), column: 1)
    #expect(empty.loaded == 0 && !empty.partial && empty.frequencies.isEmpty)
    var result = a4614Result(["1"])
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultProfile(result, column: -1) }
    result.error.message = "Failed"
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultProfile(result, column: 0) }
    result.clearError()
    result.tag = "EXPLAIN 12"
    #expect(!DataResultProfile.eligible(result))
    result.tag = ""
    result.columns = [.with { $0.name = "QUERY PLAN" }]
    #expect(!DataResultProfile.eligible(result))
    let extra = a4614Result(Array(repeating: "", count: Limits.dataQueryRowsMax + 1))
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultProfile(extra, column: 1) }
    let full = String(repeating: "a", count: Limits.dataCellMaxBytes)
    let large = a4614Result(Array(repeating: full, count: Limits.dataResultBytes / Limits.dataCellMaxBytes))
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultProfile(large, column: 0) }
}

@MainActor private func a4614Visit(_ check: @MainActor (DataModel) async throws -> Void) async throws {
    let calls = DataRequests()
    let model = calls.model
    model.connections = DataSample.connections
    try await calls.openBrowser()
    model.show(.console)
    model.sql = "SELECT 1"
    model.console = a4614Result(["one", "two", "one"])
    let host = A923Host()
    let link = try await a923Connect(host)
    model.explainConnection = { link }
    do {
        try await check(model)
        #expect(calls.bodies.isEmpty && model.statements.isEmpty)
        #expect(await host.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

@MainActor @Test func a4614_staleClicksCannotReadAReplacementResultOrAnotherVisit() async throws {
    try await a4614Visit { model in
        let visit = UUID()
        @MainActor func request() throws -> DataResultProfile.Request {
            let source = try #require(DataResultProfile.Source(model, visit: visit))
            return DataResultProfile.Request(source: source, column: 0)
        }
        let original = try request()
        await #expect(throws: DataResultProfile.Failure.changed) { try await original.read(model) { false } }
        model.console = a4614Result(["one", "two", "one"])
        await #expect(throws: DataResultProfile.Failure.changed) { try await original.read(model) { true } }
        let replacement = try request()
        model.sql = "SELECT 2"
        await #expect(throws: DataResultProfile.Failure.changed) { try await replacement.read(model) { true } }
        let edited = try request()
        model.page = .rows
        #expect(DataResultProfile.Source(model, visit: visit) == nil)
        model.page = .console
        await #expect(throws: DataResultProfile.Failure.changed) { try await edited.read(model) { true } }
        let latest = try request()
        model.hostID = "other"
        await #expect(throws: DataResultProfile.Failure.changed) { try await latest.read(model) { true } }
    }
}

@MainActor @Test func a4614_onlyAnExplicitHeaderClickProfilesTheLoadedResult() async throws {
    try await a4614Visit { model in
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
        let root = NSHostingView(rootView: DataConsoleView(model: model, sizes: DataConsoleSplit(defaults: MemoryDefaults())))
        let window = host(root, size: NSSize(width: 980, height: 690))
        defer { window.close() }

        @MainActor func node(_ name: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let item = stack.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == name || item.accessibilityLabel?() == name { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ name: String) async throws {
            try await a923Until("ready for " + name) { node(name)?.isAccessibilityEnabled?() == true }
            try #require(node(name)?.accessibilityPerformPress?() == true)
        }
        let counts = "data.profile.counts"
        let open = "data.profile.column.0"
        try await a923Until("column profile action") { node(open) != nil }
        #expect(node(counts) == nil)
        try await press(open)
        try await a923Until("loaded profile") { node(counts) != nil }
        try await press("data.profile.close")
        try await a923Until("closed profile") { node(counts) == nil }
        try await press("data.profile.column.1")
        try await a923Until("other column") { node(counts) != nil }
        model.console = a4614Result(["three"])
        try await a923Until("old counts retired") { node(open) != nil && node(counts) == nil }
        try await press(open)
        try await a923Until("new counts") { node(counts) != nil }
        try await press("History")
        try await a923Until("history retires the result") { node(counts) == nil && node(open) == nil }
        try await press("Results")
        try await a923Until("return without a profile") { node(open) != nil && node(counts) == nil }
        model.console?.tag = "EXPLAIN"
        try await a923Until("no action for plans") { node(open) == nil }
        #expect(!window.isVisible)
    }
}
