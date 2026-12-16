import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private actor A4416Traffic {
    private(set) var reads = 0
    private(set) var creates: [BNCreateChat] = []

    func observe(_ frame: Data) throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command)? = message.body else { return }
        switch command.body {
        case .listModels: reads += 1
        case .createChat(let chat): creates.append(chat)
        default: break
        }
    }
}

private struct A4416Dialer: TransportDialer {
    let base = FixtureDialer()
    let traffic: A4416Traffic
    var endpoint: URL? { base.endpoint }

    func dial() async throws -> any Transport {
        Link(base: try await base.dial(), traffic: traffic)
    }

    private struct Link: Transport {
        let base: any Transport
        let traffic: A4416Traffic

        func send(_ frame: Data) async throws {
            try await traffic.observe(frame)
            try await base.send(frame)
        }

        func receive() async throws -> Data? { try await base.receive() }
        func close() async { await base.close() }
    }
}

@MainActor private func a4416Phone(_ folder: PhoneTempFolder, traffic: A4416Traffic) async throws -> PhoneModel {
    let files = try FixtureHost.folder(in: folder.url)
    let dialer = A4416Dialer(traffic: traffic)
    let model = PhoneModel(
        records: files.records, pairing: files.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("fixture current") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("tab-rule", on: FixtureHost.recordID)
    await phoneEventually("chat ready") { model.chat?.state.chat.chatID == "tab-rule" && !model.chatCatchingUp }
    return model
}

@MainActor @Test func a4416_savedEffortIsLocalAndOnlySentOnAnOrdinaryNewChat() async throws {
    let temp = try PhoneTempFolder().make()
    let traffic = A4416Traffic()
    let model = try await a4416Phone(temp, traffic: traffic)
    defer { Task { await model.stop(); temp.remove() } }
    let record = FixtureHost.recordID
    let original = try #require(model.chat?.state.chat)
    let actions = PhoneRoot.chatActions(of: model, recordID: record, workspaceID: original.workspaceID, back: {}, openTerminal: {})
    let choices = try await actions.choices(original.chatID)
    let source = try #require(choices.source)
    let reads = await traffic.reads
    let choice = try #require(choices.newChatModels.first { $0.agent == "claude" && $0.model != original.model && !$0.model.isEmpty })
    let rows = actions.effortChoices(choice, source)
    #expect(rows == ModelChoices.efforts(AgentSamples.claudeModels.efforts, current: ""))
    let effort = try #require(rows.last?.id)
    #expect(!effort.isEmpty)
    #expect(model.modelPreferences == nil)
    actions.saveDefaultModel(choice)
    actions.saveDefaultEffort(effort, choice, source)
    #expect(actions.defaultEffort() == effort)
    let suite = "a4416-\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    preferences.set(choice.model, forKey: "chat.defaultModel")
    model.loadModelPreferences(preferences)
    #expect(choice.sameModel(as: actions.defaultModel()))
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultModel(choice)
    actions.saveDefaultEffort("unsupported", choice, source)
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultEffort(effort, choice, source)
    actions.saveDefaultEffort("", choice, source)
    model.loadModelPreferences(preferences)
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultEffort(effort, choice, source)
    actions.saveDefaultModel(choice)
    model.loadModelPreferences(preferences)
    #expect(actions.defaultEffort() == effort)
    #expect(model.chat?.state.chat == original)
    #expect(await traffic.reads == reads)
    try await actions.newChat()
    let created = try #require(await traffic.creates.last)
    #expect(created.agent == choice.agent && created.model == choice.model && created.effort == effort)
    #expect(await traffic.reads == reads)
    #expect(model.hosts.first?.work.chats.first { $0.chatID == original.chatID } == original)
    try await actions.startModelChat(choice)
    #expect(await traffic.creates.last?.effort == "")
}

@MainActor @Test func a4416_codexUsesOnlyItsOwnCurrentModelAndAccountAndResetsOnChange() async throws {
    let temp = try PhoneTempFolder().make()
    let traffic = A4416Traffic()
    let model = try await a4416Phone(temp, traffic: traffic)
    defer { Task { await model.stop(); temp.remove() } }
    let record = FixtureHost.recordID
    let original = try #require(model.chat?.state.chat)
    let actions = PhoneRoot.chatActions(of: model, recordID: record, workspaceID: original.workspaceID, back: {}, openTerminal: {})
    let initial = try await actions.choices(original.chatID)
    let before = try #require(initial.source)
    let codex = try #require(initial.newChatModels.first { $0.agent == "codex" && !$0.model.isEmpty })
    #expect(actions.effortChoices(codex, before).map(\.id) == [""])
    try await actions.startModelChat(codex)
    await phoneEventually("Codex current") { model.chat?.state.chat.agent == codex.agent && !model.chatCatchingUp }
    let current = try #require(model.chat?.state.chat)
    let choices = try await actions.choices(current.chatID)
    let source = try #require(choices.source)
    let other = try #require(choices.newChatModels.first { $0.agent == codex.agent && $0.model != codex.model })
    let rows = actions.effortChoices(codex, source)
    #expect(rows == ModelChoices.efforts(AgentSamples.models.efforts, current: ""))
    #expect(actions.effortChoices(other, source).map(\.id) == [""])
    let agent = try #require(model.hosts.first?.work.agents.first { $0.agentID == codex.agent })
    let list = try #require(PhoneChoices.EffortList(AgentSamples.models, agent: agent, account: current.account, chat: source))
    let primary = BNAgentAccount.with { $0.agent = AgentKinds.id(.codex); $0.name = current.account }
    var backup = primary
    backup.name = "Backup"
    #expect(list.supports(codex, accounts: [primary]))
    #expect(!list.supports(codex, accounts: [primary, backup]))
    var acp = agent
    acp.kind = .acp
    #expect(PhoneChoices.EffortList(AgentSamples.models, agent: acp, account: current.account, chat: source) == nil)
    #expect(PhoneChoices.EffortList(AgentSamples.models, agent: agent, account: UUID().uuidString, chat: source) == nil)
    let effort = try #require(rows.last?.id)
    let suite = "a4416-codex-\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    model.loadModelPreferences(preferences)
    actions.saveDefaultModel(codex)
    actions.saveDefaultEffort(effort, codex, source)
    model.loadModelPreferences(preferences)
    #expect(actions.defaultEffort() == effort)
    let alternate = PhoneChoices.Source(
        route: source.route, machine: source.machine, created: source.created, agent: source.agent,
        model: source.model, account: Data(backup.name.utf8))
    let otherList = try #require(PhoneChoices.EffortList(
        AgentSamples.models, agent: agent, account: backup.name, chat: alternate))
    let otherScope = otherList.scope(for: codex, on: source.machine)
    preferences.set([otherScope: effort], forKey: "chat.defaultEffort")
    model.loadModelPreferences(preferences)
    #expect(actions.effortChoices(codex, source) == rows)
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultEffort(effort, codex, source)
    actions.saveDefaultModel(other)
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultEffort(effort, codex, source)
    #expect(actions.defaultEffort().isEmpty)
    actions.saveDefaultModel(codex)
    actions.saveDefaultEffort(effort, codex, source)
    model.modelListsConnection[record, default: 0] += 1
    #expect(actions.effortChoices(codex, source).map(\.id) == [""])
    try await actions.newChat()
    let made = try #require(await traffic.creates.last)
    #expect(made.model == codex.model && made.effort.isEmpty)
}

