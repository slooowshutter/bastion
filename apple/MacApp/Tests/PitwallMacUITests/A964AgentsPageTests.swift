import AppKit
import Combine
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A964: the Dashboard's page "Agents". The fixture window
// (`--fixture --dashboard agents`) with a lead of this test's own and the two
// agents it started: its tree, its counts, the agent in front with its request,
// its last calls and its tools, the buttons of the chat's card sending what the
// card sends to that agent only, and nothing the app does not know. Never on
// the screen. Pictures in /tmp/a964-shots/.

private let a964Shots = URL(fileURLWithPath: "/tmp/a964-shots")
/// The fixture's moment: 2:23 PM, 12 November 2026, UTC.
private let a964NowMs: UInt64 = 1_794_493_380_000
private let a964Workspace = "w-a964"

private func a964Chat(
    _ id: String, _ title: String, state: PWSessionState, minutesAgo: UInt64, parent: String = "", model: String = "opus"
) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = a964Workspace
    chat.agent = "claude"
    chat.title = title
    chat.model = model
    chat.state = state
    chat.createdMs = a964NowMs - 3_600_000
    chat.activeMs = a964NowMs - minutesAgo * 60_000
    chat.parentChatID = parent
    return chat
}

/// A tool call of a chat, `minutesAgo` before the fixture's moment.
private func a964Call(
    _ id: String, _ name: String, _ kind: PWToolKind, title: String = "", input: String, status: PWToolStatus = .completed, minutesAgo: UInt64
) -> ChatEntry {
    var item = PWItem()
    item.itemID = id
    item.kind = .toolCall
    item.name = name
    item.toolKind = kind
    item.title = title
    item.inputJson = input
    item.status = status
    return ChatEntry(id: id, turnID: "t1", tsMs: a964NowMs - minutesAgo * 60_000, body: .item(item))
}

