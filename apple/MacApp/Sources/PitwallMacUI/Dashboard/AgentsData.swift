import AppKit
import Combine
import PitwallKit

// Card A964. What the Dashboard's page "Agents" shows of an agent, from what
// the app knows: the tree of `DashboardState` (each lead and the chats it
// started), and of the agent in front, what its chat's state holds when the
// app holds it (a chat open in a tab, or a sample of the fixture): its waiting
// request with the very buttons of the chat's card, its last tool calls, and
// the tools those calls used. The app keeps no cost and no time of a turn, so
// none is shown; nor the tools an agent has not used, as the app does not keep
// an agent's list of tools.

/// What a button of the agent's request sends: the action of the same button of the chat's card.
enum AgentsAnswer: Equatable, Sendable {
    /// "Allow", "Deny", and an engine question's options: `answer_approval` with this decision.
    case decision(PWApprovalOption)
    /// A choice of an agent of part 5: `answer_approval` with its `choice_id` and its kind.
    case choice(ApprovalAnswer)
}

/// One button of the request, as the chat's card has it.
struct AgentsButton: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    /// The card's "Allow" look; else the look of "Deny".
    let allows: Bool
    /// Off as on the card: an input the host cut is never allowed.
    let enabled: Bool
    let answer: AgentsAnswer
}

/// The request an agent waits on, as the chat's card shows it: whole, never a part of it. The owner allows what he
/// reads here, so the page draws all the card draws, or nothing that allows.
struct AgentsRequest: Equatable, Sendable {
    let requestID: String
    /// What the chat's card shows (`ChatBlockViews.shownSummary`): the title, the input that runs, the content or the
    /// change under it, the detail line, the long runs of spaces, and whether the host cut the input.
    let summary: ApprovalSummary
    /// The server of an engine question ("linear"), as the card names it; else nil.
    let server: String?
    /// The card's note under "Deny" of part 5; else nil.
    let denyNote: String?
    /// The card's notes: long runs of spaces, an input the host cut.
    let notes: [String]
    /// The buttons of the chat's card, in its order; empty when the workspace moves (`movedReason`), or when the input
    /// is too long for the page (`readOnly`).
    let buttons: [AgentsButton]
    /// Why there is no button: the workspace moves or moved.
    let why: String?
    /// When the request came, when the app knows it.
    let atMs: UInt64?
    /// The input is too long for the page to draw whole: the page names the request and sends to its chat, where it is
    /// read whole and answered. No button here.
    let readOnly: Bool

    var title: String { summary.title }
    var box: String { summary.box }
    var boxIsCommand: Bool { summary.boxIsCommand }

    /// The most text (the input, what is under it, and the detail) the page draws, in characters.
    // ponytail: a fixed budget: SwiftUI lays out a text whole, so one of the host's 256 KB would stall the page. A
    // text view that lays out lazily (as the chat's card) would lift it.
    static let mostShown = 20_000

    /// The request of `row`, `moved` naming why its workspace's requests are not answered.
    @MainActor
    init(row: ApprovalRow, moved: String?, atMs: UInt64?) {
        let summary = ChatBlockViews.shownSummary(row.summary)
        var notes: [String] = []
        if summary.hasHiddenSpace { notes.append("This command holds long runs of spaces.") }
        if summary.inputCut { notes.append("The host cut this input: it is too long to show whole.") }
        let size = summary.box.count + (summary.body?.count ?? 0) + (summary.detail?.count ?? 0)
        requestID = row.requestID
        self.summary = summary
        server = row.engineQuestion.flatMap { $0.server.isEmpty ? nil : $0.server }
        denyNote = row.denyNote
        self.notes = notes
        readOnly = size > Self.mostShown
        buttons = moved == nil && !readOnly ? Self.buttons(of: row) : []
        why = moved
        self.atMs = atMs
    }

