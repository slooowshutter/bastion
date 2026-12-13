import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3111_theKindsKeepGroupOrderAndOnlyTheRowsAreFiltered() throws {
    let bench = try A1712Bench(A959States())
    bench.hosts.hosts[0].work.chief.items = ChiefSamples.items(nowMs: a959NowMs)
    bench.work.refresh()
    let entries = bench.entries
    let all = NeedsYouFilter(entries, kind: nil)
    #expect(all.rows == entries)
    #expect(all.counts == [.decide: 9, .test: 5, .todo: 2])
    for kind in HomeNeedKind.allCases {
        let filter = NeedsYouFilter(entries, kind: kind)
        #expect(filter.head == all.head && filter.rest == all.rest)
        #expect(filter.counts == all.counts)
        #expect(filter.rows.count == all.counts[kind])
    }
    let decisions = NeedsYouFilter(entries, kind: .decide)
    #expect(decisions.chief.map(\.item.kind) == [.question, .result])
    #expect(decisions.waiting.map(\.agent.id) == ["c-engine", "c-wait", "c-five", "c-ask", "c-move"])
    #expect(decisions.failed.map(\.agent.id) == ["c-mfail", "c-fail"])
    let tests = NeedsYouFilter(entries, kind: .test)
    #expect(tests.chief.map(\.item.kind) == [.test])
    #expect(tests.tests == bench.work.tests)
    #expect(NeedsYouFilter(entries, kind: .todo).todos == bench.work.todos)
    #expect(NeedsYouFilter([], kind: nil).rows.isEmpty)
    #expect(NeedsYouFilter(decisions.rows, kind: .test).rows.isEmpty)
}

@MainActor @Test func a3111_onlyUpAndDownWalkVisibleRowsAcrossGroups() throws {
    let bench = try A3003Bench(A959States())
    let later = try a959Item(bench.dashboard, "c-ask")
    bench.model.setAside(later)
    let list = NeedsYouFilter(bench.entries, kind: .decide)
    let question = bench.key(ChiefSamples.questionItemID)
    let result = bench.key(ChiefSamples.resultItemID)
    let firstWait = try #require(list.waiting.first)
    let firstFailure = try #require(list.failed.first)
    let last = try #require(list.failed.last)
    #expect(list.neighbor(of: result, key: .downArrow, modifiers: []) == firstWait.id)
    #expect(list.neighbor(of: firstWait.id, key: .upArrow, modifiers: []) == result)
    #expect(list.neighbor(of: later.id, key: .downArrow, modifiers: []) == firstFailure.id)
    #expect(list.neighbor(of: question, key: .upArrow, modifiers: []) == nil)
    #expect(list.neighbor(of: last.id, key: .downArrow, modifiers: []) == nil)
    #expect(list.neighbor(of: nil, key: .downArrow, modifiers: []) == nil)
    #expect(list.neighbor(of: bench.key(ChiefSamples.testItemID), key: .downArrow, modifiers: []) == nil)
    #expect(list.neighbor(of: result, key: .downArrow, modifiers: .command) == nil)
    #expect(list.neighbor(of: result, key: .return, modifiers: []) == nil)
    #expect(list.neighbor(of: result, key: .space, modifiers: []) == nil)
}

/// Press a real segment or the empty state's button through SwiftUI's accessibility tree.
@MainActor
private func a3111Press(_ bench: A3003Bench, _ label: String) throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    bench.layout()
    var stack: [AnyObject] = [bench.dashboard.view]
    while let node = stack.popLast() {
        if node.accessibilityLabel?() == label, node.accessibilityPerformPress?() == true { return }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    Issue.record("Missing button: \(label)")
    throw CancellationError()
}

@MainActor @Test func a3111_filteringKeepsTheApprovalDelayAndRefreshKeepsThePin() async throws {
    let box = A959States()
    let bench = try A3003Bench(box)
    let model = bench.model
    // Beside the list the approval stays put. Stacked below it a filter moves the card and must rearm it.
    let group = try #require(bench.window.view.model.group(holding: DashboardController.panelID)).id
    bench.window.view.change { $0.maximize(group) }
    try await bench.until("the approval sits beside the list") { bench.dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom }
    let total = model.needsYouPageCount
    let approval = try await a959Front(bench.window, bench.dashboard, box, "c-ask")
    let key = try #require(approval.frontKey)
    let shown = try #require(model.needsYou.shown[key])
    try a3111Press(bench, "Decide 9")
    bench.layout()
    #expect(model.needsYou.picked == approval.id)
    #expect(model.needsYou.shown[key] == shown)
    #expect(model.needsYouArmed(key))
    try a3111Press(bench, "Test 1")
    let test = bench.key(ChiefSamples.testItemID)
    try await bench.until("Chief's test is in front") { model.needsYou.picked == test && model.needsYou.shown[key] == nil }
    #expect(!model.needsYouArmed(key))
    #expect(model.needsYouPageCount == total)
    var earlier = try bench.chief(ChiefSamples.testItemID).item
    earlier.itemID = "earlier"
    earlier.createdMs -= 1
    bench.hosts.items { $0.append(earlier) }
    bench.work.refresh()
    bench.layout()
    #expect(model.needsYou.picked == test)
    bench.hosts.answered(ChiefSamples.testItemID)
    bench.work.refresh()
    try await bench.until("the other test comes in front") { model.needsYou.picked == bench.key(earlier.itemID) }
    try a3111Press(bench, "Do 0")
    try await bench.until("no pin for an empty filter") { model.needsYou.picked == nil }
    #expect(model.needsYouPageCount == total)
    try a3111Press(bench, "Show everything")
    try await bench.until("the full queue is restored") { model.needsYou.picked == bench.entries.first?.id }
}

@MainActor @Test func a3111_aDelayedAnswerCannotTakeTheSelectionBackFromAnotherKind() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    do {
        let bench = try A3003Bench(box, connection: host.connection)
        let question = try bench.chief(ChiefSamples.questionItemID)
        try await bench.front(question.item.itemID, box)
        await host.host.hold { if case .answerChiefItem? = $0.body { true } else { false } }
        #expect(bench.work.answer(question, choiceID: "eur"))
        try await a35Until("the host got the answer") { await a3003Answers(host).count == 1 }
        try a3111Press(bench, "Test 1")
        let test = bench.key(ChiefSamples.testItemID)
        try await bench.until("the test is selected") { bench.model.needsYou.picked == test }
        #expect(bench.work.sending[question.id] != nil)
        #expect(!bench.work.answer(question, choiceID: "usd"))
        await host.host.release()
        try await bench.until("the answer is done") { bench.work.sending.isEmpty }
        #expect(bench.model.needsYou.picked == test)
        #expect(bench.work.doneToday.map(\.how) == ["Euros"])
        #expect(await a3003Answers(host).count == 1)
    } catch {
        await host.host.release()
        await host.stop()
        throw error
    }
    await host.stop()
}
