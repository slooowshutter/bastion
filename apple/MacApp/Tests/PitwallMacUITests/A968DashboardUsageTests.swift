import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A968: the Dashboard's Usage page, from the app's own data
// only. A scripted host answers the page's asks (the limits of the week, the
// day's tokens by workspace and by chat); the page shows each account's
// windows, the day's rows with their shares, and the limit history in A928's
// ledger. It asks once when it shows and again when its window becomes key,
// never on another page; a row opens its workspace or its chat, and "Show in
// Settings" the Settings window's Usage page. What the host did not report is
// left out. The fixture's window is never on the screen.

/// 8 May 2026, 10:23 UTC: the moment of the scripted answers.
private let a968Now = Date(timeIntervalSince1970: 1_794_493_380)

/// What the scripted host answers: the limits of account "a" (its 5 hours at 44, its week at 20), and the day's
/// tokens: by workspace w1 3000 and w2 1000, w3 with nothing reported; by chat c1 and c2 2000 each.
private func a968Answer() -> @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? {
    { command in
        func row(_ key: String, _ output: UInt64?) -> PWUsageRow {
            var row = PWUsageRow()
            row.keys = [key]
            if let output {
                row.output.value = output
                row.output.reported = 1
            }
            return row
        }
        switch command.body {
        case .usageQuery(let query):
            var report = PWUsageReport()
            report.rows = query.groupBy == [.chat] ? [row("c1", 2_000), row("c2", 2_000)] : [row("w1", 3_000), row("w2", 1_000), row("w3", nil)]
            return .usageReport(report)
        case .limitHistory:
            var samples = PWLimitSamples()
            for (window, used) in [(UsageSummary.session, 44.0), (UsageSummary.week, 20.0)] {
                var sample = PWLimitSample()
                sample.tsMs = 1_794_493_000_000
                sample.account = "a"
                sample.agent = "claude"
                sample.standardWindow = window
                sample.usedPercent = used
                sample.resetsAtMs = 1_794_500_000_000
                samples.samples.append(sample)
            }
            return .limitSamples(samples)
        default: return nil
        }
    }
}

/// The first view of type `T` under `view`.
@MainActor
private func a968Descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
    guard let view else { return nil }
    if let match = view as? T { return match }
    return view.subviews.lazy.compactMap { a968Descendant(type, of: $0) }.first
}

/// How many `usage_query` and `limit_history` the bench's host got, in that order.
@MainActor
private func a968Asked(_ bench: A35Bench) async -> [Int] {
    [await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }.count,
     await bench.commands { if case .limitHistory(let history) = $0 { history } else { nil } }.count]
}

/// The fixture window's Dashboard on the bench's host: its Usage page reads `usage`, the app's, at a fixed time,
/// with accounts "a" (Work) and "c" (Spare, no reading yet); what it opens is recorded.
@MainActor
private final class A968Page {
    let bench: A35Bench
    let dashboard: DashboardController
    let page: DashboardUsage
    let usage: UsageController
    private(set) var opened: [String] = []

    init(_ bench: A35Bench) throws {
        self.bench = bench
        dashboard = try #require(bench.window.dock.controller.dashboard)
        usage = UsageController(shell: bench.window.dock)
        usage.now = { a968Now }
        usage.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        usage.host = { ("home", bench.connection) }
        usage.names = { _ in ["w1": "Standings tie-break", "c1": "Tie-break rule"] }
        usage.bringForward = { _ in Issue.record("no window comes in front in this test") }
        page = DashboardUsage.of(dashboard.model)
        let usage = usage
        page.usage = { usage }
        page.accounts = { [UsageAccount(name: "a", organization: "Work", plan: "Max 20x"), UsageAccount(name: "c", organization: "Spare", plan: "Pro")] }
        usage.openChat = { [weak self] in self?.opened.append("chat \($0)") }
        usage.openPage = { [weak self] in self?.opened.append("settings \($0.rawValue)") }
        page.openWorkspace = { [weak self] in self?.opened.append("workspace \($0)/\($1)") }
    }

    var window: NSWindow? { bench.window.dock.window }

    func open(_ id: DashboardPageID) {
        bench.window.dock.controller.openDashboard(page: id)
        bench.root.layoutSubtreeIfNeeded()
    }

    /// The window of the page becomes key, as when the owner comes back to it.
    func becomeKey() {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    }
}

