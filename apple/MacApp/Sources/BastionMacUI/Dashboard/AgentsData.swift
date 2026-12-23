import AppKit
import Combine
import BastionKit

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
    case decision(BNApprovalOption)
    /// A choice of an agent of part 5: `answer_approval` with its `choice_id` and its kind.
    case choice(ApprovalAnswer)
}

/// One button of the request, as the chat's card has it.
struct AgentsRequestButton: Equatable, Sendable, Identifiable {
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
    /// A page visit and the live approval as it was read, never a sample.
    struct Follow: Equatable, Sendable {
        let source: AgentsFollow
        let target: AgentsAccessTarget
    }

    struct Direct: Equatable, Sendable {
        let visit: UUID
        let source: AgentsFollow
        let generation: Int
    }

    let live: Follow?
    fileprivate var direct: Direct?
    /// Only background watches replace the pane's steps with the machine label.
    var follow: Follow? { live?.source.inPane == false ? live : nil }
    fileprivate var placement: UUID?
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
    let buttons: [AgentsRequestButton]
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

    static let mostShown = Limits.toolCallMostShown

    /// The request of `row`, `moved` naming why its workspace's requests are not answered.
    @MainActor
    init(row: ApprovalRow, moved: String?, atMs: UInt64?, follow: Follow? = nil) {
        live = follow
        let summary = ChatBlockViews.shownSummary(row.summary)
        let size = summary.box.count + (summary.body?.count ?? 0) + (summary.detail?.count ?? 0)
        requestID = row.requestID
        self.summary = summary
        server = row.engineQuestion.flatMap { $0.server.isEmpty ? nil : $0.server }
        denyNote = row.denyNote
        notes = ChatBlockViews.notes(of: summary)
        readOnly = size > Self.mostShown
        buttons = moved == nil && !readOnly ? Self.buttons(of: row) : []
        why = moved
        self.atMs = atMs
    }

    /// How many lines the input and what is under it hold, as written.
    var lineCount: Int {
        Self.lineCount(of: summary.box + (summary.body.map { "\n\n" + $0 } ?? ""))
    }

    /// The lines of `text`: one more for each line end, over its scalars ("\r\n" is one character, and one line
    /// end), a lone "\r", U+2028, U+2029 and U+0085 too.
    static func lineCount(of text: String) -> Int {
        var count = 1
        var afterReturn = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A: if !afterReturn { count += 1 }
            case 0x0D, 0x2028, 0x2029, 0x85: count += 1
            default: break
            }
            afterReturn = scalar.value == 0x0D
        }
        return count
    }

    /// The buttons of the chat's card for `row` (ChatBlockViews: "Allow" and "Deny" for a question of the agent,
    /// the choices of part 5, the options of an engine question), with an input the host cut never allowed.
    static func buttons(of row: ApprovalRow) -> [AgentsRequestButton] {
        let cut = row.summary.inputCut
        if let question = row.engineQuestion {
            let named: [(BNApprovalOption, String, String, Bool)] = [
                (.allowOnce, "allowOnce", "Allow once", true), (.allowAlways, "always", "Always", true), (.deny, "deny", "Deny", false),
            ]
            return named.filter { question.options.contains($0.0) }.map { option, id, title, allows in
                AgentsRequestButton(id: id, title: title, allows: allows, enabled: !(allows && cut), answer: .decision(option))
            }
        }
        if !row.buttons.isEmpty {
            return row.buttons.map { button in
                let allows = button.style == .allow
                return AgentsRequestButton(id: button.id, title: button.title, allows: allows, enabled: !(allows && cut), answer: .choice(button.answer))
            }
        }
        // A question of the agent: "Allow" sends `allow: true` (ALLOW_ONCE), "Deny" `allow: false` (DENY).
        return [
            AgentsRequestButton(id: "deny", title: "Deny", allows: false, enabled: true, answer: .decision(.deny)),
            AgentsRequestButton(id: "allowOnce", title: "Allow", allows: true, enabled: !cut, answer: .decision(.allowOnce)),
        ]
    }
}

/// One tool call of the agent, newest last.
struct AgentsStep: Equatable, Sendable, Identifiable {
    let id: String
    /// "Ran npm test", "Read score-fight.ts".
    let label: String
    let tool: AgentsToolKind
    let activity: AgentsToolActivity
    var status: ToolLineStatus { activity.status }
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
    var calls = 0
    var running = 0
    var lastMs: UInt64?
    var latest: AgentsToolActivity
    var id: String { kind.name }
}

/// A part of the block that must be in view for its buttons to answer.
enum AgentsPart: Hashable, Sendable {
    case request, buttons
}

/// The agent in front, as far as the app knows it.
struct AgentsDetail: Equatable, Sendable {
    let agent: DashboardAgent
    /// The app holds its chat's state: its steps, its tools and its request can be shown.
    let known: Bool
    var request: AgentsRequest?
    /// Its last calls, newest last.
    let steps: [AgentsStep]
    /// Every tool its known calls used, the most used first.
    let tools: [AgentsTool]
}

enum AgentsData {
    struct TreeRow: Identifiable {
        var id: String { agent.id }
        let agent: DashboardAgent
        let childCount: Int
        let waitingBelow: Bool
        /// At each depth, does the line continue to a later sibling?
        let branches: [Bool]
    }

