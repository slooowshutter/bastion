import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4537_invalidSavedChoiceUsesDefaultAndOnlyKnownChoicesPersist() {
    let defaults = MemoryDefaults()
    let key = "settings.usage.warnAt"
    let initial = String(Limits.defaultUsageWarnPercent)
    var changes = 0
    let warning = UsageWarning(defaults: defaults) { changes += 1 }
    #expect(UsageWarning.choices.map(\.label) == Limits.usageWarnPercents.map { "\($0)%" } + ["Never"])
    #expect(warning.value == initial && !warning.isChanged)
    defaults.set("bad", forKey: key)
    #expect(warning.value == initial)
    warning.choose("unknown")
    #expect(changes == 0 && defaults.string(forKey: key) == "bad")
    for option in UsageWarning.choices {
        warning.choose(option.value)
        #expect(UsageWarning(defaults: defaults, refresh: {}).value == option.value)
    }
    #expect(changes == UsageWarning.choices.count && warning.isChanged)
    warning.restore()
    #expect(warning.value == initial && !warning.isChanged)
}

@MainActor @Test func a4537_eachThresholdUsesExactSharesAndTheNewestUnambiguousCurrentWindow() {
    let time = a959NowMs
    let account = "Blue"
    func sample(_ percent: Double?, _ window: String = UsageSummary.session) -> LimitPoint {
        LimitPoint(tsMs: time - 2, account: account, window: window, usedPercent: percent, resetsAtMs: time + 1, kind: "claude")
    }
    for threshold in Limits.usageWarnPercents {
        func note(_ points: [LimitPoint]) -> String? {
            WorkPanelView.usageNoteText(points: points, interval: (time - UsageSummary.span)..<time,
                                         now: a959Now, account: account, since: 1, threshold: threshold)
        }
        let percent = Double(threshold)
        let good = sample(percent)
        #expect(note([good]) == "5-hour window · \(threshold)% used")
        #expect(note([sample(percent.nextDown)]) == nil)
        #expect(note([good, good]) == nil)
        for missing in [nil, Double.nan, .infinity, -1, 101] as [Double?] {
            var newer = sample(missing)
            newer.tsMs += 1
            #expect(note([good, newer]) == nil)
        }
        for change: (inout LimitPoint) -> Void in [
            { $0.tsMs = time }, { $0.resetsAtMs = time }, { $0.resetsAtMs = 0 },
            { $0.kind = "codex" }, { $0.account = "Green" }, { $0.window = "unknown" },
            { $0.tsMs = time - UsageSummary.span },
        ] {
            var other = good
            change(&other)
            #expect(note([other]) == nil)
        }
        #expect(note([good, sample(percent + 1, UsageSummary.week)]) == "This week · \(threshold + 1)% used")
        #expect(note([sample(percent, "weekly_private")]) == "Weekly model limit · \(threshold)% used")
    }
}

