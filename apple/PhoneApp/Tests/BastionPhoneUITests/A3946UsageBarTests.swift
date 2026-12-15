import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3946_fractionalSharesUseTheDrawnEdgesWithoutOverlappingTargets() {
    func part(_ id: String, _ offset: Double, _ width: Double) -> UsageSplitCosts.Part {
        .init(id: id, title: id, amount: width, offset: offset, width: width)
    }
    let parts = [part("A", 0, 0.75), part("B", 0.75, 0.2499), part("C", 0.9999, 0.0001), part("Empty", 1, 0)]
    let width: CGFloat = 117.5
    func hit(_ x: CGFloat) -> String? { PhoneUsageSplitRows.segment(at: x, width: width, parts: parts) }
    let middle = width * 0.75, tiny = width * 0.9999
    #expect(hit(0) == "A" && hit(middle.nextDown) == "A")
    #expect(hit(middle) == "B" && hit(tiny.nextDown) == "B")
    #expect(hit(tiny) == "C" && hit(width) == "C")
    #expect(hit(-1) == nil && hit(width.nextUp) == nil && hit(.nan) == nil)
    #expect(PhoneUsageSplitRows.segment(at: 0, width: width, parts: []) == nil)
    #expect(PhoneUsageSplitRows.segment(at: 0, width: width, parts: [part("Empty", 0, 0)]) == nil)
    for invalid: CGFloat in [0, -1, .infinity, .nan] {
        #expect(PhoneUsageSplitRows.segment(at: 0, width: invalid, parts: parts) == nil)
    }
}

#if os(macOS)
import AppKit

@MainActor private final class A3946Report: ObservableObject {
    @Published var point = LimitPoint(tsMs: 1_800_000_000_000, account: "Team", window: "session", usedPercent: 21,
                                      resetsAtMs: 1_800_000_060_000, kind: "claude")
    @Published var costs: UsageSplitCosts?
    let work: WorkState

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Team" }]
        }
        let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
        var state = WorkState()
        state.organizations = [owner]
        state.projects = [project]
        state.agents = [.with { $0.agentID = "claude"; $0.kind = .claude }]
        state.workspaces = ["Landing", "Reports"].map { name in
            .with { $0.workspaceID = BastionID.make(); $0.projectID = project.projectID; $0.name = name }
        }
        work = state
    }

    func update(_ amounts: [Double]) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = try #require(UsageSplitCosts.Request(point: point, cut: false, in: work, now: now))
        let rows = zip(work.workspaces, amounts).map { space, amount in
            BNUsageRow.with {
                $0.keys = [work.organizations[0].organizationID, "claude", "Team", "model", space.workspaceID]
                $0.turns = 1
                $0.costReportedUsd = amount
            }
        }
        let report = try #require(UsageSplitCosts(.with { $0.rows = rows }, request: request))
        costs = report
    }
}

private struct A3946View: View {
    @ObservedObject var report: A3946Report

    var body: some View {
        if let costs = report.costs { PhoneUsageSplitRows(costs: costs, point: report.point) }
    }
}

@MainActor @Test func a3946_adjustingAndPressingTheLegendShareOneSelectionEvenAtLargestText() async throws {
    let report = A3946Report()
    try report.update([3, 1])
    let costs = try #require(report.costs)
    let view = A3946View(report: report).frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "usage.split." + id }
    }
    func value() -> String? { node("bar")?.object.accessibilityValueDescription?() ?? nil }
    await phoneEventually("the total for the selected window") { value() == costs.summary }
    #expect(node("readout") == nil && node("note") != nil)
    #expect(node("bar")?.object.accessibilityPerformIncrement?() == true)
    await phoneEventually("the first share and exact reported amount") {
        value() == costs.parts[0].readout && node("readout") != nil
    }
    #expect(node("bar")?.object.accessibilityPerformIncrement?() == true)
    await phoneEventually("the last share") { value() == costs.parts[1].readout }
    #expect(node("part.1")?.press() == true)
    await phoneEventually("pressing the same legend row returns to all workspaces") {
        value() == costs.summary && node("readout") == nil
    }
    #expect(node("bar")?.object.accessibilityPerformDecrement?() == true)
    await phoneEventually("backward from the total starts at the last workspace") { value() == costs.parts[1].readout }
    #expect(node("bar")?.object.accessibilityPerformDecrement?() == true)
    await phoneEventually("the preceding workspace") { value() == costs.parts[0].readout }
    try report.update([1, 4])
    await phoneEventually("a new report clears selection even for the same workspace IDs") {
        node("readout") == nil && value() == report.costs?.summary
    }
    #expect(node("part.0")?.press() == true)
    await phoneEventually("the legend updates the adjustable bar") { value() == report.costs?.parts[0].readout }
    report.point.usedPercent = 22
    await phoneEventually("a new provider reading clears the old selection") { node("readout") == nil }
}
#endif
