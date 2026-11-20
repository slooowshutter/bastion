import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A959: the Dashboard's "Needs you" page. Scripted hosts (two
// machines) hold agents that ask (an approval of Claude Code, a question of
// the engine, a request of part 5, one whose chat the app does not hold, one
// in a workspace that moves), one whose last turn failed (with a notice that
// offers "Retry"), one that runs, and one in a workspace that moved away. The
// list, its order and its words; each button sends exactly what the chat's
// card sends, to the scripted host; a workspace that moves leaves its item
// off; an action is bound to its item; and, on a live chat, an answer clears
// the item here and in the chat. Never on the screen.

/// The moment of the scripted hosts: 2:23 PM, 12 November 2026, UTC.
let a959Now = Date(timeIntervalSince1970: 1_794_493_380)
let a959NowMs: UInt64 = 1_794_493_380_000
/// The `Welcome.host_id` of the second machine, where the moving workspace goes.
let a959WorkHostID = "host-id-work"

func a959Chat(_ id: String, _ workspace: String, state: PWSessionState = .requiresAction, minutesAgo: UInt64, approvals: UInt32 = 1) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.agent = "claude"
    chat.title = "Chat \(id)"
    chat.model = "opus"
    chat.state = state
    chat.pendingApprovals = state == .requiresAction ? approvals : 0
    chat.createdMs = a959NowMs - 3_600_000
    chat.activeMs = a959NowMs - minutesAgo * 60_000
    return chat
}

func a959Workspace(_ id: String, _ name: String, state: PWWorkspaceState = .ready) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p-app"
    workspace.name = name
    workspace.branch = "bern/\(id)"
    workspace.state = state
    workspace.createdMs = 1
    return workspace
}

func a959Request(
    _ id: String, tool: String = "Bash", input: String = #"{"command":"swift test","description":"the tests"}"#, server: String = "",
    options: [PWApprovalOption] = [], choices: [(String, String, PWApprovalOption)] = [], cut: Bool = false
) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = tool
    request.title = tool
    request.inputJson = input
    request.inputCut = cut
    request.server = server
    request.options = options
    request.choices = choices.map { id, label, kind in
        var choice = PWApprovalChoice()
        choice.id = id
        choice.label = label
        choice.kind = kind
        return choice
    }
    return request
}

/// A chat that asks: its words, then its approvals.
func a959Asking(_ chat: PWChat, said: String, _ requests: [PWApprovalRequested]) -> ChatState {
    var state = ChatState()
    state.chat = chat
    var text = PWItem()
    text.itemID = "say-\(chat.chatID)"
    text.kind = .assistantText
    text.text = said
    state.entries = [ChatEntry(id: text.itemID, turnID: "t1", tsMs: chat.activeMs, body: .item(text))]
    state.approvals = requests.map { ChatApproval(itemID: "tool-\($0.requestID)", request: $0) }
    return state
}

/// A chat whose last turn failed, then a notice of the engine for that turn that offers "Retry".
func a959Failed(_ chat: PWChat) -> ChatState {
    var state = ChatState()
    state.chat = chat
    var turn = ChatTurn()
    var completed = PWTurnCompleted()
    completed.status = .failed
    completed.errorMessage = "npm exited with 1"
    turn.completed = completed
    var notice = PWNotice()
    notice.level = .error
    notice.text = "The build failed on Work Mac."
    notice.action = "retry"
    state.entries = [
        ChatEntry(id: "turn-t1", turnID: "t1", tsMs: chat.activeMs, body: .turn(turn)),
        ChatEntry(id: "notice-9", turnID: "t1", tsMs: chat.activeMs, body: .notice(notice)),
    ]
    return state
}

/// The host took the answers of a chat: its approvals leave its state, and it works again.
@MainActor
func a959Resolve(_ box: A959States, _ chatID: String) {
    box.states[chatID]?.approvals = []
    box.states[chatID]?.chat.state = .running
    box.states[chatID]?.chat.pendingApprovals = 0
}

/// The sample states and the clock, which a test can change.
@MainActor
final class A959States {
    var states: [String: ChatState] = [:]
    var now = a959Now
    /// The monotonic clock of the delays (card A959d), moved with `now`.
    var uptime: TimeInterval = 1_000

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        uptime += seconds
    }
}

