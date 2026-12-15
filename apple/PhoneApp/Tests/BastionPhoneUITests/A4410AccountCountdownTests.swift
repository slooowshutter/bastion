import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4410Host {
    let now: Date
    var work = WorkState()
    var clock: PhoneModel.HostClock?
    var connected = true

    init(local: Date, offset: TimeInterval) {
        now = local.addingTimeInterval(offset)
        clock = .init(recordID: "mac", offset: offset)
        work.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
        }]
    }

    func windows(policyChanged: Bool = false, conflictingWeek: Bool = false) -> PhoneAccountWindows {
        let machine = PhoneToolActivity.Identity(recordID: "mac", hostID: "paired", connection: ObjectIdentifier(self), generation: 1)
        let link = PhoneMachineLink.ID(source: machine, commandGeneration: 1, device: "phone", epoch: 2)
        let id = PhoneModelSpendSource.ID(machine: machine, epoch: link.epoch)
        let turns = PhoneWorkspaceTurnsSource(
            link: link, projects: [], current: { _ in nil },
            turns: { _ in Issue.record("Unexpected turn read"); throw CancellationError() },
            calls: { _ in Issue.record("Unexpected calls read"); throw CancellationError() },
            preview: { _ in Issue.record("Unexpected preview read"); throw CancellationError() },
            turnClock: { self.clock.map { PhoneModel.TurnClock(host: $0, watched: nil) } })
        let source = PhoneUsageSource(
            connectionID: machine.connection, now: now, organizations: work.organizations,
            limits: { _ in Issue.record("Unexpected limit history"); return .init() },
            tokens: { _ in Issue.record("Unexpected token query"); return .init() },
            models: .init(id: id, current: { self.connected }, query: { _ in Issue.record("Unexpected model query"); return .init() }),
            turns: turns,
            split: .init(id: id, current: { self.connected ? (self.work, self.now) : nil },
                         query: { _ in Issue.record("Unexpected workspace query"); return .init() }))
        let stamp = UInt64(now.timeIntervalSince1970 * 1000)
        let session = BNLimitSample.with {
            $0.agent = "claude"; $0.account = "Work"; $0.standardWindow = "session"
            $0.tsMs = stamp - 1000; $0.resetsAtMs = stamp + 120_000; $0.usedPercent = 88
        }
        var week = session
        week.standardWindow = "weekly_all"
        week.resetsAtMs = stamp + 90_000_000
        week.usedPercent = 100
        var report = PhoneUsageReport()
        report.historyRevision = UUID()
        report.limitOwners = source.organizations
        if policyChanged { report.limitOwners?[0].accountChange = "manual" }
        report.limitSource = id
        var conflict = week
        conflict.usedPercent = 5
        report.read(.with { $0.samples = conflictingWeek ? [session, week, conflict] : [session, week] }, now: now)
        return PhoneAccountWindows(
            accounts: PhoneUsageWarning.accounts(report, host: source), host: source, scope: "usage.accounts",
            choice: .constant(.five), showAllowances: true, splitRevision: report.splitRevision(on: source, selected: "mac"))
    }
}

@MainActor @Test func a4410_skewedMacExpiresEachWindowAtItsOwnExactDeadline() throws {
    let local = Date(timeIntervalSince1970: 1_800_000_000)
    let locale = Locale(identifier: "fr_FR")
    for offset: Double in [-3600, 0, 3600] {
        let host = A4410Host(local: local, offset: offset)
        let rows = host.windows()
        let account = try #require(rows.accounts.first)
        let session = try #require(account.windows.first)
        let week = try #require(account.windows.last)
        func meter(_ limit: PhoneUsageReport.Limit, after seconds: Double) -> PhoneHomeUsageMeter {
            let time = rows.resetNow(at: local.addingTimeInterval(seconds))
            return PhoneHomeUsageMeter(limit: limit, now: host.now, scope: rows.scope,
                                       allowance: PhoneUsageWarning(limit, now: host.now)).updatingReset(at: time, locale: locale)
        }
        let absolute = PhoneHomeUsageMeter(limit: session, now: host.now).reset
        let duration = Duration.seconds(120).formatted(.units(allowed: [.minutes], width: .abbreviated).locale(locale))
        #expect(meter(session, after: 0).reset == "\(absolute) (in \(duration))")
        #expect(meter(session, after: 61).reset == "\(absolute) (in <1 min)")
        let expired = meter(session, after: 120)
        #expect(expired.reset.hasPrefix("Reset ") && !expired.reset.contains("(in "))
        #expect(expired.reading == "Awaiting update" && expired.allowance == nil)
        #expect(meter(week, after: 120).reset.contains("(in "))
        #expect(meter(week, after: 90_000).allowance == nil)
    }
}

