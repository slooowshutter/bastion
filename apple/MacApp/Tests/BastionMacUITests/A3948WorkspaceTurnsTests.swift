import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3948Source: Sendable {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let end: UInt64 = 1_800_000_000_000
    let turns = Shared<[BNUsageQuery]>([])
    let calls = Shared<[BNUsageQuery]>([])
    let previews = Shared<[BNReadTurnPreview]>([])

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.kind = .git
                $0.name = "Calendar"; $0.createdMs = end - 120_000_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Schedule"
                $0.state = .ready; $0.createdMs = end - 110_000_000
            }]
            state.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "Check next Monday"; $0.createdMs = end - 100_000_000; $0.state = .running
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            turns.change { $0.append(query) }
            let row = BNUsageRow.with {
                $0.chatID = chat; $0.turnID = "planning"; $0.turns = 1; $0.tsMs = end - 60_000
                $0.keys = [workspace, chat + "/planning", "failed", "missing", "missing"]
            }
            return .usageReport(.with { $0.rows = [row] })
        case .usageQuery(let query) where query.groupBy.contains(.toolItem):
            calls.change { $0.append(query) }
            return .usageReport(.init())
        case .usageQuery(let query) where query.groupBy == [.workspace]:
            return .usageReport(.with { $0.rows = [.with {
                $0.keys = [workspace]; $0.turns = 1; $0.costReportedUsd = 5
                $0.inputNew.value = 25; $0.inputNew.reported = 1
            }] })
        case .usageQuery: return .usageReport(.init())
        case .readTurnPreview(let target):
            previews.change { $0.append(target) }
            return .turnPreview(.with {
                $0.target = target; $0.prompt = "Check tomorrow"; $0.response = "No dates."
                $0.failure = "No calendar selected."
            })
        default: return nil
        }
    }
}

@MainActor private func a3948Scene(
    _ test: @MainActor (A3948Source, AppModel, DashboardUsage, NSWindow, @MainActor (String) -> AnyObject?) async throws -> Void
) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let source = A3948Source()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live workspace") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        app.usage.now = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        app.usage.timeZone = .gmt
        app.chat.setDraft("Keep this reminder", of: source.chat)
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let window = try #require(dock.controller.window)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = app.usage.now
        model.timeZone = .gmt
        window.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .usage, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let usage = DashboardUsage.of(model)
        usage.show()
        @MainActor func node(_ id: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("the verified period") {
            !usage.data.isLoading && usage.workspaceRequest != nil && node("usage.workspace.explore") != nil
        }
        try #require(node("usage.workspace.explore")?.accessibilityPerformPress?() == true)
        let toggle = "usage.workspace.toggle." + source.workspace
        try await a35Until("the workspace spending row") { node(toggle) != nil }
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("the chat in the expanded workspace") { node("usage.turns.read." + source.chat) != nil }
        #expect(source.turns.value.isEmpty && source.calls.value.isEmpty && source.previews.value.isEmpty)
        try await test(source, app, usage, window, node)
    }
}

@MainActor @Test func a3948_theExpandedChatReadsOnlyItsPeriodAndChosenDetailsWithoutWatching() async throws {
    try await a3948Scene { source, app, usage, window, node in
        let period = try #require(usage.workspaceRequest)
        let shown = app.chat.shown, selection = app.work.selected, subscriptions = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        #expect(node("usage.turns.running." + source.chat) != nil)
        try #require(node("usage.turns.read." + source.chat)?.accessibilityPerformPress?() == true)
        let preview = "agent.turns.preview"
        try await a35Until("the explicit turn detail controls") { node(preview) != nil }
        let query = try #require(source.turns.value.first)
        #expect(query.fromMs == period.interval.lowerBound && query.toMs == period.interval.upperBound)
        #expect(query.fromMs > source.end - 100_000_000)
        #expect(query.filter.map(\.values) == [[source.workspace], [source.chat]])
        #expect(source.calls.value.isEmpty && source.previews.value.isEmpty)
        try #require(node("agent.turns.calls")?.accessibilityPerformPress?() == true)
        try await a35Until("the selected turn's tools") { source.calls.value.count == 1 }
        try #require(node(preview)?.accessibilityPerformPress?() == true)
        try await a35Until("the selected turn's error and last response") {
            node(preview + ".failure") != nil && node(preview + ".response") != nil
        }
        let target = try #require(source.previews.value.first)
        #expect(target.chatID == source.chat && target.turnID == "planning")
        #expect(target.usageMs == source.end - 60_000 && target.outcome == .failed)
        #expect(app.chat.followedChats == subscriptions && Set(app.chat.slots.keys) == panes)
        #expect(app.chat.shown == shown && app.work.selected == selection)
        #expect(app.chat.draft(of: source.chat) == "Keep this reminder")
        try #require(node("usage.turns.hide")?.accessibilityPerformPress?() == true)
        try await a35Until("the report and text are hidden") { node(preview) == nil && node(preview + ".failure") == nil }
        try #require(node("usage.workspace.top")?.accessibilityPerformPress?() == true)
        try await a35Until("the revealed row is focused") {
            node("usage.workspace.toggle." + source.workspace)?.isAccessibilityFocused?() == true
        }
        window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
        try await a35Until("Escape closes the focused row") { node("usage.turns.read." + source.chat) == nil }
        #expect(source.turns.value.count == 1 && source.previews.value.count == 1)
    }
}

@MainActor @Test func a3948_aReplacedWorkspaceOrPairingCannotReuseTheSameSpendReport() async throws {
    try await a3948Scene { source, app, usage, _, node in
        let period = try #require(usage.workspaceRequest)
        let row = try #require(usage.allWorkspaceRows.first)
        let original = try #require(app.hosts[period.host])
        #expect(usage.workspaceTurns(row, period: period, checkCover: true) != nil)
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.projects[0].createdMs += 1 }, { $0.work.workspaces[0].createdMs += 1 },
            { $0.work.chats[0].createdMs += 1 }, { $0.work.workspaces[0].archivedMs = source.end },
            { $0.state.epoch = nil }, { $0.connectionState = .disconnected }, { $0.welcomeHostID = "another-host" }
        ] {
            var host = original
            change(&host)
            app.hosts[period.host] = host
            #expect(usage.workspaceTurns(row, period: period, checkCover: false) == nil)
            app.hosts[period.host] = original
        }
        try #require(node("usage.turns.read." + source.chat)?.accessibilityPerformPress?() == true)
        try await a35Until("the historical chart") { node("agent.turns.total") != nil }
        try #require(node("agent.turns.preview")?.accessibilityPerformPress?() == true)
        usage.selectPeriod(.week)
        try await a35Until("the previous visit closes before a new period") {
            !usage.data.isLoading && usage.workspaceRequest != period && node("agent.turns.total") == nil
        }
        #expect(source.previews.value.isEmpty && node("agent.turns.preview.response") == nil)
    }
}
