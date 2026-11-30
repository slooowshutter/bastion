import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A42 (lead): the views of cards A37 to A41 joined to a host
// in memory that the test scripts, as card A35 joins the views of part 6:
// the agent of a new chat, the model picker and `list_models`, the answers
// of the approval cards, every button of a blocked chat (CONTRACTS-5.md
// 18.6), the agents sheet, the login terminal and its line, the restore
// that needs the owner, and the fixture mode with a Codex chat and an
// OpenCode chat. No window comes on the screen.

private let codexID = AgentSamples.codexChat.chatID
private let openCodeID = AgentSamples.openCodeChat.chatID

/// What the scripted host answers, beside its defaults.
private struct A42Script: Sendable {
    /// The answer of `check_agent` by agent ID. Missing: found, version
    /// "1.0", tested, logged in.
    var statuses: [String: BNAgentStatus] = [:]
    /// An error that `list_models` answers. `nil`: the models of the samples.
    var modelsError: String?
    /// The answer of `restore_checkpoint`, by the raw value of its `check`.
    /// Missing: a checkpoint.
    var restores: [Int: BNCommandResult.OneOf_Result] = [:]
    /// The answer of a command, before any other. `nil`: the defaults.
    var first: (@Sendable (BNCommand) -> BNCommandResult.OneOf_Result?)?
}

private func a42Answer(_ command: BNCommand, _ script: A42Script) -> BNCommandResult.OneOf_Result? {
    if let answer = script.first?(command) { return answer }
    switch command.body {
    case .checkAgent(let check)?:
        var status = script.statuses[check.agentID] ?? {
            var found = BNAgentStatus()
            found.found = true
            found.version = "1.0"
            found.tested = true
            found.login = .loggedIn
            return found
        }()
        status.agentID = check.agentID
        status.account = check.account
        return .agentStatus(status)
    case .openAgentLogin(let open)?:
        var terminal = BNTerminalInfo()
        terminal.terminalID = "term-\(open.agentID)"
        terminal.title = "\(open.agentID) login"
        return .terminal(terminal)
    case .listModels?:
        if let message = script.modelsError { return a35Error(.failedPrecondition, message) }
        return .models(AgentSamples.models)
    case .readProjectConfig?:
        return .projectConfig(AgentSamples.projectConfig)
    case .restoreCheckpoint(let restore)?:
        if let answer = script.restores[restore.check.rawValue] { return answer }
        var checkpoint = BNCheckpoint()
        checkpoint.n = restore.n + 1
        return .checkpoint(checkpoint)
    case .createChat(let create)?:
        var chat = BNChat()
        chat.chatID = "chat-new-\(create.agent)"
        chat.workspaceID = create.workspaceID
        chat.agent = create.agent
        chat.createdMs = 9_999_999_999_999
        return .chat(chat)
    case .updateChat(let update)?:
        var chat = AgentSamples.codexChat
        chat.chatID = update.chatID
        return .chat(chat)
    case .upsertAgent(let upsert)?:
        return .agent(upsert.agent)
    default:
        return nil
    }
}

/// `list_models { agent_id }` that a shown chat sends once per connection.
private let earlyList = "list_models agent"

/// The short name of a command, for the order of what the host got.
private func name(_ body: BNCommand.OneOf_Body?) -> String {
    switch body {
    case .checkAgent?: "check_agent"
    case .openAgentLogin?: "open_agent_login"
    case .retryChat?: "retry_chat"
    case .stopChat?: "stop_chat"
    case .updateChat?: "update_chat"
    // A shown chat may ask its agent's own list early (25 Nov 2026): that one is told apart, and left out of `sent()`.
    case .listModels(let list)?: list.chatID.isEmpty ? earlyList : "list_models"
    case .readProjectConfig?: "read_project_config"
    case .allowProjectConfig?: "allow_project_config"
    case .removeNestedRepo?: "remove_nested_repo"
    case .restoreCheckpoint?: "restore_checkpoint"
    case .createChat?: "create_chat"
    case .answerApproval?: "answer_approval"
    case .upsertAgent?: "upsert_agent"
    case .removeAgent?: "remove_agent"
    default: "other"
    }
}

private struct A42Dialer: TransportDialer {
    let host: A35Host

    func dial() async throws -> any Transport {
        A42Transport(host: host, link: await host.accept())
    }
}

private struct A42Transport: Transport {
    let host: A35Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// The fixture window with the Codex chat and the OpenCode chat, in a
/// window that is never shown, joined to a scripted host. What the chat
/// opens beside itself (a menu, a terminal, the editor, the Files drawer)
/// is written down here. Card A920: the window is the dock (`FixtureDock`).
@MainActor
private final class A42Bench {
    let window: FixtureDock
    let host = A35Host()
    let script = Shared(A42Script())
    let connection: Connection
    let pasteboard: NSPasteboard
    private var reader: Task<Void, Never>?
    private let nsWindow: NSWindow
    private let samples: @MainActor (String) -> ChatState?

    var menus: [(menu: NSMenu, anchor: NSView)] = []
    var terminals: [String] = []
    var files: [String] = []
    var folders: [String] = []
    var workspaceTerminals: [String] = []
    var confirmations = 0
    var confirms = true

    /// The dock window's title bar and dock, where its views are.
    var root: NSView { window.root }
    var chat: ChatController { window.chat }

