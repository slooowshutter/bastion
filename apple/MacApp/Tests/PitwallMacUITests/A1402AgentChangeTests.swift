import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A1402: the agent of a chat changes in the middle, in the
// Mac app (CONTRACTS-14.md 8.2). The model menu's groups of the other
// agents ("Continue with <name>"), the line "<name> after this turn", the
// line of a change in the chat, the agents of the limit card, what a change
// drops, and the fixture's host.

private let codex = NewChatModel(agent: "codex", model: "", name: "Default", agentName: "Codex")
private let codexLive = NewChatModel(agent: "codex", model: "gpt-live", name: "GPT Live", agentName: "Codex")
private let openCode = NewChatModel(agent: "opencode", model: "", name: "Default", agentName: "OpenCode")
private let tieRule = Fixture.chatIDs[0]

/// The titles of the items of a menu, with the separators as "—".
@MainActor
private func titles(_ menu: NSMenu?) -> [String] {
    (menu?.items ?? []).map { $0.isSeparatorItem ? "—" : $0.title }
}

/// The composer of the pane of the chat in front.
@MainActor
private func composer(_ chat: ChatController) -> ComposerView { chat.pane.composer }

/// The hosts of a fixture window with the record of one chat changed: the
/// list of the fixture is its own, so a test changes it there.
@MainActor
private func change(_ chatID: String, in bench: A35Bench, _ edit: (inout PWChat) -> Void) {
    change(chatID, in: bench.window, edit)
}

@MainActor
private func change(_ chatID: String, in window: FixtureDock, _ edit: (inout PWChat) -> Void) {
    var hosts = window.chat.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID {
        for chat in hosts[index].work.chats.indices where hosts[index].work.chats[chat].chatID == chatID {
            edit(&hosts[index].work.chats[chat])
        }
    }
    let fixed = hosts
    window.work.hosts = { fixed }
    window.chat.hosts = { fixed }
    window.review.hosts = { fixed }
}

/// The answer of a host that keeps nothing: the chat that `update_chat` names.
private func updated(_ command: PWCommand) -> PWCommandResult.OneOf_Result? {
    guard case .updateChat(let update)? = command.body else { return nil }
    var chat = PWChat()
    chat.chatID = update.chatID
    chat.agent = update.agent
    chat.model = update.model
    return .chat(chat)
}

// MARK: - 8.2 point 1: the menu

@MainActor @Test func a1402_theGroupsOfTheOtherAgentsContinueThisChat() throws {
    _ = NSApplication.shared
    var model = ComposerModel()
    model.agentName = "Claude Code"
    model.modelID = "opus"
    model.newChatModels = [codex, codexLive, openCode]
    model.changesAgent = true
    let view = ComposerView(model: model)
    let seen = Seen<ComposerAction>()
    view.onAction = { seen.actions.append($0) }
    let menu = try #require(find(view, ComposerID.model)?.menu)
    let all = titles(menu)
    #expect(all.contains("Continue with Codex") && all.contains("Continue with OpenCode"))
    #expect(!all.contains { $0.hasPrefix("New ") }, "no row makes a new chat: \(all)")
    #expect(menu.items.first { $0.title == "Continue with Codex" }?.isEnabled == false, "a heading is no choice")
    // A row changes the agent of this chat, with its model.
    let row = try #require(menu.items.firstIndex { ($0.representedObject as? NewChatModel) == codexLive })
    menu.performActionForItem(at: row)
    #expect(seen.actions == [.switchAgent(codexLive)])
    #expect(view.model.modelID == "opus", "the model of this agent does not change")
}

