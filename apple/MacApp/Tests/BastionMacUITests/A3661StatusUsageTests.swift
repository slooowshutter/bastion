import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3661Now = WorkspaceStages.ms(UsageFixture.now)

private func a3661Usage(_ points: [LimitPoint], held: ChatState = ChatState()) -> AppStatusState.Usage? {
    let interval = (a3661Now - UsageSummary.span)..<a3661Now
    let fable = StatusFable(account: "b", points: points, interval: interval, now: UsageFixture.now, timeZone: .gmt, held: held)
    return .verified(account: "b", points: points, interval: interval, now: UsageFixture.now, timeZone: .gmt, held: held, fable: fable)
}

@MainActor @Test func a3661_verifiedMenuFollowsChangesAndSupportsKeyboardAndVoiceOver() throws {
    let suite = "a3661-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = StatusBarSettings(defaults: defaults)
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    var clicks = 0
    var actions = AppStatusActions.none
    actions.openUsage = { clicks += 1 }
    var state = AppStatusState(usage: a3661Usage(UsageFixture.points))
    let source = AppStatusSource(settings: settings, actions: actions) { state }
    scene.controller.statusBar = source
    scene.root.layoutSubtreeIfNeeded()
    let bar = try #require(scene.controller.root.statusBar)
    let view = try #require(bar.shown.first { $0.item.id == .usage })
    #expect(view.accessibilityLabel()?.hasPrefix("Account b: 21%") == true)
    #expect(view.acceptsFirstResponder)
    #expect(scene.window.makeFirstResponder(view))
    view.keyDown(with: try #require(keyEvent(" ", code: 49)))
    let menu = try #require(bar.shownMenu)
    #expect(menu.panel.accessibilityLabel() == "Account b")
    #expect(menu.panel.rows.map(\.spec.text) == ["5-hour window  21%", "This week  38%", "Fable this week  12%", "Open Usage"])
    #expect(menu.panel.rows.map(\.spec.detail) == ["Resets at 4:10 AM", "Resets Friday 9:00 AM", "Resets Friday 9:00 AM", nil])
    #expect(menu.panel.rows.first?.accessibilityLabel()?.contains("Resets at 4:10 AM") == true)
    #expect(menu.panel.rows.first?.accessibilityPerformPress() == false)
    #expect(clicks == 0)
    view.keyDown(with: try #require(keyEvent("\r", code: 36)))
    #expect(clicks == 1 && bar.shownMenu == nil)
    #expect(bar.openMenu(of: .usage, animated: false))
    scene.root.layoutSubtreeIfNeeded()
    Attachment.record(try Snapshotter.png(of: scene.root, size: scene.root.bounds.size, scale: 1), named: "a3661-usage.png")
    let open = try #require(bar.shownMenu)
    let next = LimitPoint(tsMs: a3661Now - 1, account: "b", window: UsageSummary.session, usedPercent: 91)
    state.usage = a3661Usage([next])
    source.refresh()
    #expect(bar.shownMenu === open)
    #expect(view.item.tone == .error)
    #expect(open.panel.rows.first?.spec.text == "5-hour window  91%")
    #expect(open.panel.rows.map(\.spec.detail) == ["Reset not known", "No reading yet", "No reading yet", nil])
    #expect(open.panel.rows.last?.accessibilityPerformPress() == true)
    #expect(bar.shownMenu == nil && clicks == 2)
    #expect(view.accessibilityPerformPress())
    #expect(bar.shownMenu != nil)
    state.usage = nil
    source.refresh()
    #expect(bar.shownMenu == nil && clicks == 2)
}

@MainActor @Test func a3661_noRevivalOfMalformedStaleOrConflictingReadings() throws {
    var point = LimitPoint(tsMs: a3661Now - 1, account: "b", window: UsageSummary.session, usedPercent: 75)
    for bad in [Double?.none, .some(.nan), .some(.infinity), -1, 101] {
        point.usedPercent = bad
        #expect(a3661Usage(UsageFixture.points + [point]) == nil)
    }
    point.usedPercent = 75
    #expect(a3661Usage([point, point]) == nil)
    point.resetsAtMs = a3661Now
    #expect(a3661Usage([point]) == nil)
    point.resetsAtMs = .max
    #expect(a3661Usage([point]) == nil)
    point.resetsAtMs = 0
    point.tsMs = a3661Now
    #expect(a3661Usage([point]) == nil)
    point.tsMs -= UInt64(Measurement(value: Double(UsageSplitCosts.Request.sessionHours), unit: UnitDuration.hours)
        .converted(to: .milliseconds).value)
    #expect(a3661Usage([point]) == nil)
    point.tsMs += 1
    #expect(a3661Usage([point])?.fiveHour == 75)
    point.kind = "codex"
    #expect(a3661Usage([point]) == nil)
    point.kind = "claude"
    point.account = "a"
    #expect(a3661Usage([point]) == nil)
    var state = AppStatusState(usage: .init(account: "b", fiveHour: .nan, week: .infinity))
    #expect(AppStatusWords.usage(state, .none) == nil)
    state.usage?.fiveHour = 75
    state.usage?.account = "b@example.invalid"
    let bare = try #require(AppStatusWords.usage(state, .none))
    #expect(bare.menu == nil && bare.click != nil && bare.tone == .warn)
    #expect(bare.tooltip == "This account: 75% of the 5-hour window")
}

@Test func a3661_nativeProgressRequiresTheSameChatAndTheSameKnownReset() {
    var held = ChatState()
    held.lastSeq = 1
    held.chat = .with { $0.chatID = "c"; $0.account = "b" }
    let reset = a3661Now + 5000
    held.limitWindows = [.with { $0.id = "five_hour"; $0.usedPercent = 81; $0.resetsAtMs = reset }]
    var point = LimitPoint(tsMs: a3661Now - 1, account: "b", window: UsageSummary.session, usedPercent: 28, resetsAtMs: reset, chatID: "c")
    #expect(a3661Usage([], held: held) == nil)
    #expect(a3661Usage([point], held: held)?.fiveHour == 81)
    point.chatID = "other"
    #expect(a3661Usage([point], held: held)?.fiveHour == 28)
    point.chatID = "c"
    point.resetsAtMs += 1
    #expect(a3661Usage([point], held: held)?.fiveHour == 28)
    point.resetsAtMs = reset
    for bad in [Double.nan, .infinity, -1, 27, 101] {
        held.limitWindows[0].usedPercent = bad
        #expect(a3661Usage([point], held: held)?.fiveHour == 28)
    }
    held.limitWindows[0].usedPercent = 88
    held.limitWindows += held.limitWindows
    #expect(a3661Usage([point], held: held)?.fiveHour == 28)
}

@MainActor @Test func a3661_onlyACompleteSummaryFromThisHostCanSupplyTheMenu() async throws {
    let cut = Shared(false)
    try await withA35(answer: { command in
        switch command.body {
        case .usageQuery: return .usageReport(BNUsageReport())
        case .limitHistory:
            var sample = BNLimitSample()
            sample.tsMs = a3661Now - 1
            sample.account = "a"
            sample.agent = "claude"
            sample.standardWindow = UsageSummary.session
            sample.usedPercent = 45
            var report = BNLimitSamples()
            report.samples = [sample]
            report.cut = cut.value
            return .limitSamples(report)
        default: return nil
        }
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        usage.now = { UsageFixture.now }
        usage.host = { ("home", bench.connection) }
        let chat = ShownChat(hostID: "home", workspaceID: "w", chatID: "c")
        var held = ChatState()
        held.chat = .with { $0.workspaceID = "w"; $0.chatID = "c"; $0.account = "a"; $0.model = "current"; $0.lastSeq = 1 }
        held.lastSeq = 1
        var work = WorkState()
        work.chats = [held.chat]
        work.organizations = [.with { $0.organizationID = "o" }]
        work.projects = [.with { $0.projectID = "p"; $0.organizationID = "o" }]
        work.workspaces = [.with { $0.workspaceID = "w"; $0.projectID = "p"; $0.state = .ready }]
        var state = AppStatusState(machines: [.init(id: "home", name: "Home")], hostID: "home", workspaceID: "w", frontChatID: "c")
        @MainActor func read() -> StatusBarMenu? {
            let host = WorkHost(chip: HostChip(id: "home", name: "Home", shortName: "Home", colorHex: "#4ade80"), work: work)
            state.readMeters(chat: chat, held: held, hosts: [host], modelID: "current", account: "a", usage: usage, connection: bench.connection)
            return AppStatusWords.usage(state, .none)?.menu
        }
        #expect(read() == nil)
        usage.show()
        try await a35Until("complete summary") { usage.summarySource != nil && usage.model?.isLoading == false }
        #expect(read()?.rows.first?.text == "5-hour window  45%")
        work.organizations.append(.with { $0.organizationID = "second" })
        #expect(read() == nil)
        work.organizations.removeLast()
        usage.host = { ("away", bench.connection) }
        #expect(read() == nil)
        usage.host = { ("home", bench.connection) }
        #expect(read() != nil)
        let asks = await bench.commands { if case .limitHistory(let query) = $0 { query } else { nil } }
        #expect(asks.count == 1)
        cut.value = true
        usage.show()
        try await a35Until("cut history") { usage.summarySource?.limitsComplete == false }
        #expect(read() == nil)
    }
}
