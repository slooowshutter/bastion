import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1403: on the iPhone the agent of a chat changes from its model menu
// (CONTRACTS-14.md section 9, the texts of section 7, the answers of 2.1 and
// 2.2), through the fixture host of card A715 on the real path of the phone.

/// Every `update_chat` that the phone sent, in order.
private actor A1403Wire {
    private(set) var updates: [PWUpdateChat] = []

    func saw(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            case .updateChat(let update)? = command.body
        else { return }
        updates.append(update)
    }
}

/// The fixture host, with what the phone sends to it written down.
private struct A1403Dialer: TransportDialer {
    let inner: FixtureDialer
    let wire: A1403Wire

    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        A1403Transport(inner: try await inner.dial(), wire: wire)
    }
}

private struct A1403Transport: Transport {
    let inner: any Transport
    let wire: A1403Wire

    func send(_ frame: Data) async throws {
        await wire.saw(frame)
        try await inner.send(frame)
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

private let a1403_record = FixtureHost.recordID
private let a1403_codex = NewChatModel(agent: "codex", model: "gpt-test", name: "GPT Test", agentName: "Codex")

/// A phone on the fixture host, ready, with `chatID` on screen.
@MainActor private func a1403_phone(watching chatID: String) async throws -> (model: PhoneModel, wire: A1403Wire, temp: PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let wire = A1403Wire()
    let world = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A1403Dialer(inner: FixtureDialer(world: world), wire: wire) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat(chatID, on: a1403_record)
    await phoneEventually("the chat is on screen") { model.chat?.state.chat.chatID == chatID && model.chatCatchingUp == false }
    return (model, wire, temp)
}

@MainActor private func a1403_values(_ model: PhoneModel, _ workspaceID: String) -> ChatValues? {
    PhoneRoot.chatValues(of: model, recordID: a1403_record, workspaceID: workspaceID)
}

/// The texts of the lines of a change of agent among `blocks`.
private func a1403_lines(_ blocks: [PhoneChatEntry]) -> [String] {
    blocks.compactMap { if case .agentChanged(let text) = $0.block { text } else { nil } }
}

// MARK: The menu

@MainActor @Test func a1403_theSectionOfAnotherAgentIsContinueWithIt() {
    #expect(ChatScreen.continueHeading("Codex") == "Continue with Codex")
    #expect(ChatScreen.nextAgentLine("Codex") == "Codex after this turn")
    #expect(ChatScreen.switchFailedLine("No agent gemini") == "The agent was not changed: No agent gemini.")

    let claude = NewChatModel(agent: "claude", model: "opus", name: "Opus 5.5", agentName: "Claude Code")
    let codex = [a1403_codex, NewChatModel(agent: "codex", model: "", name: "Default", agentName: "Codex")]
    var choices = PhoneChoices(newChatModels: [claude] + codex, currentAgent: "claude")
    let groups = ChatScreen.continueGroups(choices, values: .sample)
    #expect(groups == [codex], "one section for each other agent, none for the agent of the chat")
    #expect(groups.map { ChatScreen.continueHeading($0.first?.agentName ?? "") } == ["Continue with Codex"])

    choices.currentAgent = "codex"
    #expect(ChatScreen.continueGroups(choices, values: .sample) == [[claude]], "a Codex chat continues with Claude Code")
    choices.currentAgent = ""
    #expect(ChatScreen.continueGroups(choices, values: .sample) == [codex], "a chat with no agent is Claude Code's")

    var nested = ChatValues.sample
    nested.nested = true
    #expect(ChatScreen.continueGroups(choices, values: nested).isEmpty, "a nested chat keeps its agent")
}

@MainActor @Test func a1403_aPickSendsUpdateChatWithTheAgentAndTheModel() async throws {
    let workspace = "ws-admin"
    let chatID = FixtureContent.chatID(ofWorkspace: workspace)
    let (model, wire, temp) = try await a1403_phone(watching: chatID)
    defer { temp.remove() }
    do {
        let before = try #require(a1403_values(model, workspace))
        #expect(before.agentID == "claude" && before.nextAgentName.isEmpty && before.nested == false)

        let actions = PhoneRoot.chatActions(of: model, recordID: a1403_record, workspaceID: workspace, back: {}, openTerminal: {})
        try await actions.switchAgent(chatID, a1403_codex)

        let updates = await wire.updates
        #expect(updates.count == 1, "one update_chat")
        let update = try #require(updates.first)
        #expect(update.chatID == chatID)
        #expect(update.hasAgent && update.agent == "codex")
        #expect(update.hasModel && update.model == "gpt-test")
        #expect(!update.hasEffort && !update.hasAccount && !update.hasNewSession && !update.hasTitle)

        // No turn runs: the chat is on Codex at once, in the same tab, with its line.
        await phoneEventually("the chat goes on with Codex") {
            let values = a1403_values(model, workspace)
            return values?.agentID == "codex" && values?.modelID == "gpt-test" && values?.nextAgentName == ""
                && a1403_lines(values?.blocks ?? []) == ["Codex · gpt-test from here. It has this chat as text (1 turn)."]
        }
        let after = try #require(a1403_values(model, workspace))
        #expect(after.chatID == chatID && after.tabs.map(\.id) == before.tabs.map(\.id), "no new chat")
        #expect(model.chat?.chatID == chatID)
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test func a1403_whileATurnRunsTheMenuSaysTheAgentAfterThisTurn() async throws {
    let workspace = PhoneSample.chatWorkspace.id
    let chatID = PhoneChatSample.tabs[0].id
    let (model, wire, temp) = try await a1403_phone(watching: chatID)
    defer { temp.remove() }
    do {
        let actions = PhoneRoot.chatActions(of: model, recordID: a1403_record, workspaceID: workspace, back: {}, openTerminal: {})
        // The chat waits for an approval: its turn runs.
        try await actions.switchAgent(chatID, a1403_codex)
        await phoneEventually("Codex after this turn") { a1403_values(model, workspace)?.nextAgentName == "Codex" }
        var values = try #require(a1403_values(model, workspace))
        #expect(values.agentID == "claude", "the turn ends on its agent")
        #expect(ChatScreen.nextAgentLine(values.nextAgentName) == "Codex after this turn")
        #expect(a1403_lines(values.blocks).isEmpty)

        // The agent of the chat again calls the change off (2.1 rule 5); a pick again waits once more.
        let claude = NewChatModel(agent: "claude", model: "opus", name: "Opus 5.5", agentName: "Claude Code")
        try await actions.switchAgent(chatID, claude)
        await phoneEventually("the change is called off") { a1403_values(model, workspace)?.nextAgentName == "" }
        try await actions.switchAgent(chatID, a1403_codex)
        await phoneEventually("Codex after this turn, again") { a1403_values(model, workspace)?.nextAgentName == "Codex" }
        #expect(await wire.updates.map(\.agent) == ["codex", "claude", "codex"])

        // The answer of the approval ends the turn: then the chat goes on with Codex and the pick's model.
        let request = try #require(model.chat?.state.approvals.first?.id)
        model.answer(chatID: chatID, requestID: request, decision: .allowOnce, choiceID: "")
        await phoneEventually("the change at the end of the turn") {
            let values = a1403_values(model, workspace)
            return values?.agentID == "codex" && values?.nextAgentName == "" && values?.modelID == "gpt-test"
        }
        await phoneEventually("its line in the chat") { !a1403_lines(a1403_values(model, workspace)?.blocks ?? []).isEmpty }
        values = try #require(a1403_values(model, workspace))
        #expect(a1403_lines(values.blocks) == ["Codex · gpt-test from here. It has this chat as text (2 turns)."])
        #expect(values.blocks.last.map { if case .agentChanged = $0.block { true } else { false } } == true, "after the end of the turn")
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

// MARK: The line in the chat

/// A chat whose events hold a notice of a change of agent and another notice.
private func a1403_chatWithNotices() -> ChatState {
    var state = ChatState()
    ChatStore.reset(&state, phoneSession(chat: "chat-1"))
    let notices: [(seq: UInt64, action: String, text: String)] = [
        (1, "agent_changed", "Codex · gpt-5.6-sol from here. It has this chat as text (3 turns)."),
        (2, "retry", "Bastion could not finish the change of agent: the disk is full."),
    ]
    for (seq, action, text) in notices {
        var notice = PWNotice()
        notice.level = action == "retry" ? .error : .info
        notice.action = action
        notice.subject = action == "retry" ? "" : ".context/handoff/chat-1-1.md"
        notice.text = text
        var event = PWAgentEvent()
        event.seq = seq
        event.notice = notice
        ChatStore.apply(&state, event)
    }
    return state
}

@MainActor @Test func a1403_aNoticeOfAChangeOfAgentIsOneLineAcrossTheChat() throws {
    let state = a1403_chatWithNotices()
    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .current, locale: Locale(identifier: "en_US"))
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: "chat-1", machine: .home, answers: [:], failed: [])
    #expect(blocks.map(\.block) == [
        .agentChanged("Codex · gpt-5.6-sol from here. It has this chat as text (3 turns)."),
        .agentText([.plain("Bastion could not finish the change of agent: the disk is full.")]),
    ], "only the notice agent_changed is a line; its text only, with no button")

    #if os(macOS)
    // The line has its own look: not the text of an answer.
    let text = "Claude Code from here. It continues its own session, with the 1 turn since it left."
    var asLine = ChatValues.sample
    asLine.blocks = Array(PhoneChatSample.blocks.prefix(4)) + [PhoneChatEntry(id: "n", block: .agentChanged(text))]
    var asText = asLine
    asText.blocks[asText.blocks.count - 1] = PhoneChatEntry(id: "n", block: .agentText([.plain(text)]))
    let line = try phonePicture(ChatScreen(values: asLine, actions: .none))
    #expect(line.tiffRepresentation != (try phonePicture(ChatScreen(values: asText, actions: .none))).tiffRepresentation)
    expectThemePicture(line, "the chat with the line of a change of agent")
    #endif
}

// MARK: The choices

@MainActor @Test func a1403_theChoicesLoadAgainWhenTheAgentChanges() async throws {
    var values = ChatValues.sample
    values.agentID = "claude"
    values.modelID = "opus"
    var changed = values
    changed.agentID = "codex"
    #expect(ChatScreen.choicesKey(values) != ChatScreen.choicesKey(changed), "a new agent asks for its lists again")
    changed = values
    changed.modelID = "sonnet"
    #expect(ChatScreen.choicesKey(values) != ChatScreen.choicesKey(changed), "a new model too, for its efforts")
    changed = values
    changed.nextAgentName = "Codex"
    #expect(ChatScreen.choicesKey(values) == ChatScreen.choicesKey(changed), "a change that waits keeps the lists of the agent of now")

    // On the host: after the change the lists are the new agent's, and the other agent is Claude Code.
    let workspace = "ws-admin"
    let chatID = FixtureContent.chatID(ofWorkspace: workspace)
    let (model, _, temp) = try await a1403_phone(watching: chatID)
    defer { temp.remove() }
    do {
        let actions = PhoneRoot.chatActions(of: model, recordID: a1403_record, workspaceID: workspace, back: {}, openTerminal: {})
        let claude = try await actions.choices(chatID)
        #expect(claude.currentAgent == "claude" && claude.models.map(\.id) == AgentModels.models.map(\.id))
        let key = ChatScreen.choicesKey(try #require(a1403_values(model, workspace)))
        try await actions.switchAgent(chatID, a1403_codex)
        await phoneEventually("the chat is on Codex") { a1403_values(model, workspace)?.agentID == "codex" }
        let now = try #require(a1403_values(model, workspace))
        #expect(ChatScreen.choicesKey(now) != key)
        let codex = try await actions.choices(chatID)
        #expect(codex.currentAgent == "codex")
        #expect(codex.models.map(\.id) == ModelChoices.models(AgentSamples.models, current: "gpt-test").map(\.id), "the host's list of Codex")
        #expect(codex.models.map(\.id) != claude.models.map(\.id), "the models of Codex, not Claude's")
        #expect(ChatScreen.continueGroups(codex, values: now).map { $0.first?.agent } == ["claude"])
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

// MARK: The fixture host

@Test func a1403_theFixtureAnswersUpdateChatWithAnAgentAsTheHost() async throws {
    let world = FixtureWorld()
    let chatID = FixtureContent.chatID(ofWorkspace: "ws-admin")
    func update(_ agent: String?, model: String? = nil, account: String? = nil, chat: String = chatID) -> PWUpdateChat {
        var update = PWUpdateChat()
        update.chatID = chat
        if let agent { update.agent = agent }
        if let model { update.model = model }
        if let account { update.account = account }
        return update
    }
    func refusal(_ result: Result<FixtureChange, FixtureRefusal>) -> FixtureRefusal? {
        if case .failure(let refused) = result { refused } else { nil }
    }

    // 2.1 rules 1, 2 and 4, in their order.
    #expect(refusal(await world.updateChat(update("codex", chat: "nowhere"), now: Date()))?.code == .notFound)
    #expect(refusal(await world.updateChat(update("gemini"), now: Date())) == FixtureRefusal(code: .notFound, message: "No agent gemini."))
    #expect(
        refusal(await world.updateChat(update("codex", account: "b"), now: Date()))
            == FixtureRefusal(code: .invalidArgument, message: "Change the account after the agent changes."))

    // Rule 6, no turn runs: the change at once, with the note's notice, then EXITED.
    guard case .success(let change) = await world.updateChat(update("codex"), now: Date()) else {
        Issue.record("the change was refused")
        return
    }
    #expect(change.chat?.agent == "codex" && change.chat?.nextAgent == "" && change.chat?.state == .exited)
    #expect(change.chat?.capabilities == AgentSamples.codexChat.capabilities && change.chat?.account == "a")
    #expect(change.chat?.model == "", "no model given and no other Codex chat in the workspace: the default")
    #expect(change.events.map(\.notice.action) == ["agent_changed", ""])
    #expect(change.events.first?.notice.text == "Codex from here. It has this chat as text (1 turn).")
    #expect(change.events.first?.notice.subject == ".context/handoff/\(chatID)-1.md")
    #expect(change.events.last?.sessionState.state == .exited)

    // Back to Claude Code after one more turn: it comes back to its own session, with the turn it missed.
    #expect(await world.prompt(chat: chatID, promptID: "p-codex", blocks: [], now: Date()) != nil, "one more turn")
    guard case .success(let back) = await world.updateChat(update("claude"), now: Date()) else {
        Issue.record("the change back was refused")
        return
    }
    #expect(back.chat?.agent == "claude" && back.chat?.model == FixtureHost.chatModelID && back.chat?.effort == FixtureHost.chatEffortID)
    #expect(back.events.first?.notice.text == "Claude Code from here. It continues its own session, with the 1 turn since it left.")
    #expect(back.events.first?.notice.subject == ".context/handoff/\(chatID)-2.md")

    // The same agent: nothing changes; the account while a change waits is refused.
    guard case .success(let same) = await world.updateChat(update("claude"), now: Date()) else {
        Issue.record("the same agent was refused")
        return
    }
    #expect(same.events.isEmpty && same.chat?.agent == "claude")
    let running = PhoneChatSample.tabs[1].id
    guard case .success(let waits) = await world.updateChat(update("codex", model: "gpt-test", chat: running), now: Date()) else {
        Issue.record("a change in a turn was refused")
        return
    }
    #expect(waits.chat?.nextAgent == "codex" && waits.chat?.agent == "claude" && waits.events.isEmpty)
    #expect(
        refusal(await world.updateChat(update(nil, account: "b", chat: running), now: Date()))
            == FixtureRefusal(code: .failedPrecondition, message: "Change the account after the agent changes."))
}

@Test func a1403_theTextsOfTheNoticeAreThoseOfSection7() {
    #expect(FixtureContent.agentChangedText(name: "Codex", model: "gpt-5.5", turns: 14, returning: false)
        == "Codex · gpt-5.5 from here. It has this chat as text (14 turns).")
    #expect(FixtureContent.agentChangedText(name: "OpenCode", model: "", turns: 1, returning: false)
        == "OpenCode from here. It has this chat as text (1 turn).")
    #expect(FixtureContent.agentChangedText(name: "Codex", model: "gpt-5.5", turns: 0, returning: false) == "Codex from here.")
    #expect(FixtureContent.agentChangedText(name: "Claude Code", model: "opus", turns: 6, returning: true)
        == "Claude Code from here. It continues its own session, with the 6 turns since it left.")
    #expect(FixtureContent.agentChangedText(name: "Claude Code", model: "opus", turns: 0, returning: true)
        == "Claude Code from here. It continues its own session.")
}
