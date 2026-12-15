import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private let a3840Report = BNUsageReport.with {
    $0.rows = [.with { $0.keys = ["Large"]; $0.turns = 1; $0.costReportedUsd = 6 },
               .with { $0.keys = ["Small"]; $0.turns = 1; $0.costReportedUsd = 2 }]
}

@MainActor @Test func a3840_onlyTheSameHostVisitAndCalendarPeriodMayComparePrices() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let record = setup.record.id
    let host = try #require(PhoneUsageSource.live(recordID: record, model: setup.model))
    let source = try #require(host.models)
    let compare = try #require(source.compare)
    func visit(_ period: PhoneUsagePeriod) -> PhoneModelSpendSource.Request {
        .init(attempt: UUID(), id: source.id, period: period,
              range: PhoneUsageRange(period, now: host.now, timeZone: .gmt), zone: .gmt)
    }
    let shown = ModelSpend(a3840Report)
    let week = visit(.week)
    let request = try #require(week.comparison(shown))
    let day = visit(.today)
    let other = try #require(day.comparison(shown))
    #expect(request.period == .previousWeek && other.period == .previousDay)
    #expect(request.interval == week.range.tokensFromMs..<week.range.toMs)
    #expect(request.prior == WorkspaceSpend.previous(request.interval, relativeTo: .previousWeek, in: .gmt))
    #expect(other.prior == WorkspaceSpend.previous(other.interval, relativeTo: .previousDay, in: .gmt))
    var partial = a3840Report
    partial.rows[1].costReportedUsd = 0
    #expect(week.comparison(ModelSpend(partial)) == nil)
    partial = a3840Report
    partial.cut = true
    #expect(week.comparison(ModelSpend(partial)) == nil)

    let watches = await setup.host.subscribes
    func queries() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    do {
        _ = try await compare(week, other)
        Issue.record("A different period reached the host")
    } catch is CancellationError {}
    #expect(await queries().isEmpty)
    do {
        _ = try await compare(week, request)
        Issue.record("The test host does not implement usage reports")
    } catch {
        #expect(!(error is CancellationError))
    }
    let sent = await queries()
    #expect(sent == [request.query(request.interval)])
    setup.model.modelListsConnection[record, default: 0] += 1
    do {
        _ = try await compare(week, request)
        Issue.record("The previous connection was reused")
    } catch is CancellationError {}
    #expect(await queries() == sent)
    #expect(await setup.host.subscribes == watches)
}

#if os(macOS)
@MainActor private final class A3840Reads {
    var queries: [ModelSpendChange.Request] = []
}

@MainActor @Test func a3840_noAutomaticComparisonAndMissingPricesLeaveTheCurrentTotalVisible() async throws {
    let reads = A3840Reads()
    let owner = PhoneToolActivity.Identity(recordID: "one", hostID: "paired", connection: ObjectIdentifier(reads), generation: 1)
    let id = PhoneModelSpendSource.ID(machine: owner, epoch: 1)
    let now = Date(timeIntervalSince1970: 1_794_493_380)
    let visit = PhoneModelSpendSource.Request(attempt: UUID(), id: id, period: .today,
                                             range: PhoneUsageRange(.today, now: now, timeZone: .gmt), zone: .gmt)
    let source = PhoneModelSpendSource(id: id, current: { true }, query: { _ in a3840Report }, compare: { _, request in
        reads.queries.append(request)
        throw CommandError(code: .failedPrecondition, message: "Incomplete fixture period")
    })
    let view = PhoneModelSpend(source: source, request: visit, expanded: .constant(true))
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    let toggle = "usage.models.compare"
    let unavailable = "usage.models.unavailable"
    await phoneEventually("Comparison is offered") { node(toggle) != nil }
    #expect(reads.queries.isEmpty && node(unavailable) == nil)
    try press(toggle)
    await phoneEventually("Unreported baseline") { node(unavailable) != nil }
    #expect(node("usage.models.amount") != nil && node("usage.models.change") == nil)
    try press("usage.models.row.0")
    await phoneEventually("Selected model has no comparison") { node(toggle) == nil && node(unavailable) == nil }
    try press("usage.models.row.0")
    await phoneEventually("Return to all models") { node(toggle) != nil }
    let expected = try #require(visit.comparison(ModelSpend(a3840Report)))
    #expect(reads.queries == [expected])
}
#endif
