import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3768Host: Sendable {
    enum Reply { case turns, refused, unsupported, cut, empty }
    let reply = Shared<Reply>(.turns)
    let queries = Shared<[BNUsageQuery]>([])
    let end: UInt64 = 1_800_000_000_000
    let workspace = BastionID.make()
    let chat = BastionID.make()

    var snapshot: BNHostSnapshot {
        let project = BastionID.make()
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Scores"; $0.createdMs = end - 120_000_000
            }]
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.name = "Match board"
                $0.state = .ready; $0.createdMs = end - 110_000_000
            }]
            state.chats = [.with {
                $0.workspaceID = workspace; $0.chatID = chat; $0.agent = "claude"
                $0.title = "Check standings"; $0.createdMs = end - 100_000_000
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .usageQuery(let query) = command.body else { return nil }
        guard query.groupBy.contains(.turnStatus) else { return .usageReport(.init()) }
        queries.change { $0.append(query) }
        switch reply.value {
        case .unsupported: return a35Error(.invalidArgument, "Private details")
        case .refused: return a35Error(.failedPrecondition, "Private details")
        case .cut: return .usageReport(.with { $0.cut = true })
        case .empty: return .usageReport(.init())
        case .turns:
            var recent = BNUsageRow()
            recent.chatID = chat
            recent.turnID = "latest"
            recent.keys = [workspace, chat + "/latest", "completed", "reported", "reported"]
            recent.turns = 1
            recent.tsMs = end - 60_000
            recent.durationMs = 1_200_000
            recent.costReportedUsd = 0.25
            var older = recent
            older.turnID = "first"
            older.keys = [workspace, chat + "/first", "interrupted", "missing", "missing"]
            older.tsMs = end - 7_200_000
            older.durationMs = 0
            older.costReportedUsd = 0
            return .usageReport(.with { $0.rows = [older, recent] })
        }
    }
}

@MainActor private struct A3768Scene {
    let source: A3768Host
    let app: AppModel
    let board: DashboardController
    var model: DashboardModel { board.model }
    var link: AgentsLink { AgentsLink.of(model) }
    var agent: DashboardAgent? { AgentsData.agent(source.chat, in: model.state) }
    var control: AnyObject? { node("dashboard.agents.turns.read") }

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

    func label(_ id: String) -> String {
        guard let node = node(id) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }

