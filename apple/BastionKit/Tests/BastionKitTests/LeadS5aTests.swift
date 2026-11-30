import Foundation
import Testing

@testable import BastionKit

// Lead tests of skeleton S5a, not of a card: the commands of part 5 in the
// connection carry their fields and read their results, and the store keeps
// the registry of agents. CONTRACTS-5.md sections 2 and 3.1.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory: it answers the handshake, the pings and the `host`
/// stream, keeps each command, and answers it with `answer` (`done` when
/// `nil`).
private actor CommandHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private(set) var commands: [BNCommand] = []
    private var answer: BNCommandResult.OneOf_Result?

    func set(answer: BNCommandResult.OneOf_Result?) { self.answer = answer }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func cut() { push(nil) }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer ?? .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct CommandDialer: TransportDialer {
    let host: CommandHost
    func dial() async throws -> any Transport { CommandTransport(host: host) }
}

private struct CommandTransport: Transport {
    let host: CommandHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

@Test func lead_s5a_eachCommandOfPartFiveCarriesItsFieldsAndReadsItsResult() async throws {
    let host = CommandHost()
    let connection = Connection(dialer: CommandDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()

    let agent = AgentSamples.agents[3]
    await host.set(answer: .agent(agent))
    #expect(try await connection.upsertAgent(agent) == agent)
    await host.set(answer: nil)
    try await connection.removeAgent("gemini")
    let status = try #require(AgentSamples.statuses["codex"])
    await host.set(answer: .agentStatus(status))
    #expect(try await connection.checkAgent("codex", account: "b") == status)
    var terminal = BNTerminalInfo()
    terminal.terminalID = "t1"
    terminal.title = "Codex login"
    await host.set(answer: .terminal(terminal))
    #expect(try await connection.openAgentLogin("codex") == terminal)
    await host.set(answer: .models(AgentSamples.models))
    #expect(try await connection.listModels("chat-codex") == AgentSamples.models)
    await host.set(answer: .projectConfig(AgentSamples.projectConfig))
    #expect(try await connection.readProjectConfig(workspaceID: "w1", kind: .codex) == AgentSamples.projectConfig)
    await host.set(answer: nil)
    try await connection.allowProjectConfig(workspaceID: "w1", kind: .codex, digest: AgentSamples.projectConfig.digest)
    try await connection.removeNestedRepo(workspaceID: "w1", path: "vendor/scorer")
    await host.set(answer: .checkNeeded(AgentSamples.checkNeeded))
    #expect(try await connection.restoreCheckpoint(workspaceID: "w1", n: 4, chatID: "c1", check: .unspecified) == .checkNeeded(AgentSamples.checkNeeded))
    var saved = BNCheckpoint()
    saved.n = 5
    await host.set(answer: .checkpoint(saved))
    #expect(try await connection.restoreCheckpoint(workspaceID: "w1", n: 4, check: BNCheckpointCheck.none) == .restored(saved))
    var chat = BNChat()
    chat.chatID = "c1"
    await host.set(answer: .chat(chat))
    #expect(try await connection.createChat(workspaceID: "w1", agent: "opencode") == chat)
    #expect(try await connection.updateChat("c1", newSession: true) == chat)
    await host.set(answer: nil)
    try await connection.answerApproval("0:0", in: "c1", decision: .allowSession, choiceID: "always")

    // A result of another kind than the command has is an error, not a wrong value.
    await host.set(answer: .done(BNDone()))
    await #expect(throws: CommandError.self) { _ = try await connection.listModels("c1") }

    let sent = await host.commands
    try #require(sent.count == 14)
    #expect(sent[0].upsertAgent.agent == agent)
    #expect(sent[1].removeAgent.agentID == "gemini")
    #expect((sent[2].checkAgent.agentID, sent[2].checkAgent.account) == ("codex", "b"))
    #expect((sent[3].openAgentLogin.agentID, sent[3].openAgentLogin.account) == ("codex", ""))
    #expect(sent[4].listModels.chatID == "chat-codex")
    #expect((sent[5].readProjectConfig.workspaceID, sent[5].readProjectConfig.kind) == ("w1", .codex))
    #expect(sent[6].allowProjectConfig.digest == AgentSamples.projectConfig.digest && sent[6].allowProjectConfig.kind == .codex)
    #expect((sent[7].removeNestedRepo.workspaceID, sent[7].removeNestedRepo.path) == ("w1", "vendor/scorer"))
    #expect(sent[8].restoreCheckpoint.check == .unspecified && sent[8].restoreCheckpoint.chatID == "c1")
    #expect(sent[9].restoreCheckpoint.check == BNCheckpointCheck.none)
    #expect(sent[10].createChat.agent == "opencode")
    #expect(sent[11].updateChat.hasNewSession && sent[11].updateChat.newSession && !sent[11].updateChat.hasModel)
    #expect((sent[12].answerApproval.choiceID, sent[12].answerApproval.decision) == ("always", .allowSession))
    await connection.stop()
}

@Test func lead_s5a_theStoreKeepsTheRegistryInTheOrderOfTheHost() {
    var state = WorkState()
    var reset = BNHostMessage()
    reset.resumeReset.host.snapshot = AgentSamples.snapshot()
    #expect(WorkStore.reduce(&state, reset))
    #expect(state.agents.map(\.agentID) == ["claude", "codex", "opencode", "codex-local", "gemini"])

    var renamed = AgentSamples.agents[1]
    renamed.name = "Codex CLI"
    var event = BNHostMessage()
    event.hostEvent.agentUpserted = renamed
    #expect(WorkStore.reduce(&state, event))
    #expect(state.agents[1].name == "Codex CLI" && state.agents.count == 5)

    var added = BNAgent()
    added.agentID = "amp"
    event.hostEvent.agentUpserted = added
    WorkStore.reduce(&state, event)
    #expect(state.agents.last?.agentID == "amp")

    event.hostEvent.agentRemoved.id = "gemini"
    WorkStore.reduce(&state, event)
    #expect(state.agents.map(\.agentID) == ["claude", "codex", "opencode", "codex-local", "amp"])
    #expect(!WorkStore.reduce(&state, event), "to remove what is not there changes nothing")
}

@Test func lead_s5a_theSamplesHoldWhatTheCardsNeed() {
    // A notice for each action of CONTRACTS-5.md 18.6.
    let actions = Set(AgentSamples.notices.map(\.action))
    #expect(actions == ["install", "login", "new_session", "choose_model", "manage_agents", "project_config", "fix_on_host", "nested_repo", "retry"])
    #expect(AgentSamples.notices.filter { $0.level == .error }.allSatisfy { !$0.action.isEmpty })
    #expect(AgentSamples.projectConfigNotice.subject == ".codex/config.toml")
    #expect(AgentSamples.projectConfig.files.count == 2 && AgentSamples.projectConfig.digest.count == 64)

    let codex = AgentSamples.codexState()
    #expect(codex.approvals.map(\.id) == ["0:2"] && codex.approvals[0].request.options.contains(.denyAndStop))
    #expect(codex.chat.capabilities == ["images", "model_list", "effort", "account", "limits"])
    let openCode = AgentSamples.openCodeState()
    #expect(openCode.approvals.first?.request.choices.map(\.id) == ["once", "always", "reject"])
    #expect(AgentSamples.noChoiceApproval.choices.isEmpty && AgentSamples.noChoiceApproval.options == [.deny])
    #expect(AgentSamples.outputDeltas.allSatisfy { $0.seq == 0 && $0.itemDelta.channel == .output })
    // The workspace that the two chats name is in the snapshot.
    let snapshot = AgentSamples.snapshot()
    #expect(snapshot.workspaces.map(\.workspaceID) == [AgentSamples.workspaceID])
    #expect(snapshot.chats.allSatisfy { $0.workspaceID == AgentSamples.workspaceID })
}

/// The host message of a golden frame.
private func goldenHost(_ name: String) throws -> BNHostMessage {
    guard case .message(let message) = try FrameCodec.decodeFromHost(try golden("\(name).bin")) else {
        throw CommandError(code: .internal, message: "\(name) is not a message frame")
    }
    return message
}

@Test func lead_s5a_theGoldenFramesOfPartFiveAreTheSamples() throws {
    let reset = try goldenHost("host_resume_reset_host_agents")
    #expect(reset.resumeReset.host.snapshot == AgentSamples.snapshot())
    #expect(try goldenHost("host_event_agent_upserted").hostEvent.agentUpserted == AgentSamples.agents[3])
    #expect(try goldenHost("host_result_agent_status").commandResult.agentStatus == AgentSamples.statuses["codex"])
    #expect(try goldenHost("host_result_models").commandResult.models == AgentSamples.models)
    #expect(try goldenHost("host_result_check_needed").commandResult.checkNeeded == AgentSamples.checkNeeded)
    #expect(try goldenHost("host_result_project_config").commandResult.projectConfig == AgentSamples.projectConfig)
    #expect(try goldenHost("host_session_notice_subject").sessionEvent.event.notice == AgentSamples.projectConfigNotice)
    #expect(try goldenHost("host_session_approval_choices").sessionEvent.event.approvalRequested == AgentSamples.choicesApproval)
    #expect(try goldenHost("host_session_approval_deny_and_stop").sessionEvent.event.approvalRequested == AgentSamples.denyAndStopApproval)
    #expect(try goldenHost("host_session_approval_no_choice").sessionEvent.event.approvalRequested == AgentSamples.noChoiceApproval)
    #expect(try goldenHost("host_session_output_delta").sessionEvent.event == AgentSamples.outputDeltas[1])
}
