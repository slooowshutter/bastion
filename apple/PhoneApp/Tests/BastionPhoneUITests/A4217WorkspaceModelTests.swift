import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a4217Report(_ id: String) -> BNUsageReport {
    .with {
        $0.rows = [.with {
            $0.keys = [id]
            $0.turns = 3
            $0.costReportedUsd = 5
            $0.inputNew.value = 600
            $0.inputNew.reported = 3
        }]
        $0.priceCoverage = [.with { $0.key = id; $0.rows = 3; $0.reported = 3 }]
        $0.workspaceModels = [.with { $0.workspaceID = id; $0.model = "atlas-2"; $0.turns = 3 }]
    }
}

@Test func a4217_missingAndMismatchedModelEvidenceKeepsTotals() throws {
    let space = BNWorkspace.with { $0.workspaceID = BastionID.make(); $0.name = "Maps" }
    let usage = a4217Report(space.workspaceID)
    var report = PhoneUsageReport()
    report.read(usage, workspaces: [space])
    let valid = try #require(report.breakdown?.rows(by: .tokens).first?.modelSummary)
    #expect(valid.contains("atlas-2") && valid.contains("3"))
    var malformed = usage
    malformed.workspaceModels[0].workspaceID = BastionID.make()
    var legacy = usage
    legacy.workspaceModels = []
    for raw in [legacy, malformed] {
        report.read(raw, workspaces: [space])
        let row = try #require(report.breakdown?.rows(by: .cost).first)
        #expect(row.cost == 5 && row.tokens == 600 && row.modelSummary == nil)
    }
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A4217Visit {
    var space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 1
        $0.name = "Chief"
    }
    var now = Date(timeIntervalSince1970: 1_794_493_380)
    var reads = 0

    private func read() -> BNUsageReport {
        reads += 1
        return a4217Report(space.workspaceID)
    }

    var source: PhoneUsageSource {
        let id = PhoneToolActivity.Identity(recordID: "mac", hostID: "paired", connection: ObjectIdentifier(self),
                                            generation: 1, epoch: 1)
        return PhoneUsageSource(
            connectionID: id.connection, now: now, workspaces: [space],
            limits: { _ in .init() }, tokens: { _ in await self.read() },
            models: .init(id: .init(machine: id, epoch: id.epoch), current: { true },
                          query: { _ in Issue.record("Unexpected model query"); return .init() }))
    }
}

@MainActor @Test func a4217_verifiedChiefRowShowsTheModelBeforeExpansionAndDropsItOnReplacement() async throws {
    let visit = A4217Visit()
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    let sheet = PhoneUsageSheet(machines: [mac], source: { _ in visit.source })
        .environment(\.timeZone, .gmt)
        .frame(width: 320, height: 1400)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "usage.workspace." + id }
    }
    func label() -> String { node("row.0")?.object.accessibilityLabel?() ?? "" }
    await phoneEventually("workspace report") { node("explore") != nil }
    try #require(node("explore")?.press() == true)
    await phoneEventually("model by cost") { label().contains("Chief, $5.00") && label().contains("atlas-2") }
    #expect(node("details") == nil)
    try #require(node("tokens")?.press() == true)
    await phoneEventually("model by tokens") { label().contains("Chief, 600") && label().contains("atlas-2") }
    visit.space.createdMs += 1
    await phoneEventually("replacement cannot borrow an old model") { label() == "Unknown workspace, 600" }
    visit.now = Calendar.current.date(byAdding: .day, value: 1, to: visit.now) ?? .distantFuture
    await phoneEventually("the prior day's report disappears") { node("explore") == nil }
    #expect(visit.reads == 1)
}
#endif
