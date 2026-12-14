import Foundation
import BastionKit

// Card A955. What the Dashboard knows of the app, as one value: every chat of
// the app as an agent (a chat with no parent is a lead, the chats it started
// through `run_agent` are its sub-agents, CONTRACTS-4.md section 13), with its
// state as the rail's dot says it. Only what the app knows is here: the app
// keeps no cost of a turn and no time of each turn, so neither is.

/// One agent as the Dashboard shows it: a chat of the app.
struct DashboardAgent: Equatable, Identifiable, Sendable {
    /// The web's states of an agent (mission-control-clean.tsx), from the rail's dot.
    enum Status: Equatable, Sendable {
        case running, needsYou, failed, done, idle

        init(_ dot: AgentDot) {
            switch dot {
            case .working: self = .running
            case .needsYou: self = .needsYou
            case .error: self = .failed
            case .unread: self = .done
            case .idle: self = .idle
            }
        }

        /// The word of its badge.
        var word: String {
            switch self {
            case .running: "Running"
            case .needsYou: "Needs you"
            case .failed: "Failed"
            case .done: "Done"
            case .idle: "Idle"
            }
        }

        /// It waits for the owner: a question, or a failure to look at.
        var needsOwner: Bool { self == .needsYou || self == .failed }
    }

    /// The chat.
    let id: String
    let hostID: String
    let workspaceID: String
    /// Chief chats stay in the dashboard totals. Only Agents draws them under a separate root.
    var isChief = false
    /// The project of this workspace on this machine, when known.
    var project: AgentsProject?
    /// A lead carries its workspace's name, as the web's agent of a workspace does; a sub-agent its chat's title.
    var name: String
    /// The model as the model picker names it ("Opus 5.5"), else the agent ("Claude Code").
    var model: String
    /// What it works on: a lead's chat title (its branch when the title only says the workspace's name again), a
    /// sub-agent's lead.
    var task: String
    /// `task` is a branch: the code face.
    var taskIsCode = false
    var status: Status
    var lastTurn: DashboardLastTurn?
    /// Why it waits, or what failed. Empty for the other states.
    var ask = ""
    /// When the chat last changed (`active_ms`). `nil` when the app does not know it.
    var changedMs: UInt64?
    /// Card A955c. Since when it waits for the owner: the time of the tool call that waits, where the app holds the
    /// chat's state. `nil`: the app does not know when the wait began.
    var waitsSinceMs: UInt64?
    /// The actual caller. The overview keeps all descendants in a single list under the lead.
    var parentID: String?
    var children: [DashboardAgent] = []
}

/// What the Dashboard reads of the app at one moment.
struct DashboardState: Equatable, Sendable {
    /// The leads in the order of the rail: the hosts in their order, the workspaces of each from the top of its
    /// list down, the chats of each in the order of their tabs.
    var leads: [DashboardAgent] = []
    /// Card A959. The agents stopped on the owner as "Needs you" lists them, with what the app holds of each chat's
    /// card (`NeedsYouItem.items`). Empty where nothing gave them (`make` alone).
    var asks: [NeedsYouItem] = []
    /// Present on the same hosts but without a lead in this snapshot.
    var emptyProjects: [AgentsProject] = []

    /// Every agent, each lead followed by its sub-agents.
    var all: [DashboardAgent] { leads.flatMap { [$0] + $0.children } }
    var running: [DashboardAgent] { all.filter { $0.status == .running } }
    /// The agents that wait for the owner and those that failed: what the "Needs you" page and block list.
    var needsYou: [DashboardAgent] { all.filter(\.status.needsOwner) }
    /// Card A955c. The agents that need you, counted as the status bar counts them (its "1 needs you"): the ones that
    /// wait for an answer, not the ones that failed. Every count of "need you" on the Dashboard is this one.
    var waiting: [DashboardAgent] { all.filter { $0.status == .needsYou } }

    /// The earliest time the app can mean: a smaller `active_ms` (0, or a sample's 1) says nothing of when the
    /// chat changed. 1 January 2020.
    static let knownFrom = workspaceDateStartMs

