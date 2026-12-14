import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

/// A real background watch through the chat controller and the in-memory host.
/// No sample chat or pane supplies this question.
@MainActor final class A3725Scene {
    let dock: FixtureDock
    let dashboard: DashboardController
    let wire: A929Host
    var hosts: [WorkHost] = []
    var readers: [Task<Void, Never>] = []
    var hostID: String { hosts[0].chip.id }
    var record: BNChat { hosts[0].work.chats[0] }
    var chat: ChatController { dock.chat }
    var model: DashboardModel { dashboard.model }
    var link: AgentsLink { AgentsLink.of(model) }
    var agent: DashboardAgent {
        get throws { try #require(AgentsData.agent("c-ask", in: model.state)) }
    }

    init(_ wire: A929Host) throws {
        self.wire = wire
        let box = A959States()
        (dock, dashboard) = try a959Window(box) { chips, _ in chips.map { WorkHost(chip: $0, work: WorkState()) } }
        hosts = a959Hosts(try Fixture.shellModel().hosts, A959States())
        hosts[0].work.chats = hosts[0].work.chats.filter { $0.chatID == "c-ask" }
        hosts[0].work.chats[0].lastSeq = 1
        hosts[0].work.chats[0].nativeSessionID = "caf\u{e9}"
        hosts[1].work.chats = []
        dock.work.hosts = { [weak self] in self?.hosts ?? [] }
        chat.hosts = { [weak self] in self?.hosts ?? [] }
        chat.connection = { [weak self] id in self?.hostID == id ? self?.wire.connection : nil }
        read(wire, on: hostID)
        dock.refresh()
        dock.dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        model.page = .agents
        model.refresh()
        link.pin("c-ask")
        dock.root.layoutSubtreeIfNeeded()
    }

    func read(_ wire: A929Host, on host: String) {
        let connection = wire.connection
        readers.append(Task { [weak self] in
            for await event in connection.chatEvents { self?.chat.receive(event, from: host) }
        })
    }

    func start() async throws {
        try await a923Until("background session watch") { await self.wire.host.subscribed.contains("session:c-ask") }
        await wire.host.resetSession(record)
        try await send(a959Request("ask", options: [.allowOnce, .deny]), seq: 1)
        #expect(chat.sampleState("c-ask") == nil && chat.slots["c-ask"] == nil)
        let expected = AgentsLink.shown(try agent)
        #expect(chat.followedChats == [expected])
        try await a923Until("live Agents page") {
            self.dock.root.layoutSubtreeIfNeeded()
            guard let agent = try? self.agent, let target = AgentsAccessTarget(agent, in: self.model, link: self.link) else { return false }
            return target.current(in: self.model, link: self.link) === self.wire.connection
        }
    }

    func send(_ question: BNApprovalRequested?, seq: UInt64) async throws {
        let event = BNAgentEvent.with {
            $0.seq = seq
            $0.itemID = "item-\(question?.requestID ?? "ask")"
            if let question { $0.body = .approvalRequested(question) }
            else { $0.body = .approvalResolved(.with { $0.requestID = "ask"; $0.outcome = .expired }) }
        }
        await wire.host.sendSession(event, of: "c-ask")
        try await a923Until("session sequence \(seq)") {
            self.chat.heldState(ofChat: "c-ask", onHost: self.hostID)?.lastSeq == seq
                && !self.chat.isBehind(ofChat: "c-ask", onHost: self.hostID)
        }
    }

    func current() throws -> AgentsRequest {
        let detail = link.detail(of: try agent, timeZone: .gmt, locale: .current)
        #expect(!detail.known && detail.steps.isEmpty && detail.tools.isEmpty)
        return try #require(detail.request)
    }

    func control(_ id: String) -> AnyObject? {
        dock.root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [dashboard.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "\(AgentsID.monitor).\(id)" { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
}

@MainActor func a3725Scene(_ test: @MainActor (A3725Scene) async throws -> Void) async throws {
    let wire = try await A929Host()
    do {
        let scene = try A3725Scene(wire)
        defer { scene.readers.forEach { $0.cancel() } }
        try await scene.start()
        try await test(scene)
    } catch {
        await wire.stop()
        throw error
    }
    await wire.stop()
}

@MainActor @Test func a3725_existingFollowShowsItsApprovalWithoutAnotherReadOrPane() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await a3725Scene { scene in
        let agent = try scene.agent
        try await a923Until("the live followed request armed") { scene.control("allowOnce")?.isAccessibilityEnabled?() == true }
        let request = try scene.current()
        let button = try #require(request.buttons.first { $0.allows })
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        #expect(request.box == "swift test")
        #expect(scene.control("waitingHost") != nil)
        try #require(scene.control("allowOnce")?.accessibilityPerformPress?() == true)
        #expect(!scene.link.answer(button, request: request, of: agent, generation: generation))
        try await a923Until("owner answer") { await scene.wire.requests() == ["ask"] }
        let sent = await scene.wire.host.commands
        #expect(sent.count == 1)
        #expect(sent.first?.answerApproval == BNAnswerApproval.with { $0.chatID = "c-ask"; $0.requestID = "ask"; $0.decision = .allowOnce })
        #expect(await scene.wire.host.subscribed.filter { $0 == "session:c-ask" }.count == 1)
        // Snapshotter changes the view's origin. Do this only after checking dispatch.
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3725-follow.png")
        try await scene.send(nil, seq: 2)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        #expect(scene.link.detail(of: agent, timeZone: .gmt, locale: .current).request == nil)
        #expect(!scene.link.answer(button, request: request, of: agent, generation: generation))
    }
}

@MainActor @Test func a3725_coverChangedInputReplayAndQueueChangesInvalidateConsent() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        let first = try scene.current()
        let allow = try #require(first.buttons.first { $0.allows })
        let link = scene.link
        try await a923Until("approval armed") { link.isArmed(first, of: agent) }
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        #expect(!link.answer(allow, request: first, of: agent, generation: generation))
        cover.removeFromSuperview()
        link.accessCover?.look()
        var replacement = a959Request("ask", options: [.allowOnce, .deny])
        replacement.inputJson = #"{"command":"swift test\nswift build"}"#
        try await scene.send(replacement, seq: 2)
        let second = try scene.current()
        #expect(second.box == "swift test\nswift build")
        #expect(!link.answer(allow, request: first, of: agent, generation: generation))
        scene.chat.noteCatchingUp(agent.id, true, from: agent.hostID)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        scene.chat.noteCatchingUp(agent.id, false, from: agent.hostID)
        let fresh = try scene.current()
        #expect(fresh != second)
        try await a923Until("fresh approval armed") { link.isArmed(fresh, of: agent) }
        #expect(!link.answer(allow, request: second, of: agent, generation: generation))
        #expect(link.answer(allow, request: fresh, of: agent, generation: generation))
        // The user switched agents before the main actor could yield to the queued call.
        link.pin(agent.id)
        try await a923Until("old send withdrawn") { !link.isSending("ask", of: agent) }
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test func a3725_unsupportedTruncatedAndPartFiveChoicesRespectTheChatCard() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny], cut: true), seq: 2)
        let cut = try scene.current()
        #expect(cut.buttons.first(where: { $0.allows })?.enabled == false)
        let source = try #require(cut.follow?.source)
        #expect(source.enqueue(.decision(.allowOnce), generation: generation, for: agent, in: scene.chat) { true } == nil)
        #expect(source.enqueue(.decision(.allowAlways), generation: generation, for: agent, in: scene.chat) { true } == nil)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny], choices: [
            ("same", "OK", .allowOnce), ("same", "No", .deny)
        ]), seq: 3)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny], choices: [
            ("yes", "OK", .allowOnce), ("no", "No", .deny)
        ]), seq: 4)
        let follow = try #require(AgentsFollow(agent, in: scene.chat))
        #expect(follow.enqueue(.choice(id: "yes", kind: .deny), generation: generation, for: agent, in: scene.chat) { true } == nil)
        let call = follow.enqueue(.choice(id: "no", kind: .deny), generation: generation, for: agent, in: scene.chat) { true }
        let task = try #require(call)
        try await task.value
        let sent = await scene.wire.host.commands
        #expect(sent.count == 1 && sent.first?.answerApproval.choiceID == "no" && sent.first?.answerApproval.decision == .deny)
    }
}

