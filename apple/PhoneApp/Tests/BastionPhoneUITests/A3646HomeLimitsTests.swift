import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3646Sample(_ agent: String, _ window: String, _ now: Date) -> BNLimitSample {
    .with {
        $0.account = "Work"
        $0.agent = agent
        $0.standardWindow = window
        $0.tsMs = UInt64(now.timeIntervalSince1970 * 1000) - 1
        $0.resetsAtMs = UInt64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)
        $0.usedPercent = 38
    }
}

@MainActor @Observable private final class A3646Source {
    var mac: String? = "Home"
    var generation = 1
    var epoch: UInt32 = 1
    var visible = true
    var now = Date()
    var daily = [String: Int]()
    var limits = [String: Int]()

    func identity(_ name: String) -> PhoneModelSpendSource.ID {
        .init(machine: .init(recordID: name, hostID: "host-" + name, connection: ObjectIdentifier(self), generation: generation, epoch: epoch),
              epoch: epoch)
    }

    func source(_ name: String) -> PhoneUsageSource {
        let id = identity(name)
        let org = BNOrganization.with {
            $0.organizationID = "studio"
            $0.name = "Studio"
            $0.accounts = ["claude", "codex"].map { kind in
                .with { $0.agent = kind; $0.name = "Work"; $0.accountID = "account-" + kind }
            }
        }
        var host = PhoneUsageSource(
            connectionID: id.machine.connection, now: now, organizations: [org],
            limits: { _ in await self.samples(name) },
            tokens: { _ in
                Issue.record("Home should not request a second price query")
                return .init()
            })
        host.homeLimits = (id, { self.identity(name) == id })
        host.tools = .init(identity: id.machine, query: { _ in
            Issue.record("No tool report needed")
            return .init()
        }, today: { window in await self.read(name, window) })
        return host
    }

    private func samples(_ name: String) -> BNLimitSamples {
        limits[name, default: 0] += 1
        return .with { $0.samples = [a3646Sample("claude", "weekly_all", now), a3646Sample("codex", "session", now)] }
    }

    private func read(_ name: String, _ window: PhoneToday.Window) -> BNUsageReport {
        daily[name, default: 0] += 1
        return .with { report in
            report.rows = [.with { row in
                row.keys = [window.today.first ?? ""]
                row.turns = 1
                row.costReportedUsd = name == "Home" ? 6 : 8
            }]
        }
    }
}

@MainActor @Test func a3646_checkedProvidersOnlyWithMatchingOwnerTimeAndRealAllModelWeek() async throws {
    let data = A3646Source()
    let host = data.source("Home")
    let loader = PhoneUsageLoader()
    let request = PhoneUsageLoader.Request(recordID: "Home", period: nil, connectionID: host.connectionID, identity: host.homeLimits?.id)
    await loader.load(request, source: host)
    let report = try #require(loader.report)
    let rows = PhoneUsageWarning.homeAccounts(report, host: host)
    #expect(rows.map(\.id.kind) == ["claude", "codex"])
    #expect(rows.allSatisfy { $0.organization == "Studio" && $0.windows.count == 1 })
    let line = try #require(PhoneUsageWarning.weekly(rows, now: data.now))
    #expect(line.contains("Studio") && line.contains("Work") && line.contains("62% left") && line.contains("Resets"))
    let reset = try #require(rows.first?.windows.first?.reset)
    #expect(PhoneUsageWarning.weekly(rows, now: reset) == nil)
    var next = host
    next.now = next.now.addingTimeInterval(-60)
    #expect(PhoneUsageWarning.homeAccounts(report, host: next).allSatisfy { $0.windows.isEmpty })
    next = host
    next.organizations[0].organizationID = "moved"
    #expect(PhoneUsageWarning.homeAccounts(report, host: next).allSatisfy { $0.windows.isEmpty })
    data.epoch += 1
    #expect(PhoneUsageWarning.homeAccounts(report, host: data.source("Home")).allSatisfy { $0.windows.isEmpty })
    await loader.load(request, source: host)
    #expect(loader.report == nil && data.limits == ["Home": 1])
}

@MainActor @Test func a3646_disputedTruncatedAndUnassignedWindowsDoNotAdvertiseAllowance() throws {
    let model = A3646Source()
    var source = model.source("Home")
    let week = a3646Sample("claude", "weekly_all", model.now)
    func rows(_ samples: [BNLimitSample], cut: Bool = false) -> [PhoneHomeUsageAccount] {
        var report = PhoneUsageReport()
        report.limitOwners = source.organizations
        report.limitSource = source.homeLimits?.id
        report.read(.with { $0.samples = samples; $0.cut = cut }, now: model.now,
                    range: PhoneUsageRange(.today, now: model.now, timeZone: .gmt))
        return PhoneUsageWarning.homeAccounts(report, host: source)
    }
    var other = week
    other.usedPercent = 99
    #expect(rows([week, other]).flatMap(\.windows).isEmpty)
    #expect(rows([week], cut: true).flatMap(\.windows).isEmpty)
    other = week
    other.tsMs = UInt64.max
    #expect(rows([other]).flatMap(\.windows).isEmpty)
    other = week
    other.status = "rejected"
    #expect(rows([other]).flatMap(\.windows).isEmpty)
    other = week
    other.standardWindow = "weekly_opus"
    #expect(PhoneUsageWarning.weekly(rows([other]), now: model.now) == nil)
    other = week
    other.resetsAtMs = 0
    #expect(PhoneUsageWarning.weekly(rows([other]), now: model.now) == nil)
    var duplicate = source.organizations[0]
    duplicate.organizationID = "other"
    duplicate.accounts[0].name = "WORK"
    source.organizations.append(duplicate)
    #expect(rows([week]).flatMap(\.windows).isEmpty)
    source.organizations = []
    #expect(rows([week]).flatMap(\.windows).isEmpty)
}