/// The lead: it read, searched and edited, ran the tests, asked its two agents, and now asks to run a command.
private func a964LeadState() -> ChatState {
    var state = ChatState()
    var chat = a964Chat("c-lead", "Rank tied members 1, 1, 3", state: .requiresAction, minutesAgo: 1)
    chat.pendingApprovals = 1
    state.chat = chat
    state.entries = [
        a964Call("i-read", "Read", .read, title: "web/lib/scoring/rank.ts", input: #"{"file_path":"web/lib/scoring/rank.ts"}"#, minutesAgo: 9),
        a964Call("i-grep", "Grep", .search, input: #"{"pattern":"competitionRank"}"#, minutesAgo: 8),
        a964Call("i-edit", "Edit", .edit, title: "web/lib/scoring/rank.ts", input: #"{"file_path":"web/lib/scoring/rank.ts"}"#, minutesAgo: 7),
        a964Call("i-test", "Bash", .execute, title: "Run the scoring tests", input: #"{"command":"npm test -- rank"}"#, minutesAgo: 5),
        a964Call("i-ask1", "Task", .agent, title: "Ask the reviewer to read the diff", input: "{}", minutesAgo: 4),
        a964Call("i-ask2", "Task", .agent, title: "Ask the test writer for two tests", input: "{}", minutesAgo: 3),
        a964Call("i-dev", "Bash", .execute, input: #"{"command":"npm run dev -- --port 3000"}"#, status: .awaitingApproval, minutesAgo: 1),
    ]
    var request = PWApprovalRequested()
    request.requestID = "r-dev"
    request.toolName = "Bash"
    request.inputJson = #"{"command":"npm run dev -- --port 3000"}"#
    request.options = [.allowOnce, .deny]
    state.approvals = [ChatApproval(itemID: "i-dev", request: request)]
    return state
}

/// The reviewer, at work: it read the diff.
private func a964ReviewerState() -> ChatState {
    var state = ChatState()
    state.chat = a964Chat("c-review", "Reviewer", state: .running, minutesAgo: 1, parent: "c-lead", model: "sonnet")
    state.entries = [
        a964Call("r-diff", "Bash", .execute, input: #"{"command":"git diff main"}"#, minutesAgo: 3),
        a964Call("r-read", "Read", .read, title: "web/lib/scoring/rank.test.ts", input: #"{"file_path":"web/lib/scoring/rank.test.ts"}"#, status: .running, minutesAgo: 1),
    ]
    return state
}

/// The fixture window in `theme`, with this test's lead and its two agents beside the fixture's own chats.
@MainActor
private final class A964Scene {
    let scene: A905Scene
    let dashboard: DashboardController
    var controller: DockWindowController { scene.controller }
    var model: DashboardModel { dashboard.model }

    init(theme: String = "graphite", lead: ChatState = a964LeadState()) throws {
        scene = try A905Scene(theme: theme)
        let controller = scene.controller
        controller.showDashboardSample("agents")
        dashboard = try #require(controller.dashboard)
        let chat = try #require(controller.chat)
        let work = try #require(controller.work)
        var hosts = work.hosts()
        let index = try #require(hosts.firstIndex { $0.chip.id == Fixture.workHostID })
        var workspace = PWWorkspace()
        workspace.workspaceID = a964Workspace
        workspace.projectID = hosts[index].work.projects.first?.projectID ?? ""
        workspace.name = "Conductor IDE rebuild"
        workspace.branch = "bern/ide-rebuild"
        workspace.state = .ready
        workspace.createdMs = a964NowMs - 7_200_000
        hosts[index].work.workspaces.insert(workspace, at: 0)
        hosts[index].work.chats += [
            a964LeadState().chat, a964ReviewerState().chat,
            a964Chat("c-tests", "Test writer", state: .idle, minutesAgo: 6, parent: "c-lead", model: "sonnet"),
        ]
        let states = ["c-lead": lead, "c-review": a964ReviewerState()]
        let old = chat.sampleState
        chat.sampleState = { states[$0] ?? old($0) }
        chat.hosts = { hosts }
        work.hosts = { hosts }
        model.refresh()
        let link = AgentsLink.of(model)
        link.pin("c-lead")
        // The pictures show the block as it is once its delay is over.
        link.armDelay = 0
        scene.root.layoutSubtreeIfNeeded()
    }

    func finish() { scene.finish() }

    /// The tab drawn at `width` by `height`, kept in /tmp/a964-shots/ as `name`.
    @discardableResult
    func shot(_ name: String, width: CGFloat, height: CGFloat) async throws -> Data {
        // The page finds its window's chats after its first drawing.
        let link = AgentsLink.of(model)
        try await waitUntil("the page finds its window's chats", seconds: 10) { link.chat != nil }
        dashboard.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        // Off the screen, the page draws again only when it is laid out; the block in view arms (no delay here).
        try await waitUntil("the block in view arms", seconds: 10) {
            dashboard.view.needsLayout = true
            dashboard.view.layoutSubtreeIfNeeded()
            return link.arming.isArmed || !link.arming.inView
        }
        dashboard.view.needsLayout = true
        dashboard.view.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: dashboard.view, size: NSSize(width: width, height: height))
        try FileManager.default.createDirectory(at: a964Shots, withIntermediateDirectories: true)
        try png.write(to: a964Shots.appending(path: name))
        return png
    }
}

@MainActor @Test func a964_theTreeTheCountsAndTheAgentInFront() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let state = scene.model.state
    // The tree: the lead, and under it the two agents it started. The page names its leads from the Dashboard's
    // state, as the Overview does (A955c): this workspace shares its name with one of the fixture's, so each lead of
    // the two is named by its chat's title, its task its workspace's branch.
    let lead = try #require(state.leads.first { $0.id == "c-lead" })
    #expect(lead.name == "Rank tied members 1, 1, 3" && lead.task == "bern/ide-rebuild" && lead.taskIsCode && lead.status == .needsYou)
    #expect(lead.children.map(\.id) == ["c-review", "c-tests"] && lead.children.map(\.status) == [.running, .idle])
    #expect(!state.leads.contains { $0.id == "c-review" || $0.id == "c-tests" }, "a sub-agent is not a lead")
    // Open at first: a lead with a sub-agent at work.
    #expect(!AgentsData.foldedAtFirst(state).contains("c-lead"))
    // The counts of the head.
    #expect(state.all.count == state.leads.count + state.leads.reduce(0) { $0 + $1.children.count })
    #expect(state.all.filter { $0.status == .needsYou }.contains { $0.id == "c-lead" })

    // The agent in front: its request with the chat card's buttons, its last calls, its tools.
    let link = AgentsLink(chat: scene.controller.chat)
    let detail = link.detail(of: lead, timeZone: scene.model.timeZone, locale: scene.model.locale)
    #expect(detail.known)
    let request = try #require(detail.request)
    #expect(request.requestID == "r-dev" && request.title == "Run a command" && request.box == "npm run dev -- --port 3000" && request.boxIsCommand)
    #expect(request.buttons.map(\.title) == ["Deny", "Allow"] && request.buttons.allSatisfy(\.enabled))
    #expect(request.atMs == a964NowMs - 60_000)
    #expect(detail.steps.map(\.label) == [
        "Read web/lib/scoring/rank.ts", "Searched competitionRank", "Edited web/lib/scoring/rank.ts", "Ran npm test -- rank",
        "Ask the reviewer to read the diff", "Ask the test writer for two tests",
    ], "the call that waits is the request, not a step")
    #expect(detail.steps.map(\.atMs) == [9, 8, 7, 5, 4, 3].map { a964NowMs - $0 * 60_000 } && detail.steps.allSatisfy { $0.status == .done })
    let tools = Dictionary(detail.tools.map { ($0.kind.name, $0.calls) }, uniquingKeysWith: { first, _ in first })
    #expect(tools == ["Read": 1, "Search": 1, "Edit": 1, "Terminal": 1, "Sub-agent": 2])
    #expect(detail.tools.first?.kind == .agent, "the most used first")

    // Nothing unknown: an agent whose chat the app does not hold shows no step, no tool and no request.
    let tests = try #require(lead.children.last)
    let unknown = link.detail(of: tests, timeZone: scene.model.timeZone, locale: scene.model.locale)
    #expect(!unknown.known && unknown.request == nil && unknown.steps.isEmpty && unknown.tools.isEmpty)

    // Drawn: the page holds ink, on the fixture's moment.
    let png = try await scene.shot("test-agents.png", width: 1512, height: 945)
    #expect(inkShare(of: png, background: scene.model.look.tokens.work.color()) > 0.02)
    #expect(scene.controller.window?.isVisible == false)
}

/// A request to run `command`, as the host asks it.
private func a964Ask(_ requestID: String, _ command: String, item: String = "i-dev") -> ChatApproval {
    var request = PWApprovalRequested()
    request.requestID = requestID
    request.toolName = "Bash"
    request.inputJson = #"{"command":"\#(command)"}"#
    request.options = [.allowOnce, .deny]
    return ChatApproval(itemID: item, request: request)
}

/// A chat's state that the test changes under the page, as its host would.
@MainActor
private final class A964Held {
    var state: ChatState
    init(_ state: ChatState) { self.state = state }
}

/// Where the tests put the block of the agent in front: wholly in the visible part of the page.
private let a964Visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
private let a964InView = CGRect(x: 964, y: 130, width: 548, height: 420)

/// The clock of a link and its timer: the delay passes when the test says so. The link's page is on the screen,
/// its block in view.
@MainActor
private final class A964Clock {
    var now: TimeInterval = 1_000
    private var due: [(at: TimeInterval, work: @MainActor () -> Void)] = []

    /// `place`: the test puts the block in view itself; else the page tells where it is.
    init(_ link: AgentsLink, place: Bool = true) {
        // Held by the link: a page's link outlives its test.
        link.clock = { [self] in now }
        link.after = { [self] delay, work in due.append((now + delay, work)) }
        guard place else { return }
        link.appeared()
        link.saw(a964InView, in: a964Visible)
    }

    /// `seconds` pass: what was due by then runs.
    func pass(_ seconds: TimeInterval) {
        now += seconds
        let ready = due.filter { $0.at <= now }
        due.removeAll { $0.at <= now }
        for item in ready { item.work() }
    }
}

/// The lead and its reviewer as the page knows them.
private let a964LeadAgent = DashboardAgent(
    id: "c-lead", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Conductor IDE rebuild", model: "Opus 5.5",
    task: "Rank tied members 1, 1, 3", status: .needsYou)
private let a964ReviewAgent = DashboardAgent(
    id: "c-review", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Reviewer", model: "Sonnet 4.6", task: "Reviewer",
    status: .needsYou)

/// The block of `agent` drawn in front now.
@MainActor
private func a964Drawn(_ link: AgentsLink, _ agent: DashboardAgent) throws -> AgentsRequest {
    try #require(link.detail(of: agent, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US")).request)
}

/// The answers the bench's host got.
@MainActor
private func a964Answers(_ bench: A35Bench) async -> [PWAnswerApproval] {
    await bench.commands { if case .answerApproval(let answer) = $0 { answer } else { nil } }
}

/// What the chat's card sends for `decision` on `requestID` of `chatID`.
private func a964Sent(_ chatID: String, _ requestID: String, _ decision: PWApprovalOption) -> PWAnswerApproval {
    var answer = PWAnswerApproval()
    answer.chatID = chatID
    answer.requestID = requestID
    answer.decision = decision
    return answer
}

/// The button titled `title` of `request`.
private func a964Button(_ request: AgentsRequest, _ title: String) throws -> AgentsRequestButton {
    try #require(request.buttons.first { $0.title == title })
}

@MainActor @Test func a964_aButtonSendsWhatTheChatsCardSendsToItsAgentOnly() async throws {
    try await withA35 { bench in
        // The lead's chat and its reviewer's, held as the fixture holds a sample; the chat in front is another one.
        // Both wait on a request "r-dev": an id such as Codex's "1:0" comes again in another chat.
        let lead = A964Held(a964LeadState())
        var review = a964ReviewerState()
        review.approvals = [a964Ask("r-dev", "git push --force")]
        bench.chat.sampleState = { [review] id in id == "c-lead" ? lead.state : id == "c-review" ? review : nil }
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)
        #expect(bench.chat.shown?.chatID != "c-lead")

        // A request just drawn takes no button: a double click must not allow the one that comes in place of another.
        // The block draws again once it does.
        var redrawn = 0
        let watch = link.objectWillChange.sink { redrawn += 1 }
        defer { watch.cancel() }
        let request = try a964Drawn(link, a964LeadAgent)
        let allow = try a964Button(request, "Allow")
        let deny = try a964Button(request, "Deny")
        #expect(!link.isArmed(request, of: a964LeadAgent))
        #expect(!link.answer(allow, request: request, of: a964LeadAgent))
        clock.pass(0.5)
        #expect(!link.answer(allow, request: request, of: a964LeadAgent))
        let refused = redrawn
        #expect(refused == 2, "each refused click draws the block again, saying why")
        clock.pass(0.4)
        #expect(link.isArmed(request, of: a964LeadAgent) && redrawn == refused + 1)

        // "Allow" sends what the card's "Allow" sends (`ChatListAction.answer(allow: true)`), to the lead's chat: ALLOW_ONCE,
        // no choice, no message. Once: a second click, or "Deny" after it, sends nothing; the request shows "Sending…",
        // drawn again too, until its host resolves it.
        #expect(link.answer(allow, request: request, of: a964LeadAgent))
        #expect(!link.answer(allow, request: request, of: a964LeadAgent))
        #expect(!link.answer(deny, request: request, of: a964LeadAgent))
        #expect(link.isSending("r-dev", of: a964LeadAgent))
        _ = try a964Drawn(link, a964LeadAgent)
        #expect(link.isSending("r-dev", of: a964LeadAgent))
        try await a35Until("the answer is sent") { await a964Answers(bench).count == 1 }
        #expect(await a964Answers(bench) == [a964Sent("c-lead", "r-dev", .allowOnce)])

        // The reviewer's "r-dev" is another request: not sending, and in front only now, so not armed yet.
        let reviewRequest = try a964Drawn(link, a964ReviewAgent)
        #expect(!link.isSending("r-dev", of: a964ReviewAgent))
        #expect(!link.answer(deny, request: reviewRequest, of: a964ReviewAgent))
        clock.pass(0.9)
        #expect(link.answer(deny, request: reviewRequest, of: a964ReviewAgent))
        try await a35Until("the reviewer's answer is sent") { await a964Answers(bench).count == 2 }
        #expect(await a964Answers(bench).last == a964Sent("c-review", "r-dev", .deny))

        // The host resolves the lead's request and the lead asks another: "Sending…" goes, and the new one arms in its turn.
        lead.state.approvals = [a964Ask("r-build", "npm run build")]
        let next = try a964Drawn(link, a964LeadAgent)
        #expect(!link.isSending("r-dev", of: a964LeadAgent))
        #expect(next.box == "npm run build")
        #expect(!link.answer(deny, request: next, of: a964LeadAgent))
        clock.pass(0.9)

        // Its words changed under the click: nothing is sent. Nor for a request that no longer waits, nor a button
        // drawn for another request.
        lead.state.approvals = [a964Ask("r-build", "npm run build && rm -rf dist")]
        #expect(!link.answer(deny, request: next, of: a964LeadAgent))
        lead.state.approvals = []
        #expect(!link.answer(deny, request: next, of: a964LeadAgent))
        lead.state.approvals = [a964Ask("r-build", "npm run build")]
        let other = AgentsRequestButton(id: "deny-all", title: "Deny all", allows: false, enabled: true, answer: .decision(.deny))
        #expect(!link.answer(other, request: next, of: a964LeadAgent))

        // As drawn: "Deny" sends DENY, to the lead's chat; and it is the only answer since the reviewer's.
        #expect(link.answer(deny, request: next, of: a964LeadAgent))
        try await a35Until("the third answer is sent") { await a964Answers(bench).count == 3 }
        #expect(await a964Answers(bench).last == a964Sent("c-lead", "r-build", .deny))
    }
}

@Test func a964_theButtonsAreThoseOfTheChatsCardForEachKindOfRequest() throws {
    func row(_ request: PWApprovalRequested) throws -> ApprovalRow {
        var state = ChatState()
        state.chat.chatID = "c"
        state.approvals = [ChatApproval(itemID: "i", request: request)]
        let rows = ChatRows.make(state, timeZone: .gmt, locale: Locale(identifier: "en_US"))
        guard case .approval(let row)? = rows.first(where: { if case .approval = $0 { true } else { false } }) else { throw CancellationError() }
        return row
    }
    // A question of the agent: "Deny" and "Allow".
    var plain = PWApprovalRequested()
    plain.requestID = "r1"
    plain.toolName = "Bash"
    plain.inputJson = #"{"command":"ls"}"#
    plain.options = [.allowOnce, .deny]
    #expect(AgentsRequest.buttons(of: try row(plain)).map(\.answer) == [.decision(.deny), .decision(.allowOnce)])
    // An input the host cut is never allowed.
    plain.inputCut = true
    #expect(AgentsRequest.buttons(of: try row(plain)).map(\.enabled) == [true, false])
    // A request of part 5: its choices, as the card's buttons.
    var choices = PWApprovalRequested()
    choices.requestID = "r2"
    choices.toolName = "Bash"
    var once = PWApprovalChoice()
    once.id = "proceed_once"
    once.label = "Yes, once"
    once.kind = .allowOnce
    var no = PWApprovalChoice()
    no.id = "reject"
    no.label = "No"
    no.kind = .deny
    choices.choices = [once, no]
    let part5 = AgentsRequest.buttons(of: try row(choices))
    #expect(part5.map(\.title) == ["Yes, once", "No"])
    #expect(part5.map(\.answer) == [.choice(.choice(id: "proceed_once", kind: .allowOnce)), .choice(.choice(id: "reject", kind: .deny))])
    // A question of the engine: its options.
    var engine = PWApprovalRequested()
    engine.requestID = "r3"
    engine.toolName = "mcp__hub__linear__search"
    engine.server = "linear"
    engine.options = [.allowOnce, .allowAlways, .deny]
    #expect(AgentsRequest.buttons(of: try row(engine)).map(\.title) == ["Allow once", "Always", "Deny"])
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a964_picturesOfThePage(_ theme: String) async throws {
    let scene = try A964Scene(theme: theme)
    defer { scene.finish() }
    try await scene.shot("agents-\(theme)-1512.png", width: 1512, height: 945)
    try await scene.shot("agents-\(theme)-900.png", width: 900, height: 900)
    // The page under the fold at 900: the agent in front, under the tree.
    try await scene.shot("agents-\(theme)-900-tall.png", width: 900, height: 2200)
    #expect(scene.controller.window?.isVisible == false)
}

// MARK: - Card A964b: the request whole

/// The lead, asking to run `command` (described by `description` when set), or to write `content` to a file.
private func a964bLead(command: String? = nil, description: String = "", write content: String? = nil) -> ChatState {
    var state = a964LeadState()
    var request = PWApprovalRequested()
    request.requestID = "r-dev"
    request.options = [.allowOnce, .deny]
    if let content {
        request.toolName = "Write"
        request.inputJson = String(data: (try? JSONSerialization.data(withJSONObject: ["file_path": "web/big.ts", "content": content])) ?? Data(), encoding: .utf8) ?? ""
    } else {
        request.toolName = "Bash"
        var input: [String: String] = ["command": command ?? ""]
        if !description.isEmpty { input["description"] = description }
        request.inputJson = String(data: (try? JSONSerialization.data(withJSONObject: input)) ?? Data(), encoding: .utf8) ?? ""
    }
    state.approvals = [ChatApproval(itemID: "i-dev", request: request)]
    return state
}

/// The height of the request's block at `width`, once its input is laid out: each line of it takes its own row.
@MainActor
private func a964bHeight(of request: AgentsRequest, model: DashboardModel, width: CGFloat = 520) async throws -> CGFloat {
    let host = NSHostingView(rootView: AgentsRequestBox(model: model, request: request).frame(width: width))
    host.frame = NSRect(x: 0, y: 0, width: width, height: 10)
    var last: CGFloat = -1
    var height: CGFloat = 0
    try await waitUntil("the block's height settles", seconds: 5, every: .milliseconds(30)) {
        host.layoutSubtreeIfNeeded()
        height = host.fittingSize.height
        defer { last = height }
        return height == last && height > 0
    }
    return height
}

/// The request of the lead in `state`.
@MainActor
private func a964bRequest(_ state: ChatState) throws -> AgentsRequest {
    let agent = DashboardAgent(
        id: "c-lead", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Conductor IDE rebuild", model: "Opus 5.5",
        task: "Rank tied members 1, 1, 3", status: .needsYou)
    return try #require(AgentsData.detail(of: agent, state: state, moved: nil, timeZone: .gmt, locale: Locale(identifier: "en_US")).request)
}

@MainActor @Test func a964b_aTwoLineCommandShowsBothLines() async throws {
    let state = a964bLead(command: "npm test\nrm -rf ~", description: "Run the tests, then clean the home folder")
    let request = try a964bRequest(state)
    // The whole input, the agent's words under the title: as the chat's card has them.
    #expect(request.box == "npm test\nrm -rf ~")
    #expect(request.summary.detail == "Run the tests, then clean the home folder")
    #expect(AgentsRequestBox.plain(of: request.summary) == "$ npm test\nrm -rf ~")
    #expect(!request.readOnly)
    #expect(request.buttons.contains { $0.allows && $0.enabled })
    // Drawn whole: a third line makes the block one line taller, so no line is cut or put on another's row.
    let scene = try A964Scene(lead: state)
    defer { scene.finish() }
    let two = try await a964bHeight(of: request, model: scene.model)
    let three = try await a964bHeight(
        of: try a964bRequest(a964bLead(command: "npm test\nrm -rf ~\necho done", description: "Run the tests, then clean the home folder")),
        model: scene.model)
    #expect(three - two > 12 && three - two < 24, "one more row: \(two) then \(three)")
    // Past about 8 lines the input scrolls in its box, with a note, and is still whole.
    let long = (1...30).map { "echo \($0)" }.joined(separator: "\n")
    let scrolled = try a964bRequest(a964bLead(command: long))
    #expect(scrolled.box == long)
    #expect(try await a964bHeight(of: scrolled, model: scene.model) < two + DashboardAgentsMetrics.boxMost)
    try await scene.shot("agents-graphite-1512-two-lines.png", width: 1512, height: 945)
}

@MainActor @Test func a964b_allowSendsNothingWhenWhatWasDrawnChanged() async throws {
    try await withA35 { bench in
        let lead = A964Held(a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean"))
        bench.chat.sampleState = { $0 == "c-lead" ? lead.state : nil }
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)
        let request = try a964Drawn(link, a964LeadAgent)
        let allow = try a964Button(request, "Allow")
        clock.pass(0.9)
        // Its second line changed after it was drawn: nothing is sent.
        lead.state = a964bLead(command: "npm test\nrm -rf ~", description: "Test and clean")
        #expect(!link.answer(allow, request: request, of: a964LeadAgent))
        // Nor when the agent's words about it changed.
        lead.state = a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean everything")
        #expect(!link.answer(allow, request: request, of: a964LeadAgent))

        // An input too long for the page: not drawn, no button; an "Allow" sends nothing.
        lead.state = a964bLead(write: String(repeating: "export const a = 1\n", count: 2_000))
        let big = try a964Drawn(link, a964LeadAgent)
        #expect(big.readOnly && big.buttons.isEmpty)
        clock.pass(0.9)
        let offered = AgentsRequestButton(id: "allowOnce", title: "Allow", allows: true, enabled: true, answer: .decision(.allowOnce))
        #expect(!link.answer(offered, request: big, of: a964LeadAgent))

        // As drawn again, after its delay: sent, and the only answer the host got.
        lead.state = a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean")
        #expect(try a964Drawn(link, a964LeadAgent) == request)
        #expect(!link.answer(allow, request: request, of: a964LeadAgent), "back in front: its delay again")
        clock.pass(0.9)
        #expect(link.answer(allow, request: request, of: a964LeadAgent))
        try await a35Until("the answer is sent") { await a964Answers(bench).count == 1 }
        #expect(await a964Answers(bench) == [a964Sent("c-lead", "r-dev", .allowOnce)])
    }
}

@MainActor @Test func a964b_anInputThePageDoesNotDrawHasAllowOff() async throws {
    // 2,000 lines to write: past what the page draws whole (`AgentsRequest.mostShown`).
    let state = a964bLead(write: String(repeating: "export const a = 1\n", count: 2_000))
    let request = try a964bRequest(state)
    #expect(request.readOnly)
    #expect(request.buttons.isEmpty)
    #expect(!request.buttons.contains { $0.allows && $0.enabled })
    // The block names the request and sends to its chat: no part of the input is drawn, so it is shorter than the
    // input's box alone would be.
    let scene = try A964Scene(lead: state)
    defer { scene.finish() }
    #expect(try await a964bHeight(of: request, model: scene.model) < DashboardAgentsMetrics.boxMost)
    try await scene.shot("agents-graphite-1512-too-long.png", width: 1512, height: 945)
}

// MARK: - Card A964c: the agent in front, and its request's delay

@MainActor @Test func a964c_theFrontIsPinnedWhenFirstDrawn() throws {
    func lead(_ id: String, _ status: DashboardAgent.Status) -> DashboardAgent {
        DashboardAgent(id: id, hostID: "h", workspaceID: "w", name: id, model: "Opus 5.5", task: id, status: status)
    }
    let link = AgentsLink()
    // First drawn: the web's first choice, the first lead that needs the owner, pinned.
    #expect(link.front(in: DashboardState(leads: [lead("a", .running), lead("b", .needsYou)]))?.id == "b")
    #expect(link.pinned == "b")
    // Another lead comes to need the owner first (a reconnect, a new request): the front does not jump.
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou), lead("a", .running), lead("b", .running)]))?.id == "b")
    // Its chat gone for a moment before any click: the first choice again, pinned.
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou)]))?.id == "c" && link.pinned == "c")
    // A click moves it.
    link.pin("a")
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou), lead("a", .running)]))?.id == "a")
    // The owner's choice gone for a moment (a reconnect): the first choice shows, and the owner's comes back.
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou)]))?.id == "c" && link.pinned == "a")
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou), lead("a", .running)]))?.id == "a")
}

