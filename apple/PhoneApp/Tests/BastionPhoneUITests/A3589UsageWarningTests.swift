import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3589Now = Date(timeIntervalSince1970: 1_795_000_000)

private func a3589Point(_ name: String, _ window: String, _ percent: Double?, kind: String = "claude") -> BNLimitSample {
    .with {
        $0.agent = kind
        $0.account = name
        $0.standardWindow = window
        $0.tsMs = 1_794_999_900_000
        $0.resetsAtMs = 1_795_000_600_000
        if let percent { $0.usedPercent = percent }
    }
}

private func a3589Report(_ samples: [BNLimitSample], cut: Bool = false) -> PhoneUsageReport {
    var report = PhoneUsageReport()
    let range = PhoneUsageRange(.today, now: a3589Now, timeZone: .gmt)
    report.read(.with { $0.samples = samples; $0.cut = cut }, now: a3589Now, range: range)
    return report
}

private func a3589Source(_ names: [String] = []) -> PhoneUsageSource {
    let org = BNOrganization.with { org in
        org.name = "Studio"
        org.accounts = names.map { name in .with { $0.agent = "claude"; $0.name = name } }
    }
    return PhoneUsageSource(now: a3589Now, organizations: [org], limits: { _ in .init() }, tokens: { _ in .init() })
}

@Test func a3589_everyWindowCountsOncePerAgentAndAccountAndExpiresAtTheExactReset() throws {
    let report = a3589Report([
        a3589Point("one", "session", 80), a3589Point("one", "weekly_all", 103),
        a3589Point("one", "weekly_opus", 100), a3589Point("one", "weekly_all", 88, kind: "codex"),
        a3589Point("two", "session", 79.5), a3589Point("two", "weekly_fable", 82),
    ])
    let accounts = PhoneUsageWarning.accounts(report, host: a3589Source(["one", "two"]))
    #expect(accounts.count == 3)
    #expect(PhoneUsageWarning.summary(accounts, now: a3589Now) == "1 account at its limit. 2 accounts running low.")
    let states = report.limits.compactMap { PhoneUsageWarning($0, now: a3589Now) }
    #expect(states == [.low(20), .reached, .reached, .remaining(20.5), .low(18), .low(12)])
    let reset = try #require(report.limits.first?.reset)
    #expect(report.limits.allSatisfy { PhoneUsageWarning($0, now: reset) == nil })
    #expect(PhoneUsageWarning.summary(accounts, now: reset) == "Some limits are unknown.")
}

@Test func a3589_missingAndUnreliableReadingsNeverClaimARemainingBalance() throws {
    var noDate = a3589Point("unknown", "session", 99)
    noDate.resetsAtMs = 0
    var future = a3589Point("future", "session", 95)
    future.tsMs = 1_795_000_001_000
    var stale = a3589Point("stale", "session", 95)
    stale.tsMs = 1
    let report = a3589Report([
        noDate, future, stale, a3589Point("missing", "session", nil),
        a3589Point("negative", "session", -1), a3589Point("invalid", "weekly_all", .nan),
        a3589Point("unbounded", "session", .infinity), a3589Point("empty", "", 101),
        a3589Point("duplicate", "session", 95), a3589Point("duplicate", "session", 5),
        a3589Point("case", "session", 94), a3589Point("same", "session", 97),
    ])
    let host = a3589Source(["CASE", "same", "same", "no sample"])
    let rows = PhoneUsageWarning.accounts(report, host: host)
    #expect(rows.flatMap(\.windows).allSatisfy { PhoneUsageWarning($0, now: a3589Now) == nil })
    #expect(PhoneUsageWarning.summary(rows, now: a3589Now) == "Some limits are unknown.")
    let empty = try #require(rows.first { $0.id.name == "no sample" })
    #expect(empty.usageNote == "No limit readings for this account." && empty.organization == "Studio")
    let ambiguous = try #require(rows.first { $0.id.name == "same" })
    #expect(ambiguous.organization == nil && ambiguous.usageNote?.contains("can’t be matched") == true)
}

@Test func a3589_laterUnambiguousValuesClearConflictsButTruncationOrReassignmentHidesThem() {
    let first = a3589Point("one", "session", 80)
    var other = first
    other.resetsAtMs += 1
    var latest = first
    latest.tsMs += 1
    let host = a3589Source(["one"])
    var report = a3589Report([first, other, latest])
    let rows = PhoneUsageWarning.accounts(report, host: host)
    #expect(PhoneUsageWarning.summary(rows, now: a3589Now) == "1 account running low.")
    let cut = PhoneUsageWarning.accounts(a3589Report([first], cut: true), host: host)
    #expect(cut.count == 1 && cut.first?.windows.isEmpty == true)
    report.limitOwners = host.organizations
    var changedPolicy = host
    changedPolicy.organizations[0].accountChange = "manual"
    #expect(PhoneUsageWarning.accounts(report, host: changedPolicy).first?.windows.first?.percent == 80)
    let changed = PhoneUsageWarning.accounts(report, host: a3589Source(["other"]))
    #expect(changed.flatMap(\.windows).isEmpty)
    report.limitsError = "Offline"
    #expect(PhoneUsageWarning.accounts(report, host: host).first?.windows.isEmpty == true)
}

