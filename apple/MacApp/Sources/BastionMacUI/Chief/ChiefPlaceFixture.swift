import AppKit
import BastionKit

// Part 30, card A3001. Chief's place in the fixture's window (`BastionApp
// --fixture --chief`), which has no `DockAppHost` to follow the selected
// workspace: while the place is in front, the window's chats read Chief's
// workspace, its threads are the chat tabs beside the Sidebar, and "+" makes
// a thread on the fixture's host, as `create_chat` would. Each sample thread
// has a conversation of its own, at the fixture's pinned moment. Leaving puts
// the sample workspace's chats and layout back as they were.

@MainActor
final class ChiefPlaceFixture {
    private weak var window: DockWindowController?
    /// The threads that "+" made, with their empty state.
    private var made: [BNChat] = []
    private var states: [String: ChatState]
    /// What the window showed before the place: the chats' selection and the dock's layout.
    private var saved: (selection: @MainActor () -> WorkSelection?, layout: DockLayout, status: [StatusBarItem]?)?

    /// `nil` outside the fixture: a window whose chats are not the fixture's, or whose Chief's sample is off.
    init?(window: DockWindowController) {
        guard window.chiefSample?.isOn == true, let chat = window.chat, chat.shell is DockChatHost, let work = window.work else { return nil }
        self.window = window
        states = ChiefThreadSamples.states()
        // The threads that "+" makes are on the fixture's host from now on, for the work and for the chats.
        let workHosts = work.hosts
        work.hosts = { [weak self] in self?.adding(to: workHosts()) ?? workHosts() }
        let chatHosts = chat.hosts
        chat.hosts = { [weak self] in self?.adding(to: chatHosts()) ?? chatHosts() }
        let sampleState = chat.sampleState
        chat.sampleState = { [weak self] chatID in self?.states[chatID] ?? sampleState(chatID) }
    }

    private func adding(to hosts: [WorkHost]) -> [WorkHost] {
        guard !made.isEmpty, let hostID = window?.chiefSample?.hostID else { return hosts }
        return hosts.map { host in
            guard host.chip.id == hostID else { return host }
            var work = host.work
            work.chats += made.filter { chat in !work.chats.contains { $0.chatID == chat.chatID } }
            return WorkHost(chip: host.chip, work: work)
        }
    }

