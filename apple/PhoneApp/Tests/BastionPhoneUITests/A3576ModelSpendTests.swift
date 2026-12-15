import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3576_modelReadUsesTheExactWorkspaceRequestAndRejectsOldResponses() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let id = setup.record.id
    let host = try #require(PhoneUsageSource.live(recordID: id, model: setup.model))
    let models = try #require(host.models)
    #expect(PhoneUsageSource.live(recordID: id, model: setup.model, home: true)?.models == nil)
    let loader = PhoneUsageLoader()
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    await loader.load(.init(recordID: id, period: .week, connectionID: host.connectionID), source: host, timeZone: zone)
    let request = try #require(loader.report?.models)
    #expect(request.matches(host, recordID: id, period: .week))
    #expect(!request.matches(host, recordID: "different", period: .week))
    #expect(!request.matches(host, recordID: id, period: .today))
    func queries() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    #expect(await queries().map(\.groupBy) == [[.workspace]])
    // The test Mac does not implement usage reports. Never convert that response to zero dollars.
    let response = await models.read(request)
    guard case .failure(let error) = response else { Issue.record("Missing model query failure"); return }
    #expect(!error.message.isEmpty)
    let sent = await queries()
    #expect(sent.map(\.groupBy) == [[.workspace], [.model]])
    var expected = try #require(sent.first)
    expected.groupBy = [.model]
    #expect(sent.last == expected)
    setup.model.modelListsConnection[id, default: 0] += 1
    let replaced = try #require(PhoneUsageSource.live(recordID: id, model: setup.model))
    #expect(!request.matches(replaced, recordID: id, period: .week))
    #expect(await models.read(request) == nil)
    #expect(await queries() == sent)
}

private actor A3576Reports {
    var workspaces: [PhoneUsageRange] = []
    var models: [PhoneUsageRange] = []

    func workspace(_ range: PhoneUsageRange) -> BNUsageReport {
        workspaces.append(range)
        return BNUsageReport()
    }

    func model(_ range: PhoneUsageRange) -> BNUsageReport {
        models.append(range)
        return .with {
            $0.rows = [
                .with { $0.keys = ["Light"]; $0.costReportedUsd = 2 },
                .with { $0.keys = ["Full"]; $0.costReportedUsd = 6 },
            ]
        }
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a3576_tapToSelectThenReturnToAllAndReloadOnlyWhileExpanded() async throws {
    let reports = A3576Reports()
    let mac = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let identity = PhoneToolActivity.Identity(recordID: mac.id, hostID: "paired", connection: ObjectIdentifier(reports), generation: 1)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in
        PhoneUsageSource(
            connectionID: identity.connection, now: Date(timeIntervalSince1970: 1_794_493_380),
            limits: { _ in .init() }, tokens: { await reports.workspace($0) },
            models: .init(id: .init(machine: identity, epoch: nil), current: { true }, query: { await reports.model($0) }))
    }
    let (window, view) = PhoneSnapshot.laidOutView(
        of: sheet.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    func amount() -> String {
        guard let item = node("usage.models.amount") else { return "" }
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        // AppKit places a static text's spoken content in AXValue.
        let value = NSSelectorFromString("accessibilityValue")
        guard let object = item.object as? NSObject, object.responds(to: value) else { return "" }
        return object.perform(value)?.takeUnretainedValue() as? String ?? ""
    }
    await phoneEventually("workspace report") { node("usage.models") != nil }
    #expect(await reports.models.isEmpty)
    try press("usage.models")
    await phoneEventually("reported total") { amount().contains(WorkspaceSpend.dollars(8)) }
    let row = try #require(node("usage.models.row.0"))
    let label = row.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Full") && label.contains("75"))
    try press("usage.models.row.0")
    await phoneEventually("selected amount") { amount().contains(WorkspaceSpend.dollars(6)) }
    try press("usage.models.row.0")
    await phoneEventually("all models") { amount().contains(WorkspaceSpend.dollars(8)) }
    #expect(await reports.models.count == 1)
    try press("usage.week")
    await phoneEventually("weekly report") { await reports.models.count == 2 && node("usage.models.amount") != nil }
    try press("usage.refresh")
    await phoneEventually("weekly refresh") { await reports.models.count == 3 && node("usage.models.amount") != nil }
    let modelRanges = await reports.models
    let workspaceRanges = await reports.workspaces
    #expect(modelRanges.map(\.tokensFromMs) == workspaceRanges.map(\.tokensFromMs))
    #expect(modelRanges.map(\.toMs) == workspaceRanges.map(\.toMs))
    try press("usage.models")
    await phoneEventually("disclosure closed") { node("usage.models.report") == nil }
    try press("usage.today")
    await phoneEventually("only tokens reload") { await reports.workspaces.count == 4 && node("usage.models") != nil }
    #expect(await reports.models.count == 3)
}

@MainActor @Test func a3576_cutReportsKeepPricesWithoutInventingShares() throws {
    let report = ModelSpend(.with {
        $0.rows = [.with { $0.keys = ["Light"]; $0.costReportedUsd = 0.001 }]
        $0.cut = true
    })
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneModelSpendRows(report: report, period: .today), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    let row = try #require(a3012Nodes(view).first { $0.id == "usage.models.row.0" })
    let label = row.object.accessibilityLabel?() ?? ""
    #expect(label.contains("<$0.01") && !label.contains("%"))
    #expect(ModelSpend(.init()).total == nil)
    #expect(ModelSpend(.with { $0.rows = [.with { $0.keys = ["x"]; $0.costReportedUsd = .nan }] }).total == nil)
}
#endif