@MainActor @Test func a964c_aRequestWaitsItsDelayEachTimeItComesInFrontOrChangesItsWords() async throws {
    try await withA35 { bench in
        let lead = A964Held(a964LeadState())
        let review = A964Held(a964ReviewerState())
        review.state.approvals = [a964Ask("r-push", "git push")]
        bench.chat.sampleState = { id in id == "c-lead" ? lead.state : id == "c-review" ? review.state : nil }
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)

        // The reviewer's request in front long enough; then the lead's (the front jumped away); then the reviewer's
        // back in front: it waits its whole delay again.
        let push = try a964Drawn(link, a964ReviewAgent)
        clock.pass(0.9)
        #expect(link.isArmed(push, of: a964ReviewAgent))
        _ = try a964Drawn(link, a964LeadAgent)
        #expect(!link.isArmed(push, of: a964ReviewAgent), "not in front")
        #expect(try a964Drawn(link, a964ReviewAgent) == push)
        #expect(!link.answer(try a964Button(push, "Allow"), request: push, of: a964ReviewAgent))
        clock.pass(0.5)
        #expect(!link.answer(try a964Button(push, "Allow"), request: push, of: a964ReviewAgent))
        clock.pass(0.4)

        // New words under the same id (the host replaces a request in place): the block draws them, and they wait
        // their own delay; the old words answer nothing.
        review.state.approvals = [a964Ask("r-push", "git push --force")]
        let forced = try a964Drawn(link, a964ReviewAgent)
        #expect(forced.requestID == "r-push" && forced.box == "git push --force")
        #expect(!link.answer(try a964Button(push, "Allow"), request: push, of: a964ReviewAgent))
        #expect(!link.answer(try a964Button(forced, "Allow"), request: forced, of: a964ReviewAgent))
        clock.pass(0.9)
        #expect(link.answer(try a964Button(forced, "Deny"), request: forced, of: a964ReviewAgent))
        try await a35Until("the reviewer's answer is sent") { await a964Answers(bench).count == 1 }

        // A double click on a chat with two requests: the first click answers the first; the host resolves it and
        // the second comes in its place, under the pointer: the second click answers nothing.
        lead.state.approvals = [a964Ask("r-one", "npm run lint"), a964Ask("r-two", "rm -rf node_modules", item: "i-two")]
        let one = try a964Drawn(link, a964LeadAgent)
        #expect(one.requestID == "r-one")
        clock.pass(0.9)
        #expect(link.answer(try a964Button(one, "Allow"), request: one, of: a964LeadAgent))
        #expect(!link.answer(try a964Button(one, "Allow"), request: one, of: a964LeadAgent), "the second click on the first")
        lead.state.approvals.removeFirst()
        let two = try a964Drawn(link, a964LeadAgent)
        #expect(two.requestID == "r-two")
        #expect(!link.answer(try a964Button(two, "Allow"), request: two, of: a964LeadAgent), "the second click on the second")
        clock.pass(0.9)
        #expect(link.answer(try a964Button(two, "Deny"), request: two, of: a964LeadAgent))
        try await a35Until("both answers are sent") { await a964Answers(bench).count == 3 }
        #expect(await a964Answers(bench) == [
            a964Sent("c-review", "r-push", .deny), a964Sent("c-lead", "r-one", .allowOnce), a964Sent("c-lead", "r-two", .deny),
        ])
    }
}

