#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func a4290Report() -> BNUsageReport {
    func row(_ key: String, cost: Double, input: UInt64) -> BNUsageRow {
        .with {
            $0.keys = [key]
            $0.turns = 2
            $0.costReportedUsd = cost
            $0.inputNew = .with { $0.value = input; $0.reported = 2 }
        }
    }
    return .with {
        $0.rows = [row("east", cost: 5, input: 100), row("west", cost: 2, input: 600)]
        $0.priceCoverage = ["east", "west"].map { id in
            .with { $0.key = id; $0.rows = 2; $0.reported = 2 }
        }
    }
}

@MainActor private func a4290Value(_ node: A3012Node?) -> String? {
    let value = NSSelectorFromString("accessibilityValue")
    guard let object = node?.object as? NSObject, object.responds(to: value) else { return nil }
    return object.perform(value)?.takeUnretainedValue() as? String
}

private actor A4290Reads {
    private(set) var count = 0
    func report() -> BNUsageReport {
        count += 1
        return a4290Report()
    }
}

@MainActor @Test func a4290_topCostFollowsTheWorkspaceAcrossMeasuresAndExpansionWithoutAnotherRead() async throws {
    let reads = A4290Reads()
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    let id = PhoneToolActivity.Identity(recordID: mac.id, hostID: "paired", connection: ObjectIdentifier(reads), generation: 1)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in
        PhoneUsageSource(
            connectionID: id.connection, now: Date(),
            workspaces: [.with { $0.workspaceID = "east"; $0.name = "Maps" }, .with { $0.workspaceID = "west"; $0.name = "Charts" }],
            limits: { _ in .init() }, tokens: { _ in await reads.report() },
            models: .init(id: .init(machine: id, epoch: 1), current: { true },
                          query: { _ in Issue.record("Unexpected model query"); return .init() }))
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 284, height: 1700), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "usage.workspace." + id }
    }
    func marked(_ id: String, state: String) -> Bool {
        guard let row = node(id), let value = a4290Value(row) else { return false }
        return row.object.accessibilityLabel?()?.contains("Maps") == true && value.contains(state) && value.contains("Top cost")
    }
    await phoneEventually("compact report") { node("explore") != nil }
    #expect(node("top") == nil)
    try #require(node("explore")?.press() == true)
    await phoneEventually("top workspace by cost") { marked("row.0", state: "Collapsed") }
    #expect(a4290Value(node("row.1")) == "Collapsed")
    try #require(node("tokens")?.press() == true)
    await phoneEventually("top cost stays on Maps in token order") { marked("row.1", state: "Collapsed") }
    #expect(a4290Value(node("row.0")) == "Collapsed")
    try #require(node("top")?.press() == true)
    await phoneEventually("the shortcut opens that same workspace") { node("details") != nil && marked("row.1", state: "Expanded") }
    #expect(await reads.count == 1)
    #expect(!window.isVisible)
}

@MainActor @Test func a4290_noShortcutOrSpokenMarkerWithoutAVerifiedUniqueMaximum() throws {
    let report = a4290Report()
    let names = ["east": "Maps", "west": "Charts"]
    var tie = report, partial = report, cut = report
    tie.rows[1].costReportedUsd = tie.rows[0].costReportedUsd
    partial.priceCoverage[1].reported = 1
    cut.cut = true
    for (sample, labels, verified) in [
        (tie, names, true), (partial, names, true), (cut, names, true), (report, names, false),
        (report, ["west": "Charts"], true), (report, ["east": "Maps", "west": "MAPS"], true),
    ] {
        let data = try #require(WorkspaceBreakdown(sample))
        let page = ScrollViewReader { reader in
            ScrollView {
                PhoneWorkspaceBreakdown(data: data, names: labels, verified: verified, reader: reader, measure: .constant(.cost))
            }
        }
        let (window, root) = PhoneSnapshot.laidOutView(of: page, dynamicTypeSize: .large)
        defer { window.close() }
        let nodes = a3012Nodes(root)
        #expect(!nodes.contains { $0.id == "usage.workspace.top" })
        let rows = nodes.filter { $0.id?.hasPrefix("usage.workspace.row.") == true }
        #expect(rows.count == (verified ? sample.rows.count : 0))
        #expect(rows.allSatisfy { a4290Value($0) == "Collapsed" })
    }
}
#endif
