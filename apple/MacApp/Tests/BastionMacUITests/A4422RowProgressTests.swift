import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4422_shortPagesReportActualProgressAndOnlyExplicitCountRequestsATotal() async throws {
    let spy = DataRequests()
    spy.respond = { command in
        let answer = try DataSample.answer(command)
        guard case .readDataRows(let read) = command, case .dataResult(var result) = answer else { return answer }
        result.rows = Array(result.rows.prefix(read.offset == 0 ? 3 : 2))
        result.more = read.offset == 0
        return .dataResult(result)
    }
    try await spy.opened()
    let model = spy.model
    #expect(model.rowProgress == "3 rows loaded · More available")
    model.requestCount()
    #expect(model.rowProgress == "3 rows loaded · More available")
    try await spy.settled()
    #expect(model.count == String(DataSample.profiles.rowEstimate))
    model.more()
    model.more()
    #expect(model.rowProgress == "3 rows loaded · Reading the next page…")
    try await spy.settled()
    #expect(model.rowProgress == "5 rows loaded · End of results")
    model.more()
    #expect(spy.reads.map(\.offset) == [0, 3])
    #expect(spy.bodies.count == 3)
}

@MainActor @Test func a4422_failedPageAndStaleRetryCannotFinishASortedGrid() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let loaded = "\(Limits.dataPageRows.formatted()) rows loaded"
    spy.respond = { _ in .dataResult(.with { $0.error.message = "Read failed" }) }
    model.more()
    try await spy.settled()
    #expect(model.error == "Read failed")
    #expect(model.rowProgress == loaded)

    var delayed: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { command in
        if case .readDataRows(let read) = command, read.offset > 0 {
            await withCheckedContinuation { delayed = $0 }
            returned = true
        }
        return try DataSample.answer(command)
    }
    model.more()
    try await spy.wait { delayed != nil }
    let pending = spy.reads.last
    #expect(model.rowProgress == loaded + " · Reading the next page…")
    model.sort("username")
    #expect(model.rowProgress == loaded)
    delayed?.resume()
    try await spy.wait { returned && !model.busy && spy.bodies.count >= 5 }
    #expect(model.sortColumn == "username")
    #expect(model.rowProgress == loaded + " · More available")
    let cancelled = try #require(pending)
    #expect(cancelled.offset == UInt64(Limits.dataPageRows))
    #expect(spy.bodies.contains(.stopDataRun(.with { $0.runID = cancelled.runID })))
    #expect(spy.bodies.count == 5)
}

@MainActor @Test func a4422_filterProgressStaysOnTheLoadedTableAndNeverClaimsAnIncompleteTotal() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.apply([.with { $0.column = "username"; $0.op = .equal; $0.value = "marc" }])
    try await spy.settled()
    #expect(model.rowProgress == "1 matching row loaded · End of results")
    model.rows?.notice = "Incomplete result"
    #expect(model.rowProgress == "1 matching row loaded")
    model.rows?.notice = ""
    model.cut = true
    #expect(model.rowProgress == "1 matching row loaded")
    model.cut = false
    model.show(.console)
    #expect(model.rowProgress == nil)
    model.show(.rows)
    model.apply([.with { $0.column = "username"; $0.op = .isNull }])
    try await spy.settled()
    #expect(model.rowProgress == nil)
    model.apply([])
    try await spy.settled()
    model.more()
    model.stop()
    #expect(model.rowProgress == "\(Limits.dataPageRows.formatted()) rows loaded · More available")
    model.hostID = "other"
    #expect(model.rowProgress == nil)
}

@MainActor @Test func a4422_footerIsAccessibleBelowANarrowGridWithoutAnotherRead() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let root = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain))
    root.sizingOptions = []
    let window = host(root, size: NSSize(width: 420, height: 380))
    defer { window.close() }
    @MainActor func status() -> [String] {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var index = 0
        while index < queue.count {
            let item = queue[index]
            index += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.rows.progress" {
                let read: (() -> Any?)? = item.accessibilityValue
                let value = read?()
                return [item.accessibilityLabel?(), value as? String, (value as? NSAttributedString)?.string].compactMap { $0 }
            }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return []
    }
    @MainActor func check(_ expected: String) async throws {
        do {
            try await spy.wait { status().contains(expected) }
        } catch {
            Issue.record("Expected \(expected), found \(status()) in the footer with model progress \(model.rowProgress ?? "missing")")
            throw error
        }
    }
    try await check("\(Limits.dataPageRows.formatted()) rows loaded · More available")
    #expect(root.bounds.width == 420)
    #expect(spy.bodies.count == 1)
    model.more()
    try await check("\(DataSample.profiles.rowEstimate.formatted()) rows loaded · End of results")
    #expect(spy.bodies.count == 2)
    #expect(!window.isVisible)
}
