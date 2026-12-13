import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private typealias Tools = PhoneToolActivity
private let a3196Now = Date(timeIntervalSince1970: 1_795_000_000)

private func a3196Report(_ rows: [(String, String, UInt64)]) -> BNUsageReport {
    .with { report in
        report.rows = rows.map { hour, source, count in
            .with { $0.keys = [hour, source]; $0.calls = count }
        }
    }
}

@Test func a3196_oneFixedOffsetAndDistinctKeysAcrossCalendarBoundariesAndTimeChanges() throws {
    let nepal = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    let range = try #require(Tools.Window(now: a3196Now, zone: nepal))
    #expect(range.toMs == 1_795_000_000_000)
    #expect(range.offsetMinutes == 345)
    #expect(range.keys.count == 24)
    #expect(range.keys.first == "2026-11-17 17")
    #expect(range.keys.last == "2026-11-18 16")
    #expect(range.fromMs == 1_794_914_100_000)
    let paris = try #require(TimeZone(identifier: "Europe/Paris"))
    let iso = ISO8601DateFormatter()
    let fall = try #require(iso.date(from: "2026-10-25T03:00:00Z"))
    let repeated = try #require(Tools.Window(now: fall, zone: paris))
    #expect(Set(repeated.keys).count == 24)
    #expect(repeated.toMs - repeated.fromMs == PhoneActivity.hourMs * 24)
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = paris
    #expect(repeated.starts.count { calendar.component(.hour, from: $0) == 2 } == 2)
    for invalid in [Date.distantFuture, Date.distantPast, Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: 0)] {
        #expect(Tools.Window(now: invalid, zone: .gmt) == nil)
    }
}

@Test func a3196_sumSourcesForTheSameHourAndRejectCutMalformedDuplicateOrOverflow() throws {
    let range = try #require(Tools.Window(now: a3196Now, zone: .gmt))
    let newest = try #require(range.keys.last)
    let oldest = try #require(range.keys.first)
    let result = try #require(Tools.Counts(a3196Report([
        (newest, "builtin", 3), (oldest, "builtin", 6), (newest, "mcp", 8)
    ]), window: range))
    #expect(result.hours.count == 24)
    #expect(result.hours.first == 6 && result.hours.last == 11 && result.total == 17)
    #expect(Tools.Counts.sum([result, result])?.hours.last == 22)
    #expect(Tools.Counts.sum([]) == nil)
    #expect(Tools.Counts(BNUsageReport(), window: range)?.total == 0)
    var cut = a3196Report([(newest, "builtin", 4)])
    cut.cut = true
    #expect(Tools.Counts(cut, window: range) == nil)
    let invalid = [
        a3196Report([(oldest, "other", .max), (newest, "builtin", 1)]),
        a3196Report([(newest, "other", 1), (newest, "other", 1)]),
        a3196Report([(newest, "", 1)]), a3196Report([("4001-02-01 01", "builtin", 1)]),
        BNUsageReport.with { $0.rows = [.with { $0.keys = [oldest]; $0.calls = 3 }] },
        BNUsageReport.with { $0.rows = [.with { $0.keys = [oldest, "other"]; $0.turns = 2 }] },
    ]
    for report in invalid { #expect(Tools.Counts(report, window: range) == nil) }
    let huge = try #require(Tools.Counts(a3196Report([(newest, "other", .max)]), window: range))
    #expect(Tools.Counts.sum([huge, result]) == nil)
}

@MainActor private func a3196Home() -> PhoneHomeValues {
    let home = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let work = PhoneMachineRow(recordID: "two", machine: .work, address: "work", link: .connected)
    return .of(rows: [], needsYou: 0, machines: [home, work])
}

private func a3196Usage(_ id: String, host: String? = nil, generation: Int = 0,
                        query: @escaping @Sendable (Tools.Window) async throws -> BNUsageReport = { _ in BNUsageReport() }) -> PhoneUsageSource {
    let connection = id == "one" ? ObjectIdentifier(NSString.self) : ObjectIdentifier(NSNumber.self)
    let identity = Tools.Identity(recordID: id, hostID: host ?? id, connection: connection, generation: generation)
    return PhoneUsageSource(connectionID: connection, now: a3196Now, limits: { _ in BNLimitSamples() },
        tokens: { _ in BNUsageReport() }, tools: .init(identity: identity, query: query))
}

@MainActor @Test func a3196_readOnlyEligibleNamedMacsOnceWithoutBorrowingOtherUsage() throws {
    var home = a3196Home()
    var requested: [String] = []
    func read(_ id: String) -> PhoneUsageSource? {
        requested.append(id)
        return a3196Usage(id)
    }
    #expect(Tools.hosts(home, shown: false, source: read) == nil)
    #expect(requested.isEmpty)
    home.syncedRecordIDs = ["one"]
    let visible = try #require(Tools.hosts(home, shown: true, source: read))
    #expect(requested == ["one"])
    #expect(visible.compactMap { $0.source?.identity.recordID } == ["one"])
    home.syncedRecordIDs = nil
    home.machines[1].link = .problem(.unreachable)
    #expect(Tools.hosts(home, shown: true, source: read)?.last?.source == nil)
    #expect(requested == ["one", "one"])
    home.machines[1].link = .connected
    let duplicate = try #require(Tools.hosts(home, shown: true) { a3196Usage($0, host: "same") })
    #expect(duplicate.compactMap(\.source).count == 1)
    let other = try #require(Tools.hosts(home, shown: true) { _ in a3196Usage("different") })
    #expect(other.compactMap(\.source).isEmpty)
    let absent = try #require(Tools.hosts(home, shown: true) { _ in nil })
    #expect(absent.compactMap(\.source).isEmpty)
}