    init(_ name: String) async throws {
        window = try FixtureDock.chat(agents: true)
        nsWindow = try #require(window.dock.window)
        pasteboard = testPasteboard("a42.\(name)")
        samples = window.chat.sampleState
        let script = script
        await host.set { command in a42Answer(command, script.value) }
        connection = Connection(
            dialer: A42Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await a35Until("the connection is ready") { ready }
        chat.popUpMenu = { [weak self] menu, anchor in self?.menus.append((menu, anchor)) }
        chat.pasteboard = pasteboard
        chat.confirmNewSession = { [weak self] done in
            self?.confirmations += 1
            done(self?.confirms ?? false)
        }
        chat.showTerminal = { [weak self] _, terminalID in self?.terminals.append(terminalID) }
        chat.openFile = { [weak self] path in self?.files.append(path) }
        chat.showFolder = { [weak self] path in self?.folders.append(path) }
        chat.openTerminalThere = { [weak self] _, workspaceID in self?.workspaceTerminals.append(workspaceID) }
        window.connect(connection)
        layout()
    }

    func stop() async {
        await connection.stop()
        reader?.cancel()
    }

    func layout() { root.layoutSubtreeIfNeeded() }

    /// The names of the commands that the host got, in order, but the early ask of an agent's own list.
    func sent() async -> [String] {
        await host.commands.map { name($0.body) }.filter { $0 != earlyList }
    }

    func commands<T>(_ pick: @escaping @Sendable (BNCommand.OneOf_Body) -> T?) async -> [T] {
        await host.commands.compactMap { $0.body.flatMap(pick) }
    }

    /// Waits until the host got `count` commands of this name.
    func waitFor(_ command: String, count: Int = 1) async throws {
        try await a35Until("the host got \(count) \(command)") { await self.sent().filter { $0 == command }.count >= count }
    }

    func select(_ chatID: String) {
        chat.send(ChatTabsAction.select(chatID))
        layout()
    }

    /// The chat on the screen is the Codex chat, blocked with one notice
    /// (`notice-1`). `lives`: its agent process still runs.
    func showBlocked(_ notice: BNNotice, lives: Bool = false) {
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = AgentSamples.codexChat
        reset.chat.state = lives ? .idle : .exited
        reset.chat.pendingApprovals = 0
        ChatStore.reset(&state, reset)
        var event = BNAgentEvent()
        event.seq = 1
        event.tsMs = 1_794_493_900_000
        event.body = .notice(notice)
        ChatStore.apply(&state, event)
        let samples = samples
        chat.sampleState = { $0 == codexID ? state : samples($0) }
        // Another chat and back: the list is made again from the new state.
        select(Fixture.chatIDs[1])
        select(codexID)
    }

    /// The titles of the buttons under `notice-1`.
    func noticeButtons() -> [String] {
        (0..<8).compactMap { index in find(root, ChatListID.noticeButton("notice-1", index)).map { shownText($0) } }
    }

    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
}

@MainActor
private func withA42(_ name: String, _ test: @MainActor (A42Bench) async throws -> Void) async throws {
    let bench = try await A42Bench(name)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

private func notice(_ text: String, action: String, subject: String = "", level: BNNoticeLevel = .error) -> BNNotice {
    var notice = BNNotice()
    notice.level = level
    notice.text = text
    notice.action = action
    notice.subject = subject
    return notice
}

// MARK: - The fixture mode

@MainActor @Test func a42_theFixtureHoldsACodexChatAndAnOpenCodeChat() throws {
    // Card A920: the sample on the dock; each chat is a dock tab.
    let window = try FixtureDock.chat(agents: true)
    let root = window.root
    let size = Theme.Metric.referenceSize

    // The Codex chat was active last: it shows, with the card of its approval.
    #expect(window.chat.shown?.chatID == codexID)
    for id in [Fixture.chatIDs[0], codexID, openCodeID] {
        #expect(window.view.panel(DockChatHost.panelID(id)) != nil, "the tab of \(id)")
    }
    // Card A921: the web's row has no agent chip; the composer knows the
    // agent, which heads the model's menu.
    #expect((find(root, ComposerID.box)?.superview as? ComposerView)?.model.agentName == "Codex")
    #expect(shownText(find(root, ComposerID.model)).contains("GPT-5.6-Sol"), "the name from the list of the engine")
    #expect(shownText(find(root, ComposerID.effort)).contains("High"))
    #expect(isShown(root, ChatBlockID.choice("0:2", "denyAndStop")) && text(root, ChatBlockID.choice("0:2", "denyAndStop")) == "Deny and stop")
    #expect(isShown(root, ChatBlockID.choice("0:2", "allowOnce")))
    let codex = try shoot(root, size: size, as: "a42-codex.png")
    #expect(inkShare(of: codex, background: Theme.Color.bg) > 0.02)

    // The OpenCode chat: the choices of the agent, and the line under them.
    window.chat.send(ChatTabsAction.select(openCodeID))
    root.layoutSubtreeIfNeeded()
    #expect(window.chat.shown?.chatID == openCodeID)
    #expect((find(root, ComposerID.box)?.superview as? ComposerView)?.model.agentName == "OpenCode")
    for choice in ["once", "always", "reject"] {
        #expect(isShown(root, ChatBlockID.choice("0:0", choice)), "the choice \(choice)")
    }
    #expect(text(root, ChatBlockID.denyNote("0:0")) == "This agent ends its turn after a deny.")
    #expect(find(root, ComposerID.account) == nil || !isShown(root, ComposerID.account), "no account capability: no account control (the web's row)")
    let openCode = try shoot(root, size: size, as: "a42-opencode.png")
    #expect(inkShare(of: openCode, background: Theme.Color.bg) > 0.02)

    // The plain sample is as before, with its agent.
    let plain = try FixtureDock.chat()
    #expect(plain.chat.shown?.chatID == Fixture.chatIDs[0])
    #expect(plain.view.panel(DockChatHost.panelID(codexID)) == nil && plain.view.panel(DockChatHost.panelID(openCodeID)) == nil)
    #expect((find(plain.root, ComposerID.box)?.superview as? ComposerView)?.model.agentName == "Claude Code")
    try shoot(plain.root, size: size, as: "a42-fixture.png")
}

// MARK: - The agent of a new chat (18.1)

@MainActor @Test func a42_theAgentMenuChecksEachAgentAndMakesAChatOfTheChosenOne() async throws {
    try await withA42("menu") { bench in
        // The host says that Codex is logged in now.
        bench.chat.send(ChatTabsAction.agentMenu)
        let opened = try #require(bench.menus.last)
        #expect(opened.anchor.identifier?.rawValue == ChatTabsID.agentMenu, "the menu opens under the arrow")
        let menu = opened.menu

        // `check_agent` for each agent, with the account that a new chat would get.
        try await bench.waitFor("check_agent", count: AgentSamples.agents.count)
        let checks = await bench.commands { if case .checkAgent(let check) = $0 { check } else { nil } }
        #expect(
            Dictionary(checks.map { ($0.agentID, $0.account) }, uniquingKeysWith: { first, _ in first }) == [
                "claude": "Claude Max 1", "codex": "Codex Pro", "opencode": "a", "codex-local": "", "gemini": "a",
            ])

        // The answers change the open menu: Codex is not blocked any more.
        try await a35Until("the menu shows the answers") {
            choiceItems(menu).first { $0.id == AgentMenuID.line("codex") }?.item.isEnabled == true
        }
        #expect(!choiceItems(menu).map(\.id).contains(AgentMenuID.note("codex")))
        #expect(choiceItems(menu).map(\.id).last == AgentMenuID.manage)

        // A line makes a chat of that agent, and "+" then takes it again.
        #expect(pickItem(menu, AgentMenuID.line("opencode")))
        try await bench.waitFor("create_chat")
        try await a35Until("the new chat shows") { bench.chat.shown?.chatID == "chat-new-opencode" }
        bench.chat.send(ChatTabsAction.new)
        try await bench.waitFor("create_chat", count: 2)
        let created = await bench.commands { if case .createChat(let create) = $0 { create } else { nil } }
        #expect(created.map(\.agent) == ["opencode", "opencode"] && created.allSatisfy { $0.workspaceID == Fixture.chatWorkspaceID })

        // "Manage agents…" opens the Settings window's Agents page with this host (card A948).
        let pages = Shared<[String]>([])
        bench.chat.part5.openAgentsPage = { hostID in pages.change { $0.append(hostID) } }
        #expect(pickItem(menu, AgentMenuID.manage))
        #expect(pages.value == [Fixture.workHostID] && bench.chat.part5.agentsHost == Fixture.workHostID && !bench.chat.hasSheet)
    }
}

@MainActor @Test func a42_aBlockedLineOfTheMenuLogsInOrChecksAgain() async throws {
    try await withA42("menu-blocked") { bench in
        // Gemini is not installed; Codex is logged out, as the host says too.
        var loggedOut = AgentSamples.statuses["codex"] ?? BNAgentStatus()
        loggedOut.login = .loggedOut
        bench.script.change { $0.statuses = ["codex": loggedOut, "gemini": AgentSamples.statuses["gemini"] ?? BNAgentStatus()] }
        bench.chat.send(ChatTabsAction.agentMenu)
        let menu = try #require(bench.menus.last?.menu)
        #expect(choiceItems(menu).first { $0.id == AgentMenuID.line("codex") }?.item.isEnabled == false)
        let gemini = choiceItems(menu).filter { $0.id.hasPrefix("agentMenu.button.gemini") }.map(\.item.title)
        #expect(gemini == ["Open a terminal on Home Mac", "Check again"], "an agent that the owner added has no install command")

        // "Log in…": `open_agent_login`, the terminal shows with the line of 18.5.
        #expect(pickItem(menu, AgentMenuID.button("codex", 0)))
        try await bench.waitFor("open_agent_login")
        let open = await bench.commands { if case .openAgentLogin(let open) = $0 { open } else { nil } }
        #expect(open.map(\.agentID) == ["codex"] && open.map(\.account) == ["Codex Pro"])
        try await a35Until("the terminal shows") { bench.terminals == ["term-codex"] }
        #expect(bench.chat.loginLine(ofTerminal: "term-codex") == "Follow the login of Codex below, then close this tab.")
        #expect(bench.chat.isAgentTerminal("term-codex"))

        // When the tab closes, the agent is checked again. No chat waits on it.
        let before = await bench.sent().filter { $0 == "check_agent" }.count
        bench.chat.terminalsListed(["term-codex"], onHost: Fixture.workHostID)
        bench.chat.terminalsListed([], onHost: Fixture.workHostID)
        try await bench.waitFor("check_agent", count: before + 1)
        #expect(!bench.chat.isAgentTerminal("term-codex"))
        #expect(await !bench.sent().contains("retry_chat"))

        // "Check again" of Gemini, and "Open a terminal on Home Mac" with no line.
        #expect(pickItem(menu, AgentMenuID.button("gemini", 1)))
        try await bench.waitFor("check_agent", count: before + 2)
        #expect(pickItem(menu, AgentMenuID.button("gemini", 0)))
        try await a35Until("the terminal of gemini shows") { bench.terminals.last == "term-gemini" }
        #expect(bench.chat.loginLine(ofTerminal: "term-gemini") == nil, "the host typed nothing: there is nothing to follow")
    }
}

// MARK: - The model picker (18.2)

@MainActor @Test func a42_theModelPickerAsksListModelsWhenItOpens() async throws {
    try await withA42("models") { bench in
        let menu = try #require(menuOf(bench.root, ComposerID.model))
        menu.delegate?.menuWillOpen?(menu)
        try await bench.waitFor("list_models")
        let asked = await bench.commands { if case .listModels(let list) = $0 { list } else { nil } }
        #expect(asked.map(\.chatID).filter { !$0.isEmpty } == [codexID], "besides the early ask of Codex's own list")
        try await a35Until("the models show") { choiceItems(menu).map(\.id).contains("gpt-6-astra") }

        // A choice is `update_chat` with the model, and nothing more.
        #expect(pickItem(menu, "gpt-6-astra"))
        try await bench.waitFor("update_chat")
        let updates = await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }
        #expect(updates.map(\.model) == ["gpt-6-astra"] && updates[0].chatID == codexID)
        #expect(pickItem(menuOf(bench.root, ComposerID.effort), "xhigh"))
        try await bench.waitFor("update_chat", count: 2)
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update.effort } else { nil } }.last == "xhigh")
        #expect(await !bench.sent().contains("retry_chat"))

        // A list that fails shows its reason and "Try again".
        bench.script.change { $0.modelsError = "Codex lists no model for this account." }
        menu.delegate?.menuWillOpen?(menu)
        try await bench.waitFor("list_models", count: 2)
        try await a35Until("Try again shows") { choiceItems(menu).map(\.id).contains(ComposerID.retryModels) }
        #expect(menu.items.contains { $0.attributedTitle?.string == "Codex lists no model for this account." })
        #expect(pickItem(menu, ComposerID.retryModels))
        try await bench.waitFor("list_models", count: 3)
    }
}

