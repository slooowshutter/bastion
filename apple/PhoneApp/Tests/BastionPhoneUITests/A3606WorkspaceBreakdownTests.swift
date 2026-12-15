import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3606Report() -> BNUsageReport {
    func row(_ key: String, _ cost: Double, _ input: UInt64) -> BNUsageRow {
        .with {
            $0.keys = [key]
            $0.costReportedUsd = cost
            $0.durationMs = 12_500
            $0.turns = 1
            $0.inputNew = .with { $0.value = input; $0.reported = 1 }
            $0.output = .with { $0.value = 50; $0.reported = 1 }
        }
    }
    return .with { $0.rows = [row("first", 1.15, 750), row("second", 2.45, 150)] }
}

@Test func a3606_breakdownKeepsOnlyExactWorkspaceMatchesAndQualifiedPrices() throws {
    var report = PhoneUsageReport()
    var raw = a3606Report()
    var first = BNWorkspace.with { $0.workspaceID = "first"; $0.title = "Review" }
    var second = BNWorkspace.with { $0.workspaceID = "second"; $0.name = "Charts" }
    report.read(raw, workspaces: [first, second])
    let data = try #require(report.breakdown)
    #expect(data.tokensPartial && !data.costPartial && data.totalTokens == 1_000)
    #expect(data.topID == "second" && data.rows(by: .tokens).map(\.id) == ["first", "second"])
    #expect(report.workspaceNames(in: [first, second]) == ["first": "Review", "second": "Charts"])
    #expect(report.workspaceNames(in: [first, first, second]) == ["second": "Charts"])
    first.createdMs += 1
    second.name = "Renamed"
    #expect(report.workspaceNames(in: [first, second]).isEmpty)
    raw.cut = true
    report.read(raw, workspaces: [first, first])
    #expect(report.breakdown?.topID == nil && report.workspaceNames(in: [first, second]).isEmpty)
    raw.rows[0].inputNew.value = .max
    report.read(raw, workspaces: [])
    #expect(report.breakdown == nil && report.tokensError != nil)
    report.read(BNUsageReport(), workspaces: [])
    #expect(report.workspaces.isEmpty && report.tokensError == nil)
}

@MainActor @Test func a3606_generationChangeDiscardsTheInflightWorkspaceReport() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let record = setup.record.id
    let live = try #require(PhoneUsageSource.live(recordID: record, model: setup.model))
    let identity = try #require(live.models?.id)
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let source = PhoneUsageSource(connectionID: live.connectionID, now: live.now, limits: { _ in .init() }, tokens: { _ in
        entered.continuation.finish()
        for await _ in release.stream {}
        return a3606Report()
    }, models: live.models)
    let loader = PhoneUsageLoader()
    let request = PhoneUsageLoader.Request(recordID: record, period: .week, connectionID: live.connectionID, identity: identity)
    let pending = Task { await loader.load(request, source: source) }
    for await _ in entered.stream {}
    setup.model.modelListsConnection[record, default: 0] += 1
    release.continuation.finish()
    await pending.value
    #expect(loader.report == nil)
    await loader.load(nil, source: nil)
    #expect(loader.report == nil && loader.request == nil)
}

#if os(macOS)
import AppKit

private actor A3606Requests {
    var count = 0
    func workspace() -> BNUsageReport {
        count += 1
        return a3606Report()
    }
}

@MainActor @Test func a3606_theCompactListExpandsAndFindsTheTopAfterResortingWithoutAQuery() async throws {
    let requests = A3606Requests()
    let mac = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let identity = PhoneToolActivity.Identity(recordID: mac.id, hostID: "paired", connection: ObjectIdentifier(requests), generation: 1)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in
        PhoneUsageSource(
            connectionID: identity.connection, now: Date(timeIntervalSince1970: 1_794_493_380),
            workspaces: [.with { $0.workspaceID = "first"; $0.name = "Review" }, .with { $0.workspaceID = "second"; $0.name = "Charts" }],
            limits: { _ in .init() }, tokens: { _ in await requests.workspace() },
            models: .init(id: .init(machine: identity, epoch: nil), current: { true }, query: { _ in .init() }))
    }
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "usage.workspace." + id }
    }
    func tap(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("only the compact workspace totals at first") { node("explore") != nil && node("cost") == nil }
    try tap("explore")
    await phoneEventually("the report offers cost and token order") { node("tokens") != nil }
    try tap("tokens")
    await phoneEventually("the most expensive workspace still has a shortcut") { node("top") != nil }
    try tap("top")
    await phoneEventually("the selected workspace has scrolled into the lazy stack") { node("details") != nil }
    let second = try #require(node("row.1"))
    #expect(second.object.accessibilityLabel?()?.contains("Charts") == true)
    #expect(second.press())
    await phoneEventually("tap to close the details") { node("details") == nil }
    #expect(await requests.count == 1)
}
#endif
