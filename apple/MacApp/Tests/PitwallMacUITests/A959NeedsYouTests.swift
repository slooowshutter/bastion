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
private let a959Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a959NowMs: UInt64 = 1_794_493_380_000
/// The `Welcome.host_id` of the second machine, where the moving workspace goes.
private let a959WorkHostID = "host-id-work"

private func a959Chat(_ id: String, _ workspace: String, state: PWSessionState = .requiresAction, minutesAgo: UInt64, approvals: UInt32 = 1) -> PWChat {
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

private func a959Workspace(_ id: String, _ name: String, state: PWWorkspaceState = .ready) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p-app"
    workspace.name = name
    workspace.branch = "bern/\(id)"
    workspace.state = state
    workspace.createdMs = 1
    return workspace
}

private func a959Request(
    _ id: String, tool: String = "Bash", input: String = #"{"command":"swift test","description":"the tests"}"#, server: String = "",
    options: [PWApprovalOption] = [], choices: [(String, String, PWApprovalOption)] = []
) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = tool
    request.title = tool
    request.inputJson = input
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
private func a959Asking(_ chat: PWChat, said: String, _ requests: [PWApprovalRequested]) -> ChatState {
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

/// A chat whose last turn failed, then a notice of the engine that offers "Retry".
private func a959Failed(_ chat: PWChat) -> ChatState {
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

/// The sample states, which a test can change.
@MainActor
private final class A959States {
    var states: [String: ChatState] = [:]
}

/// Two machines. On the first: "Alpha" (one that asks to run the tests, one whose chat the app does not hold),
/// "Beta" (a question of the engine, a request of part 5, one that runs), "Moving" (one that asks, its workspace
/// moving to Work Mac) and "Gone" (moved away). On the second: "Gamma" (one whose last turn failed).
@MainActor
private func a959Hosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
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
    home.chats = [
        ask, a959Chat("c-wait", "w-alpha", minutesAgo: 5), engine, five, a959Chat("c-run", "w-beta", state: .running, minutesAgo: 1), move,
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
        "c-fail": a959Failed(fail),
    ]
    return [WorkHost(chip: chips[0], work: home), WorkHost(chip: chips[1], work: other)]
}

/// Design 15's fixture window on the scripted hosts, never shown, its Dashboard on "Needs you" at their moment.
@MainActor
private func a959Window(_ box: A959States) throws -> (window: FixtureDock, dashboard: DashboardController) {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState())
    let hosts = a959Hosts(model.hosts, box)
    window.work.hosts = { hosts }
    window.chat.hosts = { hosts }
    window.review.hosts = { hosts }
    window.chat.sampleState = { box.states[$0] }
    window.chat.nameOfHostID = { $0 == a959WorkHostID ? "Work Mac" : nil }
    window.refresh()
    let dashboard = try #require(window.dock.controller.dashboard)
    dashboard.model.clock = { a959Now }
    dashboard.model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    window.dock.controller.openDashboard(page: .needsYou)
    dashboard.model.refresh()
    window.root.layoutSubtreeIfNeeded()
    return (window, dashboard)
}

@MainActor
private func a959Item(_ dashboard: DashboardController, _ id: String) throws -> NeedsYouItem {
    try #require(dashboard.model.needsYouItems.first { $0.id == id })
}

@MainActor
private func a959Button(_ item: NeedsYouItem, _ title: String) throws -> NeedsYouButton {
    try #require(item.buttons.first { $0.title == title })
}

/// The `answer_approval`s the host got: request, decision, choice.
private func a959Answers(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        guard case .answerApproval(let answer)? = command.body else { return nil }
        return "\(answer.chatID) \(answer.requestID) \(answer.decision)\(answer.choiceID.isEmpty ? "" : " \(answer.choiceID)")"
    }
}

