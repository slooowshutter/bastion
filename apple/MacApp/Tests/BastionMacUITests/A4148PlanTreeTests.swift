import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4148Report() -> BNDataResult {
    let lines = [
        "Nested Loop  (cost=0.05..2.00 rows=1 width=8) (actual time=0.005..0.080 rows=1 loops=1)",
        "  ->  Sort  (cost=0.01..1.02 rows=1 width=4) (actual time=0.002..0.030 rows=1 loops=1)",
        "        Sort Key: teams.id",
        "        ->  Seq Scan on teams  (cost=0.00..1.00 rows=1 width=4) (actual time=0.001..0.010 rows=1 loops=1)",
        "              Filter: active",
        "  ->  Append  (cost=0.04..0.98 rows=1 width=4) (actual time=0.001..0.030 rows=1 loops=1)",
        "        ->  Seq Scan on players  (cost=0.00..0.60 rows=1 width=4) (actual time=0.001..0.010 rows=1 loops=1)",
        "        ->  Seq Scan on alumni  (cost=0.00..0.38 rows=1 width=4) (never executed)",
        "Execution Time: 0.091 ms"
    ]
    return BNDataResult.with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = lines.map { line in .with { $0.cells = [.with { $0.text = line }] } }
    }
}

@MainActor @Test func a4148_arrowsFollowParentsAndFirstChildrenAcrossSubtrees() throws {
    let plan = DataExplainPlan(a4148Report())
    try #require(plan.steps.map(\.level) == [0, 1, 2, 1, 2, 2])
    #expect(plan.steps.map(\.parent) == [nil, 0, 1, 0, 3, 3])
    #expect(plan.steps.map(\.firstChild) == [1, 2, nil, 4, nil, nil])
    #expect(plan.steps.map(\.lastChild) == [3, 2, nil, 5, nil, nil])
    #expect(plan.slowest == 0 && plan.longest == 0.080)
    #expect(plan.steps[5].inclusive == nil && plan.steps[5].actual == nil)
    @MainActor func move(_ key: KeyEquivalent, _ index: Int) -> Int {
        DataExplainView.destination(for: key, from: index, in: plan)
    }
    #expect(move(.leftArrow, 0) == 0)
    #expect(move(.rightArrow, 0) == 1)
    #expect(move(.rightArrow, 1) == 2)
    #expect(move(.rightArrow, 2) == 2)
    #expect(move(.downArrow, 2) == 3)
    #expect(move(.leftArrow, 3) == 0)
    #expect(move(.rightArrow, 3) == 4)
    #expect(move(.end, 4) == 5)
    #expect(move(.leftArrow, 5) == 3)
    #expect(move(.upArrow, 3) == 2)
    #expect(move(.home, 2) == 0)
}

@MainActor @Test func a4148_hiddenPlanActionsMoveSelectionAndResetWithoutRerunning() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataConsoleView(model: model))
    let window = host(root, size: NSSize(width: 460, height: 900))
    defer { window.close() }

    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.explain." + suffix { return node }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func present(_ report: BNDataResult) async throws {
        spy.respond = { _ in .dataResult(report) }
        model.run("EXPLAIN SELECT 1")
        try await spy.settled()
        try #require(spy.bodies.count == 1 && model.console == report)
        spy.bodies.removeAll()
    }
    @MainActor func atRoot() -> Bool {
        node("parent")?.isAccessibilityEnabled?() == false && node("child")?.isAccessibilityEnabled?() == true
    }
    let report = a4148Report()
    try await present(report)
    try await spy.wait { atRoot() }
    try #require(node("child")?.accessibilityPerformPress?() == true)
    try await spy.wait { node("step.1")?.accessibilityLabel?()?.contains("teams.id") == true }
    try #require(node("child")?.accessibilityPerformPress?() == true)
    try await spy.wait {
        node("step.2")?.accessibilityLabel?()?.contains("active") == true
            && node("child")?.isAccessibilityEnabled?() == false
    }
    try #require(node("parent")?.accessibilityPerformPress?() == true)
    try await spy.wait { node("step.1")?.accessibilityLabel?()?.contains("teams.id") == true }
    #expect(spy.bodies.isEmpty && model.console == report)
    let first = try #require(model.consolePlan?.id)
    try await present(report)
    try await spy.wait { model.consolePlan?.id != first && atRoot() }
    #expect(spy.bodies.isEmpty)

    var cut = report
    cut.rows[1].cells[0].cut = true
    try await present(cut)
    try await spy.wait { node("fallback") != nil && node("raw") != nil }
    #expect(node("parent") == nil && node("child") == nil && node("step.0") == nil)
    #expect(model.consolePlan?.steps.isEmpty == true && model.console == cut)
    #expect(spy.bodies.isEmpty && !window.isVisible)
}
