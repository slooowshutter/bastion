import Foundation

/// A model for a fresh conversation. Its agent is chosen when the chat is created.
public struct NewChatModel: Equatable, Codable, Sendable, Identifiable {
    public var agent: String
    public var model: String
    public var name: String
    public var agentName: String
    public var id: String { agent + "/" + model }

    public init(agent: String, model: String, name: String, agentName: String) {
        self.agent = agent
        self.model = model
        self.name = name
        self.agentName = agentName
    }

    /// Reads a saved choice; older preferences contain only a Claude model ID.
    public static func selection(_ value: String) -> (agent: String, model: String) {
        guard let slash = value.firstIndex(of: "/") else { return ("claude", value) }
        return (String(value[..<slash]), String(value[value.index(after: slash)...]))
    }

    /// Uses only the host's registry and model lists. Codex's default works before
    /// its first chat exists; named GPT models come from that chat's live list.
    public static func choices(agents: [PWAgent], lists: [String: PWModelList] = [:]) -> [NewChatModel] {
        AgentChoices.ordered(agents).flatMap { agent -> [NewChatModel] in
            let title = agent.name.isEmpty ? agent.agentID : agent.name
            let models: [AgentChoice]
            if agent.kind == .claude {
                models = AgentModels.models
            } else if let list = lists[agent.agentID] {
                models = ModelChoices.models(list, current: "")
            } else if agent.hasModelProvider, !agent.modelProvider.models.isEmpty {
                models = agent.modelProvider.models.map { AgentChoice(id: $0, name: $0, note: "") }
            } else {
                models = [AgentChoice(id: "", name: agent.kind == .codex ? "GPT — Codex default" : "\(title) default", note: "")]
            }
            return models.map { NewChatModel(agent: agent.agentID, model: $0.id, name: $0.name, agentName: title) }
        }
    }
}