@MainActor @Test func a1402_aChangeThatWaitsLeadsTheMenuAndChecksItsRow() throws {
    _ = NSApplication.shared
    var model = ComposerModel()
    model.agentName = "Claude Code"
    model.modelID = "opus"
    model.newChatModels = [codex, codexLive, openCode]
    model.changesAgent = true
    model.nextAgentName = "Codex"
    model.nextAgent = codexLive
    model.isRunning = true
    let view = ComposerView(model: model)
    let menu = try #require(find(view, ComposerID.model)?.menu)
    let first = try #require(menu.items.first)
    #expect(first.title == "Codex after this turn" && !first.isEnabled, "the first line, off")
    #expect(menu.items[1].isSeparatorItem)
    let checked = menu.items.filter { $0.state == .on && $0.representedObject is NewChatModel }
    #expect(checked.map { $0.representedObject as? NewChatModel } == [codexLive], "a check on the row of that agent's model")
    // The model of the agent of now keeps its own check.
    #expect(menu.items.contains { $0.state == .on && ($0.representedObject as? String) == "opus" })

    // In the web's look, as the owner sees it.
    let panel = ComposerMenuView(menu: menu, head: "Claude Code", width: Theme.Chat.modelMenuWebWidth)
    let png = try shoot(panel, size: NSSize(width: panel.menuWidth, height: panel.preferredHeight), as: "a1402-model-menu.png")
    try? png.write(to: URL(fileURLWithPath: "/tmp/p14-mac-model-menu.png"))

    // A change from the limit card or another device: the line, and no
    // check, since the engine picks the model (2.3).
    model.nextAgent = nil
    view.model = model
    let elsewhere = try #require(find(view, ComposerID.model)?.menu)
    #expect(elsewhere.items.first?.title == "Codex after this turn")
    #expect(!elsewhere.items.contains { $0.state == .on && $0.representedObject is NewChatModel }, "no row is checked")

    // No change waits: no line.
    model.nextAgentName = ""
    view.model = model
    let after = try #require(find(view, ComposerID.model)?.menu)
    #expect(!titles(after).contains { $0.hasSuffix("after this turn") })
    #expect(!after.items.contains { $0.state == .on && $0.representedObject is NewChatModel })
}

@MainActor @Test func a1402_aPickSendsUpdateChatWithTheAgentAndItsModel() async throws {
    try await withA35(answer: updated) { bench in
        bench.chat.send(ChatTabsAction.select(tieRule))
        bench.layout()
        let menu = try #require(find(composer(bench.chat), ComposerID.model)?.menu)
        #expect(composer(bench.chat).model.changesAgent)
        // The fixture's registry: Codex, OpenCode, "Codex local" and Gemini CLI after Claude Code.
        #expect(titles(menu).filter { $0.hasPrefix("Continue with ") } == [
            "Continue with Codex", "Continue with OpenCode", "Continue with Codex local", "Continue with Gemini CLI",
        ])
        let row = try #require(menu.items.firstIndex { ($0.representedObject as? NewChatModel)?.id == "codex-local/qwen3-coder-next" })
        menu.performActionForItem(at: row)
        try await a35Until("the change is at the host") { await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.count == 1 }
        let update = try #require(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.first)
        #expect(update.chatID == tieRule && update.agent == "codex-local" && update.hasAgent)
        #expect(update.model == "qwen3-coder-next" && update.hasModel)
        #expect(!update.hasAccount && !update.hasNewSession && !update.hasEffort)
        #expect(await bench.commands { if case .createChat(let create) = $0 { create } else { nil } }.isEmpty, "no new chat")
        #expect(bench.chat.part5.agentPicks[tieRule]?.id == "codex-local/qwen3-coder-next")

        // The turn runs: the host answered with `next_agent`. The menu leads
        // with the line, and the picked row has the check.
        change(tieRule, in: bench) { $0.nextAgent = "codex-local" }
        bench.window.work.changed()
        bench.layout()
        let next = try #require(composer(bench.chat).model.nextAgent)
        #expect(next.id == "codex-local/qwen3-coder-next" && composer(bench.chat).model.nextAgentName == "Codex local")
        let leading = try #require(find(composer(bench.chat), ComposerID.model)?.menu)
        #expect(leading.items.first?.title == "Codex local after this turn")
        #expect(leading.items.first { $0.state == .on && $0.representedObject is NewChatModel }?.title == "qwen3-coder-next")
    }
}

@MainActor @Test func a1402_aRefusedChangeShowsAsTheOtherPicksDo() async throws {
    try await withA35(answer: { command in
        guard case .updateChat? = command.body else { return nil }
        return a35Error(.failedPrecondition, "A nested chat keeps its agent.")
    }) { bench in
        bench.chat.send(ChatTabsAction.select(tieRule))
        bench.chat.send(ComposerAction.switchAgent(openCode))
        try await a35Until("the refusal shows") { bench.chat.lastError != nil }
        #expect(bench.chat.lastError == "The agent was not changed: A nested chat keeps its agent.")
        #expect(bench.chat.part5.agentPicks[tieRule] == nil, "no check for a change that was refused")
    }
}

