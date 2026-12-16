import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4270Scene {
    let chat: ChatController
    let model: DashboardModel
    let link: AgentsLink
    let agent: DashboardAgent
    var hosts: [WorkHost]
    var held: ChatState?

    init(_ connection: Connection, retry: Bool) {
        let style = StyleModel(defaults: MemoryDefaults())
        chat = ChatController(shell: DockChatHost(chats: [], style: style), defaults: MemoryDefaults())
        model = DashboardModel(style: style, defaults: MemoryDefaults())
        model.registeredApp = { nil }
        link = AgentsLink(chat: chat)
        let chip = HostChip(id: "box", name: "Box", shortName: "box", colorHex: "")
        let project = AgentsProject(id: .init(hostID: chip.id, projectID: "repo"), name: "Notes", machine: chip.name)
        agent = DashboardAgent(id: "lead", hostID: chip.id, workspaceID: "app", project: project,
                               name: "Notes", model: "Agent", task: "Build", status: retry ? .idle : .running)
        var work = WorkState()
        work.projects = [.with { $0.projectID = "repo"; $0.createdMs = 10 }]
        work.workspaces = [.with {
            $0.projectID = "repo"; $0.workspaceID = "app"; $0.state = .ready
            $0.createdMs = 20; $0.branch = "feature/caf\u{e9}"
        }]
        work.chats = [.with {
            $0.chatID = "lead"; $0.workspaceID = "app"; $0.agent = "claude"; $0.account = "a"
            $0.createdMs = 30; $0.lastSeq = 10; $0.queued = 1; $0.state = retry ? .exited : .running
        }]
        hosts = [WorkHost(chip: chip, work: work)]
        if retry {
            var state = ChatState()
            state.chat = work.chats[0]
            state.lastSeq = state.chat.lastSeq + 1
            state.queue = [ChatQueuedPrompt(id: "prompt", blocks: [], cut: false, state: .accepted)]
            state.entries = [ChatEntry(id: "notice", turnID: "", tsMs: 40, body: .notice(.with {
                $0.level = .error; $0.action = "retry"
            }))]
            held = state
        }
        chat.connection = { _ in connection }
        chat.hosts = { [weak self] in self?.hosts ?? [] }
        chat.sampleState = { [weak self] _ in self?.held }
        model.page = .agents
        model.read = { [agent] in DashboardState(leads: [agent]) }
        model.refresh()
        link.appeared()
    }

    var action: AgentsAction? { link.action(for: agent) }
}

@MainActor @Test(arguments: [false, true])
func a4270_ambiguousOrReplacedRecordsCannotControlANewTurn(_ retry: Bool) async throws {
    let wire = A923Host()
    let connection = try await a923Connect(wire)
    do {
        let generation = try #require(await connection.chatActionGeneration)
        let scene = A4270Scene(connection, retry: retry)
        let source = scene.hosts[0]
        let original = try #require(scene.action)
        @MainActor func send() -> Bool { scene.link.perform(original, generation: generation, in: scene.model) }

        let ambiguous: [(inout [WorkHost]) -> Void] = [
            { $0.append(source) },
            { $0[0].work.projects.append(source.work.projects[0]) },
            { $0[0].work.workspaces.append(source.work.workspaces[0]) },
            { $0[0].work.chats.append(source.work.chats[0]) },
            { $0.append(WorkHost(chip: HostChip(id: "other", name: "Other", shortName: "other", colorHex: ""), work: source.work)) },
            { $0[0].work.workspaces[0].archivedMs = 45 },
            { $0[0].work.workspaces[0].moveID = "moving" }
        ]
        for change in ambiguous {
            scene.hosts = [source]
            change(&scene.hosts)
            #expect(scene.action == nil)
            #expect(!send())
        }

        let replaced: [(inout [WorkHost]) -> Void] = [
            { $0[0].work.projects[0].createdMs += 1 },
            { $0[0].work.workspaces[0].createdMs += 1 },
            { $0[0].work.workspaces[0].branch = "feature/cafe\u{301}" }
        ]
        for change in replaced {
            scene.hosts = [source]
            change(&scene.hosts)
            #expect(scene.action != original)
            #expect(!send())
        }

        scene.hosts = [source]
        let prior = scene.held
        var live = prior ?? ChatState()
        live.chat = source.work.chats[0]
        live.lastSeq = live.chat.lastSeq + 1
        scene.held = live
        #expect(scene.action == original)
        let conflicts: [(inout BNChat) -> Void] = [
            { $0.createdMs += 1 }, { $0.agent = "codex" }, { $0.nativeSessionID = "replacement" }, { $0.account = "b" }
        ]
        for change in conflicts {
            var session = live
            change(&session.chat)
            scene.held = session
            #expect(scene.action == nil)
            #expect(!send())
        }

        scene.held = prior
        try #require(send())
        scene.hosts[0].work.workspaces[0].branch = "feature/cafe\u{301}"
        try await a923Until("the queued action noticed the exact branch change") {
            scene.link.call(for: original)?.recheck != nil
        }
        #expect(await wire.commands.isEmpty)
        scene.hosts = [source]
        try #require(send())
        try await a923Until("the fresh checked action completed") { scene.link.call(for: original)?.waiting == false }
        let sent = await wire.commands.map { $0.command.checkedChatAction }
        #expect(sent == [original.request])
        #expect(scene.link.call(for: original)?.error == nil)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}