    static func leadKey(_ lead: DashboardAgent) -> DashboardRowKey {
        DashboardRowKey(hostID: lead.hostID, id: lead.id)
    }

    static func urgency(_ status: DashboardAgent.Status) -> Int {
        switch status {
        case .needsYou: 0
        case .failed: 1
        case .running: 2
        case .done: 3
        case .idle: 4
        }
    }

    // A lead stores its descendants in rail order. Follow parent links so a folded
    // branch can only report a wait beneath that branch, never one on a sibling.
    private static func descendantUrgency(of root: DashboardAgent, in children: [String: [DashboardAgent]]) -> Int {
        var pending = children[root.id] ?? []
        var visited: Set<String> = [root.id]
        var best = urgency(.idle)
        while let child = pending.popLast() {
            guard child.hostID.utf8.elementsEqual(root.hostID.utf8),
                  child.workspaceID.utf8.elementsEqual(root.workspaceID.utf8),
                  visited.insert(child.id).inserted else { continue }
            if child.status == .needsYou { return urgency(.needsYou) }
            best = min(best, urgency(child.status))
            if let more = children[child.id] { pending.append(contentsOf: more) }
        }
        return best
    }

    private static func familyUrgency(_ agent: DashboardAgent) -> Int {
        let own = urgency(agent.status)
        guard !agent.children.isEmpty, agent.status != .needsYou else { return own }
        let children = Dictionary(grouping: agent.children) { $0.parentID ?? agent.id }
        return min(own, descendantUrgency(of: agent, in: children))
    }

    enum FamilyGroup: String, CaseIterable {
        case attention = "Needs you", running = "Running", quiet = "Done or idle"

        init(_ lead: DashboardAgent) {
            let rank = familyUrgency(lead)
            if rank <= urgency(.failed) { self = .attention }
            else if rank == urgency(.running) { self = .running }
            else { self = .quiet }
        }

        // A menu can stay open while the workspace moves or a helper finishes.
        func current(_ lead: DashboardAgent, in state: DashboardState) -> DashboardAgent? {
            let matches = state.leads.filter { $0.id == lead.id }
            guard matches.count == 1, let live = matches.first, !live.isChief,
                  live.id.utf8.elementsEqual(lead.id.utf8), live.hostID.utf8.elementsEqual(lead.hostID.utf8),
                  live.workspaceID.utf8.elementsEqual(lead.workspaceID.utf8), live.project?.id == lead.project?.id,
                  live.name == lead.name, live.project?.title == lead.project?.title,
                  Self(live) == self else { return nil }
            return live
        }
    }

    /// Cards already on screen keep their places while answers arrive. New arrivals
    /// start at the end in urgency order, retaining the rail order within a tier.
    static func forTree(_ state: DashboardState, keeping order: [DashboardRowKey]) -> DashboardState {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        func position(_ agent: DashboardAgent) -> (Int, Int) {
            if let slot = rank[leadKey(agent)] { return (slot, 0) }
            return (order.count, familyUrgency(agent))
        }
        var result = state
        result.leads = state.leads.map { (agent: $0, position: position($0)) }
            .sorted { $0.position < $1.position }.map(\.agent)
        return result
    }

    static func tree(_ state: DashboardState, folded: Set<String>) -> [TreeRow] {
        var rows: [TreeRow] = []
        for lead in state.leads {
            let children = Dictionary(grouping: lead.children) { $0.parentID ?? lead.id }
            var stack: [(DashboardAgent, [Bool])] = [(lead, [])]
            while let (agent, branches) = stack.popLast() {
                let next = children[agent.id] ?? []
                let closed = folded.contains(agent.id)
                let waiting = closed && !next.isEmpty && agent.hostID.utf8.elementsEqual(lead.hostID.utf8)
                    && agent.workspaceID.utf8.elementsEqual(lead.workspaceID.utf8)
                    && descendantUrgency(of: agent, in: children) == urgency(.needsYou)
                rows.append(TreeRow(agent: agent, childCount: next.count, waitingBelow: waiting, branches: branches))
                if closed { continue }
                for index in next.indices.reversed() {
                    stack.append((next[index], branches + [index < next.count - 1]))
                }
            }
        }
        return rows
    }

    static func revealing(_ id: String, in state: DashboardState, folded: Set<String>) -> Set<String> {
        guard let lead = lead(of: id, in: state), id != lead.id else { return folded }
        let parents = Dictionary(uniqueKeysWithValues: lead.children.map { ($0.id, $0.parentID ?? lead.id) })
        var next = folded
        var current = id
        while let parent = parents[current] {
            next.remove(parent)
            current = parent
        }
        return next
    }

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
        var request: AgentsRequest?
        if case .approval(let row)? = rows.first(where: { if case .approval = $0 { true } else { false } }) {
            request = AgentsRequest(row: row, moved: moved, atMs: state.entries.first { $0.id == row.itemID }?.tsMs)
        }
        let calls = AgentsToolSource.loaded(in: state, rows: rows)
        var tools: [AgentsToolKind: AgentsTool] = [:]
        var order: [AgentsToolKind] = []
        var steps: [AgentsStep] = []
        for (index, call) in calls.enumerated() {
            let kind = call.kind
            let activity = AgentsToolActivity(call)
            if tools[kind] == nil { order.append(kind) }
            var tool = tools[kind] ?? AgentsTool(kind: kind, latest: activity)
            tool.calls += 1
            if activity.running { tool.running += 1 }
            if call.when > (tool.lastMs ?? 0) { tool.lastMs = call.when }
            tool.latest = activity
            tools[kind] = tool
            if calls.count - index <= stepCount {
                let title = call.line.name.isEmpty ? AgentsToolCall.name(kind) : label(of: call.line)
                steps.append(AgentsStep(id: call.id, label: title, tool: kind, activity: activity,
                                        atMs: call.when == 0 ? nil : call.when))
            }
        }
        let used = order.compactMap { tools[$0] }.sorted { $0.calls > $1.calls }
        return AgentsDetail(agent: agent, known: true, request: request, steps: steps, tools: used)
    }
}