@MainActor @Test func a4416_staleAndUnsupportedEntryListsFallBackWithoutAnotherRead() async throws {
    let temp = try PhoneTempFolder().make()
    let traffic = A4416Traffic()
    let model = try await a4416Phone(temp, traffic: traffic)
    defer { Task { await model.stop(); temp.remove() } }
    let record = FixtureHost.recordID
    let original = try #require(model.chat?.state.chat)
    let choices = try await model.choices(ofChat: original.chatID, on: record)
    let source = try #require(choices.source)
    let choice = try #require(choices.newChatModels.first { $0.agent == "claude" && !$0.model.isEmpty })
    let effort = try #require(model.efforts(for: choice, from: source).last?.id)
    model.saveDefaultModel(choice)
    model.saveDefaultEffort(effort, for: choice, from: source)
    #expect(!model.defaultNewChatEffort.isEmpty)
    let reads = await traffic.reads
    model.modelLists.remember(ModelChoices.defaultOnly, host: record, agent: choice.agent)
    #expect(model.efforts(for: choice, from: source).map(\.id) == [""])
    model.modelLists.remember(AgentSamples.claudeModels, host: record, agent: choice.agent)
    model.modelLists.markStale(host: record)
    #expect(model.efforts(for: choice, from: source).map(\.id) == [""])
    try await model.newChat(inWorkspace: original.workspaceID, on: record)
    #expect(await traffic.creates.last?.effort == "")
    #expect(await traffic.reads == reads)
}
