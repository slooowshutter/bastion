import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3566Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a3566Ms = WorkspaceStages.ms(a3566Now)

private func a3566Usage(_ used: UInt64? = 80, size: UInt64 = 100) -> ChatUsage {
    var usage = ChatUsage()
    usage.model = "current"
    usage.contextUsed = used
    usage.contextWindows = ["current": size, "other": 200]
    return usage
}

private func a3566Reading(_ points: [LimitPoint]) -> StatusFable? {
    StatusFable(account: "a", points: points, interval: (a3566Ms - UsageSummary.span)..<a3566Ms, now: a3566Now, timeZone: .gmt)
}

@MainActor @Test func a3566_contextHasAnExactModelAndWarnsOnlyAboveTheThreshold() {
    func item(_ usage: ChatUsage, _ id: String = "current") -> StatusBarItem? {
        AppStatusWords.context(AppStatusState(context: StatusContext(usage, modelID: id)))
    }
    #expect(item(a3566Usage(0))?.meter == 0)
    #expect(item(a3566Usage())?.tone == .plain)
    #expect(item(a3566Usage(801, size: 1000))?.tone == .warn)
    #expect(item(a3566Usage(.max, size: .max))?.meter == 100)
    #expect(item(a3566Usage(nil)) == nil)
    #expect(item(a3566Usage(1, size: 0)) == nil)
    #expect(item(a3566Usage(101)) == nil)
    #expect(item(a3566Usage(), "other") == nil)
    #expect(item(a3566Usage(), "") == nil)
    var unknown = a3566Usage()
    unknown.contextWindows["current"] = nil
    #expect(item(unknown) == nil)
}

@Test func a3566_unknownExpiredConflictingAndInvalidReadingsNeverReviveAnOlderWeek() {
    let older = LimitPoint(tsMs: a3566Ms - 20, account: "a", window: UsageSummary.fable, usedPercent: 32)
    var latest = LimitPoint(tsMs: a3566Ms - 10, account: "a", window: UsageSummary.fable, usedPercent: 50.7, kind: "claude")
    #expect(a3566Reading([]) == nil)
    #expect(a3566Reading([older])?.percent == 32)
    #expect(a3566Reading([latest, older])?.percent == 51)
    #expect(a3566Reading([older, latest, latest]) == nil)
    for bad in [Double?.none, .some(.nan), .some(.infinity), -1, 101] {
        latest.usedPercent = bad
        #expect(a3566Reading([older, latest]) == nil)
    }
    latest.usedPercent = 0
    latest.resetsAtMs = a3566Ms
    #expect(a3566Reading([older, latest]) == nil)
    latest.resetsAtMs = .max
    #expect(a3566Reading([latest]) == nil)
    latest.resetsAtMs = 0
    latest.tsMs = a3566Ms
    #expect(a3566Reading([older, latest]) == nil)
    latest.tsMs = a3566Ms - UsageSummary.span
    #expect(a3566Reading([latest]) == nil)
    latest.tsMs = a3566Ms - 1
    latest.account = "b"
    #expect(a3566Reading([latest]) == nil)
    latest.account = "a"
    latest.kind = "codex"
    #expect(a3566Reading([latest]) == nil)
    latest.kind = "claude"
    latest.window = UsageSummary.week
    #expect(a3566Reading([latest]) == nil)
}

@MainActor @Test func a3566_renderingAndPressUseExistingLooksAndPresets() throws {
    let suite = "a3566-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = StatusBarSettings(defaults: defaults)
    let point = LimitPoint(tsMs: a3566Ms - 1, account: "a", window: UsageSummary.fable, usedPercent: 35, resetsAtMs: a3566Ms + 5000)
    final class Values {
        var state = AppStatusState()
        var clicks = 0
    }
    let values = Values()
    values.state.context = StatusContext(a3566Usage(161, size: 200), modelID: "current")
    values.state.fable = a3566Reading([point])
    var actions = AppStatusActions.none
    actions.openUsage = { values.clicks += 1 }
    let source = AppStatusSource(settings: settings, actions: actions) { values.state }
    let bar = StatusBarView(source: source)
    bar.frame = CGRect(x: 0, y: 0, width: 720, height: bar.height)
    bar.layoutSubtreeIfNeeded()
    #expect(bar.shown.map { $0.item.id } == [.needsYou])
    settings.apply(StatusBarCatalog.presets[4])
    for look in ["classic", "meters", "rings"] {
        settings.style = look
        bar.frame.size.height = bar.height
        bar.layoutSubtreeIfNeeded()
        #expect(bar.look.style.id == look)
        let context = try #require(bar.shown.first { $0.item.id == .context })
        let fable = try #require(bar.shown.first { $0.item.id == .fable })
        #expect(context.item.meter == 81 && context.item.tone == .warn)
        #expect(context.item.tooltip == "The context of this chat holds 161 of 200 tokens")
        #expect(!context.item.isClickable)
        #expect(fable.item.meter == 35 && fable.item.detail == "Fable this week")
        #expect(fable.item.tooltip.contains("35% of the weekly Fable limit. Resets "))
        #expect(fable.accessibilityPerformPress())
        let png = try Snapshotter.png(of: bar, size: bar.bounds.size, scale: 1)
        Attachment.record(png, named: "a3566-\(look).png")
    }
    #expect(values.clicks == 3)
    values.state = AppStatusState()
    source.refresh()
    bar.layoutSubtreeIfNeeded()
    #expect(bar.shown.map { $0.item.id } == [.needsYou, .working])
}