/// Card A964. The chats of the window the page is in: the agent in front, its state, and the answer of its
/// request. One for each Dashboard tab (`of(_:)`): the page finds its window's controllers
/// (`DockWindowController.chat`); a test gives its own.
///
/// An answer is guarded as Needs you's (A959's check, A964c):
/// - the agent in front is pinned when first drawn, so it never jumps to another under the pointer;
/// - one request is in front at a time, with the words drawn; its buttons answer only once its block has been in
///   view and still, with its page on the screen, for `armDelay` (`ArmedWhileStill`, A964d). Another request, the
///   same one coming back in front, new words under its id, a click that puts an agent in front (the same one too),
///   a scroll, a move of the block, the page leaving the screen: each starts the delay again; so a double click
///   never answers what came under the pointer;
/// - a request is known by its host, its chat and its id (an id such as Codex's "1:0" comes again in another chat),
///   and read only from a chat of that host (`held`);
/// - the one answered shows "Sending…" until its host resolves it, and takes no second answer; an answer that
///   fails says so on the block, and its request starts its delay again while on the screen;
/// - the request is answered only while all of it is still what was drawn; a click refused says why;
/// - while it shows a request, the block reads its chat again each second: the chat's list of chats draws again
///   only when a chat's dot changes.
@MainActor
final class AgentsLink: ObservableObject {
    private weak var dashboard: DashboardModel?
    // Only the link created by the chat itself has this owner. Losing a Dashboard
    // must never turn a Dashboard review into a direct approval.
    private weak var directChat: ChatController?
    private var reading: AgentsFollow?
    private var reviewed: AgentsRequest.Direct?
    /// Found or given: the page draws again with it.
    weak var chat: ChatController? {
        willSet {
            if chat !== newValue, directChat != nil {
                accessVisit = UUID()
                front = nil
            }
            objectWillChange.send()
        }
    }
    /// When the block of the request in front takes a click.
    let arming = ArmedWhileStill()
    /// The clock of the guard, one that only goes forward; a test gives its own.
    var clock: @MainActor () -> TimeInterval {
        get { arming.clock }
        set { arming.clock = newValue }
    }
    /// Runs its work after a delay in seconds: the block draws again when its buttons answer, and each second while
    /// it shows a request. A test gives its own.
    var after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void {
        get { arming.after }
        set { arming.after = newValue }
    }
    /// How long the block of a request is in view and still before a button answers it.
    var armDelay: TimeInterval {
        get { arming.delay }
        set { arming.delay = newValue }
    }
    /// The agent in front: pinned when first drawn, or by a click.
    private(set) var pinned: String?
    private(set) var showsChief = false
    private var pinnedChat: ShownChat?
    /// Also used by At work when the Agents page is already visible.
    @Published var runToReveal: ShownChat?
    /// Dropping and returning to the same selection must invalidate a pending access report.
    private(set) var accessVisit = UUID() {
        didSet {
            reading = nil
            reviewed = nil
        }
    }
    private var requestPlacement: UUID?
    /// Only the current Agents page owns the cover used by its tool detail.
    weak var accessCover: PageCover?
    // A queued action belongs to one visit, even after switching away and back.
    private(set) var projectVisit = UUID()
    private(set) var projectID: AgentsProject.ID? {
        didSet { if projectID != oldValue { projectVisit = UUID() } }
    }
    private var followsSidebar = true
    /// The owner put `pinned` in front: kept while its chat is gone for a moment.
    private var pinnedByOwner = false
    /// Since when the owner's pinned agent has been gone; after `ownerAbsence`, what shows is pinned instead.
    private var ownerGoneSince: TimeInterval?
    /// How long the owner's choice waits for its agent to come back (a reconnect lists the chats again).
    var ownerAbsence: TimeInterval = 5
    /// Where the request's box and its buttons are, in the page's scroll view: they must be in view together.
    private var parts: [AgentsPart: CGRect] = [:]
    /// The request drawn in front, as drawn.
    private var front: (key: String, request: AgentsRequest)?
    /// A click on the request in front that was refused, and why.
    private var refusal: (key: String, text: String)?
    /// A reading of the chat again is on its way.
    private var ticking = false
    /// The requests answered that their host has not resolved yet, by key.
    private var sending: Set<String> = []
    /// The last answer that failed: its request's key, and the words of the failure.
    private var failure: (key: String, text: String)?
    /// Keep a duplicate-send lock per chat even after the feedback's visit ends.
    @Published var turnCalls: [ChatKey: AgentsCall] = [:]
    /// The block of the agent in front, kept while its chat does not change.
    private var kept: (agent: String, stamp: Stamp, detail: AgentsDetail)?

