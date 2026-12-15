import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3830Source: Sendable {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let end: UInt64 = 1_800_000_000_000
    let requests = Shared<[BNReadTurnPreview]>([])
    let reports = Shared(0)
    let calls = Shared(0)

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.kind = .git
                $0.name = "Schedule"; $0.createdMs = end - 120_000_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Calendar"
                $0.state = .ready; $0.createdMs = end - 110_000_000
            }]
            state.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "View dates"; $0.createdMs = end - 100_000_000
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .readTurnPreview(let target):
            requests.change { $0.append(target) }
            return .turnPreview(.with {
                $0.target = target
                $0.prompt = "Check next Monday"
                $0.response = "The calendar was closed"
                $0.failure = "No calendar selected"
            })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            reports.change { $0 += 1 }
            func turn(_ name: String, _ ago: UInt64) -> BNUsageRow {
                .with {
                    $0.chatID = chat; $0.turnID = name; $0.turns = 1; $0.tsMs = end - ago
                    $0.keys = [workspace, chat + "/" + name, "failed", "missing", "missing"]
                }
            }
            return .usageReport(.with { $0.rows = [turn("latest", 60_000), turn("first", 120_000)] })
        case .usageQuery(let query) where query.groupBy.contains(.toolItem):
            calls.change { $0 += 1 }
            return .usageReport(.init())
        default: return nil
        }
    }
}

@MainActor private func a3830Scene(
    _ test: @MainActor (A3830Source, AppModel, DashboardModel, @MainActor (String) -> AnyObject?) async throws -> Void
) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let source = A3830Source()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live calendar") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        model.timeZone = .gmt
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()

        @MainActor func node(_ id: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == id { return node }
                pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let read = "dashboard.agents.turns.read"
        let link = AgentsLink.of(model)
        try await a35Until("the verified agent") {
            guard node(read)?.isAccessibilityEnabled?() == true,
                  let agent = AgentsData.agent(source.chat, in: model.state),
                  let target = AgentsTurnsTarget(agent, in: model, link: link) else { return false }
            return target.request(agent, in: model, link: link) != nil
        }
        try #require(node(read)?.accessibilityPerformPress?() == true)
        try await a35Until("the preview action") { node("agent.turns.preview") != nil }
        #expect(source.reports.value == 1 && source.requests.value.isEmpty && source.calls.value == 0)
        try await test(source, app, model, node)
    }
}

@MainActor @Test func a3830_readsOnlyTheSelectedRecordedTurnAndDoesNotChangeTheLiveChat() async throws {
    try await a3830Scene { source, app, model, node in
        let prefix = "agent.turns.preview"
        let shown = app.chat.shown, selection = app.work.selected, subscriptions = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        try #require(node(prefix)?.accessibilityPerformPress?() == true)
        try await a35Until("recorded prompt, response and failure") {
            node(prefix + ".prompt") != nil && node(prefix + ".response") != nil && node(prefix + ".failure") != nil
        }
        let target = try #require(source.requests.value.first)
        #expect(target.chatID == source.chat && target.workspaceID == source.workspace)
        #expect(target.chatCreatedMs == source.end - 100_000_000 && target.usageMs == source.end - 60_000)
        #expect(target.turnID == "latest" && target.outcome == .failed)
        try #require(node(prefix)?.accessibilityPerformPress?() == true)
        try await a35Until("hidden preview") { node(prefix + ".prompt") == nil }
        try #require(node("agent.turns.previous")?.accessibilityPerformPress?() == true)
        try await a35Until("the older turn is selected") {
            node("agent.turns.previous")?.isAccessibilityEnabled?() == false && node(prefix)?.isAccessibilityEnabled?() == true
        }
        #expect(source.requests.value.count == 1)
        try #require(node(prefix)?.accessibilityPerformPress?() == true)
        try await a35Until("the older failure") { node(prefix + ".failure") != nil }
        #expect(source.requests.value.last?.turnID == "first")
        #expect(app.chat.shown == shown && app.work.selected == selection)
        #expect(app.chat.followedChats == subscriptions && Set(app.chat.slots.keys) == panes)
        AgentsLink.of(model).pin(source.chat)
        try await a35Until("changed selection retires all preview text") { node(prefix) == nil }
        #expect(node(prefix + ".prompt") == nil && node(prefix + ".response") == nil && node(prefix + ".failure") == nil)
        #expect(source.reports.value == 1 && source.calls.value == 0 && source.requests.value.count == 2)
    }
}

@MainActor @Test func a3830_refreshBeforeDispatchRetiresEvenAnIdenticalRecordedTurn() async throws {
    try await a3830Scene { source, _, _, node in
        let prefix = "agent.turns.preview"
        try #require(node(prefix)?.accessibilityPerformPress?() == true)
        try #require(node("dashboard.agents.turns.read")?.accessibilityPerformPress?() == true)
        try await a35Until("a fresh report") { source.reports.value == 2 && node(prefix) != nil }
        #expect(source.requests.value.isEmpty && source.calls.value == 0)
        #expect(node(prefix + ".prompt") == nil)
    }
}
