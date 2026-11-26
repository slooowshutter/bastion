import Foundation

/// The last model list that each host gave for each agent entry
/// (`list_models`, CONTRACTS-5.md section 11). The host holds every list,
/// Claude Code's too, so the app has none of its own: this copy lets a row
/// read "Opus 5.5" for `opus` without a request.
public struct ModelLists: Equatable, Sendable {
    private var lists: [String: [String: PWModelList]] = [:]
    /// The agents of each host whose list came before the host connected again.
    private var stale: [String: Set<String>] = [:]

    public init() {}

    /// Keeps `list` as the last one of `agent` on `host`. An empty agent is
    /// Claude Code.
    public mutating func remember(_ list: PWModelList, host: String, agent: String) {
        let agent = AgentKinds.orClaude(agent)
        lists[host, default: [:]][agent] = list
        stale[host]?.remove(agent)
    }

    /// Drops the list of `agent` on `host`: its entry was added, edited or
    /// removed, so it is asked again.
    public mutating func forget(host: String, agent: String) {
        let agent = AgentKinds.orClaude(agent)
        lists[host]?[agent] = nil
        stale[host]?.remove(agent)
    }

    /// A change of the registry of `host` in `message` (`agent_upserted`,
    /// `agent_removed`): that entry's list is dropped (`forget`). Returns
    /// the entry's ID, `nil` for any other message.
    @discardableResult
    public mutating func apply(_ message: PWHostMessage, host: String) -> String? {
        guard case .hostEvent(let event)? = message.body else { return nil }
        let agent: String
        switch event.event {
        case .agentUpserted(let entry)?: agent = entry.agentID
        case .agentRemoved(let removed)?: agent = removed.id
        default: return nil
        }
        forget(host: host, agent: agent)
        return agent
    }

    /// `host` connected again: its engine may list other models now. Its
    /// lists still name the models until new answers replace them, with no
    /// blink, but none is `isFresh` any more.
    public mutating func markStale(host: String) {
        stale[host] = Set(lists[host].map { Array($0.keys) } ?? [])
    }

    /// True when the list of `agent` on `host` came on the host's connection
    /// of now: it needs no new request.
    public func isFresh(host: String, agent: String) -> Bool {
        let agent = AgentKinds.orClaude(agent)
        return lists[host]?[agent] != nil && stale[host]?.contains(agent) != true
    }

    /// The last list of `agent` on `host`; `nil` when none came yet.
    public func list(host: String, agent: String) -> PWModelList? {
        lists[host]?[AgentKinds.orClaude(agent)]
    }

    /// The name of a model of `agent` on `host`: `ModelChoices.label` with
    /// its last list ("Default" for ""). With no list, the id as
    /// `ModelChoices.name` gives it.
    public func name(of modelID: String, agent: String, host: String) -> String {
        ModelChoices.label(modelID: modelID, list: list(host: host, agent: agent))
    }
}