// MARK: - Approvals (18.3)

@MainActor @Test func a42_anApprovalCardAnswersWithItsChoiceOrDenyAndStop() async throws {
    try await withA42("approvals") { bench in
        func answers() async -> [[String]] {
            await bench.commands { body -> [String]? in
                guard case .answerApproval(let answer) = body else { return nil }
                return [answer.chatID, answer.requestID, "\(answer.decision)", answer.choiceID]
            }
        }
        // Codex: "Deny and stop" is a decision of its own.
        #expect(press(bench.root, ChatBlockID.choice("0:2", "denyAndStop")))
        try await a35Until("the answer") { await answers() == [[codexID, "0:2", "denyAndStop", ""]] }
        // Return takes the first button that allows, Escape the first that denies.
        // The lead: each answer goes in a task of its own, so the next key
        // waits for the answer before it (two at once could reach the host
        // in either order, about one run in three).
        #expect(bench.chat.handleKey(try bench.key(36, "\r")))
        try await a35Until("the answer of Return") { await answers().count == 2 }
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try await a35Until("the keys") { await answers().count == 3 }
        #expect(await Array(answers().suffix(2)) == [[codexID, "0:2", "allowOnce", ""], [codexID, "0:2", "deny", ""]])

        // OpenCode: a choice goes with its ID and its kind.
        bench.select(openCodeID)
        #expect(press(bench.root, ChatBlockID.choice("0:0", "always")))
        try await a35Until("the choice") { await answers().count == 4 }
        #expect(await answers().last == [openCodeID, "0:0", "allowSession", "always"])
        #expect(bench.chat.handleKey(try bench.key(36, "\r")))
        try await a35Until("the answer of Return to a choice") { await answers().count == 5 }
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try await a35Until("the keys of the choices") { await answers().count == 6 }
        #expect(await Array(answers().suffix(2)) == [[openCodeID, "0:0", "allowOnce", "once"], [openCodeID, "0:0", "deny", "reject"]])

        // A request with no usable choice: one "Deny"; Return answers nothing.
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = AgentSamples.openCodeChat
        ChatStore.reset(&state, reset)
        var event = BNAgentEvent()
        event.seq = 1
        event.tsMs = 1_794_493_900_000
        event.body = .approvalRequested(AgentSamples.noChoiceApproval)
        ChatStore.apply(&state, event)
        let samples = bench.chat.sampleState
        bench.chat.sampleState = { $0 == openCodeID ? state : samples($0) }
        bench.select(Fixture.chatIDs[1])
        bench.select(openCodeID)
        #expect(!bench.chat.handleKey(try bench.key(36, "\r")))
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try await a35Until("the deny") { await answers().count == 7 }
        #expect(await answers().last == [openCodeID, "0:5", "deny", ""])
        #expect(press(bench.root, ChatBlockID.choice("0:5", "deny")))
        try await a35Until("the click") { await answers().count == 8 }
    }
}

// MARK: - A blocked chat (18.6)

