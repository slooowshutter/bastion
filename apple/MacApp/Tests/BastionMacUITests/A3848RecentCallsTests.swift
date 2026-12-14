import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3848Host: Sendable {
    enum Reply: Sendable { case calls, empty, refused }
    let reply = Shared(Reply.calls)
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)
    let reads = Shared<[BNReadRecentTools]>([])
    let chat = BastionID.make()
    let workspace = BastionID.make()
    let created: UInt64 = 1_798_000_000_000

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Schedule"; $0.createdMs = created - 10_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Calendar"
                $0.state = .ready; $0.createdMs = created - 5_000
            }]
            state.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "View dates"; $0.createdMs = created; $0.lastSeq = 11
            }]
        }
    }

    private func tool(_ number: UInt64, id: String, status: BNToolStatus) -> BNAgentEvent {
        .with {
            $0.seq = number; $0.itemID = id; $0.turnID = "day"; $0.tsMs = created + number * 100
            $0.itemCompleted.item = .with {
                $0.itemID = id; $0.kind = .toolCall; $0.toolKind = .read; $0.status = status
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .readRecentTools(let request) = command.body else { return nil }
        reads.change { $0.append(request) }
        if let change = beforeReply.value {
            beforeReply.value = nil
            DispatchQueue.main.async { change() }
        }
        switch reply.value {
        case .refused: return a35Error(.failedPrecondition, "Private diagnostic")
        case .empty: return .recentTools(.with { $0.target = request; $0.firstSeq = 1 })
        case .calls:
            var older = tool(4, id: "older", status: .failed)
            older.itemCompleted.item.inputCut = true
            older.itemCompleted.item.outputCut = true
            var start = tool(5, id: "new", status: .running)
            start.itemCompleted.item.inputJson = #"{"password":"placeholder"}"#
            var end = tool(9, id: "new", status: .completed)
            end.itemCompleted.item.output = "Monday"
            return .recentTools(.with {
                $0.target = request; $0.firstSeq = 3
                $0.events = [older, start, end, tool(10, id: "open", status: .running)]
            })
        }
    }
}

@MainActor private struct A3848Scene {
    let source: A3848Host
    let app: AppModel
    let board: DashboardController
    var link: AgentsLink { AgentsLink.of(board.model) }
    var control: AnyObject? { node("dashboard.agents.recent.check") }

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
        guard let item = node(id) else { return "" }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?() ?? ""
    }

    func ready() -> Bool {
        guard control?.isAccessibilityEnabled?() == true,
              let agent = AgentsData.agent(source.chat, in: board.model.state),
              let target = AgentsRecentTarget(agent, in: board.model, link: link) else { return false }
        return target.current(agent, in: board.model, link: link) != nil
    }
}

@MainActor private func a3848Scene(_ test: @MainActor (A3848Scene) async throws -> Void) async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let source = A3848Host()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live calendar") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: true)
        board.model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let scene = A3848Scene(source: source, app: app, board: board)
        try await a35Until("a verified agent without a held chat") { scene.ready() }
        #expect(source.reads.value.isEmpty)
        try await test(scene)
    }
}

