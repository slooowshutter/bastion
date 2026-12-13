import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3145Now = Date(timeIntervalSince1970: 1_795_000_000)

private func a3145Limits(_ used: Double) -> BNLimitSamples {
    let session = BNLimitSample.with {
        $0.agent = "codex"
        $0.account = "work"
        $0.standardWindow = "session"
        $0.tsMs = 1_794_999_000_000
        $0.resetsAtMs = 1_795_000_100_000
        $0.usedPercent = used
    }
    var week = session
    week.standardWindow = "weekly_all"
    week.usedPercent = 7
    week.resetsAtMs = 1_795_201_000_000
    return .with { $0.samples = [week, session] }
}

private func a3145Org(_ name: String) -> BNOrganization {
    .with {
        $0.name = name
        $0.accounts = [.with { $0.agent = "codex"; $0.name = "work" }]
    }
}

private func a3145Source(_ limits: @escaping @Sendable () async throws -> BNLimitSamples) -> PhoneUsageSource {
    PhoneUsageSource(
        now: a3145Now, organizations: [a3145Org("Gables Design Studio")],
        limits: { _ in try await limits() },
        tokens: { _ in
            Issue.record("Home should only ask for limits")
            return BNUsageReport()
        })
}

@MainActor
@Test func a3145_groupByAgentAndAccountAndExpireAtTheHostReset() throws {
    var limits = a3145Limits(0)
    var unknown = try #require(limits.samples.last)
    unknown.agent = "claude"
    unknown.clearUsedPercent()
    unknown.resetsAtMs = 0
    limits.samples.append(unknown)
    limits.cut = true
    var report = PhoneUsageReport()
    report.read(limits, now: a3145Now)
    let rows = PhoneHomeUsageAccount.rows(report, organizations: [a3145Org("Studio")])
    #expect(report.limitsCut && rows.count == 2)
    let claude = try #require(rows.first { $0.id.kind == "claude" })
    let codex = try #require(rows.first { $0.id.kind == "codex" })
    #expect(claude.organization == nil && codex.organization == "Studio")
    let unclear = PhoneHomeUsageAccount.rows(report, organizations: [a3145Org("Studio"), a3145Org("Agency")])
    #expect(unclear.allSatisfy { $0.organization == nil })
    #expect(codex.windows.map(\.id.name) == ["session", "weekly_all"])
    let session = try #require(codex.windows.first)
    let meter = PhoneHomeUsageMeter(limit: session, now: a3145Now)
    #expect(meter.title == "5-hour window" && meter.percent == 0 && meter.reading == "0% used")
    let reset = try #require(session.reset)
    let expired = PhoneHomeUsageMeter(limit: session, now: reset)
    #expect(expired.percent == nil && expired.reading == "Awaiting update" && expired.reset.hasPrefix("Reset "))
    let missing = PhoneHomeUsageMeter(limit: try #require(claude.windows.first), now: a3145Now)
    #expect(missing.percent == nil && missing.reading == "Not reported" && missing.reset == "Reset time not reported")
    #expect(PhoneHomeUsageMeter.tint(0) == PhoneTheme.Color.accent)
    #expect(PhoneHomeUsageMeter.tint(Double(UsageMeterThresholds.orangeFrom)) == PhoneTheme.Color.orange)
    #expect(PhoneHomeUsageMeter.tint(Double(UsageMeterThresholds.redFrom)) == PhoneTheme.Color.del)
}

@MainActor
@Test func a3145_slowMacCannotReplaceAnotherMacOrItsOwnNewerReading() async {
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let loader = PhoneUsageLoader()
    let home = PhoneUsageLoader.Request(recordID: "one", period: nil)
    let work = PhoneUsageLoader.Request(recordID: "two", period: nil)
    let slow = Task {
        await loader.load(home, source: a3145Source {
            started.continuation.finish()
            for await _ in resume.stream {}
            return a3145Limits(10)
        })
    }
    for await _ in started.stream {}
    await loader.load(work, source: a3145Source { a3145Limits(20) })
    #expect(loader.request == work && loader.report?.limits.first?.percent == 20)
    await loader.load(home, source: a3145Source { a3145Limits(30) })
    resume.continuation.finish()
    await slow.value
    #expect(loader.request == home && loader.report?.limits.first?.percent == 30)
    await loader.load(nil, source: nil)
    #expect(loader.request == nil && loader.report == nil)
}

@MainActor
@Test func a3145_cancelledAndInterruptedQueriesNeverPresentOldLimits() async {
    let loader = PhoneUsageLoader()
    let request = PhoneUsageLoader.Request(recordID: "home", period: nil)
    await loader.load(request, source: a3145Source { a3145Limits(27) })
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let pending = Task {
        await loader.load(request, source: a3145Source {
            started.continuation.finish()
            for await _ in resume.stream {}
            return a3145Limits(89)
        })
    }
    for await _ in started.stream {}
    pending.cancel()
    resume.continuation.finish()
    await pending.value
    #expect(loader.report == nil)
    await loader.load(request, source: a3145Source { throw CommandError(code: .invalidArgument, message: "Unavailable") })
    #expect(loader.report?.limitsError == "Unavailable" && loader.report?.limits.isEmpty == true)
    await loader.load(request, source: a3145Source { a3145Limits(32) })
    #expect(loader.report?.limitsError == nil && loader.report?.limits.first?.percent == 32)
}

@MainActor
@Test func a3145_homeSendsOnlyBucketedLimitsAndSurfacesUnexpectedHostReplies() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    await host.set(snapshot: phoneSnapshot())
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    model.add(record)
    await phoneEventually("live limits source") { PhoneUsageSource.live(recordID: record.id, model: model, home: true) != nil }
    let source = PhoneUsageSource.live(recordID: record.id, model: model, home: true)
    let loader = PhoneUsageLoader()
    await loader.load(.init(recordID: record.id, period: nil, connectionID: source?.connectionID), source: source)
    let commands = await host.commands
    await model.stop()
    let histories = commands.compactMap { if case .limitHistory(let history) = $0 { history } else { nil } }
    #expect(histories.count == 1 && histories.first?.bucketMs == UInt64.max)
    #expect(!commands.contains { if case .usageQuery = $0 { return true }; return false })
    // The test host sends Done for commands it doesn't support.
    #expect(loader.report?.limitsError != nil)
}