@MainActor @Test func a4410_staleSourcesAndMissingOrContradictoryReadingsRetainTheFallback() throws {
    let local = Date(timeIntervalSince1970: 1_800_000_000)
    let host = A4410Host(local: local, offset: 0)
    let rows = host.windows()
    #expect(rows.resetNow(at: local) == local)
    #expect(rows.resetNow(at: local.addingTimeInterval(-1)) == nil)
    host.connected = false
    #expect(rows.resetNow(at: local) == nil)
    host.connected = true
    host.clock = .init(recordID: "other", offset: 0)
    #expect(rows.resetNow(at: local) == nil)
    host.clock = nil
    #expect(rows.resetNow(at: local) == nil)
    host.clock = .init(recordID: "mac", offset: 0)
    host.work.organizations[0].accounts[0].accountID = BastionID.make()
    #expect(rows.resetNow(at: local) == nil)
    var limit = try #require(rows.accounts.first?.windows.first)
    func reset(_ limit: PhoneUsageReport.Limit, _ now: Date?) -> String {
        PhoneHomeUsageMeter(limit: limit, now: local, scope: rows.scope, allowance: PhoneUsageWarning(limit, now: local))
            .updatingReset(at: now, locale: .current).reset
    }
    let original = reset(limit, nil)
    #expect(!original.contains("(in "))
    let sample = limit.point
    limit.point?.tsMs = PhoneUsageRange(.week, now: local, timeZone: .current).limitsFromMs - 1
    #expect(reset(limit, local) == original)
    limit.point = sample
    limit.point?.resetsAtMs += 1
    #expect(reset(limit, local) == original)
    limit.point = nil
    #expect(reset(limit, local) == original)
    let unknown = PhoneUsageReport.Limit(id: limit.id, percent: nil, reset: nil, expired: false)
    #expect(reset(unknown, local) == "Reset time not reported")
}

#if os(macOS)
import AppKit

@MainActor @Test func a4410_verifiedSessionSurvivesPolicyChangeAndConflictingWeek() async throws {
    let host = A4410Host(local: Date(), offset: 3600)
    let rows = host.windows(policyChanged: true, conflictingWeek: true)
    #expect(rows.splitRevision == nil)
    let account = try #require(rows.accounts.first)
    #expect(account.usageNote != nil)
    #expect(account.windows.map(\.id.name) == ["session"])
    let (window, view) = PhoneSnapshot.laidOutView(of: rows.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("verified session countdown without a cost split") {
        view.layoutSubtreeIfNeeded()
        let labels = a3012Nodes(view).filter { $0.id == "usage.accounts.window" }.compactMap { $0.object.accessibilityLabel?() ?? nil }
        return labels.count == 1 && labels[0].contains("5-hour window") && labels[0].contains("(in ")
    }
}

@MainActor @Test func a4410_narrowUsageKeepsBothSpokenReadingsAndTheAbsoluteReset() async throws {
    let host = A4410Host(local: Date(), offset: -3600)
    let rows = host.windows()
    let account = try #require(rows.accounts.first)
    let absolute = account.windows.map { PhoneHomeUsageMeter(limit: $0, now: host.now).reset }
    let (window, view) = PhoneSnapshot.laidOutView(of: rows.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("both account windows with remaining times") {
        view.layoutSubtreeIfNeeded()
        let labels = a3012Nodes(view).filter { $0.id == "usage.accounts.window" }.compactMap { $0.object.accessibilityLabel?() ?? nil }
        return labels.count == 2 && absolute.count == 2
            && labels[0].contains("5-hour window, 88% used, Running low · 12% left, \(absolute[0]) (in ")
            && labels[1].contains("This week, 100% used, Limit reached · 0% left, \(absolute[1]) (in ")
    }
}
#endif