/// The tab's view alone, drawn as the window shows it, into `/tmp/a959-shots/test-<name>.png`; the share of its
/// pixels that are not its ground.
@MainActor
private func a959Draw(_ dashboard: DashboardController, _ name: String) throws -> Double {
    let size = dashboard.view.bounds.size
    let png = try Snapshotter.png(of: dashboard.view, size: size)
    let folder = URL(fileURLWithPath: "/tmp/a959-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("test-\(name).png"))
    return inkShare(of: png, background: dashboard.model.look.tokens.work.color())
}

// MARK: - The list

@MainActor @Test func a959_theListHoldsWhatStopsAnAgentTheOnesThatAskFirstThenTheFailedEachLongestWaitFirst() throws {
    let box = A959States()
    let (_, dashboard) = try a959Window(box)
    let model = dashboard.model
    #expect(DashboardPage.needsYou.isBuilt)
    let items = model.needsYouItems
    // The ones that ask, the longest wait first, then the one that failed; not the one that runs, nor the moved one.
    #expect(items.map(\.id) == ["c-engine", "c-wait", "c-five", "c-ask", "c-move", "c-fail"])
    #expect(model.needsYouCount == 6)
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
    // The first is in front; a click on another brings it.
    #expect(model.needsYouFront?.id == "c-engine")
    model.pickNeedsYou("c-fail")
    #expect(model.needsYouFront?.id == "c-fail")
    // "Later": it goes to the end, the next one comes in front.
    model.setAside(try a959Item(dashboard, "c-fail"))
    model.pickNeedsYou("c-ask")
    model.setAside(try a959Item(dashboard, "c-ask"))
    #expect(model.needsYouItems.map(\.id) == ["c-engine", "c-wait", "c-five", "c-move", "c-fail", "c-ask"])
    #expect(model.needsYouFront?.id == "c-move")
    // Drawn: the list and the item in front.
    let ink = try a959Draw(dashboard, "list")
    #expect(ink > 0.02 && ink < 0.5, "\(ink)")
}

@MainActor @Test func a959_aWorkspaceThatMovesLeavesItsItemOffWithTheChatsReasonAndSendsNothing() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    do {
        let item = try a959Item(dashboard, "c-move")
        #expect(item.offReason == "Moving to Work Mac")
        #expect(item.buttons.map(\.title) == ["Allow", "Deny"])
        #expect(item.buttons.allSatisfy { !$0.isOn })
        #expect(!dashboard.model.perform(try a959Button(item, "Allow").action, for: item))
        // The chat's own way is off too: what the chat says above its composer.
        #expect(window.chat.movedReason(ofWorkspace: "w-move", onHost: item.agent.hostID) == "Moving to Work Mac")
        dashboard.model.pickNeedsYou("c-move")
        _ = try a959Draw(dashboard, "moving")
        // A button that sends is answered by nothing: the host got none.
        let ask = try a959Item(dashboard, "c-ask")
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
        let ask = try a959Item(dashboard, "c-ask")
        #expect(model.perform(try a959Button(ask, "Allow").action, for: ask))
        // "Always" of a question of the engine: allow always, as its card's "Always".
        let engine = try a959Item(dashboard, "c-engine")
        #expect(model.perform(try a959Button(engine, "Always").action, for: engine))
        // A choice of part 5: its kind with its id, as the card's button of that choice.
        let five = try a959Item(dashboard, "c-five")
        #expect(model.perform(try a959Button(five, "Always allow").action, for: five))
        try await a35Until("the three answers") { await a959Answers(host).count == 3 }
        #expect(await a959Answers(host) == ["c-ask req-a allowOnce", "c-engine req-e allowAlways", "c-five req-5 allowSession c2"])
        // The same answers through the chat's own card actions send the same commands.
        let chat = window.chat
        chat.answer("req-a", with: .decision(.allowOnce), in: ShownChat(hostID: ask.agent.hostID, workspaceID: "w-alpha", chatID: "c-ask"))
        chat.answer("req-e", decision: .allowAlways, in: ShownChat(hostID: engine.agent.hostID, workspaceID: "w-beta", chatID: "c-engine"))
        chat.answer("req-5", with: .choice(id: "c2", kind: .allowSession), in: ShownChat(hostID: five.agent.hostID, workspaceID: "w-beta", chatID: "c-five"))
        try await a35Until("the chat's three answers") { await a959Answers(host).count == 6 }
        let answers = await a959Answers(host)
        #expect(Array(answers.prefix(3)) == Array(answers.suffix(3)))
        // "Retry" under the notice of the failed chat: `retry_chat`, as the chat's notice button.
        let fail = try a959Item(dashboard, "c-fail")
        #expect(model.perform(try a959Button(fail, "Retry").action, for: fail))
        try await a35Until("the retry") {
            await host.host.commands.contains { if case .retryChat(let retry)? = $0.body { retry.chatID == "c-fail" } else { false } }
        }
        // Each answered approval left the list at once, and went to "Done today".
        #expect(model.needsYouItems.map(\.id) == ["c-wait", "c-move", "c-fail"])
        #expect(model.needsYou.done.map(\.how) == ["Always allow", "Always allowed", "Allowed once"])
        #expect(model.doneWords(try #require(model.needsYou.done.last)) == "Allowed once, by you at \(model.clock(of: a959Now))")
        #expect(model.clock(of: a959Now).hasPrefix("2:23"))
        #expect(model.needsYouCount == 3)
        model.pickNeedsYou("c-fail")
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
        let shown = try a959Item(dashboard, "c-ask")
        let allow = try a959Button(shown, "Allow").action
        // Under the click, its approval was answered in the chat and another came in its place, in the same chat.
        var state = try #require(box.states["c-ask"])
        state.approvals = [ChatApproval(itemID: "tool-req-b", request: a959Request("req-b", input: #"{"command":"rm -rf build"}"#))]
        box.states["c-ask"] = state
        // The click sends nothing: not the allow of req-a, which is gone, and never one of req-b.
        #expect(!model.perform(allow, for: shown))
        // An item of the list that left (its chat answered elsewhere) answers nothing either.
        let engine = try a959Item(dashboard, "c-engine")
        let always = try a959Button(engine, "Always").action
        box.states["c-engine"]?.approvals = []
        #expect(!model.perform(always, for: engine))
        // A stale action of one chat never reaches another chat that offers the same words.
        let five = try a959Item(dashboard, "c-five")
        #expect(!model.perform(.approval(requestID: "req-a", .decision(.allowOnce)), for: five))
        // The one that still waits is answered.
        let fail = try a959Item(dashboard, "c-fail")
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

@MainActor @Test func a959_anAnswerHereClearsTheItemAtOnceAndTheChatsCardAndOneAnsweredInTheChatLeavesTheList() async throws {
    try await withA35 { bench in
        let live = a959LiveChat()
        a35ChangeWork(bench) { $0.chats.append(live) }
        let window = bench.window
        let dashboard = try #require(window.dock.controller.dashboard)
        dashboard.model.clock = { a959Now }
        // As the app joins it (AppWindow.open): each change of the app reads the tab again.
        let changed = bench.chat.changed
        bench.chat.changed = { [weak dashboard] in
            changed()
            dashboard?.refresh()
        }
        // The Dashboard in a group of its own at the right, the live chat in front of the chats' group: the app
        // holds the state of a chat in front of a group.
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        let view = window.view
        let chats = try #require(view.model.groups.first { $0.tabs.contains(DockChatHost.panelID(live.chatID)) }).id
        window.dock.controller.openDashboard(page: .needsYou)
        let tab = DashboardController.panelID
        view.change(using: tab) { $0.move(tab, to: chats, edge: .right) }
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        #expect(view.model.group(holding: tab)?.id != view.model.group(holding: DockChatHost.panelID(live.chatID))?.id)
        try await a35Until("the live chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        await bench.host.resetSession(live)
        await bench.host.sendSession(a959Event(1, .approvalRequested(a959Request("req-l1", input: #"{"command":"make deploy"}"#))), of: live.chatID)
        do {
            try await a35Until("the chat's card and the item") {
                bench.layout()
                dashboard.refresh()
                return dashboard.model.needsYouItems.first { $0.id == live.chatID }?.approval?.requestID == "req-l1"
            }
        } catch {
            Issue.record(Comment(rawValue: "open=\(dashboard.isOpen) items=\(dashboard.model.needsYouItems.map { "\($0.id) \($0.kind)" }) state=\(bench.chat.state(in: ShownChat(hostID: Fixture.workHostID, workspaceID: live.workspaceID, chatID: live.chatID)).approvals.map(\.id)) shown=\(String(describing: bench.chat.shown)) card=\(find(bench.root, ChatBlockID.allow("req-l1")) != nil) subscribed=\(await bench.host.subscribed)"))
            throw error
        }
        #expect(find(bench.root, ChatBlockID.allow("req-l1")) != nil, "the chat's own card")

        // "Allow" here: the item leaves at once, before the host answers; the host gets the chat's own answer.
        let item = try a959Item(dashboard, live.chatID)
        #expect(dashboard.model.perform(try a959Button(item, "Allow").action, for: item))
        #expect(!dashboard.model.needsYouItems.contains { $0.id == live.chatID })
        try await a35Until("the host got the allow") {
            await bench.commands { body -> String? in if case .answerApproval(let answer) = body { "\(answer.requestID) \(answer.decision)" } else { nil } } == ["req-l1 allowOnce"]
        }
        // The host takes it: the chat's card goes too, and the item stays gone.
        await bench.host.sendSession(a959Event(2, a959Resolved("req-l1")), of: live.chatID)
        await bench.host.sendSession(a959Event(3, a959Session(.running)), of: live.chatID)
        try await a35Until("the chat's card is gone") {
            bench.layout()
            return find(bench.root, ChatBlockID.allow("req-l1")) == nil
        }
        #expect(!dashboard.model.needsYouItems.contains { $0.id == live.chatID })

        // Another approval, answered in the chat with its own "Deny": the item leaves the list once the host takes it.
        await bench.host.sendSession(a959Event(4, .approvalRequested(a959Request("req-l2", input: #"{"command":"make clean"}"#))), of: live.chatID)
        await bench.host.sendSession(a959Event(5, a959Session(.requiresAction)), of: live.chatID)
        try await a35Until("the second item") {
            bench.layout()
            return dashboard.model.needsYouItems.first { $0.id == live.chatID }?.approval?.requestID == "req-l2"
        }
        #expect(press(bench.root, ChatBlockID.deny("req-l2")))
        try await a35Until("the host got the deny") {
            await bench.commands { body -> String? in if case .answerApproval(let answer) = body { "\(answer.requestID) \(answer.decision)" } else { nil } }.last == "req-l2 deny"
        }
        await bench.host.sendSession(a959Event(6, a959Resolved("req-l2")), of: live.chatID)
        await bench.host.sendSession(a959Event(7, a959Session(.running)), of: live.chatID)
        try await a35Until("the item left the list") {
            bench.layout()
            return !dashboard.model.needsYouItems.contains { $0.id == live.chatID }
        }
    }
}

// MARK: - Pictures

/// The fixture's Dashboard on "Needs you" (`PitwallApp --fixture --dashboard needs-you`), in a window that is never
/// shown, at `size`, in `theme`: the item in front as the fixture has it (its approval), the failed one, and the page
/// with nothing in it. Into `/tmp/a959-shots/<theme>-<width>-<state>.png`.
@MainActor
private func a959Pictures(theme: String, size: NSSize) throws -> [String: Data] {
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
    func shot(_ state: String) throws {
        content.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: content, size: size)
        try png.write(to: URL(fileURLWithPath: "/tmp/a959-shots/\(theme)-\(Int(size.width))-\(state).png"))
        out[state] = png
    }
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a959-shots"), withIntermediateDirectories: true)
    try shot("ask")
    if let failed = model.needsYouItems.first(where: { $0.agent.status == .failed }) {
        model.pickNeedsYou(failed.id)
        try shot("failed")
    }
    model.read = { DashboardState() }
    model.refresh()
    try shot("empty")
    return out
}

@MainActor @Test func a959_picturesOfThePageInThreeThemesAt1512And900() throws {
    for theme in ["graphite", "cursor", "clay"] {
        for size in [NSSize(width: 1512, height: 945), NSSize(width: 900, height: 900)] {
            let pictures = try a959Pictures(theme: theme, size: size)
            #expect(pictures.keys.sorted() == ["ask", "empty", "failed"], "\(theme) \(size.width)")
            // Each state draws something of its own.
            #expect(Set(pictures.values).count == 3, "\(theme) \(size.width)")
        }
    }
}
