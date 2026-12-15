import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3745_countsResultRowsOnlyAndNeverTreatsATagAsATotal() {
    var result = DataSample.result
    result.tag = "SELECT 8294"
    result.rows = []
    #expect(DataConsoleView.summary(result) == "0 rows in 14 ms  ·  SELECT 8294")
    result.rows = [BNDataRow()]
    #expect(DataConsoleView.summary(result) == "1 row in 14 ms  ·  SELECT 8294")
    result.rows.append(BNDataRow())
    #expect(DataConsoleView.summary(result) == "2 rows in 14 ms  ·  SELECT 8294")
    result.elapsedMs = 0
    #expect(DataConsoleView.summary(result) == "2 rows  ·  SELECT 8294")
    result.tag = ""
    #expect(DataConsoleView.summary(result) == "2 rows")
    result.columns = []
    result.rows = []
    result.tag = "SHOW"
    #expect(DataConsoleView.summary(result) == "SHOW")
    result.elapsedMs = 7
    #expect(DataConsoleView.summary(result) == "7 ms  ·  SHOW")
    result.columns = DataSample.result.columns
    result.error.message = "Missing table"
    result.more = true
    #expect(DataConsoleView.summary(result) == "7 ms  ·  SHOW")
    #expect(DataConsoleView.summary(BNDataResult()).isEmpty)
}

@MainActor @Test func a3745_aByteLimitReportsOnlyTheNumberShownAndTheCapIsNotATotal() {
    var result = DataSample.result
    let limit = Limits.dataQueryRowsMax
    let cap = limit.formatted(.number.locale(Locale(identifier: "en_US")))
    result.tag = "SELECT"
    result.rows = Array(repeating: BNDataRow(), count: limit)
    #expect(DataConsoleView.summary(result) == "\(cap) rows in 14 ms  ·  SELECT")
    result.more = true
    #expect(DataConsoleView.summary(result) == "First \(cap) rows in 14 ms  ·  SELECT")
    result.rows = [BNDataRow(), BNDataRow()]
    #expect(DataConsoleView.summary(result) == "2 shown in 14 ms  ·  First \(cap) rows at most  ·  SELECT")
    result.rows = []
    result.elapsedMs = 0
    #expect(DataConsoleView.summary(result) == "0 shown  ·  First \(cap) rows at most  ·  SELECT")
}

@MainActor @Test func a3745_narrowConsoleRendersTheLastResponseOnceAndClearsItOnError() async throws {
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
    let size = NSSize(width: 440, height: 660)
    let root = NSHostingView(rootView: DataConsoleView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    let text = try #require(find(root, CodeViewID.text) as? NSTextView)
    if #available(macOS 15, *) { text.writingToolsBehavior = .none }
    try #require(owner.makeFirstResponder(text))
    text.insertText("SELECT 1", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
    let event = try #require(keyEvent("\r", .command, code: returnKeyCode))

    @MainActor func values(_ id: String) -> [String] {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var output: [String] = []
        while let node = queue.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id {
                let read: (() -> Any?)? = node.accessibilityValue
                output.append(read?() as? String ?? node.accessibilityLabel?() ?? "")
            } else {
                queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
        }
        return output
    }

    let summary = "data.console.summary"
    let notice = "data.console.notice"
    #expect(values(summary).isEmpty && spy.bodies.isEmpty)
    var page = DataSample.result
    page.rows = Array(page.rows.prefix(1))
    page.more = true
    page.tag = "SELECT 738"
    page.notice = "Only the first result is shown."
    spy.respond = { [page] _ in .dataResult(page) }
    try #require(owner.performKeyEquivalent(with: event))
    try await spy.settled()
    try await spy.wait { values(summary) == [DataConsoleView.summary(page)] }
    #expect(values(notice) == [page.notice])
    #expect(spy.bodies.count == 1)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3745-narrow.png")

    spy.respond = { _ in .dataResult(DataSample.failure) }
    model.run(DataSample.invalidQuery)
    try await spy.settled()
    try await spy.wait { values(summary) == ["2 ms"] }
    #expect(values(notice).isEmpty && model.console?.error.message == DataSample.failure.error.message)
    #expect(spy.bodies.count == 2)
}