    init(chat: ChatController? = nil) {
        directChat = chat
        self.chat = chat
        arming.changed = { [weak self] in
            guard let self else { return }
            // Armed now: a click refused before is no news.
            if self.arming.isArmed { self.refusal = nil }
            self.objectWillChange.send()
        }
    }

    // MARK: - One for each Dashboard tab

    private struct Held {
        weak var model: DashboardModel?
        let link: AgentsLink
    }

    private static var links: [ObjectIdentifier: Held] = [:]

    /// The link of the Dashboard tab of `model`, made at its first showing. Those of closed tabs go.
    static func of(_ model: DashboardModel) -> AgentsLink {
        links = links.filter { $0.value.model != nil }
        if let held = links[ObjectIdentifier(model)] { return held.link }
        let link = AgentsLink()
        link.dashboard = model
        if let sidebar = model.needsYou.sidebar() {
            sidebar.agents = link
            link.projectID = sidebar.agentProject
        }
        links[ObjectIdentifier(model)] = Held(model: model, link: link)
        return link
    }

    // MARK: - The agent in front

    func focus(_ id: AgentsProject.ID?) {
        followsSidebar = false
        setProject(id)
    }

    private struct ProjectMachine: Equatable {
        let connection: ObjectIdentifier?
        let generation: Int?
        let epoch: UInt32?

        @MainActor init(_ id: String, in model: DashboardModel) {
            let app = model.registeredApp()
            connection = model.owner?.chat?.connection(id).map(ObjectIdentifier.init)
            generation = app?.dashboardGeneration(id)
            epoch = app?.hosts[id]?.state.epoch
        }
    }

    /// The menu can stay open across a reconnect or a trip to another page. Only
    /// the owner's explicit pick may change the sidebar, never a programmatic focus.
    func projectPicker(_ projects: [AgentsProject]) -> @MainActor (AgentsProject.ID?) -> Void {
        guard let model = dashboard, model.page == .agents, let board = model.owner?.dashboard else { return { _ in } }
        let sidebar = model.needsYou.sidebar()
        let host = sidebar?.hostID
        let sidebarVisit = sidebar?.workspaceVisit
        let page = model.overviewVisit, placement = board.placement, registration = model.appGeneration
        var ids = Set(projects.map(\.id.hostID))
        if let host { ids.insert(host) }
        let machines = Dictionary(uniqueKeysWithValues: ids.map { ($0, ProjectMachine($0, in: model)) })
        return { [weak self, weak board, weak sidebar, weak window = board.presentationWindow, accessVisit, projectVisit] id in
            guard let self, let model = dashboard, model.page == .agents, model.overviewVisit == page,
                  model.appGeneration == registration, model.activeAtWorkMenu == nil, model.titleProject == nil,
                  self.accessVisit == accessVisit, self.projectVisit == projectVisit, arming.onScreen,
                  accessCover?.covered == false, !model.needsYou.windowHidden,
                  let board, model.owner?.dashboard === board, board.placement == placement,
                  board.isInHome || board.isInFront, board.canOpenWindow, board.allowsPresentationAction,
                  let window, board.presentationWindow === window, !board.view.isHiddenOrHasHiddenAncestor,
                  !PageCover.isCovered(board.view), model.needsYou.sidebar() === sidebar,
                  sidebar?.workspaceVisit == sidebarVisit, sidebar?.hostID == host,
                  let hosts = model.owner?.work?.hosts(), !projects.isEmpty,
                  AgentsProject.choices(in: model.state) == projects else { return }
            let live = Dictionary(uniqueKeysWithValues: AgentsProject.ordered(hosts).map { ($0.id, $0) })
            @MainActor func current(_ drawn: AgentsProject) -> Bool {
                guard let row = live[drawn.id], row == drawn else { return false }
                return row.id.hostID.utf8.elementsEqual(drawn.id.hostID.utf8)
                    && row.id.projectID.utf8.elementsEqual(drawn.id.projectID.utf8)
                    && machines[row.id.hostID] == ProjectMachine(row.id.hostID, in: model)
            }
            if let host {
                guard hosts.count(where: { $0.chip.id == host }) == 1,
                      hosts.contains(where: { $0.chip.id.utf8.elementsEqual(host.utf8) }),
                      machines[host] == ProjectMachine(host, in: model) else { return }
            }
            if let id {
                guard let drawn = projects.first(where: { $0.id == id }),
                      drawn.id.hostID.utf8.elementsEqual(id.hostID.utf8),
                      drawn.id.projectID.utf8.elementsEqual(id.projectID.utf8),
                      current(drawn) else { return }
            } else {
                guard projects.allSatisfy({ current($0) }) else { return }
            }
            if let sidebar, let host, id == nil || id?.hostID == host {
                if sidebar.projectID == id?.projectID { sidebar.onProjectChange?() }
                sidebar.filterProject(id?.projectID, on: host)
            } else {
                focus(id)
            }
        }
    }

