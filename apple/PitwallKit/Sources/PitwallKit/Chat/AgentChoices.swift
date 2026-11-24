import Foundation

// Card A37. The agent of a new chat: the lines of the menu of "+", what
// blocks each agent, the agent that "+" itself takes, and the account that
// a new chat would get. Pure: no connection, no clock and no stored value.
// CONTRACTS-5.md 3.2, 3.5, 13.1 and 18.1. The menu itself is `AgentMenu`
// in the Mac app.

/// What a button under a blocked line of the menu does.
public enum AgentLineAction: Equatable, Sendable {
    /// "Copy the install command": the owner of the menu puts this text on
    /// the pasteboard. The app never runs it.
    case copyInstall(String)
    /// "Open a terminal on <host>": `open_agent_login` of the agent. The
    /// host types nothing when the program is not found (CONTRACTS-5.md 3.5).
    case openTerminal
    /// "Check again": `check_agent` of the agent.
    case checkAgain
    /// "Log in…": `open_agent_login`, then the terminal opens (18.5).
    case logIn
}

/// One button under a line of the menu.
public struct AgentLineButton: Equatable, Sendable {
    public var title: String
    public var action: AgentLineAction

    public init(title: String, action: AgentLineAction) {
        self.title = title
        self.action = action
    }
}

/// One agent in the menu of "+".
public struct AgentMenuLine: Equatable, Sendable, Identifiable {
    /// The `agent_id`.
    public var id: String
    /// `Agent.name`.
    public var name: String
    /// What blocks the agent, or what the owner should know, on a second
    /// line. Empty: nothing.
    public var note: String
    /// True: a click on the line makes no chat (the agent is not installed,
    /// or not logged in). The line is then not enabled.
    public var isBlocked: Bool
    /// The buttons under the note, in order. Empty: none.
    public var buttons: [AgentLineButton]

    public init(id: String, name: String, note: String = "", isBlocked: Bool = false, buttons: [AgentLineButton] = []) {
        self.id = id
        self.name = name
        self.note = note
        self.isBlocked = isBlocked
        self.buttons = buttons
    }
}

public enum AgentChoices {
    /// The IDs of the three built-in entries, in the order of the menu
    /// (CONTRACTS-5.md 3.2).
    public static let builtInIDs = ["claude", "codex", "opencode"]

    /// The agents in the order of the menu: the entries whose `agent_id` is
    /// in `builtInIDs`, in the order of `builtInIDs`; then every other
    /// entry, in the order of `agents` (the order of the host). An ID that
    /// comes twice counts once, at its first place. An entry with an empty
    /// `agent_id` is left out.
    public static func ordered(_ agents: [PWAgent]) -> [PWAgent] {
        var seen = Set<String>()
        let unique = agents.filter { !$0.agentID.isEmpty && seen.insert($0.agentID).inserted }
        let builtIn = builtInIDs.compactMap { id in unique.first { $0.agentID == id } }
        return builtIn + unique.filter { !builtInIDs.contains($0.agentID) }
    }

    /// The line of one agent, from its last `check_agent` answer.
    ///
    /// `status` `nil` (the answer did not come yet, or the command failed):
    /// no note, not blocked, no button. Else the first of these that holds:
    ///
    /// 1. `found` false: the note "<name> is not installed on <hostName>",
    ///    blocked, and the buttons, in this order:
    ///    - "Copy the install command" with `.copyInstall(<command>)`, only
    ///      when `AgentInstall.commands` has a command for the `agent_id`;
    ///    - "Open a terminal on <hostName>" with `.openTerminal`;
    ///    - "Check again" with `.checkAgain`.
    /// 2. `login` `LOGGED_OUT`: the note "<name> is not logged in", blocked,
    ///    and the one button "Log in…" (with U+2026) with `.logIn`.
    /// 3. `tested` false, `version` not empty, and the agent is of the kind
    ///    `CODEX` or has the flavor `opencode`: the note "<name> <version>,
    ///    not tested with Bastion", not blocked, no button. (For Claude
    ///    Code and for a plain ACP agent the app does not show `tested`.)
    /// 4. Else: no note, not blocked, no button.
    ///
    /// `name` is `agent.name`; when it is empty, the `agent_id`.
    public static func line(agent: PWAgent, status: PWAgentStatus?, hostName: String) -> AgentMenuLine {
        let name = agent.name.isEmpty ? agent.agentID : agent.name
        guard let status else { return AgentMenuLine(id: agent.agentID, name: name) }

        if !status.found {
            var buttons: [AgentLineButton] = []
            if let command = AgentInstall.commands[agent.agentID] {
                buttons.append(AgentLineButton(title: "Copy the install command", action: .copyInstall(command)))
            }
            buttons.append(AgentLineButton(title: "Open a terminal on \(hostName)", action: .openTerminal))
            buttons.append(AgentLineButton(title: "Check again", action: .checkAgain))
            return AgentMenuLine(id: agent.agentID, name: name, note: "\(name) is not installed on \(hostName)", isBlocked: true, buttons: buttons)
        }
        if status.login == .loggedOut {
            return AgentMenuLine(
                id: agent.agentID, name: name, note: "\(name) is not logged in", isBlocked: true,
                buttons: [AgentLineButton(title: "Log in…", action: .logIn)])
        }
        let showsTested = agent.kind == .codex || agent.flavor == "opencode"
        if showsTested, !status.tested, !status.version.isEmpty {
            return AgentMenuLine(id: agent.agentID, name: name, note: "\(name) \(status.version), not tested with Bastion")
        }
        return AgentMenuLine(id: agent.agentID, name: name)
    }