@MainActor @Test func a1402_aNestedChatHasNoGroupsOfOtherAgents() throws {
    let window = try FixtureDock.chat(nested: true)
    window.chat.send(ChatTabsAction.select(Fixture.nestedChatID))
    window.root.layoutSubtreeIfNeeded()
    try #require(window.chat.shown?.chatID == Fixture.nestedChatID)
    #expect(composer(window.chat).model.newChatModels.isEmpty)
    #expect(!titles(find(composer(window.chat), ComposerID.model)?.menu).contains { $0.hasPrefix("Continue with ") })
    // Its parent has them.
    window.chat.send(ChatTabsAction.select(tieRule))
    window.root.layoutSubtreeIfNeeded()
    #expect(!composer(window.chat).model.newChatModels.isEmpty)
}

// MARK: - 8.2 point 2: the line in the chat

private func agentLine(_ id: String, subject: String) -> NoticeRow {
    var row = NoticeRow(id: id, gapAbove: .block, level: .info, text: "Codex · gpt-5.5 from here. It has this chat as text (3 turns).")
    row.action = "agent_changed"
    row.subject = subject
    return row
}

@MainActor @Test func a1402_theLineOfAChangeIsOneLineAcrossTheListWithItsButton() throws {
    let list = ChatListView()
    let seen = Seen<ChatListAction>()
    list.onAction = { seen.actions.append($0) }
    let window = host(list, size: Theme.Metric.referenceSize)
    _ = window
    list.setRows([.notice(agentLine("notice-4", subject: ".context/handoff/c1-1.md")), .notice(agentLine("notice-9", subject: ""))], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let line = try #require(find(cell, ChatListID.agentLine("notice-4")))
    #expect(line.frame.height == Theme.Chat.noticeButtonHeight, "one line, as high as its button")
    #expect(text(cell, ChatListID.noticeText("notice-4")) == "Codex · gpt-5.5 from here. It has this chat as text (3 turns).")
    let button = try #require(find(cell, ChatListID.noticeButton("notice-4", 0)) as? NSControl)
    #expect(labels(button) == ["Show what it got"])
    // A rule at each side, across the column: not a bubble.
    let rules = line.subviews.filter { $0.layer?.backgroundColor != nil && $0.frame.height == Theme.Chat.ruleHeight }
    #expect(rules.count == 2)
    #expect(rules.map(\.frame.minX).min() == 0 && rules.map(\.frame.maxX).max() == line.frame.width)
    let textFrame = try #require(find(cell, ChatListID.noticeText("notice-4"))).frame
    #expect(abs(textFrame.minX - (line.frame.width - button.frame.maxX)) <= 1, "the text and the button in the middle")
    #expect(press(cell, ChatListID.noticeButton("notice-4", 0)))
    #expect(seen.actions == [.notice(rowID: "notice-4", .openFile(".context/handoff/c1-1.md"))])

    // No handoff file: the line, with no button.
    let second = try #require(list.tableView.view(atColumn: 0, row: 1, makeIfNecessary: true))
    #expect(find(second, ChatListID.agentLine("notice-9"))?.frame.height == Theme.Chat.noticeLineHeight)
    #expect(find(second, ChatListID.noticeButton("notice-9", 0)) == nil)
}

@MainActor @Test func a1402_inANarrowColumnTheLineWrapsUnderItsRule() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 300, height: 400))
    _ = window
    list.setRows([.notice(agentLine("notice-4", subject: ".context/handoff/c1-1.md"))], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let line = try #require(find(cell, ChatListID.agentLine("notice-4")))
    let button = try #require(find(cell, ChatListID.noticeButton("notice-4", 0)))
    let words = try #require(find(cell, ChatListID.noticeText("notice-4")))
    #expect(words.frame.height > Theme.Chat.noticeLineHeight, "the text takes the lines it needs")
    #expect(button.frame.minY >= words.frame.maxY && button.frame.maxX <= line.frame.width)
    #expect(line.frame.height == button.frame.maxY)
}