    func sidebarChanged(_ sidebar: SidebarView, explicit: Bool) {
        guard dashboard?.needsYou.sidebar() === sidebar, explicit || followsSidebar else { return }
        followsSidebar = true
        setProject(sidebar.agentProject)
    }

    private func setProject(_ id: AgentsProject.ID?) {
        guard id != projectID else { return }
        accessVisit = UUID()
        objectWillChange.send()
        projectID = id
        pinnedByOwner = false
        ownerGoneSince = nil
        front = nil
        arming.restart()
    }

    /// Descendants always share the lead's workspace. Only this page sees the filtered list.
    func visible(in state: DashboardState) -> DashboardState {
        guard let projectID else { return state }
        let leads = state.leads.filter { $0.project?.id == projectID }
        if !leads.isEmpty { return DashboardState(leads: leads) }
        if front != nil || pinned != nil {
            accessVisit = UUID()
            pinned = nil
            pinnedChat = nil
            pinnedByOwner = false
            ownerGoneSince = nil
            front = nil
            arming.restart()
        }
        if let project = state.emptyProjects.first(where: { $0.id == projectID }) {
            return DashboardState(emptyProjects: [project])
        }
        // The project itself left the host. A missing filter must not hide other agents.
        self.projectID = nil
        return state
    }

    /// The agent in front in `state`: the one pinned, else the web's first choice, pinned from now on. One the owner
    /// pinned stays pinned while its chat is gone for a moment (a reconnect): it comes back in front with it.
    func front(in state: DashboardState) -> DashboardAgent? {
        guard !showsChief else { return nil }
        let current = selection(in: AgentsChief.ordinary(state))
        if let front, current.map({ Self.key(front.request.requestID, of: $0) }) != front.key {
            self.front = nil
            arming.restart()
        }
        return current
    }

    private func selection(in state: DashboardState) -> DashboardAgent? {
        if let agent = AgentsData.agent(pinned, in: state), pinnedChat == nil || pinnedChat == Self.shown(agent) {
            pinnedChat = Self.shown(agent)
            ownerGoneSince = nil
            return agent
        }
        let first = AgentsData.agent(AgentsData.firstSelected(state), in: state)
        // The owner's choice gone for good: what shows is pinned, so the front never jumps when it comes back.
        if pinnedByOwner {
            let since = ownerGoneSince ?? clock()
            ownerGoneSince = since
            if clock() - since >= ownerAbsence {
                pinnedByOwner = false
                ownerGoneSince = nil
            }
        }
        // Drawn now: no other drawing to ask for.
        if !pinnedByOwner {
            pinned = first?.id
            pinnedChat = first.map { Self.shown($0) }
        }
        return first
    }

    /// A menu may have been open while the list changed or a chat moved to another host.
    func pin(_ agent: DashboardAgent, in state: DashboardState) -> Bool {
        guard !agent.isChief, let live = AgentsData.agent(agent.id, in: visible(in: state)), !live.isChief,
              Self.shown(live) == Self.shown(agent), live.project?.id == agent.project?.id else { return false }
        pin(agent.id)
        pinnedChat = Self.shown(agent)
        return true
    }

    func isPinned(_ address: ShownChat) -> Bool {
        pinned == address.chatID && pinnedChat == address
    }

    /// Puts an agent in front, the one in front too: its request waits its delay again (a double click that put it
    /// there, and scrolled to it, answers nothing).
    func pin(_ id: String) {
        showsChief = false
        accessVisit = UUID()
        pinned = id
        pinnedChat = nil
        pinnedByOwner = true
        ownerGoneSince = nil
        arming.restart()
        objectWillChange.send()
    }

    func selectChief() {
        showsChief = true
        pinned = nil
        pinnedChat = nil
        pinnedByOwner = false
        ownerGoneSince = nil
        accessVisit = UUID()
        projectVisit = UUID()
        front = nil
        arming.restart()
        objectWillChange.send()
    }

    // MARK: - The block on the screen

    /// The block of the agent in front, and the visible part of the page's scroll view, in its space.
    func saw(_ frame: CGRect, in visible: CGRect) { arming.saw(frame, in: visible) }

    /// A part of the block: the request's box or its buttons. What must be in view and still is from the top of the
    /// box to the foot of the buttons (the calls between them too, as they lie between); the head and the rest may
    /// be out of view.
    func saw(_ part: AgentsPart, _ frame: CGRect, in visible: CGRect) {
        parts[part] = frame
        let watched = parts.values.dropFirst().reduce(parts.values.first ?? frame) { $0.union($1) }
        arming.saw(watched, in: visible)
    }

    /// The page scrolled itself: the block's delay starts again.
    func scrolled() { arming.restart() }

    /// The page moved on the screen (its window moved or changed its size, its group was laid out again): the
    /// block moved under the pointer, so its delay starts again.
    func pageMoved() { arming.restart() }

    /// A window transfer also retires any control or queued send drawn in the previous window.
    func presentationChanged() {
        accessVisit = UUID()
        projectVisit = UUID()
        requestPlacement = dashboard?.owner?.dashboard?.placement
        front = nil
        pageMoved()
    }

    /// The page came on the screen.
    func appeared() { arming.appeared() }