@MainActor @Test func a4537_actualSettingsSearchAndBothWorkspaceListsUseOnlyTheActiveAccountAndNoNewReads() async throws {
    let org = BastionID.make(), project = BastionID.make(), space = BastionID.make()
    let chat = BastionID.make(), alias = "Blue", machine = "rec-box"
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with {
        $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1
        $0.accounts = [alias, "Green"].map { name in
            .with { $0.agent = "claude"; $0.name = name; $0.accountID = BastionID.make() }
        }
    }]
    snapshot.projects = [.with {
        $0.projectID = project; $0.name = "Project"; $0.kind = .git; $0.organizationID = org; $0.createdMs = 2
    }]
    snapshot.workspaces = [a959Workspace(space, "Current")]
    snapshot.workspaces[0].projectID = project
    snapshot.chats = [a959Chat(chat, space, state: .idle, minutesAgo: 1)]
    snapshot.chats[0].account = alias
    let reads = Shared(0)
    let threshold = Limits.defaultUsageWarnPercent
    try await a2206Layout(.notion) {
        try await withFixApp(snapshot: snapshot, answer: { request in
            switch request.body {
            case .usageQuery: return .usageReport(BNUsageReport())
            case .limitHistory:
                reads.change { $0 += 1 }
                return .limitSamples(.with {
                    $0.samples = [.with {
                        $0.agent = "claude"; $0.standardWindow = UsageSummary.week; $0.account = alias
                        $0.tsMs = a959NowMs - 1; $0.resetsAtMs = a959NowMs + 1_000; $0.usedPercent = Double(threshold)
                    }]
                })
            default: return nil
            }
        }) { app, dock in
            try await a35Until("the chat of the selected workspace") { app.hosts[machine]?.work.chats.first?.chatID == chat }
            let board = try #require(dock.controller.dashboard)
            board.model.registeredApp = { [weak app] in app }
            app.work.show(workspaceID: space, onHost: machine)
            dock.rootView.layoutSubtreeIfNeeded()
            let panel = try #require(dock.workShell.view.list as? WorkPanelView)
            let label = panel.usageNote
            let settings = SettingsModel(style: StyleModel(defaults: MemoryDefaults()), groups: [[.usage]])
            settings.query = "warn me at"
            #expect(settings.results?.isEmpty == true)
            settings.app = app
            let results = try #require(settings.results?.first)
            #expect(results.page.id == .usage && results.rows.map(\.id) == ["usage.warnAt"])
            let preference = try #require(SettingsPage.usage.store(settings) as? UsageWarning)
            #expect(reads.value == 0 && label.isHidden)
            app.usage.now = { a959Now }
            app.usage.show()
            try await a35Until("verified summary and ledger") {
                app.usage.summarySource?.limitsComplete == true && app.usage.model?.isLoading == false
            }
            let text = "This week · \(threshold)% used"
            for layout in [PageLayout.notion, .classic] {
                AppearanceSettings.current.layout = layout
                panel.layoutSubtreeIfNeeded()
                #expect(!label.isHidden && label.stringValue == text && label.accessibilityLabel() == text)
                #expect(label.toolTip == text && label.frame.height > 0)
                let listTop = layout == .notion ? panel.sidebar.frame.minY : panel.list.frame.minY
                #expect(label.frame.maxY <= listTop)
                preference.choose("never")
                #expect(label.isHidden && label.stringValue.isEmpty && label.toolTip == nil)
                preference.restore()
                #expect(!label.isHidden && label.stringValue == text)
            }
            let host = try #require(app.hosts[machine])
            for change: (inout AppModel.Host) -> Void in [
                { $0.welcomeHostID = "different" }, { $0.state.epoch = nil }, { $0.toolSnapshotGeneration = nil },
                { $0.work.chats[0].account = "Green" }, { $0.work.chats[0].agent = "codex" },
                { $0.work.organizations[0].createdMs = a959NowMs },
                { $0.work.organizations[0].accounts[1].name = alias },
                { $0.work.workspaces[0].state = .creating },
            ] {
                var next = host
                change(&next)
                app.hosts[machine] = next
                panel.refreshUsageWarning()
                #expect(label.isHidden && label.stringValue.isEmpty)
                app.hosts[machine] = host
                panel.refreshUsageWarning()
                #expect(!label.isHidden)
            }
            app.usage.now = { a959Now.addingTimeInterval(1) }
            app.work.render()
            #expect(label.isHidden && reads.value == 1)
            app.usage.now = { a959Now }
            let source = app.usage.host
            app.usage.host = { ("another", host.connection) }
            panel.refreshUsageWarning()
            #expect(label.isHidden)
            app.usage.host = source
            panel.refreshUsageWarning()
            #expect(!label.isHidden)
            app.usage.invalidateSummarySource()
            panel.refreshUsageWarning()
            #expect(label.isHidden && reads.value == 1)
            #expect(dock.controller.window?.isVisible == false)
        }
    }
}
