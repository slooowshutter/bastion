import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3981_duplicateStatementsKeepTheirOwnSubmissionTimeAndReportedFactsOnly() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let sql = "SELECT 1"
    var result = DataSample.result
    result.tag = "private tag"
    result.notice = "private notice"
    result.rows = Array(result.rows.prefix(1))
    result.more = true
    spy.respond = { [result] _ in .dataResult(result) }
    let before = Date()
    model.run(sql)
    let first = try #require(model.historyEntries.first?.run)
    #expect(first.id == model.consoleRun?.id && first.outcome == .pending)
    #expect(first.submittedAt >= before && first.submittedAt <= Date())
    try await spy.settled()
    let cap = Limits.dataQueryRowsMax.formatted(.number.locale(Locale(identifier: "en_US")))
    #expect(first.outcome == .completed("1 shown in 14 ms  ·  First \(cap) rows at most"))
    spy.respond = { _ in .dataResult(DataSample.failure) }
    model.run(sql)
    try await spy.settled()
    spy.respond = { _ in throw CommandError(code: .internal, message: "private details") }
    model.run(sql)
    try await spy.settled()
    let runs = model.historyEntries.compactMap(\.run)
    let sent = spy.bodies.compactMap { body -> String? in
        if case .runDataQuery(let query) = body { return query.runID }
        return nil
    }
    #expect(model.statements == [sql, sql, sql] && Set(sent).count == 3)
    #expect(runs.map(\.id) == Array(sent.reversed()))
    #expect(runs.map(\.outcome) == [.requestFailed, .queryError("2 ms"), first.outcome])
    #expect(runs.allSatisfy { !$0.outcome.label.contains("private") })
    #expect(runs.last === first)
}

@MainActor @Test func a3981_stopAndSourceReplacementRejectLateResultsEvenForIdenticalSQL() async throws {
    for change in ["stop", "request", "connection", "workspace"] {
        let spy = DataRequests()
        try await spy.openBrowser()
        let model = spy.model
        model.show(.console)
        var held: CheckedContinuation<Void, Never>?
        defer { held?.resume() }
        var returned = false
        spy.respond = { body in
            if case .runDataQuery = body {
                await withCheckedContinuation { held = $0 }
                returned = true
                return .dataResult(DataSample.failure)
            }
            return try DataSample.answer(body)
        }
        let sql = "SELECT 1"
        model.run(sql)
        try await spy.wait { held != nil }
        let original = try #require(model.historyEntries.first?.run)
        switch change {
        case "request": model.request = { try DataSample.answer($0) }
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "workspace": model.workspaceID = "elsewhere"
        default: model.stopConsole(original.id)
        }
        try await spy.wait { spy.bodies.count == 2 }
        #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = original.id }))
        #expect(!model.busy && original.outcome == .stopped)
        if change == "connection" { #expect(model.historyEntries.isEmpty) }
        spy.respond = { _ in .dataResult(BNDataResult()) }
        model.run(sql)
        try await spy.settled()
        let current = try #require(model.historyEntries.first?.run)
        let result = model.console
        #expect(current.id != original.id && current.outcome != .pending)
        let prior = current.outcome
        held?.resume()
        held = nil
        try await spy.wait { returned }
        #expect(original.outcome == .stopped && current.outcome == prior && model.console == result)
    }
}

@MainActor @Test func a3981_diskKeepsOnlySQLAndRestartLeavesRunDetailsUnknown() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = dir.appendingPathComponent("history.json")
    let store = DataHistory(url: file)
    let model = DataModel(hostID: "mac", hostName: "This Mac", workspaceID: "project", history: store) { _ in
        .dataResult(DataSample.failure)
    }
    model.connections = [DataSample.local]
    model.selectedID = DataSample.local.connectionID
    model.browsing = true
    model.page = .console
    let sql = "SELECT 2"
    model.run(sql)
    let original = try Data(contentsOf: file)
    let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
    try await a923Until("a failed query") { !model.busy }
    #expect(model.historyEntries.first?.run?.outcome == .queryError("2 ms"))
    let current = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
    #expect(inode != nil && inode == current)
    #expect(try Data(contentsOf: file) == original)
    let saved = try JSONDecoder().decode([String: [String: [String]]].self, from: original)
    #expect(saved == [model.hostID: [model.selectedID: [sql]]])
    let restored = DataHistory(url: file).recent(host: model.hostID, connection: model.selectedID)
    #expect(restored.map(\.sql) == [sql] && restored.first?.run == nil)
    try FileManager.default.removeItem(at: dir)
}

@MainActor @Test func a3981_historyButtonReadsTheOutcomeAndRecallsWithoutRunningOrSubstitutingADuplicate() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let sql = "SELECT 1"
    for _ in 0..<Limits.dataHistoryMax {
        model.history.record(sql, host: model.hostID, connection: model.selectedID)
    }
    spy.respond = { _ in .dataResult(DataSample.result) }
    model.run(sql)
    try await spy.settled()
    spy.respond = { _ in .dataResult(DataSample.failure) }
    model.run(sql)
    try await spy.settled()
    let run = try #require(model.historyEntries.first?.run)
    #expect(model.historyEntries.count == Limits.dataHistoryMax)
    let size = NSSize(width: 440, height: 660)
    let root = NSHostingView(rootView: DataConsoleView(model: model).background(DataLook.work))
    let owner = host(root, size: size)
    defer { owner.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    try #require(owner.makeFirstResponder(text))
    @MainActor func button(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = queue.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id || node.accessibilityLabel?() == id { return node }
            queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let first = "data.console.history.0"
    try await spy.wait { button("History") != nil }
    try #require(button("History")?.accessibilityPerformPress?() == true)
    try await spy.wait { button(first) != nil }
    let label = try #require(button(first)?.accessibilityLabel?() ?? nil)
    #expect(label.contains("Query failed") && label.contains("2 ms"))
    #expect(label.contains(run.submittedAt.formatted(date: .abbreviated, time: .standard)))
    #expect(!label.contains(DataSample.failure.error.message))
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3981-history.png")
    model.history.record(sql, host: model.hostID, connection: model.selectedID)
    try #require(button(first)?.accessibilityPerformPress?() == true)
    try await spy.wait { button(first) == nil }
    #expect(model.sql.isEmpty && spy.bodies.count == 2)
    try #require(button("History")?.accessibilityPerformPress?() == true)
    let next = "data.console.history.1"
    try await spy.wait { button(next) != nil }
    try #require(button(next)?.accessibilityPerformPress?() == true)
    try await spy.wait { model.sql == sql }
    #expect(text.selectedRange() == NSRange(location: 0, length: sql.utf16.count))
    #expect(owner.firstResponder === text && spy.bodies.count == 2)
}
