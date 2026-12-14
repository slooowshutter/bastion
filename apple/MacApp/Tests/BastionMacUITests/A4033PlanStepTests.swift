import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4033Report(_ title: String, _ details: [String] = [], estimate: UInt64 = 10,
                         actual: String? = "1.25", loops: UInt64 = 2) -> BNDataResult {
    let metric = actual.map { "(actual time=0.010..0.200 rows=\($0) loops=\(loops))" } ?? "(never executed)"
    let root = "\(title)  (cost=0.00..1.55 rows=\(estimate) width=8) \(metric)"
    let lines = [root] + details.map { "  " + $0 } + ["Planning Time: 0.012 ms", "Execution Time: 0.441 ms"]
    return BNDataResult.with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = lines.map { line in .with { $0.cells = [.with { $0.text = line }] } }
    }
}

@Test func a4033_compareRowsPerLoopAndRequireMoreThanTheDesignFactor() throws {
    func warning(_ estimate: UInt64, _ actual: String?) throws -> String? {
        let plan = DataExplainPlan(a4033Report("Aggregate", estimate: estimate, actual: actual, loops: 70))
        return try #require(plan.steps.first).estimateWarning
    }
    #expect(try warning(10, "2.5") == nil)
    #expect(try warning(10, "40") == nil)
    #expect(try warning(10, "2.49") == "Fewer rows than expected")
    #expect(try warning(10, "40.001") == "More rows than expected")
    #expect(try warning(10, "0") == "Fewer rows than expected")
    #expect(try warning(0, "0") == nil)
    #expect(try warning(0, "0.01") == "More rows than expected")
    #expect(try warning(UInt64.max, "73786976294838206460") == nil)
    #expect(try warning(UInt64.max, "73786976294838206461") == "More rows than expected")
    #expect(try warning(UInt64.max, nil) == nil)
}

@Test func a4033_keepQuotedExpressionsAndOnlyExplainKnownOperations() throws {
    let filter = #"(("Team ID" = '05'::text) AND ("Order" > 1))"#
    for (name, detail, operation) in [
        ("Seq Scan on \"League Scores\" s", "Filter", "sequentially"),
        ("Bitmap Heap Scan on scores", "Recheck Cond", "bitmap"),
        ("Index Scan using league on teams", "Index Cond", "index scan"),
        ("Hash Join", "Hash Cond", "hash table"),
        ("HashAggregate", "Group Key", "group key"),
        ("Sort", "Sort Key", "order")
    ] {
        let original = ["\(detail): \(filter)", "Workers Launched: 2"]
        let step = try #require(DataExplainPlan(a4033Report(name, original)).steps.first)
        #expect(step.operation?.contains(operation) == true)
        #expect(step.details == original && step.title == name)
        #expect(step.explainedDetails.first?.hasSuffix(filter) == true)
        #expect(step.explainedDetails.first != original.first && step.explainedDetails.last == original.last)
        #expect((step.scanTip != nil) == (detail == "Filter"))
    }
    let unknown = try #require(DataExplainPlan(a4033Report("Custom Scan", ["Extension detail"])).steps.first)
    #expect(unknown.operation == nil && unknown.explainedDetails == unknown.details)
    let skipped = try #require(DataExplainPlan(a4033Report("Seq Scan on teams", ["Filter: active"], actual: nil)).steps.first)
    #expect(skipped.scanTip == nil && skipped.operation == nil && skipped.explainedDetails == skipped.details)
    var cut = a4033Report("Sort")
    cut.rows[0].cells[0].cut = true
    #expect(DataExplainPlan(cut).steps.isEmpty)
}

@MainActor @Test func a4033_mountedStepGivesVoiceOverTheSameFilterAndWarning() throws {
    let report = a4033Report("Seq Scan on teams", ["Filter: active"])
    let plan = DataExplainPlan(report)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let view = NSHostingView(rootView: DataExplainView(plan: plan, result: report)
        .foregroundStyle(DataLook.text).background(DataLook.work))
    let size = NSSize(width: 380, height: 380)
    let window = host(view, size: size)
    defer { window.close() }
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    var heading: String?
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "data.explain.step.0" { heading = node.accessibilityLabel?() }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    let line = try #require(heading)
    #expect(line.contains("Keeps rows where active") && line.contains("Fewer rows than expected"))
    #expect(line.contains("check whether an index covers it"))
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4033-plan.png")
}
