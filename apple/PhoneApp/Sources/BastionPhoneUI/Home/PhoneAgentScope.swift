import SwiftUI

extension PhoneAgentsFilter {
    struct StateCounts {
        var states: [PhoneAgentState: Int] = [:]
        var lastKnown = false

        func label(_ state: PhoneAgentState?) -> String {
            let count = state.map { states[$0, default: 0] } ?? states.values.reduce(0, +)
            return (state?.spoken ?? "All") + " · \(count)" + (lastKnown ? " · Last known" : "")
        }
    }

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

/// During search, keep the same scope controls in a single row so the first
/// result can sit above the floating search field and software keyboard.
struct PhoneAgentFilters: View {
    let home: PhoneHomeValues
    @Binding var filter: PhoneAgentsFilter
    var counts: PhoneAgentsFilter.StateCounts?

    private var owner: PhoneHomeOrganizations.Choice? {
        home.organizations.choices.first { $0.id == filter.organization }
    }

    var scope: String {
        var parts = [String]()
        if let owner {
            if !owner.online { parts.append("Last known") }
            parts.append(owner.name + " · " + owner.machine)
        } else {
            parts.append(filter.organization == nil ? "All projects" : "Organization unavailable")
        }
        if let state = filter.state { parts.append(state.spoken) }
        if let value = filter.repository {
            let project = filter.repositories(in: home).first { home.organizations.repository($0) == value }
            parts.append(project?.name ?? (value.created == nil ? "Other workspaces" : "Project unavailable"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        if filter.query.isEmpty {
            Section { pickers }
                .pickerStyle(.menu)
        } else {
            Menu {
                if !home.organizations.choices.isEmpty || filter.organization != nil {
                    Picker("Organization", selection: Binding(get: { filter.organization }, set: { filter.chooseOwner($0) })) {
                        Text("All projects").tag(PhoneHomeOrganizations.ID?.none)
                        ForEach(home.organizations.choices) { choice in
                            Text(verbatim: choice.name + " · " + choice.machine).tag(Optional(choice.id))
                        }
                        if let id = filter.organization, owner == nil {
                            Text("Organization unavailable").tag(Optional(id))
                        }
                    }
                    .accessibilityIdentifier("agents.organization")
                }
                pickers
            } label: {
                Label {
                    Text(verbatim: scope).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .pickerStyle(.menu)
            .accessibilityLabel("Agent filters")
            .accessibilityValue(Text(verbatim: scope))
            .accessibilityIdentifier("agents.filters")
        }
    }

    @ViewBuilder private var pickers: some View {
        let projects = filter.repositories(in: home)
        Picker("State", selection: $filter.state) {
            Text(verbatim: counts?.label(nil) ?? "All").tag(PhoneAgentState?.none)
            ForEach(PhoneAgentState.allCases, id: \.self) { state in
                Text(verbatim: counts?.label(state) ?? state.spoken).tag(Optional(state))
            }
        }
        .accessibilityIdentifier("agents.state")
        if !projects.isEmpty || filter.repository != nil {
            Picker("Project", selection: Binding(get: { filter.repository }, set: { filter.chooseRepository($0) })) {
                Text("All").tag(PhoneHomeOrganizations.Repository?.none)
                ForEach(projects) { project in
                    Text(verbatim: project.name + " · " + (home.organizations[project]?.machine ?? project.machine.name))
                        .tag(Optional(home.organizations.repository(project)))
                }
                if let value = filter.repository, !projects.contains(where: { home.organizations.repository($0) == value }) {
                    Text(value.created == nil ? "Other workspaces" : "Project unavailable").tag(Optional(value))
                }
            }
            .accessibilityIdentifier("agents.project")
        }
    }
}