@MainActor @Test func a1402_showWhatItGotOpensTheHandoffFileInTheChat() throws {
    let window = try FixtureDock.chat()
    var opened: [String] = []
    window.chat.openFile = { opened.append($0) }
    // "Review before merge" ends its turn on Claude Code, then goes on with
    // Codex: its chat and its record as the fixture's host leaves them.
    let review = Fixture.chatIDs[1]
    var state = try #require(window.chat.sampleState(review))
    var end = PWAgentEvent()
    end.seq = state.lastSeq + 1
    end.tsMs = 1_794_493_380_000 + 12_000
    end.turnID = "t1"
    var completed = PWTurnCompleted()
    completed.status = .completed
    completed.durationMs = 12_000
    end.body = .turnCompleted(completed)
    ChatStore.apply(&state, end)
    let record = try #require(window.chat.chats(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID).first { $0.chatID == review })
    let switched = Fixture.agentChange(record, to: AgentSamples.agents[1], model: "gpt-5.5", effort: "", accounts: [], seq: end.seq + 1, tsMs: end.tsMs + 5_000)
    for event in switched.events { ChatStore.apply(&state, event) }
    #expect(state.chat.state == .exited)
    let noticeID = "notice-\(end.seq + 1)"
    let samples = window.chat.sampleState
    window.chat.sampleState = { $0 == review ? state : samples($0) }
    change(review, in: window) { $0 = switched.chat }
    window.chat.send(ChatTabsAction.select(review))
    window.root.layoutSubtreeIfNeeded()
    let list = window.chat.pane.list
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let rows = ChatRows.make(state, timeZone: window.chat.timeZone, locale: window.chat.locale)
    let place = try #require(rows.firstIndex { $0.id == noticeID })
    #expect(place == rows.count - 1, "the old turns stay above the line")
    let cell = try #require(list.tableView.view(atColumn: 0, row: place, makeIfNecessary: true))
    #expect(text(cell, ChatListID.noticeText(noticeID)) == "Codex · gpt-5.5 from here. It has this chat as text (3 turns).")
    #expect(press(cell, ChatListID.noticeButton(noticeID, 0)))
    #expect(opened == [".context/handoff/\(review)-1.md"], "as the file of `project_config` opens")
    let png = try shoot(window.root, size: Theme.Metric.referenceSize, as: "a1402-agent-line.png")
    try? png.write(to: URL(fileURLWithPath: "/tmp/p14-mac-agent-line.png"))
}

// MARK: - 8.2 point 3: the limit card

@MainActor @Test func a1402_theLimitCardOffersTheOtherAgentsAfterTheAccounts() throws {
    var model = LimitWaitModel()
    model.text = "Account a is at its limit. It resets at 4:10 AM."
    model.otherAccounts = ["Claude Max 2"]
    model.otherAgents = [LimitAgent(agentID: "opencode", name: "OpenCode"), LimitAgent(agentID: "codex-local", name: "Codex local")]
    let view = LimitWaitView(model: model)
    let seen = Seen<LimitWaitAction>()
    view.onAction = { seen.actions.append($0) }
    view.frame = NSRect(x: 0, y: 0, width: 760, height: 0)
    view.frame.size.height = view.preferredHeight
    view.layoutSubtreeIfNeeded()
    let ids = view.subviews.compactMap { ($0 as? NSButton)?.identifier?.rawValue }
    #expect(ids == [LimitWaitID.continueOn("Claude Max 2"), LimitWaitID.continueOnAgent("opencode"), LimitWaitID.continueOnAgent("codex-local"), LimitWaitID.wait])
    #expect(text(view, LimitWaitID.continueOnAgent("opencode")) == "Continue on OpenCode")
    #expect(press(view, LimitWaitID.continueOnAgent("codex-local")))
    #expect(seen.actions == [.continueOnAgent("codex-local")])
    let png = try shoot(view, size: view.frame.size, as: "a1402-limit-card.png")
    try? png.write(to: URL(fileURLWithPath: "/tmp/p14-mac-limit-card.png"))

    // With no other account, the first agent is the main button.
    model.otherAccounts = []
    view.model = model
    let first = try #require(find(view, LimitWaitID.continueOnAgent("opencode")) as? NSButton)
    #expect(first.layer?.backgroundColor == Theme.Color.text.cgColor)
}