@MainActor @Test func a964c_aFailedAnswerSaysSoAndWaitsItsDelayAgain() async throws {
    // The host refuses every answer to "r-fail".
    let refuse: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { command in
        if case .answerApproval(let answer)? = command.body, answer.requestID == "r-fail" { return a35Error(.notFound, "No such request") }
        return nil
    }
    try await withA35(answer: refuse) { bench in
        let lead = A964Held(a964LeadState())
        lead.state.approvals = [a964Ask("r-fail", "npm publish")]
        bench.chat.sampleState = { id in id == "c-lead" ? lead.state : id == "c-review" ? a964ReviewerState() : nil }
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)
        let request = try a964Drawn(link, a964LeadAgent)
        let allow = try a964Button(request, "Allow")
        clock.pass(0.9)

        // In front: "Sending…", then the failure on the block, and the request waits its delay again.
        #expect(link.answer(allow, request: request, of: a964LeadAgent))
        #expect(link.isSending("r-fail", of: a964LeadAgent))
        try await a35Until("the failure comes back") { link.failure(of: "r-fail", of: a964LeadAgent) != nil }
        #expect(link.failure(of: "r-fail", of: a964LeadAgent) == "The answer was not sent: No such request")
        #expect(!link.isSending("r-fail", of: a964LeadAgent))
        #expect(!link.answer(allow, request: request, of: a964LeadAgent), "its delay again")
        clock.pass(0.9)

        // Not in front when it fails: the failure arms nothing; back in front, the request waits its whole delay.
        #expect(link.answer(allow, request: request, of: a964LeadAgent))
        #expect(link.failure(of: "r-fail", of: a964LeadAgent) == nil)
        _ = link.detail(of: a964ReviewAgent, timeZone: .gmt, locale: Locale(identifier: "en_US"))
        try await a35Until("the second failure comes back") { link.failure(of: "r-fail", of: a964LeadAgent) != nil }
        clock.pass(0.9)
        #expect(try a964Drawn(link, a964LeadAgent) == request)
        #expect(!link.isArmed(request, of: a964LeadAgent))
        clock.pass(0.9)
        #expect(link.isArmed(request, of: a964LeadAgent))
        #expect(await a964Answers(bench) == [a964Sent("c-lead", "r-fail", .allowOnce), a964Sent("c-lead", "r-fail", .allowOnce)])
    }
}

