import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3208Now = Date(timeIntervalSince1970: 1_795_000_000)

private func a3208Row(_ day: String, spend: Double = 0) -> BNUsageRow {
    .with {
        $0.keys = [day]
        $0.turns = 2
        $0.durationMs = 48_000
        $0.costReportedUsd = spend
        $0.inputNew = .with { $0.value = 10; $0.reported = 1 }
        $0.cacheRead = .with { $0.value = 4; $0.reported = 1 }
        $0.cacheWrite = .with { $0.value = 1; $0.reported = 1 }
        $0.output = .with { $0.value = 5; $0.reported = 1 }
        $0.reasoning = .with { $0.value = 2; $0.reported = 1 }
    }
}

@Test func a3208_localMidnightUsesTheFullPreviousDayAcrossClockChanges() throws {
    let paris = try #require(TimeZone(identifier: "Europe/Paris"))
    let formatter = ISO8601DateFormatter()
    func window(_ stamp: String) throws -> PhoneToday.Window {
        let now = try #require(formatter.date(from: stamp))
        return try #require(PhoneToday.Window(now: now, zone: paris))
    }
    let fall = try window("2026-10-25T22:30:00Z")
    #expect(fall.offsetMinutes == 120)
    #expect(fall.today == ["2026-10-25", "2026-10-26"])
    let next = try window("2026-10-25T23:00:00Z")
    #expect(next.today.isEmpty && next.toMs - next.fromMs == 25 * PhoneActivity.hourMs)
    #expect(next.yesterday == ["2026-10-24", "2026-10-25"])
    let spring = try window("2026-03-29T22:00:00Z")
    #expect(spring.today.isEmpty && spring.toMs - spring.fromMs == 23 * PhoneActivity.hourMs)
    let nepal = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    let offset = try #require(PhoneToday.Window(now: a3208Now, zone: nepal))
    #expect(offset.offsetMinutes == 345 && offset.today == ["2026-11-18"])
    for date in [Date.distantFuture, Date.distantPast, Date(timeIntervalSince1970: .infinity)] {
        #expect(PhoneToday.Window(now: date, zone: .gmt) == nil)
    }
}

@Test func a3208_sumNormalizedTurnBucketsOnlyOnceAndCompareReportedSpend() throws {
    let window = try #require(PhoneToday.Window(now: a3208Now, zone: .gmt))
    func totals(_ rows: [BNUsageRow]) -> PhoneToday.Totals? {
        PhoneToday.Totals(.with { $0.rows = rows }, window: window)
    }
    let today = a3208Row("2026-11-18", spend: 3)
    let yesterday = a3208Row("2026-11-17", spend: 2)
    let known = try #require(totals([today, yesterday]))
    #expect(known.tokens == 22 && known.durationMs == 48_000 && known.turns == 2)
    #expect(known.spendText == "$3.00" && known.comparison == "+50% vs yesterday")
    #expect(totals([today])?.comparison == nil)
    let missing = try #require(totals([a3208Row("2026-11-18")]))
    #expect(missing.spendText == "Not reported")
    let mixed = try #require(PhoneToday.Totals.sum([known, missing]))
    #expect(mixed.tokens == 44 && mixed.spendText == "$3.00" && mixed.comparison == nil)
    let noTokens = try #require(totals([.with { $0.keys = ["2026-11-18"]; $0.turns = 1 }]))
    #expect(noTokens.tokens == nil && noTokens.spend == nil)
    #expect(totals([])?.turns == 0)
    #expect(PhoneToday.Totals.sum([]) == nil)
    #expect(totals([today, today]) == nil)
    #expect(PhoneToday.Totals(.with { $0.cut = true }, window: window) == nil)
    let changes: [(inout BNUsageRow) -> Void] = [
        { $0.keys = [] }, { $0.keys = ["2026-11-18", "builtin"] }, { $0.keys = ["2026-11-20"] },
        { $0.costReportedUsd = .infinity }, { $0.costReportedUsd = -1 }, { $0.turns = 0 },
        { $0.inputNew.value = .max }, { $0.inputNew.reported = 0 }, { $0.calls = 1 }, { $0.tsMs = 3 },
    ]
    for change in changes {
        var row = today
        change(&row)
        #expect(totals([row]) == nil)
    }
    var large = today
    large.durationMs = .max
    let huge = try #require(totals([large]))
    #expect(PhoneToday.Totals.sum([known, huge]) == nil)
}

