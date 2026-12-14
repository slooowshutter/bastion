import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3819Source: Sendable {
    enum Reply { case calls, empty, unsupported }
    let reply = Shared<Reply>(.calls)
    let queries = Shared<[BNUsageQuery]>([])
    let end: UInt64 = 1_800_000_000_000
    let workspace = BastionID.make()
    let chat = BastionID.make()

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

    var calls: [BNUsageQuery] { queries.value.filter { $0.groupBy.contains(.toolItem) } }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .usageQuery(let query) = command.body else { return nil }
        guard query.groupBy.contains(.turnStatus) || query.groupBy.contains(.toolItem) else { return .usageReport(.init()) }
        queries.change { $0.append(query) }
        if query.groupBy.contains(.turnStatus) {
            func turn(_ name: String, _ ago: UInt64) -> BNUsageRow {
                .with {
                    $0.chatID = chat; $0.turnID = name; $0.turns = 1; $0.tsMs = end - ago
                    $0.keys = [workspace, chat + "/" + name, "completed", "missing", "missing"]
                }
            }
            return .usageReport(.with { $0.rows = [turn("latest", 60_000), turn("first", 120_000)] })
        }
        switch reply.value {
        case .calls:
            let row = BNUsageRow.with {
                $0.chatID = chat; $0.turnID = "latest"; $0.calls = 1; $0.tsMs = end - 60_000
                $0.keys = [workspace, chat, "latest", "call-read", "Read", "completed", "allow_once", "reported"]
                $0.durationMs = 375
            }
            return .usageReport(.with { $0.rows = [row] })
        case .empty: return .usageReport(.init())
        case .unsupported: return a35Error(.invalidArgument, "Private error")
        }
    }
}

@MainActor private struct A3819Scene {
    let source: A3819Source
    let app: AppModel
    let board: DashboardController
    let check = "dashboard.agents.turns.read"
    let calls = "agent.turns.calls"
    var model: DashboardModel { board.model }
    var link: AgentsLink { AgentsLink.of(model) }

    func node(_ id: String) -> AnyObject? {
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

    func text(_ id: String) -> String {
        guard let node = node(id) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }

    func press(_ id: String) throws {
        let button = try #require(node(id))
        try #require(button.accessibilityPerformPress?() == true)
    }

    func waitForAction() async throws {
        try await a35Until("the visible recorded turns action") {
            guard node(check)?.isAccessibilityEnabled?() == true,
                  let agent = AgentsData.agent(source.chat, in: model.state),
                  let target = AgentsTurnsTarget(agent, in: model, link: link) else { return false }
            return target.request(agent, in: model, link: link) != nil
        }
    }
}

@MainActor private func a3819Scene(_ run: @MainActor (A3819Scene) async throws -> Void) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let source = A3819Source()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the calendar chat") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let scene = A3819Scene(source: source, app: app, board: board)
        scene.model.registeredApp = { [weak app] in app }
        scene.model.clock = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        scene.model.timeZone = .gmt
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: true)
        scene.model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        try await scene.waitForAction()
        #expect(source.queries.value.isEmpty)
        try scene.press(scene.check)
        try await a35Until("an explicit call action") { scene.node(scene.calls) != nil }
        #expect(source.queries.value.count == 1 && source.calls.isEmpty)
        try await run(scene)
    }
}

@MainActor @Test func a3819_clickReadsOneTurnOnlyAndLeavesMissingAndRefusedDistinct() async throws {
    try await a3819Scene { scene in
        let host = scene.source, action = scene.calls
        try scene.press(action)
        try await a35Until("the recorded call details") { scene.text(action + ".detail").contains("Read") }
        let text = scene.text(action + ".detail")
        #expect(text.contains("Completed") && text.contains("Allowed once") && text.contains("375 ms"))
        let query = try #require(host.calls.first)
        #expect(query.filter.map(\.values) == [[host.workspace], [host.chat], ["latest"]])
        #expect(query.fromMs == host.queries.value.first?.fromMs && query.toMs == host.end - 60_000 + 1)
        try scene.press("agent.turns.previous")
        try await a35Until("the older turn has no inherited calls") {
            scene.node(action + ".detail") == nil && scene.node(action)?.accessibilityLabel?() == "Show tool calls"
        }
        #expect(host.calls.count == 1)
        host.reply.value = .empty
        try scene.press(action)
        try await a35Until("explicitly empty") { scene.node(action + ".empty") != nil }
        #expect(host.calls.last?.filter.last?.values == ["first"])
        try scene.press(action)
        try await a35Until("hidden calls") { scene.node(action + ".empty") == nil }
        host.reply.value = .unsupported
        try scene.press(action)
        try await a35Until("older host advice") { scene.text(action + ".unavailable").contains("Update") }
        #expect(!scene.text(action + ".unavailable").contains("Private"))
        #expect(host.calls.count == 3 && host.queries.value.count == 4)
    }
}

@MainActor @Test(arguments: ["refresh", "selection", "pairing", "date"])
func a3819_aReplacedReportCannotRunAnAlreadyQueuedClick(_ change: String) async throws {
    try await a3819Scene { scene in
        let source = scene.source
        try scene.press(scene.calls)
        // The inspection's asynchronous dispatch has not yet had a turn.
        switch change {
        case "refresh":
            try scene.press(scene.check)
            try await a35Until("a new visit even for identical usage") {
                source.queries.value.count == 2 && scene.node(scene.calls)?.accessibilityLabel?() == "Show tool calls"
            }
        case "selection":
            scene.link.pin(source.chat)
        case "pairing":
            scene.app.hosts["rec-box"]?.welcomeHostID = "another-host"
            scene.app.work.objectWillChange.send()
        default:
            let tomorrow = scene.model.clock().addingTimeInterval(86_400)
            scene.model.clock = { tomorrow }
            scene.model.refresh()
        }
        if change != "refresh" {
            try await a35Until("old report retired") { scene.node(scene.calls) == nil }
        }
        #expect(source.calls.isEmpty)
        #expect(scene.node(scene.calls + ".detail") == nil)
    }
}