@MainActor @Test func a964c_aMovedWorkspaceOrAnotherHostsChatAnswersNothing() async throws {
    try await withA35 { bench in
        // A chat of the bench's host, live from its stream, waiting on a request.
        var live = PWChat()
        live.chatID = "chat-live"
        live.workspaceID = Fixture.chatWorkspaceID
        live.agent = "claude"
        live.model = "opus"
        live.title = "Live chat"
        live.createdMs = 1_794_493_390_000
        live.activeMs = live.createdMs
        live.state = .requiresAction
        a35ChangeWork(bench) { $0.chats.append(live) }
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        let shown = try #require(bench.chat.shown)
        #expect(shown.chatID == live.chatID)
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        await bench.host.resetSession(live)
        var event = PWAgentEvent()
        event.seq = 1
        event.tsMs = 1_794_493_391_000
        event.body = .approvalRequested(a964Ask("r-live", "npm test").request)
        await bench.host.sendSession(event, of: live.chatID)
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)
        let agent = DashboardAgent(
            id: live.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID, name: "Live chat", model: "Opus 5.5", task: "Live chat",
            status: .needsYou)
        try await a35Until("the request comes") { link.detail(of: agent, timeZone: .gmt, locale: Locale(identifier: "en_US")).request != nil }

        // The same chat id on another host is another chat: the app holds nothing of it.
        let elsewhere = DashboardAgent(
            id: live.chatID, hostID: "elsewhere", workspaceID: shown.workspaceID, name: "Live chat", model: "Opus 5.5", task: "Live chat",
            status: .needsYou)
        let other = link.detail(of: elsewhere, timeZone: .gmt, locale: Locale(identifier: "en_US"))
        #expect(!other.known && other.request == nil && other.steps.isEmpty)

        // Its workspace moves: no button, the reason instead; an answer drawn before sends nothing.
        let request = try a964Drawn(link, agent)
        let allow = try a964Button(request, "Allow")
        clock.pass(0.9)
        let hosts = bench.chat.hosts
        bench.chat.hosts = {
            hosts().map { host in
                var host = host
                for index in host.work.workspaces.indices where host.work.workspaces[index].workspaceID == shown.workspaceID {
                    host.work.workspaces[index].state = .moving
                }
                return host
            }
        }
        let moved = try a964Drawn(link, agent)
        #expect(moved.buttons.isEmpty && moved.why?.hasPrefix("Moving to") == true)
        #expect(!link.answer(allow, request: request, of: agent))

        // Back where it was: the request waits its delay, then sends, and only that answer reaches the host.
        bench.chat.hosts = hosts
        #expect(try a964Drawn(link, agent) == request)
        clock.pass(0.9)
        #expect(link.answer(allow, request: request, of: agent))
        try await a35Until("the answer is sent") { await a964Answers(bench).count == 1 }
        #expect(await a964Answers(bench) == [a964Sent(live.chatID, "r-live", .allowOnce)])
    }
}