@MainActor @Test func a42_installAndLoginOpenTheTerminalAndTheChatGoesOnWhenItCloses() async throws {
    try await withA42("install") { bench in
        // `install`: copy, a terminal with nothing typed, check again.
        bench.showBlocked(notice("Codex is not installed on this host.", action: "install"))
        #expect(bench.noticeButtons() == ["Copy the install command", "Open a terminal on Home Mac", "Check again"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.pasteboard.string(forType: .string) == "npm install -g @openai/codex")
        #expect(await bench.sent().isEmpty, "the app copies; it runs nothing")

        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 2)))
        try await bench.waitFor("retry_chat")
        #expect(await bench.sent() == ["check_agent", "retry_chat"], "found: the chat goes on")
        let check = await bench.commands { if case .checkAgent(let check) = $0 { check } else { nil } }
        #expect(check.first?.agentID == "codex" && check.first?.account == "a", "the account of the chat")

        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 1)))
        try await a35Until("the terminal shows") { bench.terminals == ["term-codex"] }
        #expect(bench.chat.loginLine(ofTerminal: "term-codex") == nil)
        // The tab closes before the program is there: no retry.
        bench.script.change { $0.statuses["codex"] = AgentSamples.statuses["gemini"] }
        bench.chat.terminalsListed(["term-codex"], onHost: Fixture.workHostID)
        bench.chat.terminalsListed([], onHost: Fixture.workHostID)
        try await bench.waitFor("check_agent", count: 2)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.sent().filter { $0 == "retry_chat" }.count == 1)

        // `login`: the terminal with the line of 18.5, then `retry_chat` when it closes.
        bench.script.change { $0.statuses = [:] }
        bench.showBlocked(notice("Codex is not logged in on account a.", action: "login"))
        #expect(bench.noticeButtons() == ["Log in…"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        try await a35Until("the login terminal shows") { bench.terminals.count == 2 }
        #expect(bench.chat.loginLine(ofTerminal: "term-codex") == "Follow the login of Codex below, then close this tab.")
        bench.chat.terminalsListed(["term-codex"], onHost: Fixture.workHostID)
        #expect(await bench.sent().last == "open_agent_login", "the tab is open: nothing yet")
        bench.chat.terminalsListed([], onHost: Fixture.workHostID)
        try await bench.waitFor("retry_chat", count: 2)
        #expect(await Array(bench.sent().suffix(2)) == ["check_agent", "retry_chat"])
        let retries = await bench.commands { if case .retryChat(let retry) = $0 { retry.chatID } else { nil } }
        #expect(retries == [codexID, codexID])
    }
}

@MainActor @Test func a42_newSessionChooseModelManageAgentsAndRetry() async throws {
    try await withA42("blocked") { bench in
        // `new_session`: the confirmation, then `update_chat` with `new_session`, then `retry_chat`.
        bench.showBlocked(notice("Codex could not find the session of this chat.", action: "new_session"))
        bench.confirms = false
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.confirmations == 1)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.sent().isEmpty, "the owner said no")
        bench.confirms = true
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        try await bench.waitFor("retry_chat")
        #expect(await bench.sent() == ["update_chat", "retry_chat"])
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.first?.newSession == true)

        // `choose_model`: the model picker opens; a choice is `update_chat`, then `retry_chat`.
        bench.showBlocked(notice("gpt-9 is not a model of Codex on this account.", action: "choose_model"))
        #expect(bench.noticeButtons() == ["Choose a model"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        let picker = try #require(bench.menus.last)
        #expect(picker.anchor.identifier?.rawValue == ComposerID.model, "the picker of the composer opens")
        picker.menu.delegate?.menuWillOpen?(picker.menu)
        try await bench.waitFor("list_models")
        try await a35Until("the models show") { choiceItems(picker.menu).map(\.id).contains("gpt-5.6-luna") }
        #expect(pickItem(picker.menu, "gpt-5.6-luna"))
        try await bench.waitFor("retry_chat", count: 2)
        #expect(await Array(bench.sent().suffix(2)) == ["update_chat", "retry_chat"])
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update.model } else { nil } }.last == "gpt-5.6-luna")

        // `retry`, and the hub that did not start in a process that lives.
        bench.showBlocked(notice("Codex does not answer.", action: "retry"))
        #expect(bench.noticeButtons() == ["Retry"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        try await bench.waitFor("retry_chat", count: 3)
        bench.showBlocked(notice("The tools of Bastion did not start in this chat.", action: "retry"), lives: true)
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        try await bench.waitFor("retry_chat", count: 4)
        #expect(await Array(bench.sent().suffix(2)) == ["stop_chat", "retry_chat"])

        // `manage_agents`: the agents sheet; the version of ACP also checks again.
        bench.showBlocked(notice("This agent speaks version 2 of ACP. Bastion speaks version 1.", action: "manage_agents"))
        #expect(bench.noticeButtons() == ["Manage agents…", "Check again"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 1)))
        try await bench.waitFor("retry_chat", count: 5)
        #expect(await Array(bench.sent().suffix(2)) == ["check_agent", "retry_chat"])
        // Card A948: the Settings window's Agents page, with the host of the chat; no sheet.
        let opened = Shared<[String]>([])
        bench.chat.part5.openAgentsPage = { hostID in opened.change { $0.append(hostID) } }
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(opened.value == [Fixture.workHostID])
        #expect(!bench.chat.hasSheet)
    }
}

@MainActor @Test func a42_startAnywayShowsTheFilesThenAllowsThemAndRetries() async throws {
    try await withA42("project-config") { bench in
        // A file: "Open the file", and "Start anyway".
        bench.showBlocked(AgentSamples.projectConfigNotice)
        #expect(bench.noticeButtons() == ["Open the file", "Start anyway"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.files == [".codex/config.toml"])

        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 1)))
        try await bench.waitFor("read_project_config")
        let read = await bench.commands { if case .readProjectConfig(let read) = $0 { read } else { nil } }
        #expect(read.first?.workspaceID == Fixture.chatWorkspaceID && read.first?.kind == .codex)
        try await a35Until("the files show") { find(bench.root, ProjectConfigID.file(".codex/hooks.json")) != nil }
        bench.layout()
        #expect(text(bench.root, ProjectConfigID.heading) == "Start Codex anyway?")
        #expect(shownText(find(bench.root, ProjectConfigID.sentence)) == NoticeActions.projectConfigSentence(agentName: "Codex"))
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a42-start-anyway.png")
        #expect(await bench.sent() == ["read_project_config"], "nothing is allowed before the owner says so")

        // The files changed meanwhile: the host refuses, and the files are read again.
        bench.script.change { script in
            script.first = { command in
                guard case .allowProjectConfig? = command.body else { return nil }
                return a35Error(.failedPrecondition, "The files changed. Read them again.")
            }
        }
        #expect(press(bench.root, ProjectConfigID.allow))
        try await bench.waitFor("read_project_config", count: 2)
        try await a35Until("the files show again") { find(bench.root, ProjectConfigID.allow).map { ($0 as? NSControl)?.isEnabled == true } == true }
        #expect(text(bench.root, ProjectConfigID.problem) == "The files changed. Read them again.")

        bench.script.change { $0.first = nil }
        #expect(press(bench.root, ProjectConfigID.allow))
        try await bench.waitFor("retry_chat")
        #expect(await Array(bench.sent().suffix(2)) == ["allow_project_config", "retry_chat"])
        let allowed = await bench.commands { if case .allowProjectConfig(let allow) = $0 { allow } else { nil } }
        #expect(allowed.last?.digest == AgentSamples.projectConfig.digest && allowed.last?.kind == .codex)
        #expect(!bench.chat.hasSheet)

        // A folder: "Show the folder". An empty subject: "Open a terminal there".
        bench.showBlocked(AgentSamples.notices[7])
        #expect(bench.noticeButtons() == ["Show the folder", "Start anyway"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.folders == [".opencode/"])
        bench.showBlocked(notice("This workspace has config of Codex that can start programs outside the sandbox: .codex/link.", action: "project_config"))
        #expect(bench.noticeButtons() == ["Open a terminal there", "Start anyway"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.workspaceTerminals == [Fixture.chatWorkspaceID])
        // "Cancel" of the confirmation allows nothing.
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 1)))
        try await bench.waitFor("read_project_config", count: 3)
        #expect(press(bench.root, ProjectConfigID.cancel))
        #expect(!bench.chat.hasSheet)
        #expect(await bench.sent().filter { $0 == "allow_project_config" }.count == 2)

        // `fix_on_host`: a terminal in the workspace, and "Retry".
        bench.showBlocked(AgentSamples.notices[8])
        #expect(bench.noticeButtons() == ["Open a terminal there", "Retry"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        #expect(bench.workspaceTerminals.count == 2)
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 1)))
        try await bench.waitFor("retry_chat", count: 2)
    }
}

