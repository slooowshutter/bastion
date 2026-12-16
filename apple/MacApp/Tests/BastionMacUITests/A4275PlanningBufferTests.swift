import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let planning4275 = "Planning Time: 0.091 ms"
private let execution4275 = "Execution Time: 0.125 ms"

private func report4275(_ footer: [String]) -> BNDataResult {
    let lines = [
        "Aggregate  (cost=0.01..2.00 rows=1 width=4) (actual time=0.008..0.100 rows=1 loops=1)",
        "  ->  Seq Scan on teams  (cost=0.01..1.02 rows=1 width=4) (actual time=0.002..0.030 rows=8 loops=2)",
        "        Filter: active",
        "        Buffers: shared hit=2"
    ] + footer
    return .with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = lines.map { line in .with { $0.cells = [.with { $0.text = line }] } }
    }
}

@Test func a4275_planningCountersAreIndependentOfTheLastMeasuredStep() throws {
    let counts = "shared hit=6 read=3 dirtied=2 written=1, local hit=3, temp read=2 written=2"
    let plan = DataExplainPlan(report4275(["Planning:", "  Buffers: " + counts, planning4275, execution4275]))
    try #require(plan.fallback == nil && plan.steps.count == 2)
    #expect(plan.planningBuffers == counts && plan.planning == "0.091" && plan.execution == "0.125")
    #expect(plan.slowest == 0 && plan.longest == 0.100 && plan.steps[0].firstChild == 1)
    let child = plan.steps[1]
    #expect(child.parent == 0 && child.inclusive == 0.060 && child.loops == 2)
    #expect(child.details == ["Filter: active", "Buffers: shared hit=2"])
    #expect(child.scanTip != nil && child.estimateWarning != nil)
    let ordinary = DataExplainPlan(report4275([execution4275]))
    #expect(ordinary.fallback == nil && ordinary.planningBuffers == nil && ordinary.steps.last?.details == child.details)
}

@Test func a4275_incompleteUnknownOrMisplacedPlanningDataKeepsTheOriginalResult() {
    func fallback(_ result: BNDataResult) {
        let plan = DataExplainPlan(result)
        #expect(plan.fallback != nil && plan.steps.isEmpty && plan.slowest == nil && plan.longest == nil)
        #expect(plan.planningBuffers == nil && plan.planning == nil && plan.execution == nil)
    }
    let start = "Planning:", detail = "  Buffers: shared hit=1"
    for counts in [
        "", "shared", "shared hit=", "shared hit=-1", "shared hit=1.5", "shared hit=18446744073709551616",
        "shared hit=1 hit=2", "shared read=3 hit=1", "temp hit=1", "shared hit=1, shared read=2",
        "local read=1, shared read=2", "cache hit=1", "shared extra=1", "shared hit=1\n  Filter: active"
    ] {
        fallback(report4275([start, "  Buffers: " + counts, planning4275, execution4275]))
    }
    for footer in [
        [start, planning4275, execution4275], [start, detail, execution4275], [start, detail, planning4275],
        ["  Planning:", detail, planning4275, execution4275], [start, "Buffers: shared hit=1", planning4275, execution4275],
        [start, "  Filter: active", planning4275, execution4275], [start, detail, detail, planning4275, execution4275],
        [start, detail, start, detail, planning4275, execution4275], [planning4275, start, detail, execution4275],
        [start, detail, execution4275, planning4275], [start, detail, planning4275, planning4275, execution4275]
    ] {
        fallback(report4275(footer))
    }
    var raw = report4275([start, detail, planning4275, execution4275])
    raw.more = true
    fallback(raw)
    raw.more = false
    raw.rows[5].cells[0].cut = true
    fallback(raw)
}

@MainActor @Test func a4275_planningDetailIsVisibleBesideTheTimingsOnANarrowPlan() async throws {
    let report = report4275(["Planning:", "  Buffers: shared hit=17 read=2", planning4275, execution4275])
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: DataExplainView(plan: DataExplainPlan(report), result: report))
    let window = host(root, size: NSSize(width: 380, height: 620))
    defer { window.close() }

    @MainActor func words(_ suffix: String) -> String {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.explain." + suffix {
                let value: (() -> Any?)? = node.accessibilityValue
                return value?() as? String ?? node.accessibilityLabel?() ?? ""
            }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return ""
    }
    try await a923Until("the separate planning detail and measured steps") {
        !words("planningBuffers").isEmpty && !words("step.1").isEmpty
    }
    #expect(words("planningBuffers") == "Planning buffers · shared hit=17 read=2")
    #expect(words("timing").contains("Planning 0.091 ms"))
    #expect(!words("step.1").contains("hit=17"))
    #expect(!window.isVisible && !window.isKeyWindow)
}