    /// How many lines the input and what is under it hold, as written.
    var lineCount: Int {
        let text = summary.box + (summary.body.map { "\n\n" + $0 } ?? "")
        return text.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    /// The buttons of the chat's card for `row` (ChatBlockViews: "Allow" and "Deny" for a question of the agent,
    /// the choices of part 5, the options of an engine question), with an input the host cut never allowed.
    static func buttons(of row: ApprovalRow) -> [AgentsButton] {
        let cut = row.summary.inputCut
        if let question = row.engineQuestion {
            let named: [(PWApprovalOption, String, String, Bool)] = [
                (.allowOnce, "allowOnce", "Allow once", true), (.allowAlways, "always", "Always", true), (.deny, "deny", "Deny", false),
            ]
            return named.filter { question.options.contains($0.0) }.map { option, id, title, allows in
                AgentsButton(id: id, title: title, allows: allows, enabled: !(allows && cut), answer: .decision(option))
            }
        }
        if !row.buttons.isEmpty {
            return row.buttons.map { button in
                let allows = button.style == .allow
                return AgentsButton(id: button.id, title: button.title, allows: allows, enabled: !(allows && cut), answer: .choice(button.answer))
            }
        }
        // A question of the agent: "Allow" sends `allow: true` (ALLOW_ONCE), "Deny" `allow: false` (DENY).
        return [
            AgentsButton(id: "deny", title: "Deny", allows: false, enabled: true, answer: .decision(.deny)),
            AgentsButton(id: "allowOnce", title: "Allow", allows: true, enabled: !cut, answer: .decision(.allowOnce)),
        ]
    }
}

/// One tool call of the agent, newest last.
struct AgentsStep: Equatable, Sendable, Identifiable {
    let id: String
    /// "Ran npm test", "Read score-fight.ts".
    let label: String
    let tool: AgentsToolKind
    let status: ToolLineStatus
    let atMs: UInt64?
}

/// The tools of the graph, by what the chat's line says the call did.
enum AgentsToolKind: Hashable, Sendable {
    case read, edit, search, terminal, web, agent, question, plan
    /// A tool of an outside server, by the server's name.
    case server(String)
    case other(String)

    /// The chat's verb of a line (`ToolLine.verb`) and its name.
    init(verb: String, name: String) {
        switch verb {
        case "Read": self = .read
        case "Edited": self = .edit
        case "Searched": self = .search
        case "Ran": self = .terminal
        case "Fetched": self = .web
        case "Asked an agent": self = .agent
        case "Asked": self = .question
        case "Planned": self = .plan
        default:
            // "<tool> (<server>)": a tool of an outside server.
            if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
                self = .server(String(name[name.index(after: open)..<name.index(before: name.endIndex)]))
            } else {
                self = .other(name)
            }
        }
    }

    var name: String {
        switch self {
        case .read: "Read"
        case .edit: "Edit"
        case .search: "Search"
        case .terminal: "Terminal"
        case .web: "Web"
        case .agent: "Sub-agent"
        case .question: "Question"
        case .plan: "Plan"
        case .server(let name): name
        case .other(let name): name
        }
    }

    /// Its mark: a symbol of the system.
    var symbol: String {
        switch self {
        case .read: "doc.text"
        case .edit: "pencil"
        case .search: "magnifyingglass"
        case .terminal: "terminal"
        case .web: "globe"
        case .agent: "person.2"
        case .question: "questionmark.bubble"
        case .plan: "list.bullet"
        case .server: "puzzlepiece"
        case .other: "wrench.adjustable"
        }
    }
}

/// A tool of the graph: how often the agent used it, and when last.
struct AgentsTool: Equatable, Sendable, Identifiable {
    let kind: AgentsToolKind
    let calls: Int
    let lastMs: UInt64?
    var id: String { kind.name }
}

/// The agent in front, as far as the app knows it.
struct AgentsDetail: Equatable, Sendable {
    let agent: DashboardAgent
    /// The app holds its chat's state: its steps, its tools and its request can be shown.
    let known: Bool
    let request: AgentsRequest?
    /// Its last calls, newest last.
    let steps: [AgentsStep]
    /// Every tool its known calls used, the most used first.
    let tools: [AgentsTool]
}

enum AgentsData {
    /// How many of the last calls the block lists.
    static let stepCount = 6

    /// The agent shown first: the web's choice, the first lead that waits for the owner, else the first that runs,
    /// else the first agent.
    static func firstSelected(_ state: DashboardState) -> String? {
        (state.leads.first { $0.status.needsOwner } ?? state.running.first ?? state.all.first)?.id
    }