@MainActor @Test func a1402_continueOnAnAgentSendsTheAgentAloneAndChecksTheAgentsFirst() async throws {
    try await withA35(answer: updated) { bench in
        let root = bench.root
        let chatID = Fixture.chatIDs[2]
        change(chatID, in: bench) { $0.state = .limitWait }
        bench.chat.sampleState = { _ in nil }
        bench.chat.send(ChatTabsAction.select(chatID))
        bench.window.work.changed()
        bench.layout()
        // The sample statuses: Codex is logged out and Gemini CLI is not found.
        #expect(isOn(root, LimitWaitID.continueOnAgent("opencode")) && isOn(root, LimitWaitID.continueOnAgent("codex-local")))
        #expect(find(root, LimitWaitID.continueOnAgent("codex")) == nil && find(root, LimitWaitID.continueOnAgent("gemini")) == nil)
        #expect(find(root, LimitWaitID.continueOnAgent("claude")) == nil, "not the agent of the chat")
        try await a35Until("each agent is checked when the card appears") {
            await bench.commands { if case .checkAgent(let check) = $0 { check.agentID } else { nil } }.count == AgentSamples.agents.count
        }

        #expect(press(root, LimitWaitID.continueOnAgent("opencode")))
        try await a35Until("the change is at the host") { await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.count == 1 }
        let update = try #require(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.first)
        #expect(update.chatID == chatID && update.agent == "opencode")
        #expect(!update.hasModel && !update.hasEffort && !update.hasAccount, "2.3 gives the model")
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.isEmpty, "the engine starts the turn itself")
        #expect(await bench.commands { if case .checkAgent(let check) = $0 { check } else { nil } }.count == AgentSamples.agents.count, "asked once")
    }
}

// MARK: - 8.2 point 4: what a change of agent drops

@MainActor @Test func a1402_aChangeOfAgentDropsWhatTheOldAgentGave() async throws {
    try await withA35(answer: updated) { bench in
        let chatID = Fixture.chatIDs[2]
        change(chatID, in: bench) { $0.state = .limitWait }
        bench.chat.sampleState = { _ in nil }
        bench.chat.send(ChatTabsAction.select(chatID))
        bench.window.work.changed()
        bench.layout()
        bench.chat.setModelList(AgentSamples.models, ofChat: chatID, model: "")
        #expect(bench.chat.limitAccounts[chatID] == "a" && bench.chat.part5.modelLists[chatID] != nil)
        #expect(bench.chat.knownModelLists(of: "claude", onHost: Fixture.workHostID).count == 1)

        var record = try #require(bench.chat.chats(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID).first { $0.chatID == chatID })
        @MainActor func upsert(_ chat: PWChat) {
            var message = PWHostMessage()
            message.hostEvent.event = .chatUpserted(chat)
            bench.chat.receive(message, from: Fixture.workHostID)
        }
        // The same agent: nothing goes.
        upsert(record)
        record.title = "Tie badge copy, again"
        upsert(record)
        #expect(bench.chat.limitAccounts[chatID] == "a" && bench.chat.part5.modelLists[chatID] != nil)

        // Another agent: its model list, its limit and the pick that waited go.
        // Before the record comes, the host's list already names OpenCode,
        // and the list of Claude Code would pass for OpenCode's.
        change(chatID, in: bench) { $0.agent = "opencode" }
        #expect(bench.chat.knownModelLists(of: "opencode", onHost: Fixture.workHostID).count == 1)
        bench.chat.part5.agentPicks[chatID] = openCode
        record.agent = "opencode"
        upsert(record)
        #expect(bench.chat.knownModelLists(of: "opencode", onHost: Fixture.workHostID).isEmpty, "no list of Claude Code for a new OpenCode chat")
        #expect(bench.chat.part5.modelLists[chatID] == nil, "the models of Claude Code are not OpenCode's")
        #expect(bench.chat.limitAccounts[chatID] == nil)
        #expect(bench.chat.part5.agentPicks[chatID] == nil)
    }
}

