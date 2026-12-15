import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4177_selectedFilteredScanHasItsOwnTipWhileParentKeepsTheHighlight() async throws {
    let lines = [
        "Append  (cost=0.00..5.00 rows=4 width=4) (actual time=0.002..0.080 rows=3 loops=1)",
        "  ->  Seq Scan on teams  (cost=0.00..1.00 rows=1 width=4) (actual time=0.001..0.040 rows=1 loops=1)",
        "        Filter: active",
        "  ->  Index Scan using league on players  (cost=0.00..1.00 rows=1 width=4) (actual time=0.001..0.010 rows=1 loops=1)",
        "        Filter: active",
        "  ->  Seq Scan on coaches  (cost=0.00..1.00 rows=1 width=4) (actual time=0.001..0.020 rows=1 loops=1)",
        "  ->  Seq Scan on alumni  (cost=0.00..1.00 rows=1 width=4) (never executed)",
        "        Filter: active",
        "Execution Time: 0.091 ms"
    ]
    let result = BNDataResult.with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = lines.map { line in .with { $0.cells = [.with { $0.text = line }] } }
    }
    let plan = DataExplainPlan(result)
    try #require(plan.steps.count == 5 && plan.slowest == 0 && plan.steps[1].parent == 0)
    let tip = try #require(plan.steps[1].scanTip)
    #expect(plan.steps.dropFirst(2).allSatisfy { $0.scanTip == nil })

    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataExplainView(plan: plan, result: result))
    let window = host(root, size: NSSize(width: 640, height: 800))
    defer { window.close() }

    @MainActor func step(_ index: Int) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.explain.step.\(index)" { return node }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let highlight = "Slowest including child steps"
    try await a923Until("filtered child visible") { step(1)?.accessibilityLabel?()?.contains(tip) == false }
    try #require(step(1)?.accessibilityPerformPress?() == true)
    try await a923Until("selected child explains the filter") { step(1)?.accessibilityLabel?()?.contains(tip) == true }
    let selected = try #require(step(1)?.accessibilityLabel?())
    #expect(selected.contains("Keeps rows where active") && !selected.contains(highlight))
    #expect(step(0)?.accessibilityLabel?()?.contains(highlight) == true)
    try #require(step(2)?.accessibilityPerformPress?() == true)
    try await a923Until("index scan selected") { step(2)?.accessibilityLabel?()?.contains("Keeps rows where active") == true }
    #expect(step(1)?.accessibilityLabel?()?.contains(tip) == false)
    #expect(step(2)?.accessibilityLabel?()?.contains(tip) == false)
    #expect(!window.isVisible)
}