    /// The agent `id` of `state`, lead or sub-agent.
    static func agent(_ id: String?, in state: DashboardState) -> DashboardAgent? {
        guard let id else { return nil }
        return state.all.first { $0.id == id }
    }

    /// The lead of an agent: itself, or the lead it runs under.
    static func lead(of id: String, in state: DashboardState) -> DashboardAgent? {
        state.leads.first { $0.id == id || $0.children.contains { $0.id == id } }
    }

    /// The leads folded at first (the web's rule): those with sub-agents of which none runs.
    static func foldedAtFirst(_ state: DashboardState) -> Set<String> {
        Set(state.leads.filter { !$0.children.isEmpty && !$0.children.contains { $0.status == .running } }.map(\.id))
    }

    /// A call as the chat's line says it: its verb and its name ("Ran npm test"); a sub-agent asked by what it was
    /// asked ("Ask the reviewer to read the diff"), its words already a sentence.
    static func label(of line: ToolLine) -> String {
        if line.verb == "Asked an agent", line.name != "Task", !line.name.isEmpty { return line.name }
        return "\(line.verb) \(line.name)"
    }

    /// What the app knows of `agent` from its chat's `state` (empty: the app does not hold it). `moved`: why its
    /// workspace's requests are not answered (the chat's `movedReason`), else nil.
    @MainActor
    static func detail(of agent: DashboardAgent, state: ChatState, moved: String?, timeZone: TimeZone, locale: Locale) -> AgentsDetail {
        guard state.chat.chatID == agent.id else { return AgentsDetail(agent: agent, known: false, request: nil, steps: [], tools: []) }
        let rows = ChatRows.make(state, timeZone: timeZone, locale: locale)
        let times = Dictionary(state.entries.map { ($0.id, $0.tsMs) }, uniquingKeysWith: { first, _ in first })
        var request: AgentsRequest?
        if case .approval(let row)? = rows.first(where: { if case .approval = $0 { true } else { false } }) {
            request = AgentsRequest(row: row, moved: moved, atMs: times[row.itemID])
        }
        let lines = rows.flatMap { row -> [ToolLine] in
            if case .tools(let tools) = row { return tools.lines }
            return []
        }
        let calls = lines.filter { $0.status != .waiting }.map { line in
            AgentsStep(id: line.id, label: label(of: line), tool: AgentsToolKind(verb: line.verb, name: line.name), status: line.status, atMs: times[line.id])
        }
        var tools: [AgentsToolKind: (calls: Int, last: UInt64?)] = [:]
        var order: [AgentsToolKind] = []
        for call in calls {
            if tools[call.tool] == nil { order.append(call.tool) }
            let last = [tools[call.tool]?.last, call.atMs].compactMap { $0 }.max()
            tools[call.tool] = ((tools[call.tool]?.calls ?? 0) + 1, last)
        }
        let used = order.map { AgentsTool(kind: $0, calls: tools[$0]?.calls ?? 0, lastMs: tools[$0]?.last) }
            .enumerated().sorted { $0.element.calls != $1.element.calls ? $0.element.calls > $1.element.calls : $0.offset < $1.offset }.map(\.element)
        return AgentsDetail(agent: agent, known: true, request: request, steps: Array(calls.suffix(stepCount)), tools: used)
    }
}

/// Card A964. The chats of the window the page is in: the agent's state, and the answer of its request. The page
/// finds its window's controllers (`DockWindowController.chat`); a test gives its own.
///
/// An answer is guarded as Needs you's (A959's check): a request is known by its host, its chat and its id (an id
/// such as Codex's "1:0" comes again in another chat); it takes a button only once it has been on the screen for
/// `armDelay`, so a double click never allows the request that comes in the place of the one answered; the one
/// answered shows "Sending…" until its host resolves it, and takes no second answer; and the request is answered
/// only while its words are still those that were drawn.
@MainActor
final class AgentsLink: ObservableObject {
    /// Found or given: the page draws again with it.
    weak var chat: ChatController? {
        willSet { objectWillChange.send() }
    }
    /// The clock of the guard; a test gives its own.
    var clock: @MainActor () -> Date = { Date() }
    /// How long a request is on the screen before a button answers it.
    var armDelay: TimeInterval = 0.8
    /// When each request was first drawn, by its key.
    private var seen: [String: Date] = [:]
    /// The requests answered that their host has not resolved yet, by key.
    private var sending: Set<String> = []

