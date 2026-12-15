import AppKit
import BastionKit
import Testing
import os
@testable import BastionMacUI

@MainActor private final class A4125Inbox {
    let model: DashboardModel
    let link: AgentsLink
    let generation: Int
    var agent = DashboardAgent(id: "lead", hostID: "rec-box", workspaceID: "app",
        project: AgentsProject(id: .init(hostID: "rec-box", projectID: "repo"), name: "Repo", machine: "Box"),
        name: "Lead", model: "Agent", task: "Build", status: .idle)
    var work = WorkState()
    var held = ChatState()

    init(_ app: AppModel, _ dock: DockAppHost, _ board: DashboardController, generation: Int) {
        self.generation = generation
        model = board.model
        link = AgentsLink.of(model)
        work.projects = [.with { $0.projectID = "repo" }]
        work.workspaces = [.with { $0.projectID = "repo"; $0.workspaceID = "app"; $0.state = .ready }]
        work.chats = [.with {
            $0.chatID = "lead"
            $0.workspaceID = "app"
            $0.state = .exited
            $0.lastSeq = 10
            $0.account = "a"
            $0.agent = "claude"
            $0.queued = 1
        }]
        held.chat = work.chats[0]
        held.lastSeq = 11
        held.queue = [ChatQueuedPrompt(id: "prompt", blocks: [], cut: false, state: .accepted)]
        held.entries = [ChatEntry(id: "notice", turnID: "", tsMs: 1, body: .notice(.with {
            $0.level = .error
            $0.action = "retry"
        }))]
        let chip = HostChip(id: "rec-box", name: "Box", shortName: "box", colorHex: "")
        app.work.hosts = { [weak self] in self.map { [WorkHost(chip: chip, work: $0.work)] } ?? [] }
        app.chat.hosts = app.work.hosts
        app.chat.sampleState = { [weak self] id in id == "lead" ? self?.held : nil }
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.read = { [weak self] in DashboardState(leads: [self?.agent].compactMap { $0 }) }
        dock.controller.home.show(page: .overview)
        board.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 780)
        board.view.layoutSubtreeIfNeeded()
        model.refresh()
    }

    var action: AgentsAction { get throws { try #require(model.inboxStarts[agent.chatKey]) } }

    func retry(_ action: AgentsAction) -> Bool {
        link.perform(action, generation: generation, in: model)
    }
}

@MainActor private func a4125Scene(_ test: @MainActor (A4125Inbox, AppModel, () -> [BNCommand]) async throws -> Void) async throws {
    let calls = OSAllocatedUnfairLock(initialState: [BNCommand]())
    try await withFixApp(answer: { request in
        switch request.body {
        case .checkedChatAction, .retryChat, .interruptChat:
            calls.withLock { $0.append(request) }
            return a35Error(.failedPrecondition, "Private error")
        default: return nil
        }
    }) { app, dock in
        let board = try #require(dock.controller.dashboard)
        let connection = try #require(app.chat.connection("rec-box"))
        let generation = try #require(await connection.chatActionGeneration)
        let scene = A4125Inbox(app, dock, board, generation: generation)
        try await test(scene, app, { calls.withLock { $0 } })
    }
}

@MainActor @Test func a4125_missedStartUsesOneCheckedRetryAcrossBothPages() async throws {
    try await a4125Scene { scene, app, calls in
        let model = scene.model
        let action = try scene.action
        #expect(model.inbox.isEmpty && model.waitingCount == 0 && model.count(.failed) == 0)
        #expect(model.missedStarts == [scene.agent])
        #expect(action.expected.lastSeq == scene.held.lastSeq && action.request.retry.chatID == scene.agent.id)
        #expect(calls().isEmpty)
        #expect(scene.retry(action))
        #expect(!scene.retry(action))
        try await a35Until("the host replied") { scene.link.call(for: action)?.waiting == false }
        let status = try #require(scene.link.feedback(for: action, generation: scene.generation, in: model)?.status)
        #expect(status.contains("chat changed") && !status.contains("Private"))
        model.page = .agents
        scene.link.appeared()
        let other = try #require(scene.link.action(for: scene.agent))
        #expect(scene.link.blocks(other) && !scene.retry(other))
        #expect(calls().map(\.checkedChatAction) == [action.request])
        #expect(app.chat.followedChats.isEmpty)
    }
}

@MainActor @Test func a4125_failedTurnsStayChatOnlyAndUnheldPromptsGiveNoAuthority() async throws {
    try await a4125Scene { scene, app, calls in
        scene.agent.status = .failed
        scene.held.entries[0].turnID = "a-turn"
        scene.model.refresh()
        #expect(scene.model.inbox == [scene.agent] && scene.model.inboxStarts.isEmpty)
        scene.held.entries[0].turnID = ""
        scene.model.refresh()
        #expect(scene.model.inboxStarts.count == 1 && scene.model.count(.failed) == 1)
        #expect(scene.model.missedStarts.isEmpty)
        app.chat.sampleState = { _ in nil }
        scene.model.refresh()
        #expect(scene.model.inbox == [scene.agent] && scene.model.inboxStarts.isEmpty)
        #expect(app.chat.followedChats.isEmpty && calls().isEmpty)
    }
}

@MainActor @Test func a4125_hiddenStaleAndReplacedRowsCannotSend() async throws {
    try await a4125Scene { scene, app, calls in
        let model = scene.model
        let action = try scene.action
        model.noteNeedsYouWindow(visible: false)
        #expect(!scene.retry(action))
        model.noteNeedsYouWindow(visible: true)
        model.layout = { .notion }
        #expect(!scene.retry(action))
        model.layout = { .classic }
        scene.work.workspaces[0].createdMs += 1
        #expect(!scene.retry(action))
        scene.work.workspaces[0].createdMs -= 1
        scene.work.chats[0].lastSeq = scene.held.lastSeq + 1
        #expect(!scene.retry(action))
        scene.work.chats[0].lastSeq = scene.held.chat.lastSeq
        scene.held.entries[0].body = .notice(.with { $0.level = .error; $0.action = "retry"; $0.text = "Changed" })
        #expect(!scene.retry(action))
        model.refresh()
        let replaced = try scene.action
        model.filter = .running
        model.refresh()
        #expect(model.inboxStarts.isEmpty && !scene.retry(replaced))
        model.filter = .all
        model.refresh()
        #expect(!scene.retry(replaced))
        let first = try scene.action
        model.page = .agents
        model.page = .overview
        model.refresh()
        #expect(!scene.retry(first))
        let recent = try scene.action
        app.hosts["rec-box"]?.connectionState = .disconnected
        #expect(!scene.retry(recent))
        #expect(calls().isEmpty)
    }
}

@MainActor @Test func a4125_queueChecksPromptAndFilterAgainAndRejectsAnOldGeneration() async throws {
    try await a4125Scene { scene, _, calls in
        let model = scene.model
        let action = try scene.action
        #expect(scene.retry(action))
        scene.held.queue[0].cut = true
        try await a35Until("changed queued prompt was refused") { scene.link.call(for: action)?.recheck != nil }
        scene.held.queue[0].cut = false
        model.refresh()
        #expect(try scene.action == action)
        #expect(scene.retry(action))
        model.filter = .failed
        try await a35Until("changed filter was refused") { scene.link.call(for: action)?.recheck != nil }
        model.refresh()
        let fresh = try scene.action
        #expect(scene.link.perform(fresh, generation: scene.generation - 1, in: model))
        try await a35Until("old generation was refused") { scene.link.call(for: fresh)?.recheck != nil }
        #expect(calls().isEmpty)
    }
}

@MainActor @Test func a4125_duplicateChatOnAnotherMacCannotShowOrUseTheButton() async throws {
    try await a4125Scene { scene, app, calls in
        let first = try scene.action
        let other = HostChip(id: "another-mac", name: "Other", shortName: "other", colorHex: "")
        let secondKey = ChatKey(hostID: other.id, chatID: scene.agent.id)
        #expect(scene.model.inboxStarts[secondKey] == nil)
        let duplicate = WorkHost(chip: other, work: scene.work)
        let hosts = app.work.hosts
        app.work.hosts = { hosts() + [duplicate] }
        app.chat.hosts = app.work.hosts
        #expect(!scene.retry(first))
        scene.model.refresh()
        #expect(scene.model.missedStarts.isEmpty && scene.model.inboxStarts.isEmpty)
        #expect(!scene.retry(first) && calls().isEmpty)
    }
}
