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
        AgentsFront.set("c-lead", for: model)
        scene.root.layoutSubtreeIfNeeded()
    }

    func finish() { scene.finish() }

    /// The tab drawn at `width` by `height`, kept in /tmp/a964-shots/ as `name`.
    @discardableResult
    func shot(_ name: String, width: CGFloat, height: CGFloat) async throws -> Data {
        dashboard.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        dashboard.view.layoutSubtreeIfNeeded()
        // The page finds its window's chats at the next turn.
        try await Task.sleep(for: .milliseconds(80))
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
    // The tree: the lead, and under it the two agents it started.
    let lead = try #require(state.leads.first { $0.id == "c-lead" })
    #expect(lead.name == "Conductor IDE rebuild" && lead.task == "Rank tied members 1, 1, 3" && lead.status == .needsYou)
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

@MainActor @Test func a964_aButtonSendsWhatTheChatsCardSendsToItsAgentOnly() async throws {
    try await withA35 { bench in
        // The lead's chat and its reviewer's, held as the fixture holds a sample; the chat in front is another one.
        // Both wait on a request "r-dev": an id such as Codex's "1:0" comes again in another chat.
        let lead = A964Held(a964LeadState())
        var review = a964ReviewerState()
        review.approvals = [a964Ask("r-dev", "git push --force")]
        bench.chat.sampleState = { [review] id in id == "c-lead" ? lead.state : id == "c-review" ? review : nil }
        let link = AgentsLink(chat: bench.chat)
        var now = Date(timeIntervalSince1970: 1_794_493_380)
        link.clock = { now }
        let leadAgent = DashboardAgent(
            id: "c-lead", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Conductor IDE rebuild", model: "Opus 5.5",
            task: "Rank tied members 1, 1, 3", status: .needsYou)
        let reviewAgent = DashboardAgent(
            id: "c-review", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Reviewer", model: "Sonnet 4.6",
            task: "Reviewer", status: .needsYou)
        #expect(bench.chat.shown?.chatID != "c-lead")
        @MainActor func drawn(_ agent: DashboardAgent) throws -> AgentsRequest {
            try #require(link.detail(of: agent, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US")).request)
        }
        @MainActor func answers() async -> [PWAnswerApproval] {
            await bench.commands { if case .answerApproval(let answer) = $0 { answer } else { nil } }
        }
        func sent(_ chatID: String, _ requestID: String, _ decision: PWApprovalOption) -> PWAnswerApproval {
            var answer = PWAnswerApproval()
            answer.chatID = chatID
            answer.requestID = requestID
            answer.decision = decision
            return answer
        }

        // A request just drawn takes no button: a double click must not allow the one that comes in place of another.
        // The block draws again once it does.
        var redrawn = 0
        let watch = link.objectWillChange.sink { redrawn += 1 }
        defer { watch.cancel() }
        let request = try drawn(leadAgent)
        let allow = try #require(request.buttons.first { $0.title == "Allow" })
        let deny = try #require(request.buttons.first { $0.title == "Deny" })
        #expect(!link.isArmed("r-dev", of: leadAgent))
        #expect(!link.answer(allow, request: request, of: leadAgent))
        now += 0.5
        #expect(!link.answer(allow, request: request, of: leadAgent))
        now += 0.4
        #expect(link.isArmed("r-dev", of: leadAgent))
        try await waitUntil("the block draws again when its buttons answer", seconds: 5) { redrawn > 0 }

        // "Allow" sends what the card's "Allow" sends (`ChatListAction.answer(allow: true)`), to the lead's chat: ALLOW_ONCE,
        // no choice, no message. Once: a second click, or "Deny" after it, sends nothing; the request shows "Sending…".
        #expect(link.answer(allow, request: request, of: leadAgent))
        #expect(!link.answer(allow, request: request, of: leadAgent))
        #expect(!link.answer(deny, request: request, of: leadAgent))
        #expect(link.isSending("r-dev", of: leadAgent))
        try await a35Until("the answer is sent") { await answers().count == 1 }
        #expect(await answers() == [sent("c-lead", "r-dev", .allowOnce)])
        // Until its host resolves it, even drawn again.
        _ = try drawn(leadAgent)
        try await Task.sleep(for: .milliseconds(100))
        #expect(link.isSending("r-dev", of: leadAgent))

        // The reviewer's "r-dev" is another request: not sending, and drawn only now, so not armed yet.
        let reviewRequest = try drawn(reviewAgent)
        #expect(!link.isSending("r-dev", of: reviewAgent))
        #expect(!link.answer(deny, request: reviewRequest, of: reviewAgent))
        now += 0.9
        #expect(link.answer(deny, request: reviewRequest, of: reviewAgent))
        try await a35Until("the reviewer's answer is sent") { await answers().count == 2 }
        #expect(await answers().last == sent("c-review", "r-dev", .deny))

        // The host resolves the lead's request and the lead asks another: "Sending…" goes, and the new one arms in its turn.
        lead.state.approvals = [a964Ask("r-build", "npm run build")]
        let next = try drawn(leadAgent)
        try await waitUntil("the answered request is forgotten", seconds: 5) { !link.isSending("r-dev", of: leadAgent) }
        #expect(next.box == "npm run build")
        #expect(!link.answer(deny, request: next, of: leadAgent))
        now += 0.9

        // Its words changed under the click: nothing is sent. Nor for a request that no longer waits.
        lead.state.approvals = [a964Ask("r-build", "npm run build && rm -rf dist")]
        #expect(!link.answer(deny, request: next, of: leadAgent))
        lead.state.approvals = []
        #expect(!link.answer(deny, request: next, of: leadAgent))
        // A button drawn for another request is not one of this one's.
        lead.state.approvals = [a964Ask("r-build", "npm run build")]
        let other = AgentsButton(id: "deny-all", title: "Deny all", allows: false, enabled: true, answer: .decision(.deny))
        #expect(!link.answer(other, request: next, of: leadAgent))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await answers().count == 2)

        // As drawn: "Deny" sends DENY, to the lead's chat.
        #expect(link.answer(deny, request: next, of: leadAgent))
        try await a35Until("the third answer is sent") { await answers().count == 3 }
        #expect(await answers().last == sent("c-lead", "r-build", .deny))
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
    // As a person sees it: the request on the screen long enough (`AgentsLink.armDelay`) for its buttons to answer.
    // Off the screen, the page draws again only when its size changes: each picture below changes it.
    try await scene.shot("agents-\(theme)-1512.png", width: 1512, height: 945)
    try await Task.sleep(for: .seconds(1))
    try await scene.shot("agents-\(theme)-900.png", width: 900, height: 900)
    // The page under the fold at 900: the agent in front, under the tree.
    try await scene.shot("agents-\(theme)-900-tall.png", width: 900, height: 2200)
    try await scene.shot("agents-\(theme)-1512.png", width: 1512, height: 945)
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
    #expect(try await a964bHeight(of: scrolled, model: scene.model) < two + AgentsMetrics.boxMost)
    try await scene.shot("agents-graphite-1512-two-lines.png", width: 1512, height: 945)
}

@MainActor @Test func a964b_allowSendsNothingWhenWhatWasDrawnChanged() async throws {
    try await withA35 { bench in
        let lead = A964Held(a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean"))
        bench.chat.sampleState = { $0 == "c-lead" ? lead.state : nil }
        let link = AgentsLink(chat: bench.chat)
        var now = Date(timeIntervalSince1970: 1_794_493_380)
        link.clock = { now }
        let agent = DashboardAgent(
            id: "c-lead", hostID: Fixture.workHostID, workspaceID: a964Workspace, name: "Conductor IDE rebuild", model: "Opus 5.5",
            task: "Rank tied members 1, 1, 3", status: .needsYou)
        @MainActor func drawn() throws -> AgentsRequest {
            try #require(link.detail(of: agent, timeZone: .gmt, locale: Locale(identifier: "en_US")).request)
        }
        @MainActor func answers() async -> [PWAnswerApproval] {
            await bench.commands { if case .answerApproval(let answer) = $0 { answer } else { nil } }
        }
        let request = try drawn()
        let allow = try #require(request.buttons.first { $0.title == "Allow" })
        now += 0.9
        // Its second line changed after it was drawn: nothing is sent.
        lead.state = a964bLead(command: "npm test\nrm -rf ~", description: "Test and clean")
        #expect(!link.answer(allow, request: request, of: agent))
        // Nor when the agent's words about it changed.
        lead.state = a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean everything")
        #expect(!link.answer(allow, request: request, of: agent))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await answers().isEmpty)
        // As drawn again: sent.
        lead.state = a964bLead(command: "npm test\nrm -rf ./dist", description: "Test and clean")
        #expect(link.answer(allow, request: request, of: agent))
        try await a35Until("the answer is sent") { await answers().count == 1 }

        // An input too long for the page: not drawn, no button; an "Allow" sends nothing.
        lead.state = a964bLead(write: String(repeating: "export const a = 1\n", count: 2_000))
        lead.state.approvals[0].request.requestID = "r-big"
        let big = try drawn()
        #expect(big.readOnly)
        #expect(big.buttons.isEmpty)
        now += 0.9
        let offered = AgentsButton(id: "allowOnce", title: "Allow", allows: true, enabled: true, answer: .decision(.allowOnce))
        #expect(!link.answer(offered, request: big, of: agent))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await answers().count == 1)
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
    #expect(try await a964bHeight(of: request, model: scene.model) < AgentsMetrics.boxMost)
    try await scene.shot("agents-graphite-1512-too-long.png", width: 1512, height: 945)
}