    init(chat: ChatController? = nil) {
        self.chat = chat
    }

    /// The chat of `agent`.
    static func shown(_ agent: DashboardAgent) -> ShownChat {
        ShownChat(hostID: agent.hostID, workspaceID: agent.workspaceID, chatID: agent.id)
    }

    /// A request by its host, its chat and its id.
    static func key(_ requestID: String, of agent: DashboardAgent) -> String {
        "\(agent.hostID)/\(agent.id)/\(requestID)"
    }

    /// What the app knows of `agent` now. Its request counts as drawn from here: its buttons answer `armDelay` later.
    func detail(of agent: DashboardAgent, timeZone: TimeZone, locale: Locale) -> AgentsDetail {
        guard let chat else { return AgentsData.detail(of: agent, state: ChatState(), moved: nil, timeZone: timeZone, locale: locale) }
        let shown = Self.shown(agent)
        let state = chat.state(in: shown)
        let detail = AgentsData.detail(of: agent, state: state, moved: chat.movedReason(of: shown), timeZone: timeZone, locale: locale)
        if let request = detail.request {
            let key = Self.key(request.requestID, of: agent)
            if seen[key] == nil {
                seen[key] = clock()
                // Drawn again once its buttons answer.
                let delay = armDelay
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    self?.objectWillChange.send()
                }
            }
        }
        // An answered request that its host resolved: forgotten after this drawing, so the same id may come again.
        let waiting = Set(state.approvals.map { Self.key($0.id, of: agent) })
        let resolved = sending.filter { $0.hasPrefix("\(agent.hostID)/\(agent.id)/") && !waiting.contains($0) }
        if !resolved.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sending.subtract(resolved)
                for key in resolved { self.seen[key] = nil }
                self.objectWillChange.send()
            }
        }
        return detail
    }

    /// True once the request has been on the screen for `armDelay`.
    func isArmed(_ requestID: String, of agent: DashboardAgent) -> Bool {
        guard let first = seen[Self.key(requestID, of: agent)] else { return false }
        return clock().timeIntervalSince(first) >= armDelay
    }

    /// True while the answer of the request is on its way.
    func isSending(_ requestID: String, of agent: DashboardAgent) -> Bool {
        sending.contains(Self.key(requestID, of: agent))
    }

    /// A button of `drawn`, the request of `agent` as the block drew it, sent as the chat's card sends it, to that
    /// agent's chat only. Sent only while that request still waits in its chat with the words drawn, once it has
    /// been on the screen for `armDelay`, never twice, while its workspace does not move, and while the button is
    /// on. True when it was sent.
    @discardableResult
    func answer(_ button: AgentsButton, request drawn: AgentsRequest, of agent: DashboardAgent) -> Bool {
        guard let chat, button.enabled, drawn.buttons.contains(button) else { return false }
        let key = Self.key(drawn.requestID, of: agent)
        guard !sending.contains(key), isArmed(drawn.requestID, of: agent) else { return false }
        let shown = Self.shown(agent)
        guard chat.movedReason(of: shown) == nil else { return false }
        // The request as it waits now, read as the block reads it: all of it must be what was drawn, its whole
        // input, what is under it, its detail, its notes and its buttons.
        var state = chat.state(in: shown)
        guard let live = state.approvals.first(where: { $0.id == drawn.requestID }) else { return false }
        state.approvals = [live]
        guard let now = AgentsData.detail(of: agent, state: state, moved: nil, timeZone: .gmt, locale: Locale(identifier: "en_US")).request,
            now == drawn
        else { return false }
        sending.insert(key)
        objectWillChange.send()
        switch button.answer {
        case .decision(let decision): chat.answer(drawn.requestID, decision: decision, in: shown)
        case .choice(let answer): chat.answer(drawn.requestID, with: answer, in: shown)
        }
        return true
    }
}