    /// Its window shows again (no more hidden behind others, or in the Dock): the block draws again, its request in
    /// front again, and waits its delay.
    func cameBack() {
        arming.appeared()
        objectWillChange.send()
    }

    /// The page left the screen: nothing is in front until it comes back, and its request waits its delay again.
    func disappeared() {
        accessVisit = UUID()
        front = nil
        arming.disappeared()
    }

    /// The chat of `agent`.
    static func shown(_ agent: DashboardAgent) -> ShownChat {
        ShownChat(hostID: agent.hostID, workspaceID: agent.workspaceID, chatID: agent.id)
    }

    /// A request by its host, workspace, chat and id.
    static func key(_ requestID: String, of agent: DashboardAgent) -> String {
        "\(agent.hostID)/\(agent.workspaceID)/\(agent.id)/\(requestID)"
    }

    /// The state of `agent`'s chat that the app holds: a chat of the fixture, or a chat with a pane that shows that
    /// very chat of that host (a chat with the same id on another host is another chat).
    private func held(_ agent: DashboardAgent, in chat: ChatController) -> ChatState? {
        if let sample = chat.sampleState(agent.id) { return sample }
        guard let slot = chat.slots[agent.id], slot.chat == Self.shown(agent), let state = slot.model?.state, state.chat.chatID == agent.id
        else { return nil }
        return state
    }

    /// Only read the transcript of this exact chat. A fixture is keyed by chat ID alone, so a
    /// moved chat on two machines cannot be disambiguated there.
    func toolSource(_ agent: DashboardAgent) -> AgentsToolSource? {
        guard let chat, let state = held(agent, in: chat), !agent.id.isEmpty, !agent.workspaceID.isEmpty,
              chat.isReady(agent.hostID), !chat.isBehind(ofChat: agent.id, onHost: agent.hostID),
              chat.movedReason(of: Self.shown(agent)) == nil else { return nil }
        let hosts = chat.hosts()
        let records = hosts.filter { $0.chip.id == agent.hostID }.flatMap { $0.work.chats }.filter { $0.chatID == agent.id }
        guard records.count == 1, let record = records.first, record.workspaceID == agent.workspaceID,
              record.parentChatID == (agent.parentID ?? ""), record.chatID == state.chat.chatID,
              record.workspaceID == state.chat.workspaceID, record.parentChatID == state.chat.parentChatID,
              record.agent == state.chat.agent, record.createdMs == state.chat.createdMs,
              record.nativeSessionID == state.chat.nativeSessionID else { return nil }
        let link = chat.connection(agent.hostID)
        if chat.sampleState(agent.id) != nil {
            guard hosts.count(where: { $0.work.chats.contains { $0.chatID == agent.id } }) == 1 else { return nil }
        } else if link == nil {
            return nil
        }
        return AgentsToolSource(id: .init(owner: ObjectIdentifier(chat), link: link.map(ObjectIdentifier.init),
                                         host: agent.hostID, workspace: agent.workspaceID, project: agent.project?.id,
                                         filter: projectID, chat: record.chatID, parent: record.parentChatID, agent: record.agent,
                                         session: record.nativeSessionID, created: record.createdMs), state: state,
                                watch: chat.slots[agent.id]?.model.map(ObjectIdentifier.init))
    }

    func showsTools(_ id: AgentsToolSource.ID, in model: DashboardModel) -> Bool {
        guard model.page == .agents, projectID == id.filter, let agent = front(in: visible(in: model.state))
        else { return false }
        return toolSource(agent)?.id == id
    }

    /// What says that the block of a chat is still the one kept: its last event, its entries, its requests, and
    /// what the block is read with.
    // Samples can replace a row without an event. Only use this stamp for the host's stream.
    private struct Stamp: Equatable {
        let owner: ObjectIdentifier
        let connection: ObjectIdentifier?
        let created: UInt64
        let session: String
        let lastSeq: UInt64
        let entries: Int
        let approvals: [ChatApproval]
        let moved: String?
        let timeZone: TimeZone
        let locale: Locale
    }

    private func selectedRequest(_ agent: DashboardAgent, in chat: ChatController, atMs: UInt64?) -> AgentsRequest? {
        guard directChat === chat, dashboard == nil, arming.onScreen,
              let source = AgentsFollow(selected: agent, in: chat),
              let connection = chat.connection(agent.hostID) else { return nil }
        guard let reviewed, reviewed.source == source else {
            if reading != source {
                reading = source
                Task { [weak self, weak chat, accessVisit] in
                    let generation = await connection.chatActionGeneration
                    guard let self, self.accessVisit == accessVisit, reading == source else { return }
                    reading = nil
                    guard let chat, self.chat === chat, directChat === chat, let generation, arming.onScreen,
                          AgentsFollow(selected: agent, in: chat) == source else { return }
                    self.reviewed = .init(visit: accessVisit, source: source, generation: generation)
                    objectWillChange.send()
                }
            }
            return nil
        }
        var request = AgentsRequest(row: source.row, moved: nil, atMs: atMs)
        request.direct = reviewed
        return request
    }