/// Two machines. On the first: "Alpha" (one that asks to run the tests, one whose chat the app does not hold),
/// "Beta" (a question of the engine, a request of part 5, one that runs), "Moving" (one that asks, one that failed,
/// its workspace moving to Work Mac) and "Gone" (moved away). On the second: "Gamma" (one whose last turn failed).
@MainActor
func a959Hosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var home = WorkState()
    var project = PWProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    home.projects = [project]
    var moving = a959Workspace("w-move", "Moving", state: .moving)
    moving.step = .moveOut
    moving.movedToHostID = a959WorkHostID
    var gone = a959Workspace("w-gone", "Gone", state: .moved)
    gone.movedToHostID = a959WorkHostID
    home.workspaces = [a959Workspace("w-alpha", "Alpha"), a959Workspace("w-beta", "Beta"), moving, gone]
    let ask = a959Chat("c-ask", "w-alpha", minutesAgo: 2)
    let engine = a959Chat("c-engine", "w-beta", minutesAgo: 10)
    let five = a959Chat("c-five", "w-beta", minutesAgo: 3)
    let move = a959Chat("c-move", "w-move", minutesAgo: 1)
    let moveFail = a959Chat("c-mfail", "w-move", state: .idle, minutesAgo: 50)
    home.chats = [
        ask, a959Chat("c-wait", "w-alpha", minutesAgo: 5), engine, five, a959Chat("c-run", "w-beta", state: .running, minutesAgo: 1), move, moveFail,
        a959Chat("c-gone", "w-gone", minutesAgo: 9),
    ]
    var other = WorkState()
    other.projects = [project]
    other.workspaces = [a959Workspace("w-gamma", "Gamma")]
    let fail = a959Chat("c-fail", "w-gamma", state: .idle, minutesAgo: 40)
    other.chats = [fail]
    box.states = [
        "c-ask": a959Asking(ask, said: "I will run the tests on this Mac. Then I report what fails.", [a959Request("req-a")]),
        "c-engine": a959Asking(
            engine, said: "", [a959Request("req-e", tool: "search", input: #"{"query":"tie-break"}"#, server: "notion", options: [.allowOnce, .allowAlways, .deny])]),
        "c-five": a959Asking(
            five, said: "",
            [a959Request("req-5", tool: "edit", input: #"{"path":"README.md"}"#, choices: [("c1", "Allow once", .allowOnce), ("c2", "Always allow", .allowSession), ("c3", "Reject", .deny)])]),
        "c-move": a959Asking(move, said: "I will push the branch.", [a959Request("req-m", input: #"{"command":"git push"}"#)]),
        "c-mfail": a959Failed(moveFail),
        "c-fail": a959Failed(fail),
    ]
    return [WorkHost(chip: chips[0], work: home), WorkHost(chip: chips[1], work: other)]
}

/// Design 15's fixture window on `hosts`, never shown, its Dashboard on "Needs you" at the box's moment.
@MainActor
func a959Window(_ box: A959States, hosts make: (([HostChip], A959States) -> [WorkHost])? = nil) throws -> (window: FixtureDock, dashboard: DashboardController) {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState())
    let hosts = (make ?? a959Hosts)(model.hosts, box)
    window.work.hosts = { hosts }
    window.chat.hosts = { hosts }
    window.review.hosts = { hosts }
    window.chat.sampleState = { box.states[$0] }
    window.chat.nameOfHostID = { $0 == a959WorkHostID ? "Work Mac" : nil }
    window.refresh()
    let dashboard = try #require(window.dock.controller.dashboard)
    dashboard.model.clock = { box.now }
    dashboard.model.needsYou.uptime = { box.uptime }
    dashboard.model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    window.dock.controller.openDashboard(page: .needsYou)
    dashboard.model.refresh()
    window.root.layoutSubtreeIfNeeded()
    return (window, dashboard)
}

/// The item of a chat, as the page lists it now.
@MainActor
func a959Item(_ dashboard: DashboardController, _ chatID: String) throws -> NeedsYouItem {
    try #require(dashboard.model.needsYouItems.first { $0.agent.id == chatID })
}

@MainActor
func a959Button(_ item: NeedsYouItem, _ title: String) throws -> NeedsYouButton {
    try #require(item.buttons.first { $0.title == title })
}

/// The item of a chat brought in front, drawn there, and in front past its delay (the clock moved by a second):
/// as the owner sees it before a click.
@MainActor
func a959Front(_ window: FixtureDock, _ dashboard: DashboardController, _ box: A959States, _ chatID: String) async throws -> NeedsYouItem {
    let item = try a959Item(dashboard, chatID)
    dashboard.model.pickNeedsYou(item.id)
    let key = try #require(item.frontKey)
    try await waitUntil("\(chatID) is drawn in front", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        let model = dashboard.model
        return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
    }
    // Card A959g: brought wholly into view, as the owner scrolls to it (a card too tall for the tab never is).
    try await a959ScrollIntoView(window, dashboard, key)
    box.advance(1)
    return try a959Item(dashboard, chatID)
}

/// The scroll view of the page that holds the card in front: the one whose content is the tallest.
@MainActor
func a959ScrollView(_ dashboard: DashboardController) throws -> NSScrollView {
    func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
    return try #require(scrollViews(dashboard.view).max { $0.documentView?.frame.height ?? 0 < $1.documentView?.frame.height ?? 0 })
}

/// Card A959g. Scrolls the page so the card `key`'s request box and buttons are wholly in view, its top 8 points
/// under the top of the view, and waits until the page says so.
@MainActor
func a959ScrollIntoView(_ window: FixtureDock, _ dashboard: DashboardController, _ key: String) async throws {
    let model = dashboard.model
    guard !model.needsYou.inView.contains(key), !model.needsYou.tooTall.contains(key) else { return }
    let parts = try #require(model.needsYou.seen[key]?.values)
    let watched = parts.dropFirst().reduce(try #require(parts.first)) { $0.union($1) }
    let scroll = try a959ScrollView(dashboard)
    let clip = scroll.contentView
    let room = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
    clip.scroll(to: NSPoint(x: 0, y: min(room, max(0, clip.bounds.origin.y + watched.minY - 8))))
    scroll.reflectScrolledClipView(clip)
    try await waitUntil("the card is wholly in view", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return model.needsYou.inView.contains(key)
    }
}

/// The `answer_approval`s the host got: chat, request, decision, choice.
func a959Answers(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        guard case .answerApproval(let answer)? = command.body else { return nil }
        return "\(answer.chatID) \(answer.requestID) \(answer.decision)\(answer.choiceID.isEmpty ? "" : " \(answer.choiceID)")"
    }
}

/// The tab's view alone, drawn as the window shows it, into `/tmp/a959-shots/test-<name>.png`; the share of its
/// pixels that are not its ground.
@MainActor
func a959Draw(_ dashboard: DashboardController, _ name: String) throws -> Double {
    let size = dashboard.view.bounds.size
    let png = try Snapshotter.png(of: dashboard.view, size: size)
    let folder = URL(fileURLWithPath: "/tmp/a959-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("test-\(name).png"))
    return inkShare(of: png, background: dashboard.model.look.tokens.work.color())
}

// MARK: - The list

@MainActor @Test func a959_theListHoldsWhatStopsAnAgentTheOnesThatAskFirstThenTheFailedEachLongestWaitFirst() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    #expect(DashboardPage.needsYou.isBuilt)
    // The ones that ask, the longest wait first, then the ones that failed; not the one that runs, nor the moved one.
    #expect(model.needsYouItems.map(\.agent.id) == ["c-engine", "c-wait", "c-five", "c-ask", "c-move", "c-mfail", "c-fail"])
    // An item is a chat of a host.
    #expect(try a959Item(dashboard, "c-fail").id == NeedsYouKey.item(try a959Item(dashboard, "c-fail").agent.hostID, "c-fail"))
    #expect(model.needsYouCount == 7)
    // Each in plain words: the agent's own first sentence, the chat card's title, what its record says, the turn.
    #expect(try a959Item(dashboard, "c-ask").title == "I will run the tests on this Mac.")
    #expect(try a959Item(dashboard, "c-engine").title == "Use search")
    #expect(try a959Item(dashboard, "c-wait").title == "Asks for your approval")
    #expect(try a959Item(dashboard, "c-fail").title == "The last turn failed: npm exited with 1")
    #expect(try a959Item(dashboard, "c-ask").project == "App")
    #expect(model.waited(try a959Item(dashboard, "c-engine")) == "10 min")
    #expect(model.waited(try a959Item(dashboard, "c-fail")) == "40 min")
    // The buttons of each card, those of the chat's card in its words.
    #expect(try a959Item(dashboard, "c-ask").buttons.map(\.title) == ["Allow", "Deny"])
    #expect(try a959Item(dashboard, "c-engine").buttons.map(\.title) == ["Allow once", "Always", "Deny"])
    #expect(try a959Item(dashboard, "c-five").buttons.map(\.title) == ["Allow once", "Always allow", "Reject"])
    #expect(try a959Item(dashboard, "c-fail").buttons.map(\.title) == ["Retry"])
    // One whose chat the app does not hold has no button of an answer: only the way to its chat.
    #expect(try a959Item(dashboard, "c-wait").buttons.isEmpty)
    if case .waits = try a959Item(dashboard, "c-wait").kind {} else { Issue.record("c-wait is not one that waits") }
    // The first is in front, and pinned there once drawn; a click on another brings it.
    #expect(model.needsYouFront?.agent.id == "c-engine")
    let fail = try a959Item(dashboard, "c-fail")
    model.pickNeedsYou(fail.id)
    #expect(model.needsYouFront?.agent.id == "c-fail")
    // "Later": it goes to the end, the next one comes in front.
    model.setAside(fail)
    model.pickNeedsYou(try a959Item(dashboard, "c-ask").id)
    model.setAside(try a959Item(dashboard, "c-ask"))
    #expect(model.needsYouItems.map(\.agent.id) == ["c-engine", "c-wait", "c-five", "c-move", "c-mfail", "c-fail", "c-ask"])
    #expect(model.needsYouFront?.agent.id == "c-move")
    // Drawn: the list and the item in front.
    window.root.layoutSubtreeIfNeeded()
    let ink = try a959Draw(dashboard, "list")
    #expect(ink > 0.02 && ink < 0.5, "\(ink)")
}

@MainActor @Test func a959_aWorkspaceThatMovesLeavesItsItemOffWithTheChatsReasonAndSendsNothing() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    do {
        let item = try await a959Front(window, dashboard, box, "c-move")
        #expect(item.offReason == "Moving to Work Mac")
        #expect(item.buttons.map(\.title) == ["Allow", "Deny"])
        #expect(item.buttons.allSatisfy { !$0.isOn })
        #expect(!dashboard.model.perform(try a959Button(item, "Allow").action, for: item))
        // The chat's own way is off too: what the chat says above its composer.
        #expect(window.chat.movedReason(ofWorkspace: "w-move", onHost: item.agent.hostID) == "Moving to Work Mac")
        _ = try a959Draw(dashboard, "moving")
        // A button that sends is answered by nothing: the host got none.
        let ask = try await a959Front(window, dashboard, box, "c-ask")
        #expect(dashboard.model.perform(try a959Button(ask, "Deny").action, for: ask))
        try await a35Until("the deny of c-ask") { await a959Answers(host).count == 1 }
        #expect(await a959Answers(host) == ["c-ask req-a deny"])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Each button sends what the chat's card sends

@MainActor @Test func a959_eachButtonSendsExactlyWhatTheChatsCardSends() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        // "Allow" of a request of Claude Code: allow once, as the chat's "Allow" (`.answer(allow: true)`).
        let ask = try await a959Front(window, dashboard, box, "c-ask")
        #expect(model.perform(try a959Button(ask, "Allow").action, for: ask))
        // "Always" of a question of the engine: allow always, as its card's "Always".
        let engine = try await a959Front(window, dashboard, box, "c-engine")
        #expect(model.perform(try a959Button(engine, "Always").action, for: engine))
        // A choice of part 5: its kind with its id, as the card's button of that choice.
        let five = try await a959Front(window, dashboard, box, "c-five")
        #expect(model.perform(try a959Button(five, "Always allow").action, for: five))
        try await a35Until("the three answers") { await a959Answers(host).count == 3 }
        #expect(await a959Answers(host) == ["c-ask req-a allowOnce", "c-engine req-e allowAlways", "c-five req-5 allowSession c2"])
        // The same answers through the chat's own answer send the same commands.
        let chat = window.chat
        chat.answer("req-a", with: .decision(.allowOnce), in: ShownChat(hostID: ask.agent.hostID, workspaceID: "w-alpha", chatID: "c-ask"))
        chat.answer("req-e", decision: .allowAlways, in: ShownChat(hostID: engine.agent.hostID, workspaceID: "w-beta", chatID: "c-engine"))
        chat.answer("req-5", with: .choice(id: "c2", kind: .allowSession), in: ShownChat(hostID: five.agent.hostID, workspaceID: "w-beta", chatID: "c-five"))
        try await a35Until("the chat's three answers") { await a959Answers(host).count == 6 }
        let answers = await a959Answers(host)
        #expect(Array(answers.prefix(3)) == Array(answers.suffix(3)))
        // "Retry" under the notice of the failed turn: `retry_chat`, as the chat's notice button.
        let fail = try await a959Front(window, dashboard, box, "c-fail")
        #expect(model.perform(try a959Button(fail, "Retry").action, for: fail))
        try await a35Until("the retry") {
            await host.host.commands.contains { if case .retryChat(let retry)? = $0.body { retry.chatID == "c-fail" } else { false } }
        }
        // Each answered card shows "Sending…" while its request is still in the chat; nothing is done yet.
        for item in [ask, engine, five] {
            #expect(model.needsYouAnswer(try #require(item.frontKey)).sending, "\(item.agent.id)")
        }
        #expect(model.needsYouDone.isEmpty)
        // The host takes them: they leave the list, and go to "Done today", saying what was allowed.
        for chatID in ["c-ask", "c-engine", "c-five"] { a959Resolve(box, chatID) }
        model.refresh()
        #expect(!model.needsYouItems.contains { ["c-ask", "c-engine", "c-five"].contains($0.agent.id) })
        #expect(model.needsYouDone.map(\.how).sorted() == ["Allowed once", "Always allow", "Always allowed"])
        let done = try #require(model.needsYouDone.first { $0.how == "Allowed once" })
        #expect(done.title == "Run a command: swift test")
        #expect(model.doneWords(done) == "Allowed once, by you at \(model.clock(of: done.at))")
        #expect(model.clock(of: done.at).hasPrefix("2:23"))
        model.pickNeedsYou(fail.id)
        _ = try a959Draw(dashboard, "failed")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Bound to its item

@MainActor @Test func a959_aListThatChangesUnderAClickAnswersNothingElse() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        // The item in front, and its "Allow", as they were drawn.
        let shown = try await a959Front(window, dashboard, box, "c-ask")
        let allow = try a959Button(shown, "Allow").action
        // Under the click, its approval was answered in the chat and another came in its place, in the same chat.
        var state = try #require(box.states["c-ask"])
        state.approvals = [ChatApproval(itemID: "tool-req-b", request: a959Request("req-b", input: #"{"command":"rm -rf build"}"#))]
        box.states["c-ask"] = state
        // The click sends nothing, says why, and the page reads the app again: not the allow of req-a, which is
        // gone, and never one of req-b.
        #expect(!model.perform(allow, for: shown))
        #expect(model.needsYou.refusal?.text == "Not sent: it changed, or was answered elsewhere. Read it again.")
        #expect(try a959Item(dashboard, "c-ask").approval?.requestID == "req-b")
        // The same request with other words (its input changed under the click) answers nothing either.
        let engine = try await a959Front(window, dashboard, box, "c-engine")
        box.states["c-engine"]?.approvals = [ChatApproval(itemID: "tool-req-e", request: a959Request("req-e", tool: "search", input: #"{"query":"drop table"}"#, server: "notion", options: [.allowOnce, .allowAlways, .deny]))]
        #expect(!model.perform(try a959Button(engine, "Always").action, for: engine))
        // A stale action of one chat never reaches another chat that offers the same words.
        let five = try await a959Front(window, dashboard, box, "c-five")
        #expect(!model.perform(.approval(requestID: "req-a", .decision(.allowOnce)), for: five))
        // The one that still waits is answered.
        let fail = try await a959Front(window, dashboard, box, "c-fail")
        #expect(model.perform(try a959Button(fail, "Retry").action, for: fail))
        try await a35Until("the retry") {
            await host.host.commands.contains { if case .retryChat? = $0.body { true } else { false } }
        }
        #expect(await a959Answers(host).isEmpty)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Live: an answer clears the item here and in the chat

/// A chat of the sample workspace that no sample state holds: its card comes from its stream.
private func a959LiveChat() -> PWChat {
    var chat = PWChat()
    chat.chatID = "chat-live"
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = "Live chat"
    chat.createdMs = 1_794_493_390_000
    chat.activeMs = chat.createdMs
    chat.state = .requiresAction
    chat.pendingApprovals = 1
    return chat
}

private func a959Event(_ seq: UInt64, _ body: PWAgentEvent.OneOf_Body) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = "t1"
    event.itemID = "tool-1"
    event.tsMs = 1_794_493_391_000 + seq
    event.body = body
    return event
}

private func a959Resolved(_ requestID: String) -> PWAgentEvent.OneOf_Body {
    var resolved = PWApprovalResolved()
    resolved.requestID = requestID
    return .approvalResolved(resolved)
}

private func a959Session(_ state: PWSessionState) -> PWAgentEvent.OneOf_Body {
    var changed = PWSessionStateChanged()
    changed.state = state
    return .sessionState(changed)
}

@MainActor @Test func a959_anAnswerHereShowsSendingThenClearsTheItemAndTheChatsCardAndTheCardsOwnButtonSendsTheSame() async throws {
    try await withA35 { bench in
        let live = a959LiveChat()
        a35ChangeWork(bench) { $0.chats.append(live) }
        let window = bench.window
        let dashboard = try #require(window.dock.controller.dashboard)
        let box = A959States()
        dashboard.model.clock = { box.now }
        dashboard.model.needsYou.uptime = { box.uptime }
        // As the app joins it (AppWindow.open): each change of the app reads the tab again.
        let changed = bench.chat.changed
        bench.chat.changed = { [weak dashboard] in
            changed()
            dashboard?.refresh()
        }
        // The Dashboard in a group of its own at the right, then the live chat in front of the chats' group: the
        // app holds the state of a chat in front of a group. In this order the live chat is watched once.
        let view = window.view
        let chats = try #require(view.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }).id
        window.dock.controller.openDashboard(page: .needsYou)
        let tab = DashboardController.panelID
        view.change(using: tab) { $0.move(tab, to: chats, edge: .right) }
        bench.layout()
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        #expect(view.model.group(holding: tab)?.id != view.model.group(holding: DockChatHost.panelID(live.chatID))?.id)
        try await a35Until("the live chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        // The chat's stream starts with its record and the request. The dock can let the chat go and watch it again
        // while it places its groups: each new watch gets the start again, as a host gives it.
        var started = 0
        do {
            try await a35Until("the chat's card and the item") {
                bench.layout()
                let watches = await bench.host.subscribed.filter { $0 == "session:\(live.chatID)" }.count
                if watches > started {
                    started = watches
                    await bench.host.resetSession(live)
                    await bench.host.sendSession(a959Event(1, .approvalRequested(a959Request("req-l1", input: #"{"command":"make deploy"}"#))), of: live.chatID)
                }
                dashboard.refresh()
                return dashboard.model.needsYouItems.first { $0.agent.id == live.chatID }?.approval?.requestID == "req-l1"
            }
        } catch {
            Issue.record(Comment(rawValue: "open=\(dashboard.isOpen) items=\(dashboard.model.needsYouItems.map { "\($0.id) \($0.kind)" }) state=\(bench.chat.state(in: ShownChat(hostID: Fixture.workHostID, workspaceID: live.workspaceID, chatID: live.chatID)).approvals.map(\.id)) shown=\(String(describing: bench.chat.shown)) card=\(find(bench.root, ChatBlockID.allow("req-l1")) != nil) subscribed=\(await bench.host.subscribed)"))
            throw error
        }
        #expect(find(bench.root, ChatBlockID.allow("req-l1")) != nil, "the chat's own card")
        let key = NeedsYouKey.request(Fixture.workHostID, live.chatID, "req-l1")
        let model = dashboard.model
        model.pickNeedsYou(NeedsYouKey.item(Fixture.workHostID, live.chatID))
        try await a35Until("the card is drawn in front") {
            bench.layout()
            return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
        }
        try await a959ScrollIntoView(window, dashboard, key)
        box.advance(1)

        // "Allow" here: the card shows "Sending…" at once; the host gets the chat's own answer.
        let item = try a959Item(dashboard, live.chatID)
        #expect(model.perform(try a959Button(item, "Allow").action, for: item))
        #expect(model.needsYouAnswer(key).sending)
        try await a35Until("the host got the allow") {
            await bench.commands { body -> String? in if case .answerApproval(let answer) = body { "\(answer.requestID) \(answer.decision)" } else { nil } } == ["req-l1 allowOnce"]
        }
        // The host takes it: the chat's card goes, and the item leaves the list for "Done today".
        await bench.host.sendSession(a959Event(2, a959Resolved("req-l1")), of: live.chatID)
        await bench.host.sendSession(a959Event(3, a959Session(.running)), of: live.chatID)
        try await a35Until("the chat's card and the item are gone") {
            bench.layout()
            return find(bench.root, ChatBlockID.allow("req-l1")) == nil && !model.needsYouItems.contains { $0.agent.id == live.chatID }
        }
        #expect(model.needsYouDone.map(\.title) == ["Run a command: make deploy"])

        // Another approval, answered with the chat card's own "Allow": the host gets the same answer, and the item
        // leaves the list once the host takes it.
        await bench.host.sendSession(a959Event(4, .approvalRequested(a959Request("req-l2", input: #"{"command":"make clean"}"#))), of: live.chatID)
        await bench.host.sendSession(a959Event(5, a959Session(.requiresAction)), of: live.chatID)
        try await a35Until("the second item") {
            bench.layout()
            return model.needsYouItems.first { $0.agent.id == live.chatID }?.approval?.requestID == "req-l2"
        }
        #expect(press(bench.root, ChatBlockID.allow("req-l2")))
        try await a35Until("the host got the card's allow") {
            await bench.commands { body -> String? in if case .answerApproval(let answer) = body { "\(answer.requestID) \(answer.decision)" } else { nil } } == ["req-l1 allowOnce", "req-l2 allowOnce"]
        }
        await bench.host.sendSession(a959Event(6, a959Resolved("req-l2")), of: live.chatID)
        await bench.host.sendSession(a959Event(7, a959Session(.running)), of: live.chatID)
        try await a35Until("the item left the list") {
            bench.layout()
            return !model.needsYouItems.contains { $0.agent.id == live.chatID }
        }
    }
}

// MARK: - Pictures

/// The fixture's Dashboard on "Needs you" (`PitwallApp --fixture --dashboard needs-you`), in a window that is never
/// shown, at `size`, in `theme`: the item in front as the fixture has it (its approval), the failed one, and the page
/// with nothing in it. Into `/tmp/a959-shots/<theme>-<width>-<state>.png`.
@MainActor
private func a959Pictures(theme: String, size: NSSize) async throws -> [String: Data] {
    let suite = "pitwall.test.a959.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    style.select(theme)
    let dock = try Fixture.dockWindow(style: style)
    dock.window?.setContentSize(size)
    dock.showDashboardSample("needs-you")
    let content = try #require(dock.window?.contentView)
    let model = try #require(dock.dashboard?.model)
    var out: [String: Data] = [:]
    func shot(_ state: String) async throws {
        content.layoutSubtreeIfNeeded()
        // Card A959h: one turn of the main thread first, so a note redrawn once its card's place is known is drawn.
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: content, size: size)
        try png.write(to: URL(fileURLWithPath: "/tmp/a959-shots/\(theme)-\(Int(size.width))-\(state).png"))
        out[state] = png
    }
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a959-shots"), withIntermediateDirectories: true)
    try await shot("ask")
    if let failed = model.needsYouItems.first(where: { $0.agent.status == .failed }) {
        model.pickNeedsYou(failed.id)
        try await shot("failed")
    }
    model.read = { DashboardState() }
    model.refresh()
    try await shot("empty")
    return out
}

@MainActor @Test func a959_picturesOfThePageInThreeThemesAt1512And900() async throws {
    for theme in ["graphite", "cursor", "clay"] {
        for size in [NSSize(width: 1512, height: 945), NSSize(width: 900, height: 900)] {
            let pictures = try await a959Pictures(theme: theme, size: size)
            #expect(pictures.keys.sorted() == ["ask", "empty", "failed"], "\(theme) \(size.width)")
            // Each state draws something of its own.
            #expect(Set(pictures.values).count == 3, "\(theme) \(size.width)")
        }
    }
}