    /// The state of the chats of `hosts`, each with its rail dot from `dots` (the rail's order, the chats of the
    /// archived workspaces left out). A workspace that moved lives on another host: its chats are left out, and a
    /// chat that two hosts list counts once.
    ///
    /// Card A955c. After a move both hosts list the same chats (CONTRACTS-8.md 7.11), and the rail gives each copy
    /// its own dot, the hosts in their order: the k-th dot of a chat is of the k-th host whose rail lists it. The copy
    /// kept is the first whose workspace did not move away, with its own dot: the live chat on the target host.
    @MainActor
    /// `lists`: the last model lists of each host, which name a chat's model.
    static func make(hosts: [WorkHost], dots: [ChatDotInfo], lists: ModelLists = ModelLists()) -> DashboardState {
        let ordered = AgentsProject.ordered(hosts)
        let projects = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var listing: [String: [Int]] = [:]
        for (index, host) in hosts.enumerated() {
            let rows = Set(WorkspaceList.sections(WorkController.active(host.work)).flatMap(\.projects).flatMap(\.rows).map(\.id))
            for chat in host.work.chats where rows.contains(chat.workspaceID) { listing[chat.chatID, default: []].append(index) }
        }
        var copies: [String: Int] = [:]
        var kept: [(dot: ChatDotInfo, host: WorkHost, chat: BNChat, workspace: BNWorkspace?)] = []
        var keptIDs: Set<String> = []
        for dot in dots {
            let copy = copies[dot.id, default: 0]
            copies[dot.id] = copy + 1
            guard !keptIDs.contains(dot.id), let indexes = listing[dot.id], let index = copy < indexes.count ? indexes[copy] : indexes.first else { continue }
            let host = hosts[index]
            guard let chat = host.work.chats.first(where: { $0.chatID == dot.id }) else { continue }
            let workspace = host.work.workspaces.first { $0.workspaceID == chat.workspaceID }
            if workspace?.state == .moved { continue }
            keptIDs.insert(dot.id)
            kept.append((dot, host, chat, workspace))
        }
        var agents: [DashboardAgent] = []
        var parents: [String: String] = [:]
        var titles: [String: String] = [:]
        var places: [String: (name: String, branch: String)] = [:]
        for (dot, host, chat, workspace) in kept {
            if !chat.parentChatID.isEmpty { parents[chat.chatID] = chat.parentChatID }
            let name = dot.workspaceName.isEmpty ? "New workspace" : dot.workspaceName
            let title = dot.chatTitle.isEmpty ? "New chat" : dot.chatTitle
            titles[chat.chatID] = title
            places[chat.chatID] = (name, workspace?.branch ?? "")
            var agent = DashboardAgent(
                id: chat.chatID, hostID: host.chip.id, workspaceID: chat.workspaceID, name: name, model: model(of: chat, agents: host.work.agents, lists: lists, hostID: host.chip.id),
                task: title, status: DashboardAgent.Status(dot.dot), changedMs: chat.activeMs >= knownFrom ? chat.activeMs : nil)
            agent.isChief = host.work.isChiefWorkspace(chat.workspaceID)
            if let workspace {
                agent.project = projects[.init(hostID: host.chip.id, projectID: workspace.projectID)]
            }
            if title.caseInsensitiveCompare(name) == .orderedSame, let branch = workspace?.branch, !branch.isEmpty {
                agent.task = branch
                agent.taskIsCode = true
            }
            agent.ask = ask(of: chat, status: agent.status, tool: dot.approvalTool)
            agents.append(agent)
        }
        // Each chat started by another goes under the lead at the top of its line.
        let byID = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A missing caller or a corrupt loop must not hide a chat. Resolve each chain once, even when
        // the rail gives us the youngest child first.
        var roots: [String: String] = [:]
        for agent in agents where roots[agent.id] == nil {
            var current = agent.id
            var path = Set<String>()
            while roots[current] == nil, path.insert(current).inserted,
                  let id = parents[current], let parent = byID[id],
                  parent.hostID == agent.hostID, parent.workspaceID == agent.workspaceID {
                current = id
            }
            let root = roots[current] ?? current
            for id in path { roots[id] = root }
        }
        var state = DashboardState()
        var children: [String: [DashboardAgent]] = [:]
        for agent in agents {
            guard let top = roots[agent.id], top != agent.id, let parent = parents[agent.id], byID[parent] != nil else { continue }
            var sub = agent
            sub.parentID = parent
            sub.name = titles[agent.id] ?? agent.task
            sub.task = "Started by \(titles[parent] ?? "its lead")"
            sub.taskIsCode = false
            children[top, default: []].append(sub)
        }
        for agent in agents where roots[agent.id] == agent.id {
            var lead = agent
            lead.children = children[agent.id] ?? []
            state.leads.append(lead)
        }
        let listed = Set(state.leads.compactMap { $0.project?.id })
        state.emptyProjects = ordered.filter { !listed.contains($0.id) }
        // Card A955c. Leads that would share a name (two chats of one workspace) are named by their chat's title;
        // what they work on is then their workspace: its branch, else its name.
        let names = Dictionary(grouping: state.leads, by: \.name).filter { $0.value.count > 1 }.keys
        for index in state.leads.indices where names.contains(state.leads[index].name) {
            let id = state.leads[index].id
            let place = places[id] ?? (state.leads[index].name, "")
            state.leads[index].name = titles[id] ?? state.leads[index].name
            state.leads[index].task = place.branch.isEmpty ? place.name : place.branch
            state.leads[index].taskIsCode = !place.branch.isEmpty
        }
        return state
    }

    /// The model as the picker names it (the host's last list of the agent), else the agent of the chat as the
    /// registry names it (`AgentKinds.name(ofAgent:in:)`).
    static func model(of chat: BNChat, agents: [BNAgent], lists: ModelLists = ModelLists(), hostID: String = "") -> String {
        if !chat.model.isEmpty { return lists.name(of: chat.model, agent: chat.agent, host: hostID) }
        return AgentKinds.name(ofAgent: chat.agent, in: agents)
    }

    /// Why a chat waits, or what failed, in the web's plain words.
    static func ask(of chat: BNChat, status: DashboardAgent.Status, tool: String) -> String {
        switch status {
        case .needsYou:
            if chat.state == .limitWait { return "Waits for a usage limit to reset" }
            // An outside server's tool is `mcp__<host>__<server>__<tool>`: its last part names it.
            let name = tool.components(separatedBy: "__").last ?? tool
            if !name.isEmpty { return "Asks to use \(name)" }
            return chat.pendingApprovals > 0 ? "Asks for your approval" : "Waits for your answer"
        case .failed:
            return "The last turn failed"
        case .running, .done, .idle:
            return ""
        }
    }
}