#if os(macOS)
import AppKit

@MainActor @Observable
private final class A3145Dashboard {
    var machine = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let away = PhoneMachineRow(recordID: "two", machine: .work, address: "away", link: .connecting)
    var shown = true
    var requests = 0
    var settings = 0

    func readings() -> BNLimitSamples {
        requests += 1
        return a3145Limits(87)
    }
}

private struct A3145Screen: View {
    let dashboard: A3145Dashboard

    var body: some View {
        PhoneHomeUsage(
            machines: [dashboard.away, dashboard.machine], shown: dashboard.shown,
            source: { id in
                #expect(id == dashboard.machine.id && dashboard.machine.link == .connected && dashboard.shown)
                return a3145Source { await dashboard.readings() }
            },
            settings: { dashboard.settings += 1 }
        )
        .frame(width: 290)
        .padding()
        .background(PhoneTheme.Color.bg)
    }
}

@MainActor
@Test func a3145_homeRefreshSettingsAndRerendersAtNarrowAndLargeText() async throws {
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let dashboard = A3145Dashboard()
        let (window, view) = PhoneSnapshot.laidOutView(of: A3145Screen(dashboard: dashboard), dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        func nodes(_ id: String) -> [A3012Node] {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).filter { $0.id == "home.usage." + id }
        }
        await phoneEventually("render both limit windows") { nodes("window").count == 2 }
        #expect(!nodes("machine").isEmpty)
        #expect(dashboard.requests == 1)
        if let folder = ProcessInfo.processInfo.environment["A3145_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            try png.write(to: path.appendingPathComponent(size == .large ? "usage.png" : "usage-large.png"))
        }
        dashboard.machine.working += 1
        await Task.yield()
        #expect(nodes("window").count == 2 && dashboard.requests == 1)
        #expect(nodes("settings").first?.press() == true)
        await phoneEventually("open Settings") { dashboard.settings == 1 }
        #expect(nodes("refresh").first?.press() == true)
        await phoneEventually("one explicit refresh") { nodes("window").count == 2 && dashboard.requests == 2 }
        dashboard.machine.link = .connecting
        await phoneEventually("clear limits on disconnect") { nodes("note").count == 1 && nodes("window").isEmpty }
        dashboard.shown = false
        dashboard.machine.link = .connected
        await phoneEventually("hide offline note") { nodes("note").isEmpty }
        #expect(nodes("window").isEmpty && dashboard.requests == 2)
        dashboard.shown = true
        await phoneEventually("reload once visible") { nodes("window").count == 2 && dashboard.requests == 3 }
    }
}
#endif