    func press() async throws {
        try await a923Until("active recorded turns") {
            guard control?.isAccessibilityEnabled?() == true, let agent,
                  let target = AgentsTurnsTarget(agent, in: model, link: link) else { return false }
            return target.request(agent, in: model, link: link) != nil
        }
        try #require(control?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func a3768Scene(wide: Bool = false, _ run: @MainActor (A3768Scene) async throws -> Void) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let source = A3768Host()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live chat") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        model.timeZone = .gmt
        dock.controller.window?.setContentSize(NSSize(width: wide ? 1512 : 1120, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: wide)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let scene = A3768Scene(source: source, app: app, board: board)
        try await a923Until("a verified agent in the monitor") { scene.control != nil }
        #expect(source.queries.value.isEmpty)
        try await run(scene)
    }
}

@MainActor @Test(arguments: [true, false])
func a3768_pressReadsOnlyTodaysTurnsAndChangingAgentsOrDayRetiresTheReport(_ wide: Bool) async throws {
    try await a3768Scene(wide: wide) { scene in
        let host = scene.source
        let model = scene.model
        try await scene.press()
        try await a923Until("today’s reported turn") { scene.label("agent.turns.detail").contains("$0.25 USD") }
        let query = try #require(host.queries.value.first)
        #expect(host.queries.value.count == 1)
        #expect(query.toMs == host.end)
        #expect(query.fromMs == DashboardUsage.startOfDay(model.clock(), timeZone: model.timeZone))
        #expect(query.filter.map(\.values) == [[host.workspace], [host.chat]])
        let view = scene.board.view
        #expect((view.bounds.width >= DashboardAgentsMetrics.sideFrom) == wide)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3768-\(wide ? "wide" : "narrow").png")
        try #require(scene.node("agent.turns.previous")?.accessibilityPerformPress?() == true)
        try await a923Until("a turn missing usage facts") {
            let text = scene.label("agent.turns.detail")
            return text.contains("Interrupted") && text.contains("Cost unavailable") && text.contains("Duration unavailable")
        }
        let agent = try #require(scene.agent)
        let target = try #require(AgentsTurnsTarget(agent, in: model, link: scene.link))
        scene.link.focus(agent.project?.id)
        try await a923Until("a fresh filtered detail") { scene.node("agent.turns.total") == nil && scene.control != nil }
        #expect(target.request(agent, in: model, link: scene.link) == nil)
        #expect(host.queries.value.count == 1)
        host.reply.value = .empty
        try await scene.press()
        try await a923Until("empty recorded history") { scene.node("agent.turns.empty") != nil }
        let next = model.clock().addingTimeInterval(86_400)
        model.clock = { next }
        model.refresh()
        try await a923Until("no report on another day") { scene.node("agent.turns.total") == nil && scene.control != nil }
        #expect(host.queries.value.count == 2)
    }
}

@MainActor @Test func a3768_refusalIncompleteUnsupportedAndReentryRequireAnExplicitRetry() async throws {
    try await a3768Scene { scene in
        let host = scene.source
        for (index, reply) in [A3768Host.Reply.unsupported, .refused, .cut].enumerated() {
            host.reply.value = reply
            try await scene.press()
            try await a923Until("a visible safe failure") {
                host.queries.value.count == index + 1 && scene.node("dashboard.agents.turns.failure") != nil
            }
            let failure = scene.label("dashboard.agents.turns.failure")
            #expect(failure.contains(index == 0 ? "does not support" : "complete turn report"))
            #expect(!failure.contains("Private") && scene.node("agent.turns.total") == nil)
        }
        host.reply.value = .turns
        try await scene.press()
        try await a923Until("a successful retry") { scene.node("agent.turns.detail") != nil }
        scene.model.cameForward()
        try await a923Until("re-entry") { scene.node("agent.turns.detail") == nil && scene.control != nil }
        #expect(host.queries.value.count == 4)
    }
}

@MainActor @Test func a3768_aReplacedChatPairingOrReselectionDoesNotReceiveThePreviousClick() async throws {
    try await a3768Scene { scene in
        let agent = try #require(scene.agent)
        let target = try #require(AgentsTurnsTarget(agent, in: scene.model, link: scene.link))
        @MainActor func current() -> Bool { target.request(agent, in: scene.model, link: scene.link) != nil }
        try await a923Until("the exact visible agent") { current() }
        let id = agent.hostID
        let host = try #require(scene.app.hosts[id])
        scene.app.hosts[id]?.welcomeHostID = "different"
        #expect(!current())
        scene.app.hosts[id] = host
        scene.app.hosts[id]?.work.chats[0].createdMs += 1
        #expect(!current())
        scene.app.hosts[id] = host
        scene.app.hosts[id]?.work.workspaces[0].createdMs += 1
        #expect(!current())
        scene.app.hosts[id] = host
        scene.app.hosts[id]?.work.projects[0].createdMs += 1
        #expect(!current())
        scene.app.hosts[id] = host
        scene.link.pin(agent.id)
        #expect(!current())
        #expect(scene.source.queries.value.isEmpty)
    }
}

@MainActor @Test func a3768_uncoverRestoresTheButtonButRepairingRetiresTheReport() async throws {
    try await a3768Scene { scene in
        let content = try #require(scene.board.view.window?.contentView)
        let cover = try #require(scene.link.accessCover)
        let overlay = NSView(frame: content.bounds)
        content.addSubview(overlay)
        defer { overlay.removeFromSuperview() }
        cover.look()
        try await a923Until("a covered agent") { cover.covered && scene.control == nil }
        overlay.removeFromSuperview()
        cover.look()
        try await a923Until("the action after uncovering") { !cover.covered && scene.control != nil }
        #expect(scene.source.queries.value.isEmpty)
        try await scene.press()
        try await a923Until("a displayed report") { scene.node("agent.turns.detail") != nil }
        let id = try #require(scene.agent?.hostID)
        let host = try #require(scene.app.hosts[id])
        scene.app.hosts[id]?.welcomeHostID = "another-host"
        scene.app.work.objectWillChange.send()
        scene.app.hosts[id] = host
        scene.app.work.objectWillChange.send()
        try await a923Until("a new visit even across immediate restoration") {
            scene.control != nil && scene.node("agent.turns.detail") == nil
        }
        #expect(scene.source.queries.value.count == 1)
    }
}
