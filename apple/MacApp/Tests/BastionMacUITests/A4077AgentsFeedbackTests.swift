import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4077Scene {
    let chat: ChatController
    let model: DashboardModel
    let link: AgentsLink
    let wire: A923Host
    let generation: Int
    var work = WorkState()
    var failed: ChatState?

    init(_ connection: Connection, wire: A923Host, generation: Int) {
        self.wire = wire
        self.generation = generation
        let style = StyleModel(defaults: MemoryDefaults())
        chat = ChatController(shell: DockChatHost(chats: [], style: style), defaults: MemoryDefaults())
        link = AgentsLink(chat: chat)
        model = DashboardModel(style: style, defaults: MemoryDefaults())
        model.registeredApp = { nil }
        work.projects = [.with { $0.projectID = "repo" }]
        work.workspaces = [.with { $0.projectID = "repo"; $0.workspaceID = "app"; $0.state = .ready }]
        work.chats = ["first", "other"].map { id in
            BNChat.with {
                $0.chatID = id
                $0.workspaceID = "app"
                $0.agent = "claude"
                $0.lastSeq = 10
                $0.state = .running
                $0.queued = 1
            }
        }
        chat.hosts = { [weak self] in
            guard let self else { return [] }
            return [WorkHost(chip: HostChip(id: "box", name: "Box", shortName: "box", colorHex: ""), work: self.work)]
        }
        chat.sampleState = { [weak self] id in id == "first" ? self?.failed : nil }
        chat.connection = { _ in connection }
        model.page = .agents
        model.read = { [weak self] in
            DashboardState(leads: (self?.work.chats ?? []).map { row in
                DashboardAgent(id: row.chatID, hostID: "box", workspaceID: "app",
                    project: AgentsProject(id: .init(hostID: "box", projectID: "repo"), name: "Repo", machine: "Box"),
                    name: "Untrusted title", model: "Agent", task: "Private task", status: row.state == .running ? .running : .idle)
            })
        }
        model.refresh()
        link.appeared()
        link.pin("first")
    }

    func failStart() {
        work.chats[0].state = .exited
        var state = ChatState()
        state.chat = work.chats[0]
        state.lastSeq = state.chat.lastSeq + 1
        state.queue = [ChatQueuedPrompt(id: "prompt", blocks: [], cut: false, state: .accepted)]
        state.entries = [ChatEntry(id: "notice", turnID: "", tsMs: 1, body: .notice(.with {
            $0.level = .error
            $0.action = "retry"
        }))]
        failed = state
        model.refresh()
    }

    func action(_ id: String = "first") throws -> AgentsAction {
        let agent = try #require(model.state.leads.first { $0.id == id })
        return try #require(link.action(for: agent))
    }

    func send(_ action: AgentsAction) -> Bool {
        link.perform(action, generation: generation, in: model)
    }

    func feedback(_ action: AgentsAction) -> String? {
        link.feedback(for: action, generation: generation, in: model)?.status
    }

    var requests: [BNCheckedChatAction] {
        get async {
            await wire.commands.compactMap { item in
                if case .checkedChatAction(let request) = item.command.body { request } else { nil }
            }
        }
    }

    func waitForReply(_ action: AgentsAction) async throws {
        try await a923Until("operation finished") { self.link.call(for: action)?.waiting == false }
    }
}

@MainActor private func a4077WithScene(_ body: @MainActor (A4077Scene, Connection) async throws -> Void) async throws {
    let host = A923Host()
    let connection = try await a923Connect(host)
    do {
        let generation = try #require(await connection.chatActionGeneration)
        await host.hold { if case .checkedChatAction = $0.body { true } else { false } }
        try await body(A4077Scene(connection, wire: host, generation: generation), connection)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a4077_changedTurnAndActionNeverInheritPendingOrCompletedFeedback() async throws {
    try await a4077WithScene { scene, _ in
        let stop = try scene.action()
        #expect(scene.send(stop))
        try await a923Until("first request sent") { await scene.requests == [stop.request] }
        #expect(scene.feedback(stop) == "Sending…")
        scene.work.chats[0].lastSeq += 1
        let next = try scene.action()
        #expect(scene.feedback(next) == nil)
        #expect(scene.feedback(stop) == nil)
        #expect(!scene.send(next))
        scene.failStart()
        let retry = try scene.action()
        #expect(scene.feedback(retry) == nil)
        #expect(!scene.send(retry))
        await scene.wire.release()
        try await scene.waitForReply(stop)
        #expect(scene.feedback(retry) == nil)
        #expect(scene.send(retry))
        try await scene.waitForReply(retry)
        #expect(scene.feedback(retry) == "Retry requested. Waiting for the chat to update…")
        #expect(!scene.send(retry))
        scene.failed?.queue = [ChatQueuedPrompt(id: "replacement", blocks: [], cut: false, state: .accepted)]
        let changed = try scene.action()
        #expect(scene.feedback(changed) == nil)
        #expect(!scene.send(changed))
        #expect(await scene.requests == [stop.request, retry.request])
    }
}

@MainActor @Test func a4077_concurrentChatsKeepIndependentLocksAfterSelectionChanges() async throws {
    try await a4077WithScene { scene, _ in
        scene.failStart()
        let retry = try scene.action()
        #expect(scene.send(retry))
        try await a923Until("first chat reached host") { await scene.requests.count == 1 }
        scene.link.pin("other")
        let stop = try scene.action("other")
        #expect(scene.send(stop))
        try await a923Until("second chat reached host") { await scene.requests == [retry.request, stop.request] }
        #expect(scene.feedback(retry) == nil)
        #expect(scene.feedback(stop) == "Sending…")
        await scene.wire.release()
        try await scene.waitForReply(retry)
        try await scene.waitForReply(stop)
        #expect(scene.feedback(stop) == "Stop requested. Waiting for the chat to update…")
        scene.link.pin("first")
        #expect(scene.feedback(retry) == nil)
        #expect(!scene.send(retry))
        #expect(scene.link.blocks(stop))
    }
}

@MainActor @Test func a4077_sameSnapshotAfterReconnectCannotDisplayOrReplayTheOldSend() async throws {
    try await a4077WithScene { scene, connection in
        let stop = try scene.action()
        #expect(scene.send(stop))
        try await a923Until("host held stop") { await scene.requests.count == 1 }
        await scene.wire.cut(1)
        try await a923Until("new connection") {
            guard let current = await connection.chatActionGeneration else { return false }
            return current != scene.generation
        }
        let current = try #require(await connection.chatActionGeneration)
        await scene.wire.release()
        try await scene.waitForReply(stop)
        let same = try scene.action()
        #expect(scene.link.feedback(for: same, generation: current, in: scene.model) == nil)
        #expect(!scene.link.perform(same, generation: current, in: scene.model))
        #expect(await scene.requests == [stop.request])
    }
}

@MainActor @Test func a4077_hostRefusalIsPrivateAndLeavesWithTheVisit() async throws {
    try await a4077WithScene { scene, _ in
        await scene.wire.set { _ in a35Error(.failedPrecondition, "Private details") }
        let stop = try scene.action()
        #expect(scene.send(stop))
        try await a923Until("host held refusal") { await scene.requests.count == 1 }
        await scene.wire.release()
        try await scene.waitForReply(stop)
        #expect(scene.feedback(stop) == "The chat changed. Open its log to check the current turn.")
        scene.link.disappeared()
        scene.link.appeared()
        #expect(scene.feedback(stop) == nil)
        #expect(!scene.send(stop))
    }
}
