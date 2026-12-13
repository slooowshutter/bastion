import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private final class AgentScene {
    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    let link: AgentsLink
    let host = HostChip(id: "rec-box", name: "Box", shortName: "box", colorHex: "")
    var work = WorkState()
    var held: ChatState?
    var agent = DashboardAgent(id: "lead", hostID: "rec-box", workspaceID: "app",
        project: AgentsProject(id: .init(hostID: "rec-box", projectID: "repo"), name: "Repo", machine: "Box"),
        name: "Lead", model: "Agent", task: "Build", status: .running)

    init(_ chat: ChatController) {
        link = AgentsLink(chat: chat)
        work.projects = [.with { $0.projectID = "repo" }]
        work.workspaces = [.with { $0.projectID = "repo"; $0.workspaceID = "app"; $0.state = .ready }]
        work.chats = [.with {
            $0.chatID = "lead"
            $0.workspaceID = "app"
            $0.state = .running
            $0.lastSeq = 10
            $0.account = "a"
            $0.agent = "claude"
            $0.queued = 2
        }]
        chat.hosts = { [weak self] in
            guard let self else { return [] }
            return [WorkHost(chip: self.host, work: self.work)]
        }
        chat.sampleState = { [weak self] _ in self?.held }
        model.page = .agents
        model.read = { [weak self] in DashboardState(leads: [self?.agent].compactMap { $0 }) }
        model.refresh()
        link.appeared()
    }

    func failStart() {
        work.chats[0].state = .exited
        var state = ChatState()
        state.chat = work.chats[0]
        state.queue = ["first", "next"].map { ChatQueuedPrompt(id: $0, blocks: [], cut: false, state: .accepted) }
        state.lastSeq = 11
        state.entries = [ChatEntry(id: "notice-11", turnID: "", tsMs: 1, body: .notice(.with {
            $0.level = .error
            $0.action = "retry"
        }))]
        held = state
        agent.status = .idle
        model.refresh()
    }

    var action: AgentsAction? { link.action(for: agent) }
}

@MainActor @Test func a3200_stopRequestsJustTheDisplayedTurnAndLeavesTheQueueAlone() async throws {
    let calls = AsyncStream<BNCommand>.makeStream()
    try await withFixApp(answer: { command in
        if case .checkedChatAction = command.body { calls.continuation.yield(command) }
        return nil
    }) { app, _ in
        let scene = AgentScene(app.chat)
        let connection = try #require(app.chat.connection("rec-box"))
        let generation = try #require(await connection.chatActionGeneration)
        let link = scene.link
        let action = try #require(scene.action)
        #expect(action.title == "Stop current turn")
        var stream = ChatState()
        stream.chat = scene.work.chats[0]
        stream.lastSeq = stream.chat.lastSeq + 5
        scene.held = stream
        #expect(scene.action == action, "A session still streaming the same turn can be stopped.")
        #expect(link.perform(action, generation: generation, in: scene.model))
        #expect(!link.perform(action, generation: generation, in: scene.model))
        try await a35Until("the host replied") { link.call(for: action)?.waiting == false }
        #expect(link.call(for: action)?.error == nil)
        #expect(!link.perform(action, generation: generation, in: scene.model))
        calls.continuation.finish()
        var received: [BNCheckedChatAction] = []
        for await command in calls.stream { received.append(command.checkedChatAction) }
        #expect(received.count == 1)
        let sent = try #require(received.first)
        #expect(sent.expected == scene.work.chats[0])
        #expect(sent.interrupt.chatID == "lead")
        #expect(!sent.interrupt.cancelQueued)
        scene.work.chats[0].lastSeq += 1
        let next = try #require(scene.action)
        #expect(link.call(for: next) == nil)
    }
}

@MainActor @Test func a3200_staleTurnWrongTargetHiddenAndSubagentsCannotSend() async throws {
    try await withA35 { bench in
        let scene = AgentScene(bench.chat)
        bench.chat.connection = { _ in bench.connection }
        bench.chat.isReady = { _ in true }
        let action = try #require(scene.action)
        let link = scene.link
        let generation = try #require(await bench.connection.chatActionGeneration)
        @MainActor func stale() -> Bool { !link.perform(action, generation: generation, in: scene.model) }
        link.disappeared()
        #expect(stale())
        link.appeared()
        scene.model.page = .usage
        #expect(stale())
        scene.model.page = .agents
        scene.work.chats[0].lastSeq += 1
        #expect(stale())
        scene.work.chats[0].lastSeq -= 1
        scene.work.chats[0].account = "b"
        #expect(stale())
        scene.work.chats[0].account = "a"
        link.focus(scene.agent.project?.id)
        #expect(stale())
        link.focus(nil)
        scene.work.chats[0].parentChatID = "parent"
        #expect(scene.action == nil)
        scene.work.chats[0].parentChatID = ""
        scene.work.chats[0].pendingApprovals = 1
        #expect(scene.action == nil)
        scene.work.chats[0].pendingApprovals = 0
        scene.work.workspaces[0].state = .moved
        #expect(scene.action == nil)
        scene.work.workspaces[0].state = .ready
        scene.work.projects[0].chief = true
        #expect(scene.action == nil)
        scene.work.projects[0].chief = false
        scene.work.chats[0].lastSeq = 0
        #expect(scene.action == nil)
        scene.work.chats[0].lastSeq = 10
        scene.work.chats[0].workspaceID = "other"
        #expect(scene.action == nil)
        scene.work.chats[0].workspaceID = "app"
        bench.chat.connection = { _ in nil }
        #expect(stale())
        #expect(link.turnCalls.isEmpty)
    }
}

