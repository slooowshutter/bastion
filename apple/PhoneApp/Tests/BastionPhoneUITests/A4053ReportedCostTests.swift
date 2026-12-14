import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func charges53(_ prices: [Double?], legacy: Bool = false) -> BNUsageReport {
    var report = BNUsageReport()
    for (index, price) in prices.enumerated() {
        let key = "group\(index)"
        report.rows.append(.with {
            $0.keys = [key]
            $0.turns = 1
            $0.costReportedUsd = price ?? 0
            $0.inputNew.value = UInt64(index + 1)
            $0.inputNew.reported = 1
        })
        if !legacy {
            report.priceCoverage.append(.with {
                $0.key = key
                $0.rows = 1
                $0.reported = price == nil ? 0 : 1
            })
        }
    }
    return report
}

@Test func a4053_mixedWorkspaceRowsKeepUnknownPricesSeparateFromZero() throws {
    var view = PhoneUsageReport()
    var raw = charges53([0, nil, 4])
    view.read(raw, workspaces: [])
    let report = try #require(view.breakdown)
    #expect(report.totalCost == 4 && report.costPartial && report.topID == nil)
    #expect(report.rows(by: .cost).map(\.cost) == [4, 0, nil])
    #expect(report.rows(by: .cost).map(\.width) == [1, 0, 0])
    #expect(report.rows(by: .tokens).map(\.cost) == [4, nil, 0])
    raw.priceCoverage.swapAt(0, 1)
    view.read(raw, workspaces: [])
    #expect(view.breakdown?.rows(by: .cost).allSatisfy { $0.cost == nil } == true)
    #expect(view.breakdown?.totalTokens == 6)
    view.read(charges53([0, 0]), workspaces: [])
    #expect(view.breakdown?.totalCost == 0 && view.breakdown?.topID == nil)
    #expect(view.breakdown?.rows(by: .cost).map(\.width) == [0, 0])
    view.read(charges53([0], legacy: true), workspaces: [])
    #expect(view.breakdown != nil && view.breakdown?.totalCost == nil)
}

#if os(macOS)
import AppKit

private actor A4053Readings {
    private(set) var count = 0

    func read() -> BNUsageReport {
        count += 1
        return charges53([0, 0])
    }

    nonisolated var source: PhoneUsageSource {
        let id = PhoneToolActivity.Identity(recordID: "mac", hostID: "paired", connection: ObjectIdentifier(self), generation: 1)
        return PhoneUsageSource(
            connectionID: id.connection, now: Date(timeIntervalSince1970: 1_794_493_380),
            workspaces: [.with { $0.workspaceID = "group0"; $0.title = "Maps" }, .with { $0.workspaceID = "group1"; $0.title = "Photos" }],
            limits: { _ in .init() }, tokens: { _ in await self.read() },
            tools: .init(identity: id, query: { _ in Issue.record("Unexpected tool query"); return .init() }),
            models: .init(id: .init(machine: id, epoch: nil), current: { true }, query: { _ in Issue.record("Unexpected model query"); return .init() }))
    }
}

@MainActor private func words53(_ node: A3012Node) -> String {
    let value: (() -> Any?)? = node.object.accessibilityValue
    return value?() as? String ?? node.object.accessibilityLabel?() ?? ""
}

@MainActor @Test func a4053_homeReportsZeroWithoutStartingAnExtraComparison() async throws {
    let readings = A4053Readings()
    let card = PhoneWorkspaceSpend(source: readings.source, recordID: "mac", refresh: nil)
    let (window, view) = PhoneSnapshot.laidOutView(of: card.frame(width: 320), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    let toggle = try #require(a3012Nodes(view).first { $0.id == "home.spend" })
    #expect(toggle.press())
    await phoneEventually("zero reported in Home") {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).contains { words53($0) == "$0.00 reported" }
    }
    #expect(await readings.count == 1)
}

@MainActor @Test func a4053_zeroWorkspaceCostsRemainSelectableWhenSwitchingToTokens() async throws {
    let readings = A4053Readings()
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in readings.source }
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "usage.workspace." + id }
    }
    func tap(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("the loaded workspace rows") { node("explore") != nil }
    try tap("explore")
    await phoneEventually("verified zero in the cost column") {
        node("row.0")?.object.accessibilityLabel?() == "Maps, $0.00"
    }
    #expect(node("top") == nil)
    try tap("row.0")
    await phoneEventually("the exact selected price") { node("details").map { words53($0).contains("Reported cost $0.00") } == true }
    try tap("tokens")
    await phoneEventually("token ordering with no extra report") {
        node("row.0")?.object.accessibilityLabel?() == "Photos, 2"
    }
    #expect(node("top") == nil)
    #expect(await readings.count == 1)
}

@MainActor @Test func a4053_modelRowsLabelZeroPartialAndLegacyReportsWithoutInventingShares() {
    for prices: [Double?] in [[0, 0], [0, nil], [4, nil, 0], []] {
        let legacy = prices.isEmpty
        let report = ModelSpend(legacy ? charges53([0], legacy: true) : charges53(prices))
        let rows = PhoneModelSpendRows(report: report, period: .today)
        let (window, view) = PhoneSnapshot.laidOutView(of: rows.frame(width: 320), dynamicTypeSize: .large)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "usage.models.empty" } == legacy)
        if legacy { continue }
        let names = nodes.filter { $0.id?.hasPrefix("usage.models.row.") == true }.compactMap { $0.object.accessibilityLabel?() }
        #expect(names.count == prices.compactMap { $0 }.count)
        #expect(names.contains { $0.contains("$0.00") })
        #expect(nodes.contains { words53($0).contains("Some costs are missing.") } == prices.contains(nil))
        if report.total == 0 {
            #expect(names.allSatisfy { !$0.contains("%") })
            #expect(nodes.contains { $0.id == "usage.models.amount" && words53($0) == "$0.00 reported" })
        }
    }
}
#endif