    private func liveRequest(_ agent: DashboardAgent, in chat: ChatController, pane: Bool, atMs: UInt64?) -> AgentsRequest? {
        if pane, directChat === chat { return selectedRequest(agent, in: chat, atMs: atMs) }
        guard let dashboard, let source = AgentsFollow(agent, in: chat, pane: pane),
              let target = AgentsAccessTarget(agent, in: dashboard, link: self),
              target.displayedConnection(in: dashboard, link: self) != nil else { return nil }
        return AgentsRequest(row: source.row, moved: nil, atMs: atMs, follow: .init(source: source, target: target))
    }

    /// What the app knows of `agent` now: the block in front. Its request is drawn from here: its buttons answer
    /// `armDelay` later, while it stays in front with these words.
    func detail(of agent: DashboardAgent, timeZone: TimeZone, locale: Locale) -> AgentsDetail {
        var detail = AgentsDetail(agent: agent, known: false, request: nil, steps: [], tools: [])
        if let chat, let state = held(agent, in: chat) {
            let moved = chat.movedReason(of: Self.shown(agent))
            let stamp = Stamp(owner: ObjectIdentifier(chat), connection: chat.connection(agent.hostID).map(ObjectIdentifier.init),
                              created: state.chat.createdMs, session: state.chat.nativeSessionID, lastSeq: state.lastSeq,
                              entries: state.entries.count, approvals: state.approvals, moved: moved, timeZone: timeZone, locale: locale)
            if let kept, kept.agent == Self.key("", of: agent), kept.stamp == stamp, chat.sampleState(agent.id) == nil {
                detail = AgentsDetail(agent: agent, known: true, request: kept.detail.request, steps: kept.detail.steps, tools: kept.detail.tools)
            } else {
                detail = AgentsData.detail(of: agent, state: state, moved: moved, timeZone: timeZone, locale: locale)
                kept = (Self.key("", of: agent), stamp, detail)
            }
            // The transcript cache outlives a review, even across a reset with the same words.
            if let request = detail.request, !request.buttons.isEmpty, chat.sampleState(agent.id) == nil {
                detail.request = liveRequest(agent, in: chat, pane: true, atMs: request.atMs)
            }
            // An answered request that its host resolved: forgotten, so the same id may come again.
            let waiting = Set(state.approvals.map { Self.key($0.id, of: agent) })
            sending = sending.filter { !$0.hasPrefix(Self.key("", of: agent)) || waiting.contains($0) }
        } else if let chat, let request = liveRequest(agent, in: chat, pane: false, atMs: nil) {
            detail = AgentsDetail(agent: agent, known: false, request: request, steps: [], tools: [])
            let pending = Self.key(request.requestID, of: agent)
            sending = sending.filter { !$0.hasPrefix(Self.key("", of: agent)) || $0 == pending }
        } else if let chat, chat.record(of: Self.shown(agent))?.pendingApprovals == 0 {
            sending = sending.filter { !$0.hasPrefix(Self.key("", of: agent)) }
        }
        detail.request?.placement = requestPlacement
        if let request = detail.request {
            let key = Self.key(request.requestID, of: agent)
            if front?.key != key || front?.request != request {
                front = (key, request)
                if refusal?.key != key { refusal = nil }
                arming.restart()
            }
            // Its chat moves on without a word to the page when its dot stays: read again in a second.
            tick()
        } else {
            front = nil
        }
        return detail
    }

    /// The block draws again in a second: it reads its chat again (the kept block makes it cheap).
    private func tick() {
        guard !ticking else { return }
        ticking = true
        after(1) { [weak self] in
            guard let self else { return }
            self.ticking = false
            self.objectWillChange.send()
        }
    }

    /// True once `request`, as drawn, is in front, and its block has been in view and still for `armDelay`.
    func isArmed(_ request: AgentsRequest, of agent: DashboardAgent) -> Bool {
        guard let front, front.key == Self.key(request.requestID, of: agent), front.request == request,
              request.placement == requestPlacement, dashboard?.allowsDashboardAction != false else { return false }
        return arming.isArmed
    }

    /// Why the last click on the request was refused; nil when none was.
    func refusal(of requestID: String, of agent: DashboardAgent) -> String? {
        refusal?.key == Self.key(requestID, of: agent) ? refusal?.text : nil
    }

    /// A click refused: the block draws again, saying why.
    private func refuse(_ key: String, _ text: String) -> Bool {
        refusal = (key, text)
        objectWillChange.send()
        return false
    }

    /// True while the answer of the request is on its way.
    func isSending(_ requestID: String, of agent: DashboardAgent) -> Bool {
        sending.contains(Self.key(requestID, of: agent))
    }

    /// Why the last answer of the request failed, in the chat's words; nil when it did not.
    func failure(of requestID: String, of agent: DashboardAgent) -> String? {
        failure?.key == Self.key(requestID, of: agent) ? failure?.text : nil
    }

