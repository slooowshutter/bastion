import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A3002. The harness of its tests: a chat controller joined to the
// fixture's host of Chief (`ChiefSampleHost`, the host that both apps'
// fixtures use), on a host of five workspaces, one of each kind that 10.3
// tells apart: Chief's own, one Chief steers, one at "Chief drafts", one the
// owner steers, and a plain folder. Each command goes to that host and its
// events are folded into the host's work as an app folds them; a test can
// hold the answers to see what a click does while it is on its way.

let a3002Host = "home"
let a3002Base: UInt64 = ChiefSamples.nowMs

/// The workspaces of the harness, by what they are.
enum A3002Place {
    static let bastion = ChiefSamples.workProjectID
    static let notes = "p-notes"
    static let beijing = ChiefSamples.steeredWorkspaceID
    static let tokyo = ChiefSamples.draftedWorkspaceID
    static let seoul = "ws-seoul"
    static let notesFolder = "ws-notes"
    static let sessions = "ws-plan-sessions"
    static let beijingChat = ChiefSamples.steeredChatID
    static let tokyoChat = ChiefSamples.draftedChatID
    static let seoulChat = "chat-seoul-search"
    static let notesChat = "chat-notes"
    static let sessionsChat = "chat-plan-sessions"
    static let reviewChat = "chat-sessions-review"
}

// MARK: - The host

@MainActor
final class A3002Host {
    var sample: ChiefSampleHost
    var work: WorkState
    /// The host's clock, for the commands' times.
    var nowMs: UInt64
    /// Every command that reached the host, in order.
    private(set) var sent: [BNCommand.OneOf_Body] = []
    /// True: each answer waits in `waiting` until `release()`.
    var holds = false
    private var waiting: [@MainActor () -> Void] = []
    /// The next answer is this refusal, in the host's words.
    var refuseNext: String?
    /// The next decision runs and fails with this problem: the host answers
    /// the action as it ended, `FAILED` (CONTRACTS-30.md 5.2 step 4).
    var failNext: String?
    /// Called after the host's work changed.
    var onChange: @MainActor () -> Void = {}

    init(nowMs: UInt64 = a3002Base) {
        self.nowMs = nowMs
        var work = WorkState()
        var organization = BNOrganization()
        organization.organizationID = "o1"
        organization.name = "Personal"
        work.organizations = [organization]
        work.projects = [
            ChiefSamples.project(organizationID: "o1", nowMs: nowMs),
            Self.project(A3002Place.bastion, "Bastion", kind: .git),
            Self.project(A3002Place.notes, "notes", kind: .folder),
        ]
        let workspaces = [
            Self.workspace(A3002Place.beijing, "beijing", project: A3002Place.bastion, level: .chiefSteers),
            Self.workspace(A3002Place.tokyo, "tokyo", project: A3002Place.bastion, level: .chiefDrafts),
            Self.workspace(A3002Place.seoul, "seoul", project: A3002Place.bastion, level: .youSteer),
            Self.workspace(A3002Place.notesFolder, "notes", project: A3002Place.notes, level: .youSteer),
            Self.workspace(A3002Place.sessions, "sessions", project: A3002Place.bastion, level: .chiefSteers),
        ]
        work.workspaces = [ChiefSamples.workspace(nowMs: nowMs)] + workspaces
        work.chats = ChiefSamples.threads(nowMs: nowMs) + [
            Self.chat(A3002Place.beijingChat, A3002Place.beijing, "Fix the login", created: nowMs - 3_600_000),
            Self.chat(A3002Place.tokyoChat, A3002Place.tokyo, "Billing page", created: nowMs - 3_000_000),
            Self.chat(A3002Place.seoulChat, A3002Place.seoul, "Search the talks", created: nowMs - 2_000_000),
            Self.chat(A3002Place.notesChat, A3002Place.notesFolder, "Notes", created: nowMs - 1_000_000),
            Self.chat(A3002Place.sessionsChat, A3002Place.sessions, "Sessions", created: nowMs - 2_400_000),
            Self.chat(A3002Place.reviewChat, A3002Place.sessions, "Review the sign-out", created: nowMs - 600_000, parent: A3002Place.sessionsChat),
        ]
        sample = ChiefSampleHost(nowMs: nowMs, organizationID: "o1", workspaces: workspaces, opened: true)
        work.chief = sample.state
        self.work = work
    }