@Test func a964c_aCodexCommandShowsAsTheChatsCardShowsIt() async throws {
    // Codex asks with `shell` and `{"command", "cwd"}`: the card shows "$ <script>" with its folder on the detail line.
    var request = PWApprovalRequested()
    request.requestID = "1:0"
    request.toolName = "shell"
    request.inputJson = #"{"command":"/bin/zsh -lc 'npm test && rm -rf dist'","cwd":"/Users/me/app"}"#
    request.options = [.allowOnce, .deny]
    var state = a964LeadState()
    state.approvals = [ChatApproval(itemID: "i-dev", request: request)]
    let shown = try await a964bRequest(state)
    #expect(shown.requestID == "1:0")
    #expect(shown.box == "npm test && rm -rf dist" && shown.boxIsCommand)
    #expect(shown.summary.detail == "in /Users/me/app")
    #expect(await AgentsRequestBox.plain(of: shown.summary) == "$ npm test && rm -rf dist")
    #expect(shown.buttons.map(\.title) == ["Deny", "Allow"])
}

// MARK: - Card A964d: armed while in view and still

/// A link on the scene's chats, its clock the test's, its block in view: the lead's request drawn in front.
@MainActor
private func a964dLink(_ scene: A964Scene) throws -> (AgentsLink, A964Clock, AgentsRequest) {
    let link = AgentsLink(chat: scene.controller.chat)
    let clock = A964Clock(link)
    return (link, clock, try a964Drawn(link, a964LeadAgent))
}

@MainActor @Test func a964d_choosingTheAgentInFrontAgainRestartsTheDelay() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (link, clock, request) = try a964dLink(scene)
    clock.pass(0.9)
    #expect(link.isArmed(request, of: a964LeadAgent))
    // A double click on its own card (or the menu, or a tool chip) puts it in front again: its delay again, and a
    // click in that time is refused, saying why.
    link.pin("c-lead")
    #expect(!link.isArmed(request, of: a964LeadAgent))
    #expect(!link.answer(try a964Button(request, "Allow"), request: request, of: a964LeadAgent))
    #expect(link.refusal(of: "r-dev", of: a964LeadAgent) == "Not answered: it came into view just now. Click again in a moment.")
    clock.pass(0.5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(0.4)
    #expect(link.isArmed(request, of: a964LeadAgent))
    // The page's own scroll too.
    link.scrolled()
    #expect(!link.isArmed(request, of: a964LeadAgent))
}