// MARK: - 8.2 point 5: the fixture's host

@MainActor @Test func a1402_theFixtureHostAnswersAChangeOfAgentAsTheEngineDoes() throws {
    var chat = PWChat()
    chat.chatID = "c1"
    chat.agent = "claude"
    chat.account = "Claude Max 1"
    chat.model = "opus"
    chat.effort = "xhigh"
    chat.nativeSessionID = "s-claude"
    chat.state = .idle
    let agents = AgentSamples.agents
    var picks = Fixture.AgentPicks()
    func update(_ agent: String, model: String? = nil, edit: (inout PWUpdateChat) -> Void = { _ in }) -> PWUpdateChat {
        var update = PWUpdateChat()
        update.chatID = "c1"
        update.agent = agent
        if let model { update.model = model }
        edit(&update)
        return update
    }
    func message(_ result: PWCommandResult.OneOf_Result) -> String? {
        if case .error(let error) = result { return "\(error.code) \(error.message)" }
        return nil
    }

    // 2.1 rules 1 to 4.
    let missing = Fixture.updateChat(update("codex"), of: nil, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    #expect(message(missing.result) == "notFound no chat c1")
    let unknown = Fixture.updateChat(update("aider"), of: chat, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    #expect(message(unknown.result) == "notFound No agent aider.")
    var nested = chat
    nested.parentChatID = "c0"
    let keeps = Fixture.updateChat(update("codex"), of: nested, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    #expect(message(keeps.result) == "failedPrecondition A nested chat keeps its agent.")
    let withAccount = update("codex") { $0.account = "Codex Pro" }
    let both = Fixture.updateChat(withAccount, of: chat, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    #expect(message(both.result) == "invalidArgument Change the account after the agent changes.")

    // Rule 6, no turn runs: the change now, with the notice of the note and `EXITED`.
    let now = Fixture.updateChat(update("codex", model: "gpt-5.5"), of: chat, agents: agents, accounts: [a949Account("a3", "codex", "Codex Pro")], picks: &picks, seq: 7, tsMs: 5)
    guard case .chat(let changed) = now.result else {
        Issue.record("\(now.result)")
        return
    }
    #expect(changed.agent == "codex" && changed.model == "gpt-5.5" && changed.effort.isEmpty && changed.account == "Codex Pro")
    #expect(changed.nativeSessionID.isEmpty && changed.nextAgent.isEmpty && changed.state == .exited)
    #expect(changed.capabilities.contains("model_list"))
    #expect(now.events.map(\.seq) == [7, 8])
    guard case .notice(let notice)? = now.events.first?.body, case .sessionState(let exited)? = now.events.last?.body else {
        Issue.record("\(now.events)")
        return
    }
    #expect(notice.action == "agent_changed" && notice.level == .info && notice.subject == ".context/handoff/c1-1.md")
    #expect(notice.text == "Codex · gpt-5.5 from here. It has this chat as text (3 turns).")
    #expect(exited.state == .exited)
    // Without a model: section 7's text without it.
    let plain = Fixture.updateChat(update("opencode"), of: chat, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    if case .notice(let notice)? = plain.events.first?.body {
        #expect(notice.text == "OpenCode from here. It has this chat as text (3 turns).")
    } else {
        Issue.record("\(plain.events)")
    }

    // Rule 6, a turn runs: `next_agent`; the model and the effort of the
    // command are kept for that agent, and the change at the end of the
    // turn takes them.
    var running = chat
    running.state = .running
    let waits = Fixture.updateChat(update("codex", model: "gpt-5.5") { $0.effort = "high" }, of: running, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    guard case .chat(let waiting) = waits.result else {
        Issue.record("\(waits.result)")
        return
    }
    #expect(waiting.nextAgent == "codex" && waiting.agent == "claude" && waiting.model == "opus" && waits.events.isEmpty)
    #expect(picks["c1"]?["codex"]?.model == "gpt-5.5" && picks["c1"]?["codex"]?.effort == "high")
    let finishing = Fixture.finishAgentChange(waiting, agents: agents, picks: &picks, seq: 3, tsMs: 0)
    let finished = try #require(finishing)
    #expect(finished.chat.agent == "codex" && finished.chat.nextAgent.isEmpty && finished.events.count == 2)
    #expect(finished.chat.model == "gpt-5.5" && finished.chat.effort == "high", "2.3: the values the command left")
    if case .notice(let notice)? = finished.events.first?.body {
        #expect(notice.text == "Codex · gpt-5.5 from here. It has this chat as text (3 turns).")
    }
    #expect(picks["c1"]?["codex"] == nil, "used by the change")
    let none = Fixture.finishAgentChange(chat, agents: agents, picks: &picks, seq: 3, tsMs: 0)
    #expect(none == nil, "no change waits")

    // Rule 5: the agent of the chat calls a change that waits off.
    let off = Fixture.updateChat(update("claude"), of: waiting, agents: agents, picks: &picks, seq: 1, tsMs: 0)
    if case .chat(let back) = off.result {
        #expect(back.nextAgent.isEmpty && back.agent == "claude" && off.events.isEmpty)
    } else {
        Issue.record("\(off.result)")
    }
}

// MARK: - The review of part 14

@Test func a1402_theToolsOfTheDrawerAreKeyedByTheChatAndItsAgent() {
    var cache = ChatToolsCache()
    let claude = ChatToolsCache.Key(chatID: "c1", agent: "claude")
    let codex = ChatToolsCache.Key(chatID: "c1", agent: "codex")
    #expect(cache.needsRead(claude))
    cache.ask(claude)
    #expect(!cache.needsRead(claude) && cache.tools(for: claude) == nil)
    var tools = PWChatTools()
    tools.chatID = "c1"
    cache.received(tools, for: claude)
    #expect(cache.tools(for: claude) == tools)
    // The chat changes agent: the list is asked again, and the one of Claude
    // Code is never shown for Codex.
    #expect(cache.needsRead(codex) && cache.tools(for: codex) == nil)
    cache.ask(codex)
    #expect(!cache.needsRead(codex) && cache.tools(for: codex) == nil)
    // An answer of Claude Code that comes late shows for Claude Code only.
    cache.received(tools, for: claude)
    #expect(cache.tools(for: codex) == nil)
    cache.received(tools, for: codex)
    #expect(cache.tools(for: codex) == tools)
    #expect(cache.needsRead(ChatToolsCache.Key(chatID: "c2", agent: "codex")), "another chat")
}

@MainActor @Test func a1402_theFixtureWindowShowsAChangeOfAgentAndOneThatWaits() throws {
    let suite = "pitwall.test.a1402.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let dock = try Fixture.dockWindow(style: StyleModel(defaults: defaults), agentChange: true)
    let chat = try #require(dock.chat)
    let rows = ChatRows.make(chat.state, timeZone: chat.timeZone, locale: chat.locale)
    let lines = rows.compactMap { row -> NoticeRow? in
        if case .notice(let notice) = row, notice.action == "agent_changed" { return notice }
        return nil
    }
    #expect(lines.map(\.text) == [
        "Codex · gpt-5.5 from here. It has this chat as text (1 turn).",
        "Claude Code from here. It continues its own session, with the 1 turn since it left.",
    ])
    #expect(lines.map(\.subject) == [".context/handoff/\(tieRule)-1.md", ".context/handoff/\(tieRule)-2.md"])
    // Between the two turns of Claude Code, with the turn of Codex between them.
    let ids = rows.map(\.id)
    let first = try #require(ids.firstIndex(of: lines[0].id))
    let second = try #require(ids.firstIndex(of: lines[1].id))
    #expect(try #require(ids.firstIndex(of: "turn-t1")) < first && first < second && second < (ids.firstIndex(of: "prompt-p2") ?? ids.count))
    #expect(ids[first..<second].contains("turn-t-codex"))
    #expect(rows.last.map { if case .approval = $0 { true } else { false } } == true, "the approval stays last")

    // "Review before merge" runs, and goes on with Codex after its turn.
    chat.send(ChatTabsAction.select(Fixture.chatIDs[1]))
    dock.window?.contentView?.layoutSubtreeIfNeeded()
    let waiting = chat.pane.composer.model
    #expect(waiting.nextAgentName == "Codex" && waiting.nextAgent == nil, "the line, and no check: this app made no pick")
}
