import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3988Limits {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stamp: UInt64 = 1_800_000_000_000
    let reset: UInt64 = 1_800_003_600_000
    var sample: BNLimitSample {
        .with {
            $0.tsMs = stamp - 1000; $0.resetsAtMs = reset
            $0.agent = "claude"; $0.account = "Work"; $0.standardWindow = "session"; $0.usedPercent = 100
        }
    }

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), workspace = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with {
                $0.organizationID = org; $0.name = "Studio"
                $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
            }]
            state.projects = [.with { $0.organizationID = org; $0.projectID = project; $0.name = "Store"; $0.kind = .git }]
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.name = "Checkout"
            }]
            state.chats = [.with {
                $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.title = "Header"
                $0.agent = "claude"; $0.account = "Work"; $0.lastSeq = 2; $0.state = .limitWait
                $0.resetsAtMs = reset; $0.continuesAtMs = reset + 60_000
            }]
        }
    }
}

@Test func a3988_waitWindowsIncludeCodexAndRejectMissingNewerValuesAndCutHistory() {
    let fixture = A3988Limits()
    var unknown = fixture.sample
    unknown.tsMs += 1
    unknown.clearUsedPercent()
    var codex = fixture.sample
    codex.agent = "codex"
    let range = (fixture.stamp - 6000)..<fixture.stamp
    let samples = [fixture.sample, codex, unknown]
    let owners = fixture.snapshot.organizations
    let report = DashboardUsageWarning.Report(owners: owners, samples: samples, range: range, cut: false)
    #expect(report.waitWindows.count == 2 && report.latest.isEmpty)
    #expect(report.waitWindows.contains(LimitPoint(unknown)))
    #expect(report.waitWindows.contains(LimitPoint(codex)))
    #expect(DashboardUsageWarning.Report(owners: owners, samples: samples, range: range, cut: true).waitWindows.isEmpty)
}

@MainActor @Test func a3988_macBreakdownFollowsTheVerifiedClockAndNeverRefreshesOnItsOwn() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let application: NSObject = NSApplication.shared
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(setter, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(setter, with: NSNumber(value: before), with: key) }
    let fixture = A3988Limits()
    let calls = Shared(0)
    try await withFixApp(snapshot: fixture.snapshot, answer: { command in
        switch command.body {
        case .limitHistory:
            calls.change { $0 += 1 }
            return .limitSamples(.with { $0.samples = [fixture.sample] })
        case .usageQuery: return .usageReport(BNUsageReport())
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the waiting chat") { app.work.hosts().first?.work.chats.count == 1 }
        let id = try #require(app.work.currentHostID)
        app.hosts[id]?.clockOffset = 0
        app.usage.now = { fixture.now }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: 336, height: 760)
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func summary() -> String? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var visited = Set<ObjectIdentifier>()
            while let item = nodes.popLast() {
                guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "usage.wait.accounts" {
                    let value: (() -> Any?)? = item.accessibilityValue
                    return value?() as? String ?? item.accessibilityLabel?() ?? nil
                }
                nodes += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("the account limit and its current wait") {
            !usage.data.isLoading && usage.warnings?.readings["Work"]?.count == 1
        }
        let line = try #require(usage.waitingAccounts(locale: .current))
        #expect(line.contains("Claude Code · Work · 1 chat · Session resets") && line.contains("1 automatic restart"))
        try await a35Until("accessible narrow breakdown") { summary()?.contains("Session resets") == true }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3988-waits.png")
        let reads = calls.value
        app.hosts[id]?.verifiedClockOffset = nil
        #expect(usage.waitingAccounts(locale: .current) == nil)
        app.hosts[id]?.clockOffset = 0
        app.usage.now = { fixture.now.addingTimeInterval(3600) }
        #expect(usage.waitingAccounts(locale: .current) == nil)
        app.usage.now = { fixture.now }
        app.usage.host = { nil }
        #expect(usage.waitingAccounts(locale: .current) == nil)
        #expect(calls.value == reads)
    }
}