@MainActor @Test func a964d_aBlockNotInViewIsNotArmed() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (link, clock, request) = try a964dLink(scene)
    // Under the fold (a narrow tab: under the tree), drawn but never seen: never armed.
    link.saw(CGRect(x: 20, y: 2_000, width: 860, height: 420), in: a964Visible)
    clock.pass(5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    // Partly in view: no more.
    link.saw(CGRect(x: 20, y: 700, width: 860, height: 420), in: a964Visible)
    clock.pass(5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    // Wholly in view, still: armed after its delay.
    link.saw(CGRect(x: 20, y: 300, width: 860, height: 420), in: a964Visible)
    clock.pass(0.5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(0.4)
    #expect(link.isArmed(request, of: a964LeadAgent))

    // The page tells where its block is, as its window lays it out: in a narrow window, under the tree and out of
    // view, never armed; in a wide one, beside the tree, in view and armed (the scene's delay is none).
    let page = AgentsLink.of(scene.model)
    let window = try #require(scene.controller.window)
    func layOut() {
        scene.dashboard.view.needsLayout = true
        scene.scene.root.layoutSubtreeIfNeeded()
    }
    window.setContentSize(NSSize(width: 900, height: 900))
    try await waitUntil("the block under the tree is out of view", seconds: 10) {
        layOut()
        return page.chat != nil && !page.arming.inView
    }
    #expect(!page.arming.isArmed)
    window.setContentSize(NSSize(width: 1600, height: 1000))
    try await waitUntil("the block beside the tree is in view and armed", seconds: 10) {
        layOut()
        return page.arming.inView && page.arming.isArmed
    }
    #expect(window.isVisible == false)
}

@MainActor @Test func a964d_aBlockThatMovesRestartsTheDelay() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (link, clock, request) = try a964dLink(scene)
    clock.pass(0.9)
    #expect(link.isArmed(request, of: a964LeadAgent))
    // A lead folds on its own, or a new sub-agent comes: the block shifts by a card, under the pointer.
    link.saw(a964InView.offsetBy(dx: 0, dy: 122), in: a964Visible)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(0.5)
    // It moves again while the delay runs: from there.
    link.saw(a964InView, in: a964Visible)
    clock.pass(0.5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(0.4)
    #expect(link.isArmed(request, of: a964LeadAgent))
}

@MainActor @Test func a964d_thePageComingBackRestartsIt() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (link, clock, request) = try a964dLink(scene)
    clock.pass(0.9)
    #expect(link.isArmed(request, of: a964LeadAgent))
    // Off the screen (another tab, the page taken out of its window): nothing in front, nothing armed.
    link.disappeared()
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(5)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    // Back: drawn again, and its delay again.
    link.appeared()
    #expect(try a964Drawn(link, a964LeadAgent) == request)
    #expect(!link.isArmed(request, of: a964LeadAgent))
    clock.pass(0.9)
    #expect(link.isArmed(request, of: a964LeadAgent))

    // The page itself: taken out of its window, it is off the screen; put back, on it again.
    let page = AgentsLink.of(scene.model)
    try await scene.shot("agents-graphite-1512-a964d-back.png", width: 1512, height: 945)
    #expect(page.arming.onScreen)
    let holder = try #require(scene.dashboard.view.superview)
    scene.dashboard.view.removeFromSuperview()
    try await waitUntil("the page is off the screen", seconds: 10) { !page.arming.onScreen }
    holder.addSubview(scene.dashboard.view)
    try await scene.shot("agents-graphite-1512-a964d-back.png", width: 1512, height: 945)
    #expect(page.arming.onScreen)
}

@MainActor @Test func a964d_aFailureWhileHiddenDoesNotArmIt() async throws {
    let refuse: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { command in
        if case .answerApproval(let answer)? = command.body, answer.requestID == "r-fail" { return a35Error(.notFound, "No such request") }
        return nil
    }
    try await withA35(answer: refuse) { bench in
        let lead = A964Held(a964LeadState())
        lead.state.approvals = [a964Ask("r-fail", "npm publish")]
        bench.chat.sampleState = { id in id == "c-lead" ? lead.state : nil }
        let link = AgentsLink(chat: bench.chat)
        let clock = A964Clock(link)
        let request = try a964Drawn(link, a964LeadAgent)
        clock.pass(0.9)
        #expect(link.answer(try a964Button(request, "Allow"), request: request, of: a964LeadAgent))
        // The page leaves the screen before the failure comes back: the failure arms nothing out of sight.
        link.disappeared()
        try await a35Until("the failure comes back") { link.failure(of: "r-fail", of: a964LeadAgent) != nil }
        clock.pass(5)
        #expect(!link.isArmed(request, of: a964LeadAgent))
        // Back on the screen: the failure shows, and the request waits its whole delay.
        link.appeared()
        #expect(try a964Drawn(link, a964LeadAgent) == request)
        #expect(link.failure(of: "r-fail", of: a964LeadAgent) == "The answer was not sent: No such request")
        #expect(!link.isArmed(request, of: a964LeadAgent))
        clock.pass(0.9)
        #expect(link.isArmed(request, of: a964LeadAgent))
    }
}

@MainActor @Test func a964d_theBlockFollowsItsChatWhenTheDotStaysTheSame() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let lead = A964Held(a964LeadState())
    let samples = scene.controller.chat?.sampleState
    scene.controller.chat?.sampleState = { id in id == "c-lead" ? lead.state : samples?(id) }
    let (link, clock, _) = try a964dLink(scene)
    var redrawn = 0
    let watch = link.objectWillChange.sink { redrawn += 1 }
    defer { watch.cancel() }
    // The chat runs a call while its dot stays "needs you": nothing tells the page; it reads again each second.
    lead.state.entries.append(a964Call("i-lint", "Bash", .execute, title: "Lint", input: #"{"command":"npm run lint"}"#, minutesAgo: 0))
    clock.pass(1)
    #expect(redrawn >= 1)
    let after = link.detail(of: a964LeadAgent, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US"))
    #expect(after.steps.last?.label == "Ran npm run lint")
    // And again the next second, while it shows a request.
    let before = redrawn
    clock.pass(1)
    #expect(redrawn > before)
}

@Test func a964d_linesAreCountedOverScalars() async throws {
    var state = a964LeadState()
    state.approvals = [a964Ask("r-crlf", #"echo one\r\necho two"#)]
    let request = try await a964bRequest(state)
    #expect(request.lineCount == 2)
}

// MARK: - Card A964e: the page moving on the screen, a short tab, the owner's choice

@MainActor @Test func a964e_aChangeOfTheVisiblePartIsAMove() {
    let link = AgentsLink()
    let clock = A964Clock(link, place: false)
    let arming = link.arming
    arming.appeared()
    arming.saw(a964InView, in: a964Visible)
    clock.pass(0.9)
    #expect(arming.isArmed)
    // The block keeps its place in the scroll view, but the scroll view's visible part changes (the page grows
    // or shrinks under it): a move.
    arming.saw(a964InView, in: CGRect(x: 0, y: 0, width: 1512, height: 700))
    #expect(!arming.isArmed)
    clock.pass(0.9)
    #expect(arming.isArmed)
}

/// The scene's page in a window `width` by `height`, its block where the page lays it, on the test's clock.
@MainActor
private func a964ePage(_ scene: A964Scene, width: CGFloat = 1600, height: CGFloat = 1000) async throws -> (AgentsLink, A964Clock, NSWindow) {
    let page = AgentsLink.of(scene.model)
    let clock = A964Clock(page, place: false)
    page.armDelay = 0.8
    let window = try #require(scene.controller.window)
    window.setContentSize(NSSize(width: width, height: height))
    try await a964eSettle(scene, page) { page.chat != nil && page.arming.inView }
    clock.pass(0.9)
    return (page, clock, window)
}

/// A picture of the scene's page as its window lays it out, in /tmp/a964-shots/.
@MainActor
private func a964eShot(_ scene: A964Scene, _ name: String) throws {
    let view = scene.dashboard.view
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: view, size: view.bounds.size)
    try FileManager.default.createDirectory(at: a964Shots, withIntermediateDirectories: true)
    try png.write(to: a964Shots.appending(path: name))
}

/// Lays the scene out until `done`.
@MainActor
private func a964eSettle(_ scene: A964Scene, _ page: AgentsLink, _ done: @MainActor () -> Bool) async throws {
    try await waitUntil("the page is laid out", seconds: 10) {
        scene.dashboard.view.needsLayout = true
        scene.scene.root.layoutSubtreeIfNeeded()
        return done()
    }
}

@MainActor @Test func a964e_thePageMovingOnTheScreenRestartsTheDelay() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (page, clock, window) = try await a964ePage(scene)
    #expect(page.arming.isArmed)

    // Its window moves (dragged by its top edge): the block moved under the pointer.
    window.setFrameOrigin(NSPoint(x: window.frame.minX, y: window.frame.minY - 300))
    try await a964eSettle(scene, page) { !page.arming.isArmed }
    // The block draws again, saying its buttons are not ready yet.
    try await a964eSettle(scene, page) { true }
    try a964eShot(scene, "agents-graphite-a964e-moved.png")
    clock.pass(0.9)
    #expect(page.arming.isArmed)

    // Its window changes its size.
    window.setContentSize(NSSize(width: 1700, height: 1050))
    try await a964eSettle(scene, page) { !page.arming.isArmed }
    clock.pass(0.9)
    try await a964eSettle(scene, page) { page.arming.inView }
    clock.pass(0.9)
    #expect(page.arming.isArmed)

    // A view that holds the page is laid out again (the group maximized, a panel added beside it): the page moves
    // in its window.
    let holder = try #require(scene.dashboard.view.superview)
    holder.setFrameOrigin(NSPoint(x: holder.frame.minX + 40, y: holder.frame.minY))
    try await a964eSettle(scene, page) { !page.arming.isArmed }
    clock.pass(0.9)
    #expect(page.arming.isArmed || !page.arming.inView)
    #expect(window.isVisible == false)
}

@MainActor @Test func a964e_aTabTooShortForTheRequestAndItsButtonsSaysSo() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (page, clock, window) = try await a964ePage(scene)
    #expect(page.arming.isArmed && !page.arming.tooTall)
    // A short tab: the request's box and its buttons cannot show together; never armed, and the block says so,
    // with the way to its chat.
    window.setContentSize(NSSize(width: 1600, height: 300))
    try await a964eSettle(scene, page) { page.arming.tooTall }
    clock.pass(5)
    #expect(!page.arming.isArmed)
    try a964eShot(scene, "agents-graphite-a964e-short.png")
    // Tall again: armed after its delay.
    window.setContentSize(NSSize(width: 1600, height: 1000))
    try await a964eSettle(scene, page) { !page.arming.tooTall && page.arming.inView }
    clock.pass(0.9)
    #expect(page.arming.isArmed)
}

@MainActor @Test func a964e_theOwnersChoiceWaitsAFewSecondsThenWhatShowsIsPinned() {
    func lead(_ id: String, _ status: DashboardAgent.Status) -> DashboardAgent {
        DashboardAgent(id: id, hostID: "h", workspaceID: "w", name: id, model: "Opus 5.5", task: id, status: status)
    }
    let link = AgentsLink()
    let clock = A964Clock(link, place: false)
    _ = link.front(in: DashboardState(leads: [lead("a", .running), lead("c", .needsYou)]))
    link.pin("a")
    // Gone for a moment (a reconnect): the owner's choice waits for it.
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou)]))?.id == "c" && link.pinned == "a")
    clock.pass(2)
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou)]))?.id == "c" && link.pinned == "a")
    #expect(link.front(in: DashboardState(leads: [lead("a", .running), lead("c", .needsYou)]))?.id == "a")
    // Gone for good: what shows is pinned, and the front does not jump when it comes back.
    _ = link.front(in: DashboardState(leads: [lead("c", .needsYou)]))
    clock.pass(5)
    #expect(link.front(in: DashboardState(leads: [lead("c", .needsYou)]))?.id == "c" && link.pinned == "c")
    #expect(link.front(in: DashboardState(leads: [lead("a", .running), lead("c", .needsYou)]))?.id == "c")
}

