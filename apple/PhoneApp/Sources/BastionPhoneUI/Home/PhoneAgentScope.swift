import SwiftUI

extension PhoneAgentsFilter {
    struct StateCounts {
        var states: [PhoneAgentState: Int] = [:]
        var lastKnown = false

        func title(_ state: PhoneAgentState?) -> String {
            let count = state.map { states[$0, default: 0] } ?? states.values.reduce(0, +)
            return (state?.spoken ?? "All") + " · \(count)"
        }

        func label(_ state: PhoneAgentState?) -> String {
            title(state) + (lastKnown ? " · Last known" : "")
        }
    }

    func summary(_ groups: [Group], selected: PhoneHomeOrganizations.Choice?, stale: Bool, home: PhoneHomeValues? = nil) -> String {
        if organization != nil && selected == nil { return "Organization unavailable" }
        let name: String
        let lastKnown: Bool
        if let repository, let home {
            guard let project = selectedProject(in: home), let detail = home.organizations[project] else {
                return repository.created == nil ? "Other workspaces" : "Project unavailable"
            }
            name = project.name + " · " + detail.machine
            lastKnown = !detail.online
        } else {
            name = selected.map { $0.name + " · " + $0.machine } ?? "All projects"
            lastKnown = selected.map { !$0.online } ?? stale
        }
        let spaces = groups.reduce(0) { $0 + $1.rows.count }
        let count = groups.reduce(0) { $0 + $1.agentCount }
        let workspaces = spaces == 1 ? "1 workspace" : "\(spaces) workspaces"
        let agents = count == 1 ? "1 agent" : "\(count) agents"
        let last = lastKnown ? "Last known · " : ""
        return "\(last)\(name) · \(agents) in \(workspaces)"
    }

    func emptyAgents(selected: PhoneHomeOrganizations.Choice?, stale: Bool, home: PhoneHomeValues? = nil) -> String {
        if organization != nil && selected == nil { return "Organization unavailable" }
        if state != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No matching agents"
        }
        if let home, let project = selectedProject(in: home), let detail = home.organizations[project] {
            return detail.online ? "No agents in \(project.name)" : "No last known agents in \(project.name)"
        }
        if projectID != nil { return "No matching agents" }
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
        } else if filter.organization != nil || filter.repository == nil {
            parts.append(filter.organization == nil ? "All projects" : "Organization unavailable")
        }
        if let state = filter.state { parts.append(state.spoken) }
        if let value = filter.repository {
            if let project = filter.selectedProject(in: home), let detail = home.organizations[project] {
                if owner == nil && !detail.online { parts.append("Last known") }
                parts.append(owner == nil ? project.name + " · " + detail.machine : project.name)
            } else {
                parts.append(value.created == nil ? "Other workspaces" : "Project unavailable")
            }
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
        if filter.query.isEmpty, let counts {
            PhoneAgentStateBar(counts: counts, selection: $filter.state)
        } else {
            Picker("State", selection: $filter.state) {
                Text(verbatim: counts?.label(nil) ?? "All").tag(PhoneAgentState?.none)
                ForEach(PhoneAgentState.allCases, id: \.self) { state in
                    Text(verbatim: counts?.label(state) ?? state.spoken).tag(Optional(state))
                }
            }
            .accessibilityIdentifier("agents.state")
        }
        if !projects.isEmpty || filter.repository != nil {
            Picker(selection: Binding(get: { filter.repository }, set: { filter.chooseRepository($0) })) {
                Text("All").tag(PhoneHomeOrganizations.Repository?.none)
                ForEach(projects) { project in
                    Text(verbatim: project.name + " · " + (home.organizations[project]?.machine ?? project.machine.name))
                        .tag(Optional(home.organizations.repository(project)))
                }
                if let value = filter.repository, !projects.contains(where: { home.organizations.repository($0) == value }) {
                    Text(value.created == nil ? "Other workspaces" : "Project unavailable").tag(Optional(value))
                }
            } label: {
                HStack(spacing: PhoneTheme.Home.gap) {
                    if filter.query.isEmpty, let project = filter.selectedProject(in: home) {
                        PhoneProjectBadge(face: project.face, size: PhoneTheme.Home.project).accessibilityHidden(true)
                    }
                    Text("Project")
                }
            }
            .accessibilityIdentifier("agents.project")
        }
    }
}

struct PhoneAgentStateBar: View {
    let counts: PhoneAgentsFilter.StateCounts
    @Binding var selection: PhoneAgentState?
    @Environment(\.layoutDirection) private var layout
    @FocusState private var focused: Int?

    static let states: [PhoneAgentState?] = [nil] + PhoneAgentState.allCases.map(Optional.some)

    static func neighbor(of index: Int?, key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> Int? {
        guard let index, states.indices.contains(index),
              modifiers.intersection([.option, .shift, .command, .control]).isEmpty else { return nil }
        switch key {
        case .home: return states.startIndex
        case .end: return states.count - 1
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let forward = key == .downArrow || key == (rtl ? .leftArrow : .rightArrow)
            return (index + (forward ? 1 : states.count - 1)) % states.count
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Drawer.rowInset) {
            if counts.lastKnown {
                Label("Last known", systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
            }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: PhoneTheme.Drawer.rowInset) {
                        ForEach(Self.states.indices, id: \.self) { index in button(index) }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: selection, initial: true) { _, value in
                    if let index = Self.states.firstIndex(of: value) { reader.scrollTo(index) }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
                    guard let next = Self.neighbor(of: focused, key: key.key, modifiers: key.modifiers,
                                                   rtl: layout == .rightToLeft) else { return .ignored }
                    focused = next
                    selection = Self.states[next]
                    return .handled
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("State")
        .accessibilityIdentifier("agents.state")
    }

    private func button(_ index: Int) -> some View {
        let state = Self.states[index]
        let selected = selection == state
        let shape = RoundedRectangle(cornerRadius: PhoneTheme.Drawer.rowRadius)
        return Button {
            if focused != nil { focused = index }
            selection = state
        } label: {
            Text(verbatim: counts.title(state))
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .monospacedDigit()
                .frame(maxWidth: PhoneTheme.Home.continueWidth)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Home.gap)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .background(selected ? PhoneTheme.Color.accentSoft : PhoneTheme.Color.sunk, in: shape)
                .overlay { if selected { shape.strokeBorder(PhoneTheme.Color.accent) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: index)
        .accessibilityLabel(Text(verbatim: counts.label(state)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("agents.state." + (state.map { String(describing: $0) } ?? "all"))
        .id(index)
    }
}