@MainActor @Test func a3196_authenticatedDashboardGetsToolRowsInsteadOfTurns() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let fixture = try FixtureHost.folder(in: folder.url)
    let world = FixtureWorld(now: a3196Now)
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let id = FixtureHost.recordID
    func source() -> PhoneUsageSource? { .live(recordID: id, model: model, home: true) }
    await phoneEventually("paired for hourly tool calls") { source()?.tools != nil }
    let tools = try #require(source()?.tools)
    let range = try #require(Tools.Window(now: a3196Now, zone: .gmt))
    let report = try await tools.query(range)
    #expect(report.rows.first?.keys == [range.keys.last ?? "", "builtin"])
    #expect(Tools.Counts(report, window: range)?.total == 1)
    #expect(report.rows.first?.turns == 0)
    let later = try #require(Tools.Window(now: a3196Now.addingTimeInterval(86400), zone: .gmt))
    #expect(try await tools.query(later).rows.isEmpty)
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3196Dashboard {
    var home = a3196Home()
    var shown = false
    var generation = 1
    var requests: [String: Int] = [:]
    var suspended: CheckedContinuation<Void, Never>?

    func source(_ id: String) -> PhoneUsageSource {
        let version = id == "one" ? generation : 1
        return a3196Usage(id, generation: version) { window in
            try await self.read(window, id: id, version: version)
        }
    }

    private func read(_ window: Tools.Window, id: String, version: Int) async throws -> BNUsageReport {
        requests[id, default: 0] += 1
        if id == "two" {
            if requests[id] == 1 { return .with { $0.cut = true } }
            throw CommandError(code: .failedPrecondition, message: "Mac unavailable")
        }
        if version == 1 { await withCheckedContinuation { suspended = $0 } }
        return a3196Report([(window.keys.last ?? "", "builtin", version == 1 ? 80 : 6)])
    }
}

private struct A3196Activity: View {
    let model: A3196Dashboard

    var body: some View {
        let hosts = Tools.hosts(model.home, shown: model.shown, source: model.source)
        PhoneActivityCard(activity: PhoneActivity(home: model.home, now: a3196Now), toolHosts: hosts) {}
            .frame(width: 320)
    }
}

@MainActor @Test func a3196_chartSurvivesLargeTextAndRejectsSlowRepliesFromBeforeReconnect() async throws {
    let model = A3196Dashboard()
    let (window, view) = PhoneSnapshot.laidOutView(of: A3196Activity(model: model), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer {
        model.suspended?.resume()
        withExtendedLifetime(window) {}
    }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "home.tools." + id }
    }
    func label(_ id: String) -> String? {
        guard let item = node(id) else { return nil }
        // AppKit exposes static text through AXValue and adjustable charts through AXLabel.
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        let value = NSSelectorFromString("accessibilityValue")
        guard let object = item.object as? NSObject, object.responds(to: value) else { return nil }
        return object.perform(value)?.takeUnretainedValue() as? String
    }
    func value() -> String? { node("hours")?.object.accessibilityValueDescription?() ?? nil }
    #expect(node("hours") == nil && model.requests.isEmpty)
    model.shown = true
    await phoneEventually("one report per Mac") { model.suspended != nil && model.requests["two"] == 1 }
    #expect(node("hours") == nil)
    model.generation += 1
    await phoneEventually("new connection reports the latest hour") { value()?.hasSuffix("6 tool calls") == true }
    #expect(label("hours") == "Hourly tool calls on Home Mac")
    #expect(label("mac.two")?.contains("Incomplete report") == true)
    model.suspended?.resume()
    model.suspended = nil
    model.home.machines[0].working += 1
    #expect(node("hours")?.object.accessibilityPerformIncrement?() == true)
    await phoneEventually("read a complete empty hour") { value()?.hasSuffix("0 tool calls") == true }
    #expect(node("hours")?.object.accessibilityPerformDecrement?() == true)
    await phoneEventually("the stale reading was ignored") { value()?.hasSuffix("6 tool calls") == true }
    #expect(model.requests == ["one": 2, "two": 1])
    #expect(node("refresh")?.press() == true)
    await phoneEventually("manual refresh") { model.requests == ["one": 3, "two": 2] }
    await phoneEventually("one failure does not invalidate the other Mac") {
        label("mac.two")?.contains("Mac unavailable") == true && value()?.hasSuffix("6 tool calls") == true
    }
    model.home.machines[0].link = .connecting
    await phoneEventually("a disconnected Mac contributes no bars") { node("hours") == nil }
    model.shown = false
    model.home.machines[0].link = .connected
    await phoneEventually("a hidden dashboard makes no further requests") { node("refresh") == nil }
    #expect(model.requests == ["one": 3, "two": 2])
}
#endif