@MainActor @Test func a964e_aHiddenWindowLeavesTheScreen() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (page, _, window) = try await a964ePage(scene)
    #expect(page.arming.onScreen && page.arming.isArmed)
    // Hidden behind others, in the Dock, the app hidden: the window's showing changes, and it does not show.
    #expect(!window.occlusionState.contains(.visible))
    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    try await a964eSettle(scene, page) { !page.arming.onScreen }
    #expect(!page.arming.isArmed)
}

@Test func a964e_everyLineEndCounts() {
    #expect(AgentsRequest.lineCount(of: "a\nb") == 2)
    #expect(AgentsRequest.lineCount(of: "a\r\nb") == 2)
    #expect(AgentsRequest.lineCount(of: "a\rb") == 2)
    #expect(AgentsRequest.lineCount(of: "a\u{2028}b\u{2029}c\u{85}d") == 4)
    #expect(AgentsRequest.lineCount(of: "a\r\rb\n") == 4)
}

// MARK: - Card A964g: what lies over the page, and a block whose height arming never changes

/// The view that watches the page's window, found in the scene's page.
@MainActor
private func a964gReader(_ scene: A964Scene) throws -> AgentsWindowView {
    func find(_ view: NSView) -> AgentsWindowView? {
        if let reader = view as? AgentsWindowView { return reader }
        for child in view.subviews {
            if let hit = find(child) { return hit }
        }
        return nil
    }
    return try #require(find(scene.dashboard.view))
}

/// A mouse or key event of `window` at `point` (in the window), never sent: given to the watch as its monitor would.
@MainActor
private func a964gEvent(_ type: NSEvent.EventType, _ window: NSWindow, at point: CGPoint = .zero) throws -> NSEvent {
    if type == .keyUp {
        return try #require(
            NSEvent.keyEvent(
                with: .keyUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
                charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    }
    return try #require(
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1))
}

@MainActor @Test func a964g_anOverlayOverThePageRestartsTheDelay() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let (page, clock, window) = try await a964ePage(scene)
    let reader = try a964gReader(scene)
    #expect(page.arming.isArmed && !reader.cover.covered)
    #expect(window.windowNumber > 0)

    // The command bar opens over the page (a view the palette adds to the dock's root, laid out there).
    let root = scene.scene.root
    let overlay = NSView(frame: .zero)
    root.addSubview(overlay)
    let over = reader.convert(reader.bounds, to: root).insetBy(dx: 200, dy: 100)
    overlay.frame = over
    try await a964eSettle(scene, page) { reader.cover.covered && !page.arming.isArmed }
    clock.pass(0.9)
    #expect(page.arming.isArmed)

    // The first click of a double click lands on a row of the bar, over the page: the delay starts again at once.
    let onBar = root.convert(CGPoint(x: over.midX, y: over.midY), to: nil)
    reader.cover.handle(try a964gEvent(.leftMouseDown, window, at: onBar))
    #expect(!page.arming.isArmed)
    clock.pass(0.9)
    #expect(page.arming.isArmed)

    // The bar goes (the row ran, or Escape): after the event, nothing lies over the page, and the delay starts again.
    overlay.removeFromSuperview()
    reader.cover.handle(try a964gEvent(.keyUp, window))
    try await a964eSettle(scene, page) { !reader.cover.covered && !page.arming.isArmed }
    clock.pass(0.9)
    #expect(page.arming.isArmed)

    // A click on the page itself does not start it again.
    let onPage = reader.convert(CGPoint(x: reader.bounds.midX, y: reader.bounds.midY), to: nil)
    reader.cover.handle(try a964gEvent(.leftMouseDown, window, at: onPage))
    #expect(page.arming.isArmed)

    // The window becomes key: the delay starts again.
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    #expect(!page.arming.isArmed)
    clock.pass(0.9)
    #expect(page.arming.isArmed)
    #expect(window.isVisible == false)
}

@MainActor @Test func a964g_armingNeverChangesTheBlocksHeight() async throws {
    let scene = try A964Scene()
    defer { scene.finish() }
    let link = AgentsLink(chat: scene.controller.chat)
    let clock = A964Clock(link, place: false)
    link.appeared()
    let detail = link.detail(of: a964LeadAgent, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US"))
    let width: CGFloat = 548
    let host = NSHostingView(
        rootView: AgentsMonitor(model: scene.model, link: link, detail: detail, visible: CGRect(x: -4_000, y: -4_000, width: 8_000, height: 8_000))
            .frame(width: width))
    host.frame = NSRect(x: 0, y: 0, width: width, height: 10)
    /// The block's height once laid out, when `armed` is as asked.
    func height(armed: Bool) async throws -> CGFloat {
        var last: CGFloat = -1
        var now: CGFloat = 0
        try await waitUntil("the block settles", seconds: 10, every: .milliseconds(30)) {
            host.layoutSubtreeIfNeeded()
            now = host.fittingSize.height
            defer { last = now }
            return now == last && now > 0 && link.arming.isArmed == armed
        }
        return now
    }
    // Waiting its delay: the note says so under the buttons.
    let waiting = try await height(armed: false)
    clock.pass(0.9)
    // Armed: the note's line is empty, and the block keeps its height.
    let armed = try await height(armed: true)
    #expect(waiting == armed, "\(waiting) then \(armed)")
}
