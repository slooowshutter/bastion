import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3792Dialer: TransportDialer {
    let host = A35Host()
    let welcome = UInt64(Date().addingTimeInterval(600).timeIntervalSince1970 * 1000)
    let id = BastionID.make()
    let workspace = BastionID.make()

    var snapshot: BNHostSnapshot {
        let project = BastionID.make()
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Scores"; $0.createdMs = welcome - 100_000
            }]
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.name = "Standings"
                $0.state = .ready; $0.createdMs = welcome - 90_000
            }]
            state.chats = [.with {
                $0.workspaceID = workspace; $0.chatID = id; $0.agent = "claude"; $0.state = .running
                $0.title = "Check standings"; $0.createdMs = welcome - 60_000
            }]
        }
    }

    func dial() async throws -> any Transport {
        Wire(source: self, link: await host.accept())
    }

    private struct Wire: Transport {
        let source: A3792Dialer
        let link: Int
        func send(_ frame: Data) async throws { try await source.host.received(link, frame) }
        func close() async { await source.host.cut(link) }
        func receive() async throws -> Data? {
            guard let frame = await source.host.next(link) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = 2
                message.welcome.hostID = "clock-host"
                message.welcome.hostTimeMs = source.welcome
            case .resumeReset(let reset):
                guard case .host = reset.state else { return frame }
                message.resumeReset.epoch = 1
                message.resumeReset.host.snapshot = source.snapshot
            default: return frame
            }
            return try FrameCodec.encode(message)
        }
    }

    func event(_ seq: UInt64, _ time: UInt64, _ status: BNToolStatus? = nil) -> BNAgentEvent {
        var event = BNAgentEvent()
        event.seq = seq
        event.tsMs = time
        event.turnID = "turn"
        if let status {
            event.itemID = "read"
            event.itemCompleted.item = .with {
                $0.itemID = "read"; $0.kind = .toolCall; $0.name = "Read"
                $0.toolKind = .read; $0.status = status; $0.title = "Standings.swift"
            }
        } else {
            event.turnStarted = .init()
        }
        return event
    }
}

@MainActor private func a3792Node(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "dashboard.agents." + id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3792_aLivePaneUsesItsOwnHostsVerifiedClockAndDoesNotSubscribeAgain() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }

    try await withFixApp { app, dock in
        let wire = A3792Dialer()
        app.dialer = { _ in wire }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "lab"
        record.name = "Clock Mac"
        record.firstHostID = "clock-host"
        try await app.addHost(record)
        try await a35Until("the timed chat") { app.hosts["lab"]?.work.chats.first?.chatID == wire.id }
        let chat = try #require(app.hosts["lab"]?.work.chats.first)
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 3000))
        dock.controller.openDashboard(page: .agents)
        model.refresh()
        let agent = try #require(AgentsData.agent(wire.id, in: model.state))
        DashboardController.openChat(agent, in: dock.controller)
        let dockView = dock.controller.dock
        try await a35Until("the chat subscription") { await wire.host.subscribed.contains("session:" + wire.id) }
        let group = try #require(dockView.model.group(holding: DockChatHost.panelID(agent.id)))
        dockView.change { $0.move(DashboardController.panelID, to: group.id, edge: .bottom) }
        dock.controller.openDashboard(page: .agents)
        let link = AgentsLink.of(model)
        link.pin(agent.id)
        await wire.host.resetSession(chat)
        await wire.host.sendSession(wire.event(1, wire.welcome - 20_000), of: wire.id)
        await wire.host.sendSession(wire.event(2, wire.welcome - 10_000, .running), of: wire.id)
        try await a35Until("the exact held pane") { app.chat.slots[wire.id]?.model?.state.lastSeq == 2 }
        model.refresh()
        let view = board.view
        try await a923Until("the pinned running tool") {
            guard a3792Node("tool.0", in: view) != nil, let source = link.toolSource(agent) else { return false }
            return AgentsToolClock(source, in: model) != nil
        }
        let source = try #require(link.toolSource(agent))
        let clock = try #require(AgentsToolClock(source, in: model))
        let watches = await wire.host.subscribed
        let reading = try #require(await clock.read(in: model))
        #expect(reading.time >= wire.welcome)
        #expect(await clock.read(in: model, generation: reading.generation + 1) == nil)
        try #require(a3792Node("tool.0", in: view)?.accessibilityPerformPress?() == true)
        try await a923Until("the elapsed time on the running row") {
            a3792Node("call.0", in: view)?.accessibilityLabel?()?.contains("running · ") == true
        }
        #expect(await wire.host.subscribed == watches)
        app.hosts["lab"]?.welcomeHostID = "other"
        #expect(await clock.read(in: model) == nil)
        app.hosts["lab"]?.welcomeHostID = "clock-host"
        await wire.host.sendSession(wire.event(3, wire.welcome, .completed), of: wire.id)
        try await a35Until("the stored terminal event") { app.chat.slots[wire.id]?.model?.state.lastSeq == 3 }
        #expect(await clock.read(in: model) == nil)
        let latest = try #require(link.toolSource(agent))
        let finished = try #require(latest.calls(of: .read, model: model).first)
        #expect(finished.historyStatus(atHostMs: reading.time) == "done · 10s")
        link.pin("another-chat")
        #expect(AgentsToolClock(latest, in: model) == nil)
    }
}

@MainActor @Test func a3792_pendingUnverifiedAndAppFreeCallsDoNotInventElapsedTime() throws {
    let wire = A3792Dialer()
    var state = ChatState()
    state.chat.state = .running
    ChatStore.apply(&state, wire.event(1, 100))
    ChatStore.apply(&state, wire.event(2, 200, .pending))
    func row() throws -> LoadedToolCall {
        let calls = LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
        return try #require(calls.first)
    }
    #expect(try row().historyStatus(atHostMs: 2000) == "pending")
    ChatStore.apply(&state, wire.event(3, 500, .running))
    let running = try row()
    #expect(running.historyStatus(atHostMs: nil) == "running")
    #expect(running.historyStatus(atHostMs: 499) == "running")
    #expect(running.historyStatus(atHostMs: 2500) == "running · 2s")
    ChatStore.apply(&state, wire.event(4, 3000))
    #expect(try row().historyStatus(atHostMs: 5000) == "running")
    let (dock, board) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    let link = AgentsLink.of(board.model)
    link.chat = dock.chat
    let agent = try #require(AgentsData.agent("c-ask", in: board.model.state))
    let source = try #require(link.toolSource(agent))
    #expect(AgentsToolClock(source, in: board.model) == nil)
}