@MainActor @Test func a3646_spendingNeverFollowsTheWrongMacDayOrSession() async throws {
    let model = A3646Source()
    model.now = Date(timeIntervalSince1970: 1_795_000_000)
    let home = model.source("Home")
    let window = try #require(PhoneToday.Window(now: model.now, zone: .gmt))
    let query = try #require(home.tools?.today)
    let report = try await query(window)
    let totals = try #require(PhoneToday.Totals(report, window: window))
    let daily = PhoneToday.Spend(id: model.identity("Home").machine, window: window, totals: totals)
    let text = try #require(daily.line(on: home, now: model.now, zone: .gmt))
    #expect(text.contains("Today on this Mac") && text.contains("$6.00 reported through") && !text.contains("Work"))
    #expect(daily.line(on: model.source("Office"), now: model.now, zone: .gmt) == nil)
    #expect(daily.line(on: home, now: window.start.addingTimeInterval(-1), zone: .gmt) == nil)
    let tomorrow = try #require(Calendar(identifier: .iso8601).date(byAdding: .day, value: 1, to: model.now))
    #expect(daily.line(on: home, now: tomorrow, zone: .gmt) == nil)
    let zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    #expect(daily.line(on: home, now: model.now, zone: zone) == nil)
    model.epoch += 1
    #expect(daily.line(on: home, now: model.now, zone: .gmt) == nil)
    #expect(daily.line(on: model.source("Home"), now: model.now, zone: .gmt) == nil)
    model.epoch -= 1
    model.generation += 1
    #expect(daily.line(on: model.source("Home"), now: model.now, zone: .gmt) == nil)
}

@MainActor @Test func a3646_oneUnpricedHourOfAFallBackDayCannotClaimTheMacTotal() throws {
    let data = A3646Source()
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    data.now = try #require(ISO8601DateFormatter().date(from: "2026-10-25T22:30:00Z"))
    let window = try #require(PhoneToday.Window(now: data.now, zone: zone))
    let report = BNUsageReport.with {
        $0.rows = [
            .with { $0.keys = ["2026-10-25"]; $0.turns = 2; $0.costReportedUsd = 5 },
            .with { $0.keys = ["2026-10-26"]; $0.turns = 1 },
        ]
    }
    let totals = try #require(PhoneToday.Totals(report, window: window))
    #expect(totals.spendText == "$5.00")
    let reading = PhoneToday.Spend(id: data.identity("Home").machine, window: window, totals: totals)
    let line = try #require(reading.line(on: data.source("Home"), now: data.now, zone: zone))
    #expect(line.contains("Partial cost report") && !line.contains("$"))
}

#if os(macOS)
import AppKit

private struct A3646Dashboard: View {
    let data: A3646Source
    @State private var spending: [String: PhoneToday.Spend] = [:]

    var body: some View {
        let names = ["Home", "Office"]
        let machines = names.map { PhoneMachineRow(recordID: $0, machine: .home, address: $0, link: .connected) }
        VStack {
            PhoneHomeUsage(machines: machines, shown: data.visible, source: { data.source($0) }, settings: {}, spending: spending)
                .environment(\.phoneUsageMachine, Binding(get: { data.mac }, set: { data.mac = $0 }))
            if data.visible {
                let hosts = names.map { PhoneToolActivity.Host(id: $0, name: $0, source: data.source($0).tools, unavailable: "") }
                PhoneTodaySection(hosts: hosts, now: data.now, publish: { spending = $0 })
            }
        }
        .frame(width: 290)
    }
}

@MainActor @Test func a3646_homeAndTodayShareReportsAndSelectionDoesNotTriggerMoreReads() async throws {
    let data = A3646Source()
    let (window, view) = PhoneSnapshot.laidOutView(of: A3646Dashboard(data: data), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "home.usage." + id }
    }
    func line() -> String? {
        guard let item = node("today") else { return nil }
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        let value = NSSelectorFromString("accessibilityValue")
        guard let object = item.object as? NSObject, object.responds(to: value) else { return nil }
        return object.perform(value)?.takeUnretainedValue() as? String
    }
    await phoneEventually("Today reports for both Macs, Home alone shown above limits") {
        data.daily == ["Home": 1, "Office": 1] && line()?.contains("$6.00") == true && node("window") != nil
    }
    data.mac = "Office"
    await phoneEventually("Office prices and limits") { line()?.contains("$8.00") == true && data.limits["Office"] == 1 }
    #expect(node("refresh")?.press() == true)
    await phoneEventually("Explicit limit refresh alone") { data.limits["Office"] == 2 && node("window") != nil }
    #expect(data.daily == ["Home": 1, "Office": 1])
    data.visible = false
    await phoneEventually("Nothing attributed to a hidden Home") { node("today") == nil && node("window") == nil }
}
#endif
