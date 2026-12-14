import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a3602Now = Date(timeIntervalSince1970: 1_800_000_000)

private func a3602Owner(_ names: [String]) -> BNOrganization {
    .with { owner in
        owner.organizationID = BastionID.make()
        owner.name = "Studio"
        owner.accounts = names.map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
    }
}

private func a3602Point(_ name: String, _ window: String, _ value: Double?) -> BNLimitSample {
    .with { sample in
        sample.tsMs = 1_799_999_900_000
        sample.agent = "claude"
        sample.account = name
        sample.standardWindow = window
        sample.resetsAtMs = 1_800_000_600_000
        if let value { sample.usedPercent = value }
    }
}

private func a3602State(_ owners: [BNOrganization], _ samples: [BNLimitSample], cut: Bool = false,
                        current: [BNOrganization]? = nil, now: Date = a3602Now) -> DashboardUsageWarning {
    let report = DashboardUsageWarning.Report(owners: owners, samples: samples,
                                               range: 1_799_900_000_000..<1_800_000_000_000, cut: cut)
    return DashboardUsageWarning(owners: current ?? owners, report: report, now: now, zone: .gmt)
}

@Test func a3602_rawUtilizationClassifiesWindowsAndCountsEachVerifiedAccountOnce() {
    let owners = [a3602Owner(["Day", "Backup", "Missing"])]
    let points = [
        a3602Point("Day", "session", 79.5), a3602Point("Day", "weekly_all", 80),
        a3602Point("Day", "weekly_fable", 99.5), a3602Point("Backup", "session", 95),
        a3602Point("Backup", "weekly_all", 105), a3602Point("Backup", "weekly_fable", 100)
    ]
    let shown = a3602State(owners, points)
    #expect(shown.sections.count == 3)
    #expect(shown.line.contains("1 account at its limit. 1 account running low. Some limits are unknown."))
    #expect(shown.readings["Day"]?["5-hour window"]?.allowance == .remaining(20.5))
    #expect(shown.readings["Day"]?["This week"]?.allowance == .low(20))
    #expect(shown.readings["Day"]?["Fable this week"]?.allowance == .low(0.5))
    #expect(shown.readings["Backup"]?["This week"]?.allowance == .reached)
    let expired = a3602State(owners, points, now: a3602Now.addingTimeInterval(600))
    #expect(expired.readings.isEmpty && expired.line == "Some limits are unknown.")
}

@Test func a3602_cutStaleConflictingAndInvalidReadingsCannotPromiseRoom() {
    let owners = [a3602Owner(["Work"])]
    let good = a3602Point("Work", "session", 80)
    var changed = owners
    changed[0].accounts[0].accountID = BastionID.make()
    #expect(a3602State(owners, [good], cut: true).readings.isEmpty)
    #expect(a3602State(owners, [good], current: changed).readings.isEmpty)
    #expect(a3602State([a3602Owner(["Work", "WORK"])], [good]).readings.isEmpty)
    #expect(a3602State(owners, [good, a3602Point("WORK", "session", 5)]).readings.isEmpty)
    var newer = good
    newer.tsMs += 1
    for update: (inout BNLimitSample) -> Void in [
        { $0.usedPercent = .infinity }, { $0.usedPercent = .nan }, { $0.usedPercent = -1 },
        { $0.clearUsedPercent() }, { $0.resetsAtMs = 0 }, { $0.resetsAtMs = .max },
        { $0.status = "limited" }, { $0.status = "rejected" }, { $0.tsMs = .max },
    ] {
        var invalid = newer
        update(&invalid)
        let value = a3602State(owners, [good, invalid])
        #expect(value.readings.isEmpty && value.sections.first?.meters.first?.percent == nil)
    }
    var old = good
    old.tsMs = 1
    #expect(a3602State(owners, [old]).readings.isEmpty)
    let conflict = a3602Point("Work", "session", 5)
    #expect(a3602State(owners, [good, conflict]).readings.isEmpty)
    newer.status = "limited"
    newer.usedPercent = 100
    #expect(a3602State(owners, [good, conflict, newer]).line == "1 account at its limit.")
}

@MainActor @Test func a3602_realUsageChangesTheMainReadingWithoutPollingAndClearsAnOldMac() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let appKit: NSObject = NSApplication.shared
    let enabled = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: enabled), with: key) }
    let calls = Shared(0)
    let snapshot = BNHostSnapshot.with { $0.organizations = [a3602Owner(["Work"])] }
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .limitHistory:
            calls.change { $0 += 1 }
            return .limitSamples(.with { $0.samples = [
                a3602Point("Work", "session", 79.5), a3602Point("Work", "weekly_all", 82),
                a3602Point("Work", "weekly_fable", 100),
            ] })
        case .usageQuery: return .usageReport(BNUsageReport())
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the Studio account") { app.work.hosts().first?.work.organizations.count == 1 }
        app.usage.now = { a3602Now }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: 336, height: 760)
        let window = host(view, size: size)
        defer { window.close() }
        try await a35Until("the current windows") { !usage.data.isLoading && usage.warnings?.readings["Work"]?.count == 3 }
        @MainActor func node(_ phrase: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var visited = Set<ObjectIdentifier>()
            while let item = nodes.popLast() {
                guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
                let value: (() -> Any?)? = item.accessibilityValue
                if item.accessibilityIdentifier?() == phrase || (item.accessibilityLabel?() ?? "").contains(phrase)
                    || ((value?() as? String) ?? "").contains(phrase) { return item }
                nodes += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("names and remaining allowances") {
            node("5-hour window · " + UsageAllowance.remaining(20.5).text) != nil && node("Limit reached") != nil
        }
        let before = calls.value
        #expect(usage.window == .session)
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3602-session.png")
        try #require(node("usage-account-Work.window.week")?.accessibilityPerformPress?() == true)
        try await a35Until("the week is the main warning") {
            usage.window == .week && node("This week · Running low · 18% left") != nil
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3602-week.png")
        usage.selectPeriod(.week)
        try await a35Until("the selected week") { !usage.data.isLoading }
        #expect(usage.warnings?.readings["Work"]?["This week"]?.allowance == .low(18))
        app.usage.now = { a3602Now.addingTimeInterval(600) }
        model.clock = app.usage.now
        model.refresh()
        #expect(usage.warnings?.readings.isEmpty == true)
        #expect(calls.value == before)
        app.usage.now = { a3602Now }
        app.usage.host = { nil }
        #expect(usage.warnings?.sections.isEmpty == true)
        app.work.isConnected = { _ in false }
        app.render()
        #expect(usage.warnings?.readings.isEmpty == true)
    }
}