    /// A command, answered as the engine would, now or at `release()`.
    func send(_ command: BNCommand.OneOf_Body, done: @escaping @MainActor (DashboardCommands.Answer) -> Void) {
        sent.append(command)
        let answer: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if let words = self.refuseNext {
                self.refuseNext = nil
                return done(.failure(DashboardCommandFailure(words)))
            }
            if let problem = self.failNext, case .decideChiefAction(let decide) = command, var action = self.work.chief.action(decide.actionID) {
                self.failNext = nil
                action.state = .failed
                action.problem = problem
                action.endedMs = self.nowMs
                self.fold([.chiefActionUpserted(action)])
                return done(.success(.chiefAction(action)))
            }
            guard let answer = self.sample.answer(command, nowMs: self.nowMs) else {
                return done(.failure(DashboardCommandFailure("This host does not know the command.")))
            }
            self.fold(answer.events)
            if case .error(let error) = answer.result { return done(.failure(DashboardCommandFailure(error.message))) }
            done(.success(answer.result))
        }
        if holds { waiting.append(answer) } else { answer() }
    }

    /// The answers that wait, in order.
    func release() {
        let all = waiting
        waiting = []
        for answer in all { answer() }
    }

    /// Events of the host, folded as an app folds its `host` stream.
    func fold(_ events: [BNHostEvent.OneOf_Event]) {
        for event in events {
            var message = BNHostMessage()
            message.hostEvent.event = event
            WorkStore.reduce(&work, message)
        }
        onChange()
    }

    /// The decisions that reached the host.
    var decisions: [BNDecideChiefAction] {
        sent.compactMap { if case .decideChiefAction(let decide) = $0 { decide } else { nil } }
    }

    var levels: [BNSetWorkspaceLevel] {
        sent.compactMap { if case .setWorkspaceLevel(let set) = $0 { set } else { nil } }
    }

    private static func project(_ id: String, _ name: String, kind: BNProjectKind) -> BNProject {
        var project = BNProject()
        project.projectID = id
        project.name = name
        project.organizationID = "o1"
        project.kind = kind
        return project
    }

    private static func workspace(_ id: String, _ name: String, project: String, level: BNWorkspaceLevel) -> BNWorkspace {
        var workspace = BNWorkspace()
        workspace.workspaceID = id
        workspace.projectID = project
        workspace.name = name
        workspace.branch = project == A3002Place.notes ? "" : "bern/\(name)"
        workspace.state = .ready
        workspace.level = level
        if level != .youSteer { workspace.chiefThreadID = ChiefSamples.threadID }
        return workspace
    }

    private static func chat(_ id: String, _ workspace: String, _ title: String, created: UInt64, parent: String = "") -> BNChat {
        var chat = BNChat()
        chat.chatID = id
        chat.workspaceID = workspace
        chat.agent = "claude"
        chat.account = "a"
        chat.title = title
        chat.model = "opus"
        chat.effort = "high"
        chat.state = .idle
        chat.createdMs = created
        chat.activeMs = created
        chat.parentChatID = parent
        return chat
    }
}

// MARK: - The window

/// The window of the harness: the pane of the chat in front fills it.
@MainActor
final class A3002Shell: ChatHost {
    let content = FlippedView()
    let window: NSWindow?
    weak var chat: ChatController?
    private var panes: [String: NSView] = [:]

    init(size: NSSize) {
        _ = NSApplication.shared
        keepTheMainLoop()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        content.frame = NSRect(origin: .zero, size: size)
        window.contentView = content
        self.window = window
    }

    var frontChats: [String] { chat?.shown.map { [$0.chatID] } ?? [] }

    func setPanes(_ panes: [String: NSView], near: String?) {
        let given = Set(panes.values.map(ObjectIdentifier.init))
        for pane in self.panes.values where !given.contains(ObjectIdentifier(pane)) { pane.removeFromSuperview() }
        self.panes = panes
        for pane in panes.values {
            if pane.superview !== content { content.addSubview(pane) }
            pane.frame = content.bounds
        }
    }