@MainActor @Test func a3208_pairedFixtureReportsTurnTimeAndTokensWithoutClaimingZeroSpend() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(now: a3208Now)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    func source() -> PhoneUsageSource? { .live(recordID: FixtureHost.recordID, model: model, home: true) }
    await phoneEventually("paired for daily totals") { source()?.tools?.today != nil }
    let read = try #require(source()?.tools?.today)
    let window = try #require(PhoneToday.Window(now: a3208Now, zone: .gmt))
    let report = try await read(window)
    #expect(report.rows.first?.keys == ["2026-11-18"])
    let total = try #require(PhoneToday.Totals(report, window: window))
    #expect(total.turns == 1 && total.tokens == 2_752 && total.durationMs == 48_000)
    #expect(total.spend == nil && total.comparison == nil)
    #expect(PhoneUsageSource.live(recordID: FixtureHost.recordID, model: model)?.tools == nil)
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3208Dashboard {
    var generation = 1
    var zone = TimeZone.gmt
    var now = Date()
    var requests = [String: Int]()
    var suspended: CheckedContinuation<Void, Never>?

    func host(_ id: String) -> PhoneToolActivity.Host {
        let version = id == "Home" ? generation : 1
        let identity = PhoneToolActivity.Identity(recordID: id, hostID: id, connection: ObjectIdentifier(self), generation: version)
        let source = PhoneToolActivity.Source(identity: identity, query: { _ in
            Issue.record("Today should not read tools")
            return BNUsageReport()
        }, today: { window in
            try await self.read(window, id, version)
        })
        return .init(id: id, name: id, source: source, unavailable: "")
    }

    private func read(_ window: PhoneToday.Window, _ id: String, _ version: Int) async throws -> BNUsageReport {
        requests[id, default: 0] += 1
        if id == "Office" {
            if requests[id] == 1 { return .with { $0.cut = true } }
            throw CommandError(code: .failedPrecondition, message: "Mac unavailable")
        }
        if version == 1 { await withCheckedContinuation { suspended = $0 } }
        return .with { $0.rows = [a3208Row(window.today.first ?? "", spend: version == 1 ? 80 : 6)] }
    }
}

private struct A3208View: View {
    let model: A3208Dashboard
    var body: some View {
        PhoneTodaySection(hosts: [model.host("Home"), model.host("Office")], now: model.now)
            .environment(\.timeZone, model.zone)
            .frame(width: 320)
    }
}

@MainActor @Test func a3208_largeTextRejectsStaleGenerationsAndRefreshesOnlyOnDemandOrZoneChange() async throws {
    let model = A3208Dashboard()
    let (window, view) = PhoneSnapshot.laidOutView(of: A3208View(model: model), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer {
        model.suspended?.resume()
        withExtendedLifetime(window) {}
    }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "home.today." + id }
    }
    func label(_ id: String) -> String? {
        guard let item = node(id) else { return nil }
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        // AppKit places a static text's spoken content in AXValue.
        let value = NSSelectorFromString("accessibilityValue")
        guard let object = item.object as? NSObject, object.responds(to: value) else { return nil }
        return object.perform(value)?.takeUnretainedValue() as? String
    }
    await phoneEventually("one report per host") { model.suspended != nil && model.requests["Office"] == 1 }
    #expect(node("time") == nil)
    model.generation += 1
    await phoneEventually("reconnected host") { label("spend")?.contains("$6.00") == true }
    #expect(label("time")?.contains("48s, 22 reported tokens") == true)
    #expect(label("mac.Office")?.contains("Incomplete report") == true)
    model.suspended?.resume()
    model.suspended = nil
    model.now = Date()
    await Task.yield()
    #expect(label("spend")?.contains("$6.00") == true)
    #expect(model.requests == ["Home": 2, "Office": 1])
    #expect(node("refresh")?.press() == true)
    await phoneEventually("one explicit refresh") { model.requests == ["Home": 3, "Office": 2] }
    await phoneEventually("failed host stays excluded") { label("mac.Office")?.contains("Mac unavailable") == true }
    model.zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    await phoneEventually("zone change") { model.requests == ["Home": 4, "Office": 3] }
}
#endif