    /// A button of `drawn`, the request of `agent` as the block drew it, sent as the chat's card sends it, to that
    /// agent's chat only, in the order of its host's calls. Sent only while that request is in front with these very
    /// words since `armDelay`, still waits in its chat as drawn, has no answer on its way, while its workspace does
    /// not move, and while the button is on. True when it was sent.
    @discardableResult
    func answer(_ button: AgentsRequestButton, request drawn: AgentsRequest, of agent: DashboardAgent, generation: Int? = nil) -> Bool {
        guard let chat, button.enabled, drawn.buttons.contains(button) else { return false }
        let key = Self.key(drawn.requestID, of: agent)
        guard !sending.contains(key) else { return false }
        guard isArmed(drawn, of: agent) else { return refuse(key, "Not answered: it came into view just now. Click again in a moment.") }
        let shown = Self.shown(agent)
        if let moved = chat.movedReason(of: shown) { return refuse(key, "Not answered: \(moved).") }
        if let source = drawn.live?.source ?? drawn.direct?.source {
            let bound: Int
            if let direct = drawn.direct {
                guard directChat === chat, dashboard == nil, reviewed == direct,
                      generation == nil || generation == direct.generation else { return false }
                bound = direct.generation
            } else {
                guard let generation, dashboard != nil else { return false }
                bound = generation
            }
            let answer: ApprovalAnswer
            switch button.answer {
            case .decision(let option): answer = .decision(option)
            case .choice(let value): answer = value
            }
            let visit = projectVisit
            let call = source.enqueue(answer, generation: bound, for: agent, in: chat) { [weak self, weak chat] in
                guard let self, let chat, self.chat === chat, self.projectVisit == visit,
                      self.isArmed(drawn, of: agent) else { return false }
                if let direct = drawn.direct {
                    return self.directChat === chat && self.dashboard == nil
                        && self.accessVisit == direct.visit && self.reviewed == direct
                }
                guard let dashboard = self.dashboard, let follow = drawn.live else { return false }
                return follow.target.current(in: dashboard, link: self) != nil
            }
            guard let call else { return refuse(key, "Not answered: the chat changed. Read it again.") }
            let ticket = dashboard.flatMap { $0.announcements.begin(agent, in: $0) }
            sending.insert(key)
            failure = nil
            refusal = nil
            objectWillChange.send()
            Task { [weak self, weak dashboard] in
                do {
                    try await call.value
                    if let dashboard { dashboard.announcements.finish(ticket, accepted: true, in: dashboard) }
                } catch {
                    if let dashboard { dashboard.announcements.finish(ticket, accepted: false, in: dashboard) }
                    guard let self else { return }
                    self.sending.remove(key)
                    if self.front?.request == drawn {
                        self.failed(key, error is ChatController.Unsent ? "the chat changed" : "check the chat for confirmation")
                    } else {
                        self.objectWillChange.send()
                    }
                }
            }
            return true
        }
        // The request as it waits now, read as the block reads it: all of it must be what was drawn, its whole
        // input, what is under it, its detail, its notes and its buttons.
        guard var state = chat.sampleState(agent.id), let live = state.approvals.first(where: { $0.id == drawn.requestID }) else {
            return refuse(key, "Not answered: it no longer waits.")
        }
        state.approvals = [live]
        var current = AgentsData.detail(of: agent, state: state, moved: nil, timeZone: .gmt, locale: Locale(identifier: "en_US")).request
        current?.placement = requestPlacement
        guard current == drawn else { return refuse(key, "Not answered: it changed. Read it again.") }
        guard let connection = chat.connection(agent.hostID) else {
            chat.fail("The answer was not sent", "no connection to this host", in: shown)
            failed(key, "no connection to this host")
            return false
        }
        sending.insert(key)
        failure = nil
        refusal = nil
        objectWillChange.send()
        // As the chat's card sends it (`ChatController.answer(_:decision:in:)`, `answer(_:with:in:)`), through the
        // host's queue of calls; the page learns when it fails.
        let requestID = drawn.requestID
        let chatID = agent.id
        let answer = button.answer
        let call = chat.enqueue(on: connection, ofHost: agent.hostID, checking: { [weak self, projectVisit] in
            self?.projectVisit == projectVisit && self?.dashboard?.allowsDashboardAction != false
        }) { connection in
            switch answer {
            case .decision(let decision), .choice(.decision(let decision)):
                try await connection.answerApproval(requestID, in: chatID, decision: decision)
            case .choice(.choice(let id, let kind)):
                try await connection.answerApproval(requestID, in: chatID, decision: kind, choiceID: id)
            }
        }
        let ticket = dashboard.flatMap { $0.announcements.begin(agent, in: $0) }
        Task { [weak self, weak chat, weak dashboard] in
            do {
                try await call.value
                if let dashboard { dashboard.announcements.finish(ticket, accepted: true, in: dashboard) }
            } catch is ChatController.Unsent {
                if let dashboard { dashboard.announcements.finish(ticket, accepted: false, in: dashboard) }
                self?.failed(key, "the project selection changed. Review the request and try again.")
            } catch {
                if let dashboard { dashboard.announcements.finish(ticket, accepted: false, in: dashboard) }
                chat?.fail("The answer was not sent", error, in: shown)
                self?.failed(key, ChatController.text(of: error))
            }
        }
        return true
    }

    /// The answer of the request `key` failed: it takes an answer again after its delay, counted from now while it
    /// is in front on the screen, else once it is back; and the block says why.
    private func failed(_ key: String, _ text: String) {
        sending.remove(key)
        failure = (key, "The answer was not sent: \(text)")
        if front?.key == key, arming.onScreen { arming.restart() }
        objectWillChange.send()
    }
}