@MainActor @Test func a42_aNestedRepositoryIsRemovedOrKept() async throws {
    try await withA42("nested") { bench in
        bench.showBlocked(AgentSamples.notices[9], lives: true)
        #expect(bench.noticeButtons() == ["Remove it", "Keep it"])
        #expect(press(bench.root, ChatListID.noticeButton("notice-1", 0)))
        try await bench.waitFor("remove_nested_repo")
        let removed = await bench.commands { if case .removeNestedRepo(let remove) = $0 { remove } else { nil } }
        #expect(removed.first?.workspaceID == Fixture.chatWorkspaceID && removed.first?.path == "vendor/scorer")
        try await a35Until("the buttons go") { bench.layout(); return bench.noticeButtons().isEmpty }
        #expect(find(bench.root, ChatListID.noticeText("notice-1")) != nil, "the notice stays")

        // "Keep it" in another chat: nothing goes to the host, and it holds after a look away.
        var state = AgentSamples.openCodeState()
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.tsMs = 1_794_493_900_000
        event.body = .notice(AgentSamples.notices[9])
        ChatStore.apply(&state, event)
        let rowID = "notice-\(event.seq)"
        let samples = bench.chat.sampleState
        bench.chat.sampleState = { $0 == openCodeID ? state : samples($0) }
        bench.select(openCodeID)
        #expect(press(bench.root, ChatListID.noticeButton(rowID, 1)))
        bench.layout()
        #expect(find(bench.root, ChatListID.noticeButton(rowID, 0)) == nil)
        bench.select(codexID)
        bench.select(openCodeID)
        #expect(find(bench.root, ChatListID.noticeButton(rowID, 0)) == nil)
        #expect(await bench.sent() == ["remove_nested_repo"])
    }
}

// MARK: - The agents sheet (18.4). Card A948: the Agents page of the Settings window.