@MainActor @Test func a3200_retryOnlyAFailedStartWithTheSameQueuedPromptAndNotice() async throws {
    let calls = AsyncStream<BNCommand>.makeStream()
    try await withFixApp(answer: { command in
        switch command.body {
        case .checkedChatAction, .retryChat, .interruptChat:
            calls.continuation.yield(command)
            return a35Error(.invalidArgument, "host details must stay private")
        default: return nil
        }
    }) { app, _ in
        let scene = AgentScene(app.chat)
        scene.failStart()
        let link = scene.link
        let connection = try #require(app.chat.connection("rec-box"))
        let generation = try #require(await connection.chatActionGeneration)
        let action = try #require(scene.action)
        #expect(action.title == "Try again")
        scene.held?.queue.reverse()
        #expect(!link.perform(action, generation: generation, in: scene.model))
        scene.failStart()
        scene.held?.entries[0].body = .notice(.with { $0.level = .error; $0.action = "login" })
        #expect(scene.action == nil)
        scene.failStart()
        scene.held?.entries[0].body = .notice(.with { $0.level = .error; $0.action = "retry"; $0.text = "A later failure" })
        #expect(!link.perform(action, generation: generation, in: scene.model))
        scene.held?.queue.removeAll()
        #expect(scene.action == nil)
        scene.held = nil
        #expect(scene.action == nil)
        scene.failStart()
        #expect(link.perform(action, generation: generation, in: scene.model))
        try await a35Until("the host rejected the command") { link.call(for: action)?.waiting == false }
        let message = try #require(link.call(for: action)?.error)
        #expect(message.contains("Update Bastion"))
        #expect(!message.contains("private"))
        #expect(!link.perform(action, generation: generation, in: scene.model))
        calls.continuation.finish()
        var sent: [BNCheckedChatAction] = []
        for await command in calls.stream { sent.append(command.checkedChatAction) }
        #expect(sent.count == 1)
        #expect(sent.first?.retry.chatID == "lead")
        #expect(sent.first?.expected.lastSeq == scene.held?.lastSeq)
        #expect(scene.held?.queue.map(\.id) == ["first", "next"])
    }
}

@MainActor @Test func a3200_revalidatesTheDisplayedTurnAtItsPlaceInTheQueue() async throws {
    try await withFixApp { app, _ in
        let scene = AgentScene(app.chat)
        let connection = try #require(app.chat.connection("rec-box"))
        let generation = try #require(await connection.chatActionGeneration)
        let action = try #require(scene.action)
        #expect(scene.link.perform(action, generation: generation, in: scene.model))
        // Change turn on the main actor before the queued command gets its turn.
        scene.work.chats[0].lastSeq += 1
        try await a35Until("the pending request was refused") { scene.link.call(for: action)?.waiting == false }
        #expect(scene.link.call(for: action)?.error?.contains("changed") == true)
        let next = try #require(scene.action)
        #expect(scene.link.call(for: next) == nil)
    }
}

@MainActor @Test func a3200_onlyAnUnsentRequestCanBeRetriedWithoutAStateChange() async throws {
    let calls = AsyncStream<BNCommand>.makeStream()
    try await withFixApp(answer: { command in
        if case .checkedChatAction = command.body { calls.continuation.yield(command) }
        return nil
    }) { app, _ in
        let scene = AgentScene(app.chat)
        let connection = try #require(app.chat.connection("rec-box"))
        let generation = try #require(await connection.chatActionGeneration)
        let link = scene.link
        let action = try #require(scene.action)
        #expect(link.perform(action, generation: generation, in: scene.model))
        link.disappeared()
        try await a35Until("the queued request was not sent") { link.call(for: action)?.recheck != nil }
        link.appeared()
        #expect(link.perform(action, generation: generation - 1, in: scene.model))
        try await a35Until("a stale generation was rejected") { link.call(for: action)?.recheck != nil }
        #expect(link.perform(action, generation: generation, in: scene.model))
        try await a35Until("the host confirmed the single explicit press") { link.call(for: action)?.waiting == false }
        #expect(link.call(for: action)?.error == nil)
        #expect(!link.perform(action, generation: generation, in: scene.model))
        calls.continuation.finish()
        var sent: [BNCheckedChatAction] = []
        for await command in calls.stream { sent.append(command.checkedChatAction) }
        #expect(sent == [action.request])
    }
}