    func setHeaderCenter(_ view: NSView?, width: CGFloat) {}
    func setSheet(_ view: NSView?) {}
}

/// A chat controller on the harness's host, showing one chat.
@MainActor
final class A3002Chat {
    let host: A3002Host
    let shell: A3002Shell
    let chat: ChatController
    /// The chats' states, as their streams would give them.
    var states: [String: ChatState] = [:]
    private(set) var workspaceID: String
    /// This Mac's clock, in milliseconds.
    var clockMs: UInt64

    init(_ workspaceID: String, _ chatID: String, size: NSSize = NSSize(width: 1000, height: 860), host: A3002Host = A3002Host()) {
        self.host = host
        self.workspaceID = workspaceID
        clockMs = host.nowMs
        shell = A3002Shell(size: size)
        chat = ChatController(shell: shell, defaults: nil)
        shell.chat = chat
        chat.selection = { [unowned self] in
            let work = self.host.work
            guard let workspace = work.workspaces.first(where: { $0.workspaceID == self.workspaceID }) else { return nil }
            return WorkSelection(hostID: a3002Host, workspace: workspace, project: work.projects.first { $0.projectID == workspace.projectID })
        }
        chat.hosts = { [unowned self] in [WorkHost(chip: HostChip(id: a3002Host, name: "Home Mac", shortName: "H", colorHex: "#7bc58f"), work: self.host.work)] }
        chat.sampleState = { [unowned self] id in
            self.states[id] ?? self.host.work.chats.first { $0.chatID == id }.map { record in
                var state = ChatState()
                state.chat = record
                return state
            }
        }
        chat.now = { [unowned self] in Date(timeIntervalSince1970: Double(self.clockMs) / 1000) }
        chat.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        chat.locale = Locale(identifier: "en_US_POSIX")
        chat.followsInBackground = false
        chat.sendChief = { [unowned self] command, hostID, done in
            #expect(hostID == a3002Host)
            self.host.send(command, done: done)
        }
        chat.changed = { [weak chat] in
            chat?.follow()
            chat?.render()
        }
        host.onChange = { [weak chat] in chat?.changed() }
        chat.select(chatID, inWorkspace: workspaceID)
        chat.follow()
        chat.render()
        layout()
    }

    var pane: ChatPaneView { chat.pane }
    var root: NSView { shell.content }

    func layout() {
        shell.content.layoutSubtreeIfNeeded()
        pane.layoutSubtreeIfNeeded()
        pane.applyOffScreen()
        pane.list.applyPending()
        pane.layoutSubtreeIfNeeded()
    }

    /// Another chat in front, of this workspace or another.
    func show(_ workspaceID: String, _ chatID: String) {
        self.workspaceID = workspaceID
        chat.select(chatID, inWorkspace: workspaceID)
        chat.changed()
        layout()
    }

    /// The pane of the chat drawn again from the host and from `states`, as at an event of its streams.
    func render() {
        for slot in chat.slots.values { slot.rowsAreStale = true }
        chat.render()
        layout()
    }

    /// The rows of the strip, by their ID.
    var rowIDs: [String] { pane.chiefStrip.rowViews.map(\.row.key.id) }

    func row(_ id: String) -> ChiefStripRowView? { pane.chiefStrip.view(of: id) }

    /// A click on a button of a row, as the owner's: false when it is off.
    @discardableResult
    func click(_ id: String) -> Bool {
        guard let button = find(root, id) as? ChiefStripButton, button.isEnabled else { return false }
        button.performClick(nil)
        layout()
        return true
    }

    /// The text of the message box.
    var box: String { pane.composerText?.string ?? "" }

    /// The owner types `text` in place of what the box holds.
    func type(_ text: String) {
        guard let view = pane.composerText else { return }
        shell.window?.makeFirstResponder(view)
        view.insertText(text, replacementRange: NSRange(location: 0, length: (view.string as NSString).length))
    }

    /// Return in the box, as the owner sends.
    func returnKey() throws {
        let window = try #require(shell.window)
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        _ = pane.composer.handleKey(key)
    }

    /// The window drawn into a PNG.
    func picture() throws -> Data {
        layout()
        return try Snapshotter.png(of: shell.content, size: shell.content.bounds.size)
    }

    func close() {
        shell.window?.close()
    }
}