@MainActor @Test func a42_theAgentsSheetAddsEditsAndRemovesAnEntry() async throws {
    try await withA42("agents") { bench in
        // The host answers as the samples, with a newer Claude Code.
        var statuses = AgentSamples.statuses
        statuses["claude"]?.version = "2.1.330"
        bench.script.change { $0.statuses = statuses }
        let opened = Shared<[String]>([])
        bench.chat.part5.openAgentsPage = { hostID in opened.change { $0.append(hostID) } }
        bench.chat.openAgentsSheet(onHost: Fixture.workHostID)
        #expect(opened.value == [Fixture.workHostID] && !bench.chat.hasSheet)
        let chat = bench.chat
        @MainActor func entries() -> [AgentEntryShown] { AgentEntryShown.entries(chat.agentsSection(onHost: Fixture.workHostID)) }
        @MainActor func entry(_ id: String) -> AgentEntryShown? { entries().first { $0.id == id } }
        for agent in AgentSamples.agents {
            #expect(entry(agent.agentID) != nil, "the row of \(agent.agentID)")
        }
        try await bench.waitFor("check_agent", count: AgentSamples.agents.count)
        try await a35Until("the answers show") { entry("claude")?.version == "2.1.330" }
        #expect(entry("gemini")?.version == "Not installed")
        #expect(entry("codex")?.buttons.first?.title == "Log in…", "a blocked status has the buttons of 18.1")

        // Add: the form, then `upsert_agent`, then the rows again.
        chat.send(AgentsSheetAction.add)
        let adding = AgentFormState(model: try #require(chat.agentsSection(onHost: Fixture.workHostID).form)) { chat.send($0) }
        #expect(adding.title == "Add an agent")
        adding.change { $0.name = "Amp" }
        adding.change { $0.command = "amp --acp" }
        adding.save()
        try await bench.waitFor("upsert_agent")
        let added = try #require(await bench.commands { if case .upsertAgent(let upsert) = $0 { upsert.agent } else { nil } }.first)
        #expect(added.agentID == "amp" && added.kind == .acp && added.name == "Amp" && added.command == ["amp", "--acp"])
        try await a35Until("the rows show again") { chat.agentsSection(onHost: Fixture.workHostID).form == nil }

        // Edit: the entry as it is, then its new name.
        chat.send(AgentsSheetAction.edit(agentID: "gemini"))
        let editing = AgentFormState(model: try #require(chat.agentsSection(onHost: Fixture.workHostID).form)) { chat.send($0) }
        #expect(editing.title == "Edit Gemini CLI")
        #expect(editing.draft.command == "gemini --experimental-acp")
        editing.change { $0.name = "Gemini" }
        editing.save()
        try await bench.waitFor("upsert_agent", count: 2)
        let edited = try #require(await bench.commands { if case .upsertAgent(let upsert) = $0 { upsert.agent } else { nil } }.last)
        #expect(edited.agentID == "gemini" && edited.name == "Gemini" && edited.env.map(\.name) == ["GEMINI_MODEL"])
        try await a35Until("the rows show again") { chat.agentsSection(onHost: Fixture.workHostID).form == nil }

        // Remove: `remove_agent`; a refusal of the host shows on its row.
        bench.script.change { script in
            script.first = { command in
                guard case .removeAgent? = command.body else { return nil }
                return a35Error(.failedPrecondition, "A chat names this agent.")
            }
        }
        chat.send(AgentsSheetAction.remove(agentID: "gemini"))
        try await bench.waitFor("remove_agent")
        try await a35Until("the reason shows") { entry("gemini")?.error == "A chat names this agent." }
        bench.script.change { $0.first = nil }
        chat.send(AgentsSheetAction.remove(agentID: "gemini"))
        try await bench.waitFor("remove_agent", count: 2)
        let removed = await bench.commands { if case .removeAgent(let remove) = $0 { remove.agentID } else { nil } }
        #expect(removed == ["gemini", "gemini"])
        try await a35Until("the reason goes") { entry("gemini")?.error == nil }

        // "Log in…" of an entry with a model provider: the line of 17.3, and the form goes.
        chat.send(AgentsSheetAction.edit(agentID: "codex-local"))
        let provider = AgentFormState(model: try #require(chat.agentsSection(onHost: Fixture.workHostID).form)) { chat.send($0) }
        provider.logIn()
        try await a35Until("the terminal shows") { bench.terminals == ["term-codex-local"] }
        #expect(
            bench.chat.loginLine(ofTerminal: "term-codex-local")
                == "Set up the provider local in the config of Codex, and its key as Codex asks for it. Then press Retry.")
        #expect(!bench.chat.hasSheet && chat.agentsSection(onHost: Fixture.workHostID).form == nil)
    }
}

/// The line above a terminal of `open_agent_login`: the bar at the top, the
/// terminal under it.
@MainActor @Test func a42_theLoginTerminalHasItsLineAboveIt() throws {
    let terminal = NSView()
    let line = "Follow the login of OpenCode below, then close this tab."
    let view = LoginTerminalView(terminal: terminal, line: line)
    let size = NSSize(width: 900, height: 300)
    _ = host(view, size: size)
    #expect(text(view, LoginTerminalBarID.text) == line)
    #expect(view.bar.frame == NSRect(x: 0, y: 0, width: size.width, height: Theme.Chat.loginBarHeight))
    #expect(terminal.frame == NSRect(x: 0, y: Theme.Chat.loginBarHeight, width: size.width, height: size.height - Theme.Chat.loginBarHeight))
}

// MARK: - A restore that needs the owner (section 16 rule 5)

@MainActor @Test func a42_restoreToHereShowsTheCheckNeededSheetAndItsTwoButtons() async throws {
    try await withA42("restore") { bench in
        func restores() async -> [BNRestoreCheckpoint] {
            await bench.commands { if case .restoreCheckpoint(let restore) = $0 { restore } else { nil } }
        }
        bench.script.change { $0.restores[BNCheckpointCheck.unspecified.rawValue] = .checkNeeded(AgentSamples.checkNeeded) }
        bench.chat.send(ChatListAction.restore(n: 4))
        bench.layout()
        #expect(press(bench.root, ChatShellID.restoreConfirm))
        try await a35Until("the question shows") { bench.layout(); return find(bench.root, CheckpointCheckID.checkThenRestore) != nil }
        let first = await restores()
        #expect(first.map(\.check) == [.unspecified] && first.first?.n == 4 && first.first?.chatID == codexID)
        #expect(text(bench.root, CheckpointCheckID.text) == "Checking checkpoint 4 takes about 2 minutes.")
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a42-check-needed.png")

        // "Check, then restore": `check` FULL, and the sheet goes.
        #expect(press(bench.root, CheckpointCheckID.checkThenRestore))
        try await a35Until("the second restore") { await restores().count == 2 }
        #expect(await restores().last?.check == .full)
        try await a35Until("the sheet goes") { !bench.chat.hasSheet }

        // "Restore without the check": its confirmation, then `check` NONE.
        bench.chat.send(ChatListAction.restore(n: 4))
        #expect(press(bench.root, ChatShellID.restoreConfirm))
        try await a35Until("the question shows again") { bench.layout(); return find(bench.root, CheckpointCheckID.noCheck) != nil }
        #expect(press(bench.root, CheckpointCheckID.noCheck))
        bench.layout()
        #expect(text(bench.root, CheckpointCheckID.heading) == "Restore without the check?")
        #expect(await restores().count == 3, "the first press only asks")
        #expect(press(bench.root, CheckpointCheckID.noCheck))
        try await a35Until("the restore with no check") { await restores().count == 4 }
        #expect(await restores().last?.check == BNCheckpointCheck.none)
        try await a35Until("the sheet goes") { !bench.chat.hasSheet }

        // A checkpoint that is gone: "Choose another checkpoint" takes the
        // owner to the message whose "Restore to here" restores the one before.
        // Card A921: the window at its lowest height, so the web's chat (its
        // text at 13.5 in a column of 1024) is taller than its list.
        try #require(bench.root.window).setContentSize(NSSize(width: Theme.Metric.referenceSize.width, height: Theme.Metric.windowMinHeight))
        bench.select(Fixture.chatIDs[0])
        let points = chatRows(ChatSamples.reference()).compactMap { row -> (id: String, n: UInt32)? in
            guard case .user(let user) = row, let n = user.restorePoint else { return nil }
            return (user.id, n)
        }
        let last = try #require(points.max { $0.n < $1.n })
        let before = try #require(points.filter { $0.n < last.n }.max { $0.n < $1.n })
        @MainActor func onScreen(_ id: String) -> Bool { find(bench.root, ChatListID.row(id)).map { !$0.visibleRect.isEmpty } ?? false }
        #expect(!onScreen(before.id), "the list shows the end of the chat")
        bench.script.change {
            $0.restores[BNCheckpointCheck.unspecified.rawValue] = a35Error(
                .failedPrecondition, "Checkpoint \(last.n) is gone from the repository. Choose another checkpoint.")
        }
        bench.chat.send(ChatListAction.restore(n: last.n))
        #expect(press(bench.root, ChatShellID.restoreConfirm))
        try await a35Until("the gone question") { bench.layout(); return text(bench.root, CheckpointCheckID.heading) == "Checkpoint \(last.n) is gone" }
        #expect(press(bench.root, CheckpointCheckID.chooseAnother))
        #expect(!bench.chat.hasSheet)
        bench.layout()
        #expect(onScreen(before.id) && isShown(bench.root, ChatListID.restore(before.id)), "the message of checkpoint \(before.n) is on the screen")
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a42-choose-another.png")
        #expect(await restores().count == 5)
    }
}

// MARK: - The row of the composer (review of A42, round 2)

/// The controls of the row of a composer that are on the screen, by their
/// identifier, with their frames in `composer`.
@MainActor
private func rowControls(_ composer: NSView) -> [(id: String, frame: NSRect)] {
    let ids = [
        ComposerID.model, ComposerID.effort, ComposerID.account, ComposerID.attach, ComposerID.send, ComposerID.stop,
        ComposerID.dictate, ComposerID.host,
    ]
    return ids.compactMap { id in
        guard let view = find(composer, id), !view.isHidden, view.superview != nil else { return nil }
        return (id, topFrame(view, in: composer))
    }
}

/// The pairs of controls of the row that touch, as "<id> & <id>".
@MainActor
private func overlaps(_ composer: NSView) -> [String] {
    let controls = rowControls(composer)
    var out: [String] = []
    for (index, first) in controls.enumerated() {
        for second in controls.dropFirst(index + 1) where first.frame.intersects(second.frame) {
            out.append("\(first.id) & \(second.id)")
        }
    }
    return out
}

/// True when every label under `root` shows its whole text.
@MainActor
private func isWhole(_ root: NSView?) -> Bool {
    guard let root else { return false }
    if let field = root as? NSTextField, let cell = field.cell, !cell.expansionFrame(withFrame: field.bounds, in: field).isEmpty { return false }
    return root.subviews.allSatisfy { isWhole($0) }
}

@MainActor @Test func a42_theComposerRowOfTheOpenCodeChatHasNoOverlapAtAnyWindowWidth() throws {
    let name = "opencode/deepseek-v4.1-flash-free"
    let sizes = [
        (Theme.Metric.referenceSize, "a42-opencode.png"),
        (NSSize(width: Theme.Metric.windowMinWidth, height: Theme.Metric.windowMinHeight), "a42-opencode-min.png"),
    ]
    for (size, shot) in sizes {
        let window = try FixtureDock.chat(agents: true)
        window.chat.send(ChatTabsAction.select(openCodeID))
        let root = window.root
        window.dock.window?.setContentSize(size)
        // The chats' group fills the dock (a double click on its tab), as design 15's chat filled its window.
        let chats = try #require(window.view.model.group(holding: DockChatHost.panelID(openCodeID))?.id)
        window.view.change { $0.maximize(chats) }
        root.layoutSubtreeIfNeeded()
        let composer = try #require(find(root, ComposerID.box)?.superview)
        #expect(overlaps(composer).isEmpty, "\(size.width): \(overlaps(composer))")
        // The model pill is at most its width, its name cut and whole in its tooltip.
        let model = try #require(find(composer, ComposerID.model))
        #expect(model.frame.width <= Theme.Chat.modelPillMaxWidth && model.toolTip == name)
        // The paperclip and "Runs on Home Mac" are whole (no account control: the web's row).
        #expect(isShown(composer, ComposerID.attach))
        #expect(isShown(composer, ComposerID.host) && !isCut(composer, ComposerID.host), "the row of the window has room for it")
        let box = topFrame(try #require(find(composer, ComposerID.box)), in: composer)
        #expect(rowControls(composer).allSatisfy { box.contains($0.frame) }, "every control is inside the box")
        try shoot(root, size: size, as: shot)
    }

    // A narrower composer: "Runs on <host>" goes first, then (card A921, the
    // web's row of A912) dictate, attach and the effort; then the model pill
    // gets narrower. Nothing overlaps.
    var model = ComposerModel()
    model.agentName = "OpenCode"
    model.capabilities = AgentSamples.openCodeChat.capabilities
    model.modelID = name
    model.account = "a"
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    var modelWidths: [CGFloat] = []
    for width in [Theme.Chat.composerMaxWidth + 2 * Theme.Chat.composerSidePadding, 440, 250] {
        let composer = ComposerView(model: model)
        _ = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
        #expect(overlaps(composer).isEmpty, "\(width): \(overlaps(composer))")
        let runsOn = isShown(composer, ComposerID.host)
        #expect(runsOn == (width > 600), "\(width): the text goes before the row is cut further")
        if runsOn { #expect(!isCut(composer, ComposerID.host)) }
        modelWidths.append(try #require(find(composer, ComposerID.model)).frame.width)
    }
    #expect(modelWidths[0] == Theme.Chat.modelPillMaxWidth && modelWidths[2] < modelWidths[1], "\(modelWidths)")

    // A short model name keeps its whole pill, as before.
    model.modelID = "gpt-5.6-sol"
    let plain = ComposerView(model: model)
    _ = host(plain, size: NSSize(width: Theme.Chat.composerMaxWidth + 2 * Theme.Chat.composerSidePadding, height: plain.preferredHeight))
    #expect(find(plain, ComposerID.model)?.toolTip == nil && cutLabels(plain).isEmpty && overlaps(plain).isEmpty)
}

// MARK: - The limit lines of the usage sheet (18.2)

@MainActor @Test func a42_theLimitLinesOfAnAccountAreForAChatWithLimits() async throws {
    try await withA42("usage") { bench in
        func sample(_ kind: String, _ account: String, _ window: String) -> BNLimitSample {
            var sample = BNLimitSample()
            sample.tsMs = 1_794_493_000_000
            sample.agent = kind
            sample.account = account
            sample.window = window
            sample.standardWindow = window
            sample.usedPercent = 40
            return sample
        }
        let samples = [
            sample("claude", "a", "claude-a"), sample("codex", "a", "codex-a"), sample("codex", "provider:local", "codex-local"),
            sample("acp", "a", "acp-a"), sample("claude", "b", "claude-b"), sample("", "a", "part-three-a"),
        ]
        bench.script.change { script in
            script.first = { command in
                guard case .limitHistory? = command.body else { return nil }
                var list = BNLimitSamples()
                list.samples = samples
                return .limitSamples(list)
            }
        }
        // A chat of part 3 (no capability: Claude Code has its limits), the
        // Codex chat (`limits`), a chat of an entry with a model provider and
        // the OpenCode chat (neither has `limits`).
        var partThree = BNChat()
        partThree.chatID = "chat-claude"
        partThree.agent = "claude"
        partThree.account = "a"
        var local = BNChat()
        local.chatID = "chat-local"
        local.agent = "codex-local"
        local.account = "provider:local"
        local.capabilities = ["model_list"]
        let chats = [partThree, AgentSamples.codexChat, local, AgentSamples.openCodeChat]
        let shown: Set<String> = ["claude-a", "codex-a", "claude-b", "part-three-a"]

        var wanted = UsageSheetModel()
        wanted.view = .limits
        wanted.range = .day
        let loaded = await UsageController.load(
            wanted, now: Date(timeIntervalSince1970: 1_794_493_380), timeZone: .gmt, names: [:], connection: bench.connection,
            showsLimits: UsageController.showsLimits(chats: chats, agents: AgentSamples.agents))
        #expect(Set(loaded.points.map(\.window)) == shown, "a line of an account whose chats have no `limits` is not drawn")

        // The sheet of the window asks with the chats of its host.
        let usage = UsageController(shell: bench.window.dock)
        usage.host = { (Fixture.workHostID, bench.connection) }
        usage.chatsAndAgents = { _ in (chats, AgentSamples.agents) }
        // Card A928: the Usage page shows and asks.
        usage.show()
        usage.send(.selectView(.limits))
        try await a35Until("the limits show") { usage.model?.view == .limits && usage.model?.isLoading == false && usage.model?.points.isEmpty == false }
        #expect(Set(usage.model?.points.map(\.window) ?? []) == shown)
        #expect(usage.model?.kindNames == UsageBoard.kindNames(agents: AgentSamples.agents), "the names of the agents of each kind")
    }
}

// MARK: - The login tab in the window (AppModel)

private final class A42Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private final class A42Poster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// A host in memory for the `AppModel`: the `host` stream starts with a
/// snapshot, the commands are answered as `a42Answer` does, and the test
/// sends the events of the `host` stream.
private actor A42AppHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = false
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    private(set) var subscribed = false
    private(set) var commands: [BNCommand] = []
    private let snapshot: BNHostSnapshot

    init(snapshot: BNHostSnapshot) { self.snapshot = snapshot }

    func accept() {
        queue = []
        open = true
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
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

    private func push(_ message: BNHostMessage) {
        if let frame = try? FrameCodec.encode(message) { push(frame) }
    }

    func cut() {
        guard open else { return }
        open = false
        push(nil as Data?)
    }

    func sendHost(_ event: BNHostEvent.OneOf_Event) {
        hostSeq += 1
        var message = BNHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        push(message)
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            hostHandle = subscribe.handle
            hostSeq = 0
            subscribed = true
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.epoch = 1
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = a42Answer(command, A42Script()) ?? .done(BNDone())
        default:
            return
        }
        push(reply)
    }
}

private struct A42AppDialer: TransportDialer {
    let host: A42AppHost

    func dial() async throws -> any Transport {
        await host.accept()
        return A42AppTransport(host: host)
    }
}

private struct A42AppTransport: Transport {
    let host: A42AppHost

    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

@MainActor @Test func a42_theLoginTabShowsInEveryWorkspaceWithItsLineAndTheChatGoesOnWhenItCloses() async throws {
    // The work of a host: two workspaces, the Codex chat in the first, the registry.
    var snapshot = BNHostSnapshot()
    var organization = BNOrganization()
    organization.organizationID = "o1"
    organization.name = "Fitfight"
    var project = BNProject()
    project.projectID = "p1"
    project.name = "fitfight"
    project.organizationID = "o1"
    project.kind = .git
    func workspace(_ id: String, _ name: String) -> BNWorkspace {
        var workspace = BNWorkspace()
        workspace.workspaceID = id
        workspace.projectID = "p1"
        workspace.name = name
        workspace.branch = "marc/\(name)"
        workspace.state = .ready
        return workspace
    }
    var chat = AgentSamples.codexChat
    chat.workspaceID = "w1"
    snapshot.organizations = [organization]
    snapshot.projects = [project]
    snapshot.workspaces = [workspace("w1", "standings"), workspace("w2", "lisbon")]
    snapshot.chats = [chat]
    snapshot.agents = AgentSamples.agents
    let server = A42AppHost(snapshot: snapshot)

    let root = URL(fileURLWithPath: "/tmp/pw-a42-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: root) }
    let config = AppConfig(
        enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
        hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    let suite = "bastion.test.a42.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let record = HostRecord(
        id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80",
        endpoint: .webSocket(url: try #require(URL(string: "ws://127.0.0.1:9/v1/socket"))), deviceID: "device-1")
    let tokens = A42Tokens()
    try tokens.setToken("token-1", forHost: record.id)
    // Card A920: the window is the dock; its views are in its title bar and dock.
    let dock = dockHost()
    let app = AppModel(config: config, tokens: tokens, defaults: defaults, dock: dock)
    app.chat.windowIsKey = { false }
    app.appIsActive = { false }
    let poster = A42Poster()
    app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { poster })
    app.dialer = { _ in A42AppDialer(host: server) }
    func sent() async -> [String] { await server.commands.map { name($0.body) }.filter { $0 != earlyList } }

    do {
        try await app.addHost(record)
        try await a35Until("the snapshot came") { app.work.hosts().first?.work.chats.isEmpty == false }
        app.work.show(workspaceID: "w1", onHost: record.id)
        try await a35Until("the Codex chat shows") { app.chat.shown?.chatID == codexID }

        // "Log in…" of the blocked chat: the host opens the terminal and lists it.
        app.chat.run(.logIn, rowID: "notice-1")
        try await a35Until("open_agent_login") { await sent().contains("open_agent_login") }
        var terminal = BNTerminalInfo()
        terminal.terminalID = "term-codex"
        terminal.name = "Codex login"
        terminal.state = .running
        terminal.createdMs = 1
        await server.sendHost(.terminalUpserted(terminal))
        try await a35Until("the tab shows and is selected") { app.host.model.selectedTabID == "term-codex" }
        #expect(app.host.model.tabs.first { $0.id == "term-codex" }?.title == "Codex login")
        // The chat stays in front; the terminal's tab is in front among the terminals (design 15: its Terminal drawer).
        let tab = "term:term-codex"
        #expect(dock.dockView.model.group(holding: tab)?.active == tab)
        let root = dock.rootView
        root.layoutSubtreeIfNeeded()
        #expect(text(root, LoginTerminalBarID.text) == "Follow the login of Codex below, then close this tab.")
        let bar = topFrame(try #require(find(root, LoginTerminalBarID.text)?.superview), in: root)
        let surface = try #require(app.surface(of: "term-codex"))
        #expect(bar.maxY <= topFrame(surface, in: root).minY + 0.5, "the line is above the terminal")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a42-login-tab.png")

        // Another workspace: the tab of the login is there too.
        app.work.show(workspaceID: "w2", onHost: record.id)
        try await a35Until("the other workspace shows") { app.work.selected?.workspace.workspaceID == "w2" }
        #expect(app.host.model.tabs.map(\.id).contains("term-codex"))
        #expect(await !sent().contains("check_agent"), "the tab is open: nothing is checked yet")

        // The tab closes: `check_agent`, then `retry_chat` of the blocked chat. Card A961: the agent's commands
        // sent from here on, in their order; the review's own reads (its poll of the diff while Changes shows,
        // CONTRACTS-6.md 4.3) can come between or after them, and are no part of this rule.
        let start = await server.commands.count
        var removed = BNTerminalRemoved()
        removed.terminalID = "term-codex"
        await server.sendHost(.terminalRemoved(removed))
        func agentCommands() async -> [String] { await Array(sent().dropFirst(start)).filter { $0 != "other" } }
        try await a35Until("check_agent then retry_chat") { await agentCommands().count >= 2 }
        #expect(await Array(agentCommands().prefix(2)) == ["check_agent", "retry_chat"], "the check first, then the retry")
        let checks = await server.commands.compactMap { if case .checkAgent(let check)? = $0.body { check } else { nil } }
        #expect(checks.map(\.agentID) == ["codex"] && checks.map(\.account) == ["a"])
        let retries = await server.commands.compactMap { if case .retryChat(let retry)? = $0.body { retry.chatID } else { nil } }
        #expect(retries == [codexID])
        #expect(!app.host.model.tabs.map(\.id).contains("term-codex") && !app.chat.isAgentTerminal("term-codex"))
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}

// MARK: - Two kinds that share an account name (review of A42, round 3)

@MainActor @Test func a42_theUsageSheetShowsClaudeAAndCodexAAsTwoLines() throws {
    let hour: UInt64 = 3_600_000
    // Monday 9 Nov 2026 00:00:00 UTC.
    let monday: UInt64 = 1_794_182_400_000
    func point(_ kind: String, _ account: String, _ window: String, _ percent: Double, at hours: UInt64) -> LimitPoint {
        LimitPoint(tsMs: monday + hours * hour, account: account, window: window, usedPercent: percent, kind: kind)
    }
    var model = UsageSheetModel()
    model.view = .limits
    model.range = .day
    model.fromMs = monday
    model.toMs = monday + 24 * hour
    model.kindNames = UsageBoard.kindNames(agents: AgentSamples.agents)
    model.points = [
        point("claude", "a", "session", 12, at: 2), point("claude", "a", "session", 34, at: 8), point("claude", "a", "session", 41, at: 14),
        point("codex", "a", "session", 55, at: 3), point("codex", "a", "session", 72, at: 9), point("codex", "a", "session", 88, at: 15),
        point("claude", "b", "session", 5, at: 4), point("claude", "b", "session", 9, at: 12),
    ]
    // Card A928: the ledger of the Usage page, where the sheet was.
    let bench = LedgerBench(model)
    let sheet = bench.sheet
    sheet.layoutSubtreeIfNeeded()
    #expect(isShown(sheet, UsageSheetID.chart))
    let png = try bench.shot("a42-usage-kinds.png")
    for index in 0..<3 {
        #expect(pixelCount(in: png, near: UsageLedger.seriesColors[index], tolerance: 10) > 20, "three lines: \(index)")
    }

    // The menu of the grid of the hours names each line, and the rise of
    // a line is of its kind alone.
    var hours = model
    hours.view = .hours
    sheet.model = hours
    sheet.layoutSubtreeIfNeeded()
    let items = choiceItems(menuOf(sheet, UsageSheetID.gridSource))
    #expect(items.map(\.item.title) == ["Tokens", "Claude Code · a · Session", "Codex · a · Session", "b · Session"])
    let codex = try #require(items.first { $0.item.title == "Codex · a · Session" }?.id)
    hours.gridSource = codex
    sheet.model = hours
    sheet.layoutSubtreeIfNeeded()
    // Codex "a" rose 17 points at 9 (55 to 72); Claude "a" rose 22 at 8.
    #expect(find(sheet, UsageSheetID.cell(0, 9))?.toolTip == "17.0%")
    #expect(find(sheet, UsageSheetID.cell(0, 8))?.toolTip == "0.0%", "the rise of Claude a is not on the grid of Codex a")
}