    /// Part 14 (CONTRACTS-14.md 8.1 point 2): the agents that the limit
    /// card offers, "Continue on <name>": every agent other than `current`,
    /// in the order of `ordered`, whose status is not known yet or is found
    /// with a login that is not `LOGGED_OUT`.
    public static func limitAgents(agents: [PWAgent], statuses: [String: PWAgentStatus], current: String) -> [PWAgent] {
        ordered(agents).filter { agent in
            guard agent.agentID != current else { return false }
            guard let status = statuses[agent.agentID] else { return true }
            return status.found && status.login != .loggedOut
        }
    }

    /// One line for each agent of `ordered(agents)`, in that order, with the
    /// status of its `agent_id` in `statuses`.
    public static func lines(agents: [PWAgent], statuses: [String: PWAgentStatus], hostName: String) -> [AgentMenuLine] {
        ordered(agents).map { line(agent: $0, status: statuses[$0.agentID], hostName: hostName) }
    }

    /// The agent of a chat that "+" makes with one click: `remembered` (the
    /// agent that this workspace used last; the owner of the menu keeps it)
    /// when an entry of `agents` has that ID; else "claude".
    public static func agentForNewChat(remembered: String?, agents: [PWAgent]) -> String {
        if let remembered, agents.contains(where: { $0.agentID == remembered }) { return remembered }
        return "claude"
    }

    /// The account that a new chat of `agent` would get, for `check_agent`
    /// when the menu opens (CONTRACTS-5.md 13.1 and 18.1). `accounts` are
    /// those of the organization of the workspace, in its order.
    ///
    /// - Kind `ACP`: "a".
    /// - Kind `CODEX` with a model provider (`modelProvider.provider` not
    ///   empty): "" (its login is the provider's; `create_chat` takes no
    ///   account for it).
    /// - Kind `CLAUDE` and kind `CODEX`: the `name` of the first account
    ///   whose `agent` is "claude" (or "codex"); with none, "a".
    /// - Any other kind: "a".
    public static func account(forNewChat agent: PWAgent, accounts: [PWAgentAccount]) -> String {
        switch agent.kind {
        case .codex where !agent.modelProvider.provider.isEmpty:
            return ""
        case .claude:
            return accounts.first { $0.agent == "claude" }?.name ?? "a"
        case .codex:
            return accounts.first { $0.agent == "codex" }?.name ?? "a"
        default:
            return "a"
        }
    }

    /// The text of the agent chip of a chat (18.1): the `name` of the entry
    /// whose `agent_id` is `agentID`. An empty `agentID` reads as "claude"
    /// (a chat of part 3). An entry with an empty name, or no entry (a chat
    /// of an agent that was removed, CONTRACTS-5.md section 21 rule 2):
    /// the `agentID` itself.
    public static func name(of agentID: String, in agents: [PWAgent]) -> String {
        let id = agentID.isEmpty ? "claude" : agentID
        guard let entry = agents.first(where: { $0.agentID == id }), !entry.name.isEmpty else { return id }
        return entry.name
    }
}