    /// `create_chat` in Chief's workspace, answered as the host would: a thread with nothing said yet. `nil` for any
    /// other command, which the fixture's Chief answers.
    func answer(_ command: BNCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer? {
        guard case .createChat(let create) = command, hostID == window?.chiefSample?.hostID,
            window?.work?.work(ofHost: hostID)?.isChiefWorkspace(create.workspaceID) == true
        else { return nil }
        var thread = BNChat()
        thread.chatID = "chat-chief-new-\(made.count + 1)"
        thread.workspaceID = create.workspaceID
        thread.agent = AgentKinds.orClaude(create.agent)
        thread.account = "a"
        thread.model = create.model.isEmpty ? "opus" : create.model
        thread.effort = create.effort
        thread.state = .idle
        // After the sample threads, in the order of their making.
        thread.createdMs = ChiefSamples.nowMs + UInt64(made.count + 1)
        thread.activeMs = thread.createdMs
        var state = ChatState()
        state.chat = thread
        states[thread.chatID] = state
        made.append(thread)
        return .success(.chat(thread))
    }

    /// Chief's workspace came in front: its threads are the chat tabs, beside the Sidebar.
    func enter() {
        guard let window, let chat = window.chat, let work = window.work else { return }
        let status = window.statusBar as? StatusBarSample
        if saved == nil { saved = (chat.selection, window.dock.model, status?.items) }
        chat.selection = { [weak work] in work?.selected }
        // The sample's bar names the sample workspace's branch, checks and servers: Chief's workspace has none.
        status?.items.removeAll { !Self.statusKept.contains($0.id) }
        let tabs = showTabs()
        window.dock.use(DockLayout.standard(left: [DockWorkShell.panelID], middle: tabs, right: [], bottom: []))
        chat.changed()
    }

    /// A thread was made: its tab opens where "+" was pressed, else beside the other threads, and comes in front.
    func threadsChanged() {
        guard saved != nil, let window else { return }
        let before = Set(window.dock.panels.map(\.id))
        let tabs = showTabs()
        let group = window.dock.takeExpectedGroup() ?? tabs.lazy.compactMap { window.dock.model.group(holding: $0)?.id }.first
        for tab in tabs where !before.contains(tab) || window.dock.model.group(holding: tab) == nil {
            window.dock.change { $0.add(tab, to: group) }
        }
        window.work?.render()
        window.chat?.changed()
    }

    /// The place went: the sample workspace's chats and layout are back.
    func leave() {
        guard let saved, let window, let chat = window.chat else { return }
        self.saved = nil
        chat.selection = saved.selection
        if let items = saved.status { (window.statusBar as? StatusBarSample)?.items = items }
        _ = showTabs()
        window.dock.use(saved.layout)
        chat.changed()
    }

    /// The items of the sample's status bar that are not the workspace's: the machine, what waits, the model, the
    /// window of the account and the notifications.
    private static let statusKept: Set<StatusBarItem.ID> = [.host, .needsYou, .working, .model, .usage, .fable, .reset, .notifications]

    /// The chats of the chats' selection as the dock's tabs: the new ones registered, the others forgotten. Returns
    /// their panels' IDs in their order.
    @discardableResult
    private func showTabs() -> [String] {
        guard let window, let chat = window.chat, let host = chat.shell as? DockChatHost, let selection = chat.selection() else { return [] }
        let records = chat.chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        let update = host.update(chats: records.map { (id: $0.chatID, title: $0.title.isEmpty ? "New chat" : $0.title) })
        for id in update.removed { window.dock.forget(id) }
        for panel in update.added { window.dock.register(panel) }
        return records.map { DockChatHost.panelID($0.chatID) }
    }
}

/// The conversations of the two sample threads of `ChiefSamples`, as the host's events build them, at the fixture's
/// moment (2:23 PM). "Get the login fix moving" works: its turn has just held a message for beijing.
enum ChiefThreadSamples {
    static func states(nowMs: UInt64 = ChiefSamples.nowMs) -> [String: ChatState] {
        let threads = ChiefSamples.threads(nowMs: nowMs)
        var states: [String: ChatState] = [:]
        for thread in threads {
            var state = ChatState()
            var reset = BNSessionReset()
            reset.chat = thread
            ChatStore.reset(&state, reset)
            let events = thread.chatID == ChiefSamples.threadID ? login(nowMs: nowMs) : walk(nowMs: nowMs)
            for event in events { ChatStore.apply(&state, event) }
            states[thread.chatID] = state
        }
        return states
    }

    /// "Get the login fix moving": the owner's ask, what Chief read and did, then his second word and the message that
    /// Chief has just sent, held for its undo.
    private static func login(nowMs: UInt64) -> [BNAgentEvent] {
        var log = ThreadLog(tsMs: nowMs - 3 * minute)
        log.open(
            turn: "t1", prompt: "p1",
            text: "Get the login fix moving on beijing, I want its PR today. And tokyo should show the billing totals in euros.")
        log.tsMs += 4_000
        log.call("tool-1", "mcp__bastion__overview", .read, title: "the overview of every workspace", after: 2_000)
        log.call("tool-2", "mcp__bastion__read_chat", .read, title: "beijing / Fix the login", after: 3_000)
        log.call("tool-3", "mcp__bastion__read_chat", .read, title: "tokyo / Billing page", after: 3_000)
        log.text(
            "text-1",
            """
            Two things, one in each workspace.

            - **beijing** found the cause: the session cookie was dropped on the redirect. 14 tests pass, 2 of them new. Its result is in Needs you.
            - **tokyo** is at Chief drafts, so its message is a draft: the three totals in euros, with a test for the rounding. It waits above tokyo's box for your Send.

            One question first, in Needs you: the Stripe account of tokyo is in dollars. Euros, dollars, or both?
            """, after: 22_000)
        log.end(after: 2_000)

        log.tsMs = nowMs - 12_000
        log.open(turn: "t2", prompt: "p2", text: "Looks right. Have beijing run the tests once more before it opens the PR.")
        log.tsMs += 6_000
        log.call("tool-4", "mcp__bastion__send", .mcp, title: "beijing / Fix the login", after: 2_000)
        log.text("text-2", "Sent to beijing / Fix the login. It runs in 5 s unless you undo it.", after: 2_000)
        return log.events
    }