@MainActor
@Suite(.serialized)
struct A968DashboardUsageTests {
    @Test func a968_theScriptedReportShowsEachAccountTheDayAndTheHistory() async throws {
        try await withA35(answer: a968Answer()) { bench in
            let scene = try A968Page(bench)
            scene.open(.usage)
            try await a35Until("the page is filled") { scene.page.data.asked && !scene.page.data.isLoading && !scene.page.data.byChat.isEmpty }
            let data = scene.page.data

            // Each account of the app's organizations, in their order: its windows and when they start again.
            let sections = data.sections
            #expect(sections.map(\.title) == ["Claude account a", "Claude account c"])
            let a = try #require(sections.first)
            #expect(a.meters.first { $0.label == UsageSummary.label(of: UsageSummary.session) }?.percent == 44)
            #expect(a.meters.first { $0.label == UsageSummary.label(of: UsageSummary.week) }?.percent == 20)
            #expect(a.meters.first?.detail.hasPrefix("Resets") == true, "its reset: \(a.meters.first?.detail ?? "")")
            #expect(sections[1].meters.allSatisfy { $0.percent == nil }, "c has no reading: no number is made up")

            // The day by workspace and by chat: the most first, each with its share; what was not reported is left out.
            #expect(scene.page.workspaceRows.map(\.id) == ["w1", "w2"])
            #expect(scene.page.workspaceRows.map(\.share) == [75, 25])
            #expect(scene.page.workspaceRows.map(\.title) == ["Standings tie-break", "Deleted workspace"])
            #expect(scene.page.workspaceRows.map(\.opens) == [true, false], "a workspace that is gone opens nothing")
            #expect(scene.page.chatRows.map(\.title) == ["Tie-break rule", "Deleted chat"])
            #expect(scene.page.chatRows.map(\.share) == [50, 50] && scene.page.chatRows.map(\.opens) == [true, false])
            #expect(data.dayTokens == 4_000, "w3 reported nothing: it adds nothing")

            // The limit history of the week, in A928's ledger, starting at its view "Limits".
            #expect(scene.page.ledger.view == .limits && scene.page.ledger.range == .week)
            #expect(scene.page.ledger.points.count == 2)
            scene.bench.root.layoutSubtreeIfNeeded()
            let ledger = try #require(a968Descendant(UsageLedger.self, of: scene.dashboard.view))
            #expect(ledger.model.view == .limits)

            // Drawn: it holds ink, in the theme of the window.
            let png = try Snapshotter.png(of: scene.dashboard.view, size: scene.dashboard.view.bounds.size)
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a968-shots"), withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: "/tmp/a968-shots/test-scripted.png"))
            #expect(inkShare(of: png, background: scene.dashboard.model.look.tokens.work.color()) > 0.02)
        }
    }

    @Test func a968_asksOnceWhenItShowsAndAgainWhenItsWindowBecomesKeyNeverOnAnotherPage() async throws {
        try await withA35(answer: a968Answer()) { bench in
            let scene = try A968Page(bench)
            // The other pages ask nothing, shown or when the window becomes key.
            for page in DashboardPage.all.map(\.id) where page != .usage {
                scene.open(page)
                scene.becomeKey()
            }
            #expect(await a968Asked(bench) == [0, 0])

            // The page shows: one ask, the limits and the day by workspace and by chat.
            scene.open(.usage)
            try await a35Until("one ask") { await a968Asked(bench) == [2, 1] && !scene.page.data.isLoading }
            let queries = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
            #expect(Set(queries.map(\.groupBy)) == [[.workspace], [.chat]])
            let startOfDay = UInt64(1_794_441_600_000)
            #expect(queries.allSatisfy { $0.fromMs == startOfDay }, "the day since midnight: \(queries.map(\.fromMs))")
            // Drawn again, and again: no clock asks.
            for _ in 0..<3 {
                scene.dashboard.view.needsLayout = true
                scene.dashboard.view.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            #expect(await a968Asked(bench) == [2, 1])
            // Another window that becomes key asks nothing; the page's own asks again.
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: NSWindow())
            #expect(await a968Asked(bench) == [2, 1])
            scene.becomeKey()
            try await a35Until("asked again") { await a968Asked(bench) == [4, 2] && !scene.page.data.isLoading }
            // Back on another page: the window becoming key asks nothing.
            scene.open(.overview)
            scene.becomeKey()
            #expect(await a968Asked(bench) == [4, 2])
            #expect(scene.window?.isVisible == false)
        }
    }

    @Test func a968_aRowOpensItsWorkspaceOrItsChatAndShowInSettingsOpensTheUsagePage() async throws {
        try await withA35(answer: a968Answer()) { bench in
            let scene = try A968Page(bench)
            scene.open(.usage)
            try await a35Until("the page is filled") { !scene.page.data.byChat.isEmpty && !scene.page.data.isLoading }
            // What each row's button does: the workspace or the chat that the app knows; nothing for one that is gone.
            for row in scene.page.workspaceRows { scene.page.open(row, isChat: false) }
            for row in scene.page.chatRows { scene.page.open(row, isChat: true) }
            // "Show in Settings": the app's Settings window at its Usage page, which asks for its own numbers.
            scene.page.openSettings()
            #expect(scene.opened == ["workspace home/w1", "chat c1", "settings usage"])
        }
    }

    @Test func a968_noHostSaysSoAndShowsNoNumber() async throws {
        try await withA35(answer: a968Answer()) { bench in
            let scene = try A968Page(bench)
            scene.usage.host = { nil }
            scene.open(.usage)
            try await a35Until("asked") { scene.page.data.asked && !scene.page.data.isLoading }
            #expect(scene.page.data.weekLine == "No host is connected.")
            #expect(scene.page.data.dayError == "No host is connected.")
            #expect(scene.page.workspaceRows.isEmpty && scene.page.chatRows.isEmpty && scene.page.data.dayTokens == nil)
            #expect(scene.page.data.sections.allSatisfy { $0.meters.allSatisfy { $0.percent == nil } })
            #expect(await a968Asked(bench) == [0, 0])
        }
    }
}