// MARK: - The chats of the pictures

/// Builds a chat state from its events, in order.
struct A3002Log {
    var seq: UInt64 = 0
    var tsMs: UInt64
    var turn = "t1"
    var events: [BNAgentEvent] = []

    init(at tsMs: UInt64) {
        self.tsMs = tsMs
    }

    mutating func add(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
        seq += 1
        var event = BNAgentEvent()
        event.seq = seq
        event.tsMs = tsMs
        event.turnID = turn
        event.itemID = item
        event.body = body
        events.append(event)
    }

    /// A prompt of `author` that starts a turn: accepted, delivered, and its message.
    mutating func prompt(_ id: String, author: String = "", _ text: String, at ms: UInt64) {
        tsMs = ms
        turn = "turn-\(id)"
        queued(id, author: author, text)
        var delivered = BNPromptEvent()
        delivered.promptID = id
        delivered.state = .delivered
        add(.prompt(delivered))
        var item = BNItem()
        item.itemID = "prompt-\(id)"
        item.kind = .userMessage
        item.blocks = [Self.block(text)]
        var body = BNItemCompleted()
        body.item = item
        add(.itemCompleted(body), item: item.itemID)
        session(.running)
    }

    /// A prompt that waits in the queue.
    mutating func queued(_ id: String, author: String = "", _ text: String) {
        var prompt = BNPromptEvent()
        prompt.promptID = id
        prompt.state = .accepted
        prompt.author = author
        prompt.blocks = [Self.block(text)]
        add(.prompt(prompt))
    }

    /// An answer of the agent, `after` the last event.
    mutating func answer(_ id: String, _ text: String, after ms: UInt64 = 20_000, ends: Bool = true) {
        tsMs += ms
        var item = BNItem()
        item.itemID = id
        item.kind = .assistantText
        item.model = "claude-opus-5-5"
        item.text = text
        var body = BNItemCompleted()
        body.item = item
        add(.itemCompleted(body), item: id)
        guard ends else { return }
        var ended = BNTurnCompleted()
        ended.status = .completed
        ended.durationMs = ms
        add(.turnCompleted(ended))
        session(.idle)
    }

    mutating func session(_ state: BNSessionState) {
        var body = BNSessionStateChanged()
        body.state = state
        add(.sessionState(body))
    }

    func state(of record: BNChat) -> ChatState {
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = record
        ChatStore.reset(&state, reset)
        for event in events { ChatStore.apply(&state, event) }
        return state
    }

    static func block(_ text: String) -> BNPromptBlock {
        var block = BNPromptBlock()
        block.text = text
        return block
    }
}

enum A3002Words {
    static let chief = "From Chief, the owner's main agent, for the owner:"
    static let bastion = "From Bastion, not from the owner:"
    static let cli = "From the bastion command line, not from the app:"
    static let voice = "From the owner, by voice. His own words, as the ears heard them:"

    static let wakeLines = [
        "→ Bastion / beijing / Fix the login: the turn ended. Stage: building; next: the agent finishes. Last answer: The test server sets the session cookie now; 13 of the 14 login tests pass, and the last one waits for a fixture file.",
        "→ fitfight / lisbon: the new chat failed: The workspace lisbon is archived.",
        "→ Bastion / tokyo / Billing page: the owner wrote there.",
    ]
}