    /// "Ten things from the walk": the owner's ten things, and the plan that Chief made of them, which runs.
    private static func walk(nowMs: UInt64) -> [BNAgentEvent] {
        var log = ThreadLog(tsMs: nowMs - 35 * minute)
        log.open(
            turn: "t1", prompt: "p1",
            text: """
                Ten things from my walk:
                1. The tab of a terminal cuts its title too early.
                2. The badge of a failed check is the wrong red.
                3. Copy on Needs you says "items", say "things".
                4. Ideas should start a workspace from a click.
                5. Show a badge on an idea that has a workspace.
                6. Share a chat as a link.
                7. Maybe a weekly summary by mail?
                8. Do we keep the old session table?
                9. Should the share link expire?
                10. The dark theme's code colors are too pale.
                """)
        log.tsMs += 5_000
        log.call("tool-1", "mcp__bastion__overview", .read, title: "the overview of every workspace", after: 3_000)
        log.call("tool-2", "mcp__bastion__propose_plan", .mcp, title: "Ten things from the walk", after: 4_000)
        log.text(
            "text-1",
            """
            I made a plan of the ten: a queue of the four small fixes (1, 2, 3, 10), Ideas start a workspace (4, then 5), and Share a chat (6). Each lane has its own workspace and PR, reviewed by Codex before you test.

            7 went to Ideas. 8: keep the table until the next release, as you said for beijing. 9 waits for your answer on the plan.
            """, after: 18_000)
        log.end(after: 2_000)
        return log.events
    }

    private static let minute: UInt64 = 60_000

    /// The stored events of a thread, numbered, each at its time.
    private struct ThreadLog {
        var tsMs: UInt64
        var seq: UInt64 = 0
        var turn = ""
        var events: [BNAgentEvent] = []

        init(tsMs: UInt64) {
            self.tsMs = tsMs
        }

        mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
            seq += 1
            var event = BNAgentEvent()
            event.seq = seq
            event.tsMs = tsMs
            event.turnID = turn
            event.itemID = item
            event.rawRef.segment = 1
            event.body = body
            events.append(event)
        }

        /// The events that open a turn: its checkpoint, its start, the owner's prompt, and the agent at work.
        mutating func open(turn id: String, prompt: String, text: String) {
            var checkpoint = BNCheckpointEvent()
            checkpoint.n = UInt32(events.count + 1)
            checkpoint.kind = .beforePrompt
            stored(.checkpoint(checkpoint))
            turn = id
            var started = BNTurnStarted()
            started.promptID = prompt
            stored(.turnStarted(started))
            var delivered = BNPromptEvent()
            delivered.promptID = prompt
            delivered.state = .delivered
            stored(.prompt(delivered))
            var block = BNPromptBlock()
            block.text = text
            var message = BNItem()
            message.itemID = "prompt-\(prompt)"
            message.kind = .userMessage
            message.blocks = [block]
            stored(.itemCompleted(completed(message)), item: message.itemID)
            stored(.sessionState(sessionState(.running)))
        }

        /// A call of one of Chief's tools, as it runs and then done.
        mutating func call(_ id: String, _ name: String, _ kind: BNToolKind, title: String, after ms: UInt64) {
            var item = BNItem()
            item.itemID = id
            item.kind = .toolCall
            item.name = name
            item.toolKind = kind
            item.title = title
            item.status = .running
            stored(.itemCompleted(completed(item)), item: id)
            tsMs += ms
            item.status = .completed
            stored(.itemCompleted(completed(item)), item: id)
        }

        mutating func text(_ id: String, _ text: String, after ms: UInt64) {
            tsMs += ms
            var item = BNItem()
            item.itemID = id
            item.kind = .assistantText
            item.model = "claude-opus-5-5"
            item.text = text
            stored(.itemCompleted(completed(item)), item: id)
        }

        /// The end of the turn: the agent waits again.
        mutating func end(after ms: UInt64) {
            tsMs += ms
            var ended = BNTurnCompleted()
            ended.status = .completed
            stored(.turnCompleted(ended))
            stored(.sessionState(sessionState(.idle)))
        }

        private func completed(_ item: BNItem) -> BNItemCompleted {
            var body = BNItemCompleted()
            body.item = item
            return body
        }

        private func sessionState(_ state: BNSessionState) -> BNSessionStateChanged {
            var body = BNSessionStateChanged()
            body.state = state
            return body
        }
    }
}
