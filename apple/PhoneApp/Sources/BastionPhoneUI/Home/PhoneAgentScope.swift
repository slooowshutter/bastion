import Foundation

extension PhoneAgentsFilter {
    func summary(_ groups: [Group], selected: PhoneHomeOrganizations.Choice?, stale: Bool) -> String {
        if organization != nil && selected == nil { return "Organization unavailable" }
        let name = selected.map { $0.name + " · " + $0.machine } ?? "All projects"
        let spaces = groups.reduce(0) { $0 + $1.rows.count }
        let count = groups.reduce(0) { $0 + $1.agentCount }
        let workspaces = spaces == 1 ? "1 workspace" : "\(spaces) workspaces"
        let agents = count == 1 ? "1 agent" : "\(count) agents"
        let last = (selected.map { !$0.online } ?? stale) ? "Last known · " : ""
        return "\(last)\(name) · \(agents) in \(workspaces)"
    }

    func emptyAgents(selected: PhoneHomeOrganizations.Choice?, stale: Bool) -> String {
        if organization != nil && selected == nil { return "Organization unavailable" }
        if projectID != nil || state != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No matching agents"
        }
        if let selected {
            return selected.online ? "No agents in \(selected.name)" : "No last known agents in \(selected.name)"
        }
        return stale ? "No last known agents" : "No agents"
    }
}