@MainActor @Test func a3725_theHostAndTheCardMustAgreeOnAnEngineQuestion() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let options: [BNApprovalOption] = [.allowOnce, .allowAlways, .deny]
        try await scene.send(a959Request("ask", server: "workspace", options: options), seq: 2)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        try await scene.send(nil, seq: 3)
        try await scene.send(a959Request("hub-ask", options: [.allowOnce, .deny]), seq: 4)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        try await scene.send(a959Request("hub-ask", server: "workspace", options: options), seq: 5)
        let question = try scene.current()
        #expect(question.server == "workspace")
        #expect(question.buttons.map(\.answer) == options.map(AgentsAnswer.decision))
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test func a3725_staleGenerationAndRelabeledSessionsCannotInheritConsent() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        let initial = try #require(AgentsFollow(agent, in: scene.chat))
        let stale = initial.enqueue(.decision(.deny), generation: generation - 1, for: agent, in: scene.chat) { true }
        let call = try #require(stale)
        await #expect(throws: ChatController.Unsent.self) { try await call.value }
        scene.hosts[0].work.workspaces[0].state = .moving
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        scene.hosts[0].work.workspaces[0].state = .ready
        scene.hosts[0].work.chats[0].nativeSessionID = "cafe\u{301}"
        var update = BNHostMessage()
        update.hostEvent.event = .chatUpserted(scene.record)
        scene.chat.receiveFollowed(update, from: agent.hostID)
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test func a3725_duplicateHostsPaneAdoptionAndDisconnectRetireTheOriginalRoute() async throws {
    try await a3725Scene { scene in
        let agent = try scene.agent
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        let first = try #require(AgentsFollow(agent, in: scene.chat))
        let other = try await A929Host()
        let peer = scene.hosts[1].chip.id
        do {
            scene.read(other, on: peer)
            scene.chat.connection = { [weak scene] id in id == peer ? other.connection : scene?.wire.connection }
            scene.hosts[1].work = scene.hosts[0].work
            scene.dock.refresh()
            try await a923Until("the other host watches the same id") { await other.host.subscribed.contains("session:c-ask") }
            await other.host.resetSession(scene.record)
            var event = BNAgentEvent()
            event.seq = 1
            event.body = .approvalRequested(a959Request("ask", options: [.allowOnce, .deny]))
            await other.host.sendSession(event, of: "c-ask")
            try await a923Until("the other host has the same request") {
                scene.chat.heldState(ofChat: agent.id, onHost: peer)?.approvals.count == 1
            }
            #expect(AgentsFollow(agent, in: scene.chat) == nil)
            #expect(first.enqueue(.decision(.deny), generation: generation, for: agent, in: scene.chat) { true } == nil)
            #expect(await other.requests().isEmpty)
            scene.hosts[1].work = WorkState()
            scene.chat.connection = { _ in nil }
            #expect(AgentsFollow(agent, in: scene.chat) == nil)
            scene.chat.connection = { [weak scene] _ in scene?.wire.connection }
            scene.dock.refresh()
        } catch {
            await other.stop()
            throw error
        }
        await other.stop()
        DashboardController.openChat(agent, in: scene.dock.dock.controller)
        scene.dock.refresh()
        try await a923Until("pane adopts the question") { scene.chat.slots[agent.id]?.model?.state.approvals.count == 1 }
        #expect(AgentsFollow(agent, in: scene.chat) == nil)
        #expect(first.enqueue(.decision(.deny), generation: generation, for: agent, in: scene.chat) { true } == nil)
        #expect(await scene.wire.requests().isEmpty)
    }
}
