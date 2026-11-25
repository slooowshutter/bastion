import Foundation

/// The last model list that each host gave for each agent entry
/// (`list_models`, CONTRACTS-5.md section 11). The host holds every list,
/// Claude Code's too, so the app has none of its own: this copy lets a row
/// read "Opus 5.5" for `opus` without a request.
public struct ModelLists: Equatable, Sendable {
    private var lists: [String: [String: PWModelList]] = [:]

    public init() {}

    /// Keeps `list` as the last one of `agent` on `host`. An empty agent is
    /// Claude Code.
    public mutating func remember(_ list: PWModelList, host: String, agent: String) {
        lists[host, default: [:]][AgentKinds.orClaude(agent)] = list
    }

    /// Drops every list of `host`: it connected again, and its engine may
    /// list other models now.
    public mutating func forget(host: String) {
        lists[host] = nil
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
