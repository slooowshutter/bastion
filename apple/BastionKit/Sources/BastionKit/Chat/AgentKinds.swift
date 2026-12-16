import Foundation
import os

// The agent kinds the app knows (`BNAgentKind`, CONTRACTS-5.md 3.1 and 3.2):
// one row each, so a new kind is one new row. A name the host's registry
// gives always wins; a row's name is only the fallback.

/// One kind of agent, with what the app shows and offers for it.
public struct AgentKind: Equatable, Sendable {
    public var kind: BNAgentKind
    /// The ACP flavor of the row ("opencode", "antigravity"); "" for any other entry.
    public var flavor: String
    /// The kind as text: the `agent` of an account, of a usage sample and of
    /// a project config ("claude", "codex", "acp").
    public var id: String
    /// The name when the registry gives none.
    public var name: String
    /// The `agent_id` of the host's built-in entry of this row. Empty: none.
    public var builtInID: String
    /// What the app copies to install it (it never runs it). Empty: none.
    public var install: String
    /// The host tells whether it tested the installed version (`tested`).
    public var showsTested: Bool
    /// The entry can name a model provider (CONTRACTS-5.md 3.1).
    public var takesProvider: Bool
}

public enum AgentKinds {
    /// A pending Build it request must detect even byte-distinct, canonically equivalent arguments.
    public static func launchFingerprint(_ agent: BNAgent) -> String? {
        do {
            return KeyProofs.fingerprint(try agent.serializedData())
        } catch {
            Logger(subsystem: "bastion", category: "agents")
                .error("Could not encode the reviewed agent: \(String(reflecting: type(of: error)))")
            return nil
        }
    }

    /// In the order of the menu of "+": the built-in entries first.
    public static let all: [AgentKind] = [
        AgentKind(
            kind: .claude, flavor: "", id: "claude", name: "Claude Code", builtInID: "claude",
            install: "curl -fsSL https://claude.ai/install.sh | bash", showsTested: false, takesProvider: false),
        AgentKind(
            kind: .codex, flavor: "", id: "codex", name: "Codex", builtInID: "codex",
            install: "npm install -g @openai/codex", showsTested: true, takesProvider: true),
        AgentKind(
            kind: .acp, flavor: "opencode", id: "acp", name: "OpenCode", builtInID: "opencode",
            install: "curl -fsSL https://opencode.ai/install | bash", showsTested: true, takesProvider: true),
        // `agy` updates itself in the background, so no version is "tested".
        AgentKind(
            kind: .acp, flavor: "antigravity", id: "acp", name: "Antigravity", builtInID: "antigravity",
            install: "curl -fsSL https://antigravity.google/cli/install.sh | bash", showsTested: false, takesProvider: false),
        AgentKind(kind: .acp, flavor: "", id: "acp", name: "ACP agent", builtInID: "", install: "", showsTested: false, takesProvider: false),
    ]

    /// Claude Code's row: the agent of a chat or a sample that names none.
    public static let claude = all[0]

    /// The kinds' texts, each once, in order: the `agent` that an account
    /// can have ("claude", "codex", "acp").
    public static let ids: [String] = all.map(\.id).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }

    /// The row of a kind and flavor; a flavor with no row of its own is the
    /// plain row of its kind. `nil`: a kind this build does not know.
    public static func of(_ kind: BNAgentKind, flavor: String = "") -> AgentKind? {
        all.first { $0.kind == kind && $0.flavor == flavor } ?? all.first { $0.kind == kind && $0.flavor.isEmpty }
    }

    /// The row of a registry entry.
    public static func of(_ agent: BNAgent) -> AgentKind? {
        of(agent.kind, flavor: agent.flavor)
    }

    /// The plain row of a kind's text ("claude", "codex", "acp").
    public static func of(id: String) -> AgentKind? {
        all.first { $0.id == id && $0.flavor.isEmpty }
    }

    /// The text of a kind: "claude", "codex", "acp"; empty for a kind this
    /// build does not know.
    public static func id(_ kind: BNAgentKind) -> String {
        of(kind)?.id ?? ""
    }

    /// An agent (or a kind) that is empty is Claude Code: a chat, a sample
    /// or an account of an engine before part 5.
    public static func orClaude(_ id: String) -> String {
        id.isEmpty ? claude.id : id
    }

    /// The name of an entry: its `name`; else the name of its row; else its `agent_id`.
    public static func name(of agent: BNAgent) -> String {
        if !agent.name.isEmpty { return agent.name }
        return of(agent)?.name ?? agent.agentID
    }

    /// The name of the agent `agentID` of a host: the name of its entry
    /// (`name(of:)`); with no entry, the row of the built-in entry of that
    /// ID, else the ID itself. An empty ID is Claude Code.
    public static func name(ofAgent agentID: String, in agents: [BNAgent]) -> String {
        let id = orClaude(agentID)
        if let entry = agents.first(where: { $0.agentID == id }) { return name(of: entry) }
        return all.first { $0.builtInID == id }?.name ?? id
    }

    /// The name of the agent of an account, a sample or a project config,
    /// by its kind's text: "Claude Code", "Codex", "ACP agent". Any other
    /// text: as it is.
    public static func name(ofKind id: String) -> String {
        of(id: orClaude(id))?.name ?? id
    }
}