/// The thread "Get the login fix moving": the owner's ask, a message that
/// the voice agent passed on, a wake, and Chief at work on its answer.
@MainActor
func a3002ThreadState(_ host: A3002Host) -> ChatState {
    let minute: UInt64 = 60_000
    var log = A3002Log(at: a3002Base - 49 * minute)
    log.prompt(
        "t-p1",
        "Beijing's login fix stalled overnight. Get it moving.\n\nAnd tokyo's billing page should show euros: write that one for me to send, I want to read it first.",
        at: a3002Base - 49 * minute)
    log.answer(
        "t-a1",
        "Beijing stopped after its last turn: 11 of the 14 login tests pass, and the 3 that fail need a session cookie that the test server never sets. I'll steer it from here.\n\nTokyo is at **Chief drafts**, so the billing message waits for you above the message box.",
        after: 38_000)
    log.prompt(
        "t-p2", author: "voice",
        "\(A3002Words.voice)\n\n```\nalso the talks page, the button is too low on my phone, and I want to search my talks\n```\n\nThe voice agent's message (its reading of them, not his words):\n\n```\nThe owner wants the Talk button higher on small phones, and a search of his talks.\n```",
        at: a3002Base - 18 * minute)
    log.answer(
        "t-a2",
        "Two things on the Talks page, both in `Ideas/TalksPage.swift`, so they run one after the other. The plan is above the message box: open it, and start it when it reads right.",
        after: 41_000)
    log.prompt("t-p3", author: "bastion", "\(A3002Words.bastion)\n\n" + A3002Words.wakeLines.joined(separator: "\n"), at: a3002Base - 2 * minute)
    log.answer(
        "t-a3",
        "Beijing is one test away. I asked it to run the login tests again and paste what fails: that goes in a few seconds unless you undo it.\n\nLisbon is archived, so the check of the nightly build did not start. Say if you want it in another workspace.",
        after: 110_000, ends: false)
    let record = host.work.chats.first { $0.chatID == ChiefSamples.threadID } ?? BNChat()
    return log.state(of: record)
}

/// The chat "Sessions" of a lane of a plan: a task of Bastion, the owner, the
/// command line and Chief each wrote in it, and a message of Chief waits.
@MainActor
func a3002AuthorsState(_ host: A3002Host) -> ChatState {
    let minute: UInt64 = 60_000
    var log = A3002Log(at: a3002Base - 40 * minute)
    log.prompt(
        "s-p1", author: "bastion",
        "\(A3002Words.bastion)\n\nTask 1 of the plan \"After the login fix\": sign the other sessions out when the password changes. Change only what this needs, and run the project's own check.",
        at: a3002Base - 40 * minute)
    log.answer(
        "s-a1", "Done in `Account/Sessions.swift`: a change of password ends every other session, and the 4 new tests pass.", after: 260_000)
    log.prompt("s-p2", "Also log each sign-out in the audit trail, with the device's name.", at: a3002Base - 30 * minute)
    log.answer("s-a2", "Each sign-out is in the audit trail now, with the device's name and the time.", after: 95_000)
    log.prompt("s-p3", author: "cli", "\(A3002Words.cli)\n\nRebase on main before you push: main moved this morning.", at: a3002Base - 12 * minute)
    log.answer("s-a3", "Rebased on main: 3 new commits, no conflict. The check passes.", after: 48_000)
    log.prompt(
        "s-p4", author: "chief",
        "\(A3002Words.chief)\n\nKeep the audit change in a commit of its own, so the owner can read the sign-out part alone.",
        at: a3002Base - 4 * minute)
    log.answer("s-a4", "Split: the sign-out and the audit trail are two commits now.", after: 30_000, ends: false)
    log.queued("s-p5", author: "chief", "\(A3002Words.chief)\n\nThen start task 2: show the last sign-in on the Account page.")
    let record = host.work.chats.first { $0.chatID == A3002Place.sessionsChat } ?? BNChat()
    return log.state(of: record)
}

/// The nested chat that the agent of "Sessions" started with `run_agent`.
@MainActor
func a3002NestedState(_ host: A3002Host) -> ChatState {
    var log = A3002Log(at: a3002Base - 9 * 60_000)
    log.prompt(
        "n-p1", author: "agent",
        "Read the diff of this branch and list what could sign someone out by mistake. Five lines at most.",
        at: a3002Base - 9 * 60_000)
    log.answer(
        "n-a1",
        "1. A password reset by an admin signs out the owner's own session too.\n2. The audit trail never signs anyone out: no risk there.\n3. Nothing else in the diff ends a session.",
        after: 70_000)
    let record = host.work.chats.first { $0.chatID == A3002Place.reviewChat } ?? BNChat()
    return log.state(of: record)
}

/// Where the tests put their pictures: the shots of the tests, and the
/// card's own folder of shots for the lead.
func a3002Write(_ png: Data, _ name: String) throws {
    try png.write(to: shotsDir.appendingPathComponent(name))
    let card = repoRoot.appendingPathComponent("shots", isDirectory: true)
    if FileManager.default.fileExists(atPath: card.path) { try png.write(to: card.appendingPathComponent(name)) }
}