@MainActor @Test func a3848_onlyExplicitReadShowsFinishedMaskedCallsAndBackDoesNotWatch() async throws {
    try await a3848Scene { scene in
        let host = scene.source, chat = scene.app.chat
        let shown = chat.shown, subscriptions = chat.followedChats, slots = Set(chat.slots.keys)
        let calls = "dashboard.agents.calls."
        try #require(scene.control?.accessibilityPerformPress?() == true)
        try await a35Until("recorded step strip") {
            scene.node("agent.steps.timeline") != nil && scene.label(calls + "output") == "Monday"
        }
        let query = try #require(host.reads.value.first)
        #expect(query.chatID == host.chat && query.workspaceID == host.workspace)
        #expect(query.chatCreatedMs == host.created && query.throughSeq == 11)
        #expect(scene.label(calls + "input") == "Sensitive content hidden.")
        #expect(scene.node("dashboard.agents.recent.earlier") != nil)
        #expect(scene.node("dashboard.agents.call.2") == nil)
        #expect(scene.label("dashboard.agents.call.0").contains("400 ms"))
        let first = try #require(scene.node("dashboard.agents.call.0")?.accessibilityFrame?())
        let second = try #require(scene.node("dashboard.agents.call.1")?.accessibilityFrame?())
        let input = try #require(scene.node(calls + "input")?.accessibilityFrame?())
        #expect(first.height > 0 && first.height == second.height && !first.intersects(second))
        #expect(abs(second.midY - input.midY) >= DashboardAgentsMetrics.toolTile)
        let view = scene.board.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3848-recorded.png")
        try #require(scene.node("dashboard.agents.call.1")?.accessibilityPerformPress?() == true)
        try await a35Until("only safe placeholders for cut data") {
            scene.label(calls + "input") == "Input was cut by the host." && scene.label(calls + "output") == "Output was cut by the host."
        }
        let back = try #require(scene.node(calls + "back"))
        #expect(back.accessibilityLabel?() == "Back to tools")
        try #require(back.accessibilityPerformPress?() == true)
        try await a35Until("snapshot dismissed") { scene.ready() && scene.node(calls + "output") == nil }
        #expect(host.reads.value.count == 1)
        #expect(chat.shown == shown && chat.followedChats == subscriptions && Set(chat.slots.keys) == slots)
        #expect(chat.heldState(ofChat: host.chat, onHost: "rec-box") == nil)
    }
}

@MainActor @Test func a3848_refusalAndEmptyNeedFreshPressAndHostChangesRetireHistory() async throws {
    try await a3848Scene { scene in
        let host = scene.source
        host.reply.value = .refused
        try #require(scene.control?.accessibilityPerformPress?() == true)
        try await a35Until("safe failure") { scene.ready() && scene.node("dashboard.agents.recent.failure") != nil }
        #expect(scene.label("dashboard.agents.recent.failure") == "This Mac could not verify recent calls.")
        #expect(host.reads.value.count == 1)
        host.reply.value = .empty
        try #require(scene.control?.accessibilityPerformPress?() == true)
        try await a35Until("an empty page") { scene.node("dashboard.agents.recent.empty") != nil }
        #expect(scene.node("dashboard.agents.recent.earlier") == nil)
        let old = try #require(scene.app.hosts["rec-box"])
        scene.app.hosts["rec-box"]?.welcomeHostID = "replaced"
        scene.app.work.objectWillChange.send()
        scene.app.hosts["rec-box"] = old
        scene.app.work.objectWillChange.send()
        try await a35Until("a re-pairing cleared the snapshot") { scene.ready() && scene.node("dashboard.agents.recent.empty") == nil }
        #expect(host.reads.value.count == 2)
    }
}

@MainActor @Test func a3848_approvalDuringReadNeverStealsFocusAndAnOldCursorCannotSend() async throws {
    try await a3848Scene { scene in
        let model = scene.board.model
        let agent = try #require(AgentsData.agent(scene.source.chat, in: model.state))
        let target = try #require(AgentsRecentTarget(agent, in: model, link: scene.link))
        let old = try #require(scene.app.hosts[agent.hostID])
        scene.app.hosts[agent.hostID]?.work.chats[0].lastSeq += 1
        #expect(target.current(agent, in: model, link: scene.link) == nil)
        scene.app.hosts[agent.hostID] = old

        let window = try #require(scene.board.view.window)
        let text = NSTextView(frame: .zero)
        scene.board.view.addSubview(text)
        defer { text.removeFromSuperview() }
        try #require(window.makeFirstResponder(text))
        let app = scene.app
        scene.source.beforeReply.value = { [weak app] in
            app?.hosts[agent.hostID]?.work.chats[0].pendingApprovals = 1
            app?.work.objectWillChange.send()
        }
        try #require(scene.control?.accessibilityPerformPress?() == true)
        try await a35Until("a pending request takes precedence") {
            app.hosts[agent.hostID]?.work.chats.first?.pendingApprovals == 1 && scene.control == nil
        }
        #expect(target.current(agent, in: model, link: scene.link) == nil)
        #expect(scene.node("dashboard.agents.calls.input") == nil && window.firstResponder === text)
        app.hosts[agent.hostID] = old
        app.work.objectWillChange.send()
        try await a35Until("return without stale history") { scene.ready() }
        #expect(scene.source.reads.value.count == 1 && scene.node("dashboard.agents.calls.input") == nil)
    }
}