@MainActor @Test func a3566_theLiveChatAndAccountNeedTheSameVerifiedCompleteHostSummary() async throws {
    let cut = Shared(false)
    try await withA35(answer: { command in
        switch command.body {
        case .usageQuery: return .usageReport(BNUsageReport())
        case .limitHistory:
            var sample = BNLimitSample()
            sample.tsMs = a3566Ms - 1
            sample.account = "a"
            sample.agent = "claude"
            sample.standardWindow = UsageSummary.fable
            sample.usedPercent = 37
            var report = BNLimitSamples()
            report.samples = [sample]
            report.cut = cut.value
            return .limitSamples(report)
        default: return nil
        }
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        usage.now = { a3566Now }
        usage.host = { ("home", bench.connection) }
        var changes = 0
        usage.changed = { changes += 1 }
        let chat = ShownChat(hostID: "home", workspaceID: "w", chatID: "c")
        var held = ChatState()
        held.chat = .with { $0.workspaceID = "w"; $0.chatID = "c"; $0.account = "a"; $0.model = "current"; $0.lastSeq = 1 }
        held.lastSeq = 1
        held.usage = a3566Usage()
        var work = WorkState()
        work.chats = [held.chat]
        work.organizations = [.with { $0.organizationID = "o" }]
        work.projects = [.with { $0.projectID = "p"; $0.organizationID = "o" }]
        work.workspaces = [.with { $0.workspaceID = "w"; $0.projectID = "p"; $0.state = .ready }]
        var state = AppStatusState(machines: [.init(id: "home", name: "Home")], hostID: "home", workspaceID: "w", frontChatID: "c")
        @MainActor func read(account: String = "a") {
            let host = WorkHost(chip: HostChip(id: "home", name: "Home", shortName: "Home", colorHex: "#4ade80"), work: work)
            state.readMeters(chat: chat, held: held, hosts: [host], modelID: "current", account: account, usage: usage, connection: bench.connection)
        }
        read()
        #expect(state.fable == nil && state.context?.used == 80)
        usage.show()
        try await a35Until("the verified weekly summary") { usage.summarySource != nil && usage.model?.isLoading == false }
        read()
        #expect(state.fable?.percent == 37 && usage.summarySource?.workspacesComplete == true)
        #expect(changes == 1)
        read(account: "b")
        #expect(state.fable == nil && state.context == nil)
        held.lastSeq = 0
        read()
        #expect(state.fable == nil && state.context == nil)
        held.lastSeq = 1
        state.hostID = "away"
        read()
        #expect(state.fable == nil && state.context == nil)
        state.hostID = "home"
        state.frontChatID = "other"
        read()
        #expect(state.fable == nil && state.context == nil)
        state.frontChatID = "c"
        usage.host = { ("away", bench.connection) }
        read()
        #expect(state.fable == nil && state.context != nil)
        usage.host = { ("home", bench.connection) }
        let alias = BNAgentAccount.with { $0.agent = "claude"; $0.name = "a" }
        work.organizations[0].accounts = [alias, alias]
        read()
        #expect(state.fable == nil)
        work.organizations[0].accounts = [alias]
        read()
        #expect(state.fable?.percent == 37)
        let asks = await bench.commands { if case .limitHistory(let query) = $0 { query } else { nil } }
        #expect(asks.count == 1)
        cut.value = true
        usage.show()
        try await a35Until("the incomplete history") { usage.summarySource?.limitsComplete == false }
        read()
        #expect(state.fable == nil && state.context?.used == 80)
        #expect(changes == 2)
    }
}