@Test func a3589_hostRefusalCannotPromiseRemainingRoomButExplicitExhaustionStillShows() {
    let host = a3589Source(["one"])
    for status in ["limited", "rejected"] {
        var sample = a3589Point("one", "session", 89)
        sample.status = status
        let refused = PhoneUsageWarning.accounts(a3589Report([sample]), host: host)
        #expect(refused.first?.windows.isEmpty == true)
        sample.usedPercent = 100
        let full = PhoneUsageWarning.accounts(a3589Report([sample]), host: host)
        #expect(PhoneUsageWarning.summary(full, now: a3589Now) == "1 account at its limit.")
    }
}

@MainActor @Test func a3589_otherMachinesAndOfflineNeverReuseTheLastAllowance() async throws {
    let loader = PhoneUsageLoader()
    let host = PhoneUsageSource(now: a3589Now, organizations: a3589Source(["one"]).organizations, limits: { _ in
        .with { $0.samples = [a3589Point("one", "session", 100)] }
    }, tokens: { _ in .init() })
    await loader.load(.init(recordID: "one", period: .today), source: host)
    let first = try #require(loader.report)
    #expect(PhoneUsageWarning.summary(PhoneUsageWarning.accounts(first, host: host), now: a3589Now) == "1 account at its limit.")
    let other = a3589Source(["one"])
    await loader.load(.init(recordID: "two", period: .week), source: other)
    let second = try #require(loader.report)
    #expect(PhoneUsageWarning.summary(PhoneUsageWarning.accounts(second, host: other), now: a3589Now) == "Some limits are unknown.")
    await loader.load(nil, source: nil)
    #expect(loader.report == nil)
}

@MainActor @Test func a3589_midnightLimitsDoNotDependOnATokenReportButStillRequireTheSameConnection() async throws {
    let loader = PhoneUsageLoader()
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = .gmt
    let midnight = calendar.startOfDay(for: a3589Now)
    let id = PhoneToolActivity.Identity(recordID: "one", hostID: "paired", connection: ObjectIdentifier(loader), generation: 1)
    var host = PhoneUsageSource(
        connectionID: id.connection, now: midnight,
        limits: { range in
            var point = a3589Point("one", "session", 89)
            point.tsMs = range.toMs - 1
            return .with { $0.samples = [point] }
        },
        tokens: { _ in .init() },
        models: .init(id: .init(machine: id, epoch: 1), current: { true }, query: { _ in .init() }))
    await loader.load(.init(recordID: "one", period: .today, connectionID: id.connection), source: host, timeZone: .gmt)
    let report = try #require(loader.report)
    #expect(report.models == nil)
    #expect(PhoneUsageWarning.summary(PhoneUsageWarning.accounts(report, host: host), now: midnight) == "1 account running low.")
    host.models = nil
    #expect(PhoneUsageWarning.accounts(report, host: host).flatMap(\.windows).isEmpty)
}

#if os(macOS)
import AppKit

private actor A3589Calls {
    var limits = 0
    var tokens = 0

    func readings() -> BNLimitSamples {
        limits += 1
        return .with { $0.samples = [a3589Point("one", "session", 88), a3589Point("one", "weekly_all", 100)] }
    }

    func period() -> BNUsageReport {
        tokens += 1
        return BNUsageReport()
    }
}

@MainActor @Test func a3589_lowAndExhaustedHaveSpokenLabelsAndChangePriorityWithoutAnotherRequest() async throws {
    let calls = A3589Calls()
    let mac = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in
        PhoneUsageSource(now: a3589Now, limits: { _ in await calls.readings() }, tokens: { _ in await calls.period() })
    }
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func nodes(_ id: String) -> [A3012Node] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == id }
    }
    func labels() -> [String] {
        nodes("usage.accounts.window").compactMap { $0.object.accessibilityLabel?() ?? nil }
    }
    await phoneEventually("readings") { labels().count == 2 }
    let initial = labels()
    #expect(initial.first?.contains("5-hour window, 88% used, Running low · 12% left") == true)
    #expect(initial.last?.contains("This week, 100% used, Limit reached · 0% left") == true)
    let week = try #require(nodes("usage.accounts.weekly_all").first)
    #expect(week.press())
    await phoneEventually("weekly first") { labels() == Array(initial.reversed()) }
    #expect(await calls.limits == 1)
    #expect(await calls.tokens == 1)
    let period = try #require(nodes("usage.week").first)
    #expect(period.press())
    await phoneEventually("reload the token period") { await calls.tokens == 2 && labels() == Array(initial.reversed()) }
    #expect(await calls.limits == 2)
}
#endif
