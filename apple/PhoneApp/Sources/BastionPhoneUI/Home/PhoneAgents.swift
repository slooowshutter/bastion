import BastionKit
import SwiftUI

extension PhoneRoot {
    /// Unlike the picker for creating workspaces this includes folders, offline Macs and empty projects.
    static func dashboardProjects(_ hosts: [PhoneHost]) -> [PhoneProject] {
        hosts.flatMap { host in
            host.work.projects.filter { !$0.chief }.map {
                PhoneProject(
                    recordID: host.id, projectID: $0.projectID, name: $0.name, machine: machine(of: host.record),
                    face: ProjectFace.of($0))
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The chat can move or disappear while a sheet is being dismissed. Never substitute a different chat.
    static func canOpenAgent(_ row: PhoneDrawerRow, chatID: String?, in hosts: [PhoneHost]) -> Bool {
        let matches = hosts.filter { $0.id == row.recordID }
        guard !row.recordID.isEmpty, matches.count == 1, let host = matches.first,
              host.id.utf8.elementsEqual(row.recordID.utf8) else { return false }
        let spaces = host.work.workspaces.filter { $0.workspaceID == row.workspace.id }
        guard !row.workspace.id.isEmpty, spaces.count == 1, let space = spaces.first,
              space.workspaceID.utf8.elementsEqual(row.workspace.id.utf8), space.projectID.utf8.elementsEqual(row.projectID.utf8),
              space.createdMs == UInt64(exactly: row.workspace.created), isListed(space), !host.work.isChiefWorkspace(row.workspace.id)
        else { return false }
        guard let chatID else { return true }
        let before = row.chats.filter { $0.id == chatID }
        let after = host.work.chats.filter { $0.chatID == chatID }
        guard !chatID.isEmpty, before.count == 1, let old = before.first, after.count == 1, let chat = after.first,
              old.id.utf8.elementsEqual(chatID.utf8), chat.chatID.utf8.elementsEqual(chatID.utf8),
              chat.workspaceID.utf8.elementsEqual(row.workspace.id.utf8), chat.createdMs == old.createdMs,
              chat.parentChatID.utf8.elementsEqual(old.parentID.utf8), chat.agent.utf8.elementsEqual(old.agentID.utf8)
        else { return false }
        let id = AgentKinds.orClaude(chat.agent)
        return host.work.agents.count(where: { $0.agentID == id }) <= 1
            && AgentKinds.name(ofAgent: chat.agent, in: host.work.agents) == old.agent
    }
}

enum PhoneAgentsPage: String, CaseIterable, Identifiable {
    case agents = "Agents", projects = "Projects"
    var id: Self { self }
}

struct PhoneAgentsFilter {
    var projectID: String? {
        didSet {
            if oldValue != projectID {
                folded.removeAll()
                organization = nil
                repository = nil
            }
        }
    }
    var organization: PhoneHomeOrganizations.ID?
    private(set) var repository: PhoneHomeOrganizations.Repository?
    var state: PhoneAgentState? { didSet { if oldValue != state { folded.removeAll() } } }
    var query = "" { didSet { if oldValue != query { folded.removeAll() } } }
    private(set) var folded: [PhoneAgentsTreeRow.ID: Bool] = [:]

    mutating func chooseOwner(_ id: PhoneHomeOrganizations.ID?) {
        guard id != organization || (id == nil && repository != nil) else { return }
        projectID = nil
        organization = id
        folded.removeAll()
    }

    mutating func chooseRepository(_ value: PhoneHomeOrganizations.Repository?) {
        let owner = organization
        guard owner == nil || value == nil || value?.owner == owner else { return }
        projectID = value?.id
        organization = owner
        repository = value
    }

    func repositories(in home: PhoneHomeValues) -> [PhoneProject] {
        Self.uniqueProjects(home.projects).filter { organization == nil || home.organizations[$0]?.owner == organization }
    }

    /// Keep the original identity even while unavailable. Resolving just the ID again
    /// could select a replacement repository after the Mac reconnects.
    func switchedPage() -> PhoneAgentsFilter {
        var next = PhoneAgentsFilter(organization: organization)
        if let repository, repository.pairing?.isEmpty == false, let created = repository.created, created > 0 {
            next.chooseRepository(repository)
        }
        return next
    }

    func selectedProject(in home: PhoneHomeValues) -> PhoneProject? {
        guard let repository else { return nil }
        return repositories(in: home).first { home.organizations.repository($0) == repository }
    }

    @MainActor func currentProject(
        for target: PhoneAgentDetails.Target, in home: PhoneHomeValues, details: PhoneAgentDetails, controls: PhoneAgentControls
    ) -> PhoneHomeOrganizations.Repository? {
        guard let agent = details.current(target), target.projectCreated > 0,
              controls.currentDashboardRow(agent.row, in: home) else { return nil }
        let matches = home.projects.filter { $0.recordID == target.id.recordID && $0.projectID == target.id.projectID }
        guard matches.count == 1, let project = matches.first, includes(project, in: home.organizations),
              project.recordID.utf8.elementsEqual(target.id.recordID.utf8),
              project.projectID.utf8.elementsEqual(target.id.projectID.utf8),
              !project.name.isEmpty, project.name.utf8.elementsEqual(agent.project.utf8),
              home.organizations[project]?.online == true else { return nil }
        let destination = home.organizations.repository(project)
        guard destination.pairing == target.pairing, destination.created == target.projectCreated,
              (destination.owner?.organization ?? "") == target.organization else { return nil }
        return destination
    }

    func includes(_ project: PhoneProject, in catalog: PhoneHomeOrganizations) -> Bool {
        (projectID == nil || project.id == projectID) && (organization == nil || catalog[project]?.owner == organization)
            && (repository == nil || repository == catalog.repository(project))
    }

    mutating func toggle(_ id: PhoneAgentsTreeRow.ID, initiallyFolded: Bool = false) {
        folded[id] = !(folded[id] ?? initiallyFolded)
    }

    /// Keep the full set of matches for navigation and counts. Only the
    /// unfiltered browser starts quiet branches folded.
    func visibleAgents(_ items: [PhoneAgentsTreeRow]) -> [PhoneAgentsTreeRow] {
        guard projectID == nil, organization == nil, state == nil,
              query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return items
        }
        var result: [PhoneAgentsTreeRow] = []
        var foldedDepth: Int?
        for var item in items {
            if let foldedDepth, item.depth > foldedDepth { continue }
            if item.childCount > 0 && item.idleBranch && folded[item.id] == nil {
                item.folded = true
            }
            foldedDepth = item.folded ? item.depth : nil
            result.append(item)
        }
        return result
    }

    struct Group: Identifiable {
        let project: PhoneProject
        let rows: [PhoneDrawerRow]
        var agents: [PhoneAgentsTreeRow] = []
        /// A stage drill carries the count from its verified group, never from raw matches.
        var unfilteredCount: Int?
        var id: String { project.id }
        var agentCount: Int { rows.reduce(0) { $0 + $1.chats.count } }

        func workspaceCount(partial: Bool) -> String {
            let total = unfilteredCount ?? rows.count
            let count = rows.count < total ? "\(rows.count) of \(total)" : "\(total)"
            let noun = total == 1 ? "workspace" : "workspaces"
            return count + (partial ? " available " : " ") + noun
        }

        @MainActor func repositoryHeader(_ detail: PhoneHomeOrganizations.Project, partial: Bool) -> some View {
            Text(verbatim: detail.online ? detail.label + " · " + workspaceCount(partial: partial) : detail.label)
                .font(.footnote)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projects.repository")
        }
    }

    static func uniqueProjects(_ projects: [PhoneProject]) -> [PhoneProject] {
        var known = Set<String>()
        return projects.filter { known.insert($0.id).inserted }
    }

    /// Merge repeated rows within one project without losing any distinct chats.
    private func workspaces(_ rows: [PhoneDrawerRow]) -> [PhoneDrawerRow] {
        var positions: [String: Int] = [:]
        var result: [PhoneDrawerRow] = []
        for row in rows {
            if let index = positions[row.workspace.id] {
                result[index].chats.append(contentsOf: row.chats)
            } else {
                positions[row.workspace.id] = result.count
                result.append(row)
            }
        }
        for index in result.indices {
            var seen = Set<String>()
            result[index].chats.removeAll { $0.id.isEmpty || !seen.insert($0.id).inserted }
        }
        return result
    }

    func groups(
        rows: [PhoneDrawerRow], projects: [PhoneProject], page: PhoneAgentsPage,
        organizations: PhoneHomeOrganizations = PhoneHomeOrganizations(), models: [PhoneAgentsTreeRow.ID: String] = [:]
    ) -> [Group] {
        results(rows: rows, projects: projects, page: page, organizations: organizations, models: models).groups
    }

    func results(
        rows: [PhoneDrawerRow], projects: [PhoneProject], page: PhoneAgentsPage,
        organizations: PhoneHomeOrganizations, models: [PhoneAgentsTreeRow.ID: String]
    ) -> (groups: [Group], counts: StateCounts) {
        var counts = StateCounts()
        var all = Self.uniqueProjects(projects)
        var known = Set(all.map(\.id))
        var byProject: [String: [PhoneDrawerRow]] = [:]
        for row in rows {
            let project = PhoneProject(recordID: row.recordID, projectID: row.projectID, name: "Other workspaces", machine: row.workspace.machine)
            if known.insert(project.id).inserted { all.append(project) }
            byProject[project.id, default: []].append(row)
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ name: String) -> Bool { search.isEmpty || name.localizedStandardContains(search) }
        let groups: [Group] = all.compactMap { project in
            guard includes(project, in: organizations) else { return nil }
            let detail = organizations[project]
            let workspaces = workspaces(byProject[project.id] ?? [])
            let projectMatch = matches(project.name) || matches(project.machine.name)
            if page == .projects {
                guard projectMatch || detail.map({ matches($0.label) || matches($0.machine) }) == true
                    || workspaces.contains(where: { matches($0.workspace.name) || matches($0.workspace.branch) }) else { return nil }
                return Group(project: project, rows: workspaces)
            }
            var agents: [PhoneAgentsTreeRow] = []
            let results = workspaces.compactMap { row -> PhoneDrawerRow? in
                let full = projectMatch || matches(row.workspace.name) || matches(row.workspace.branch)
                var result = row
                result.chats = row.chats.compactMap { chat in
                    let id = PhoneAgentsTreeRow.ID(recordID: row.recordID, projectID: row.projectID,
                                                  workspaceID: row.workspace.id, chatID: chat.id)
                    guard full || matches(chat.title) || matches(chat.agent) || models[id].map(matches) == true else { return nil }
                    // Count each search hit before narrowing by state or folding its branch.
                    let effective = chat.displayState
                    counts.states[effective, default: 0] += 1
                    if !row.fromSyncedHost || detail?.online == false { counts.lastKnown = true }
                    guard state == nil || effective == state else { return nil }
                    // A read failure must keep its parent branch unfolded.
                    var visible = chat
                    visible.state = effective
                    return visible
                }
                guard !result.chats.isEmpty else { return nil }
                agents += PhoneAgentsTreeRow.tree(in: row, matches: result.chats, folded: folded)
                return result
            }
            return results.isEmpty ? nil : Group(project: project, rows: results, agents: agents)
        }
        return (groups, counts)
    }
}

struct PhoneAgentsScreen: View {
    let home: PhoneHomeValues
    @State var page: PhoneAgentsPage
    var selection: Binding<PhoneAgentDetails.Target?>?
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    var openChief: (@MainActor (PhoneChiefAgents.Target) -> Bool)?
    var toolsModel: PhoneModel?
    var reviewSources: [PhoneDrawerGroups] = []
    var clocks: [String: PhoneModel.HostClock] = [:]
    @State private var tools: PhoneProjectTools?
    @State private var inspecting: PhoneAgentDetails.Target?
    @Environment(PhoneAgentControls.self) private var controls: PhoneAgentControls?
    @Environment(\.phoneAgentApproval) private var approvalRoute
    @State var filter = PhoneAgentsFilter()
    @State private var agentOrder = PhoneAgentsOrder()
    @FocusState private var agentFocus: PhoneAgentDetails.Target?
    @State private var projectVisit = UUID()
    @State private var detailVisit = UUID()
    @State private var layout = PhoneProjectLayout.list
    @State private var drill: PhoneProjectDashboard.Drill?
    @State private var displayedMonth: Date?
    @State private var unavailable = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let details = controls?.details(in: home) ?? PhoneAgentDetails()
        let models = page == .agents ? controls?.treeModels(in: home, details: details) ?? [:] : [:]
        let (matches, counts) = filter.results(rows: home.rows, projects: home.projects, page: page,
                                               organizations: home.organizations, models: models)
        let dashboard = page == .projects && layout == .dashboard
            ? PhoneProjectDashboard(home: home, matches: matches, owner: filter.organization) : nil
        let presentation = page == .agents ? agentOrder.showing(matches, in: home.rows) : nil
        let groups = presentation?.groups ?? dashboard?.groups(for: drill) ?? matches
        let keys = PhoneAgentsKeys(presentation?.groups ?? [], filter: filter, details: details)
        let selected = home.organizations.choices.first { $0.id == filter.organization }
        let stale = home.waiting?.stale == true
        let searchingProjects = page == .projects && !filter.query.isEmpty
        let now = Date()
        NavigationStack {
            List {
                if stale {
                    Label(home.summary, systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
                }
                if page == .projects, filter.repository != nil {
                    Button("Show all projects") { filter = PhoneAgentsFilter() }
                        .accessibilityIdentifier("projects.clearRepository")
                } else if (page == .projects || filter.query.isEmpty) &&
                            (!home.organizations.choices.isEmpty || filter.organization != nil || filter.repository != nil) {
                    PhoneHomeOrganizationPicker(
                        choices: home.organizations.choices,
                        selection: Binding(get: { filter.organization }, set: { filter.chooseOwner($0) }),
                        agents: page == .agents ? filter.summary(groups, selected: selected, stale: stale, home: home) : nil,
                        searchingProjects: searchingProjects)
                }
                if page == .agents {
                    PhoneAgentFilters(home: home, filter: $filter, counts: counts)
                    if let controls, let approvalRoute {
                        let scope = PhoneAgentInbox.Scope(filter)
                        let visible: @MainActor () -> Bool = { [detailVisit, projectVisit] in
                            page == .agents && phase == .active && inspecting == nil && tools == nil && !unavailable
                                && self.detailVisit == detailVisit && self.projectVisit == projectVisit
                                && PhoneAgentInbox.Scope(filter) == scope
                        }
                        PhoneAgentInbox(home: home, groups: groups, details: details, controls: controls,
                                        route: approvalRoute, visible: visible, inspect: inspect)
                            .id(scope)
                        if !groups.isEmpty {
                            PhoneAgentFleetUsage(source: PhoneAgentFleetSource(
                                home: home, filter: filter, groups: groups, details: details, controls: controls,
                                route: approvalRoute, visible: { [selected = selection?.wrappedValue, folded = filter.folded] in
                                    visible() && selection?.wrappedValue == selected && filter.folded == folded
                                }))
                        }
                        PhoneAgentActivity(home: home, filter: filter, groups: groups, details: details, controls: controls,
                                           route: approvalRoute, visible: visible, now: now, clocks: clocks) { row, id in
                            guard visible(), includes(row), open(row, id) else { return false }
                            dismiss()
                            return true
                        }
                        .id(scope)
                    }
                    if let controls, let openChief, inspecting == nil {
                        PhoneChiefAgentsCard(controls: controls) { target in
                            guard page == .agents, inspecting == nil, !unavailable else { return }
                            if openChief(target) { dismiss() } else { unavailable = true }
                        }
                    }
                } else {
                    PhoneProjectLayoutMenu(layout: Binding(get: { drill?.layout ?? layout }, set: {
                        drill = nil
                        layout = $0
                    }), displayedMonth: $displayedMonth, now: now)
                    if let dashboard {
                        PhoneProjectDashboardTiles(data: dashboard, drill: $drill, now: now, searchingProjects: searchingProjects)
                        if groups.isEmpty, filter.organization != nil || !filter.query.isEmpty {
                            Button("Clear filters") { filter = PhoneAgentsFilter() }
                        }
                    }
                }
                if groups.isEmpty, dashboard == nil {
                    ContentUnavailableView {
                        if filter.organization != nil, selected == nil {
                            Label("Organization unavailable", systemImage: "building.2")
                        } else if filter.repository != nil, filter.selectedProject(in: home) == nil {
                            Label("Project unavailable", systemImage: "folder")
                        } else if page == .agents {
                            Label(filter.emptyAgents(selected: selected, stale: stale, home: home), systemImage: "person.2")
                        } else if let selected, page == .projects, filter.query.isEmpty {
                            Label("No projects in \(selected.name)", systemImage: "folder")
                        } else {
                            Label("No matching " + page.rawValue.lowercased(), systemImage: "magnifyingglass")
                        }
                    } description: {
                        if let selected, page == .projects, filter.repository == nil, filter.query.isEmpty, selected.online {
                            Text("Add a repository or folder on \(selected.machine).")
                        }
                    } actions: {
                        if filter.organization != nil || filter.projectID != nil || filter.state != nil || !filter.query.isEmpty {
                            Button("Clear filters") { filter = PhoneAgentsFilter() }
                        }
                    }
                }
                ForEach(groups) { group in
                    Section {
                        if page == .projects {
                            let stageOnly = drill?.isStage == true
                            let agents = stageOnly ? matches.first(where: { $0.id == group.id })?.agentCount ?? 0 : group.agentCount
                            Button { [visit = projectVisit] in
                                switchPage(from: .projects, visit: visit, choosing: group.project)
                            } label: {
                                let title = agents == 1 ? "1 agent" : "\(agents) agents"
                                Label(stageOnly ? "All project agents" : title, systemImage: "person.2")
                            }
                            .disabled(agents == 0)
                            .accessibilityIdentifier("project.agents." + group.id)
                            toolsButton(group.project)
                            if !group.rows.isEmpty {
                                PhoneProjectRows(
                                    layout: drill?.layout ?? layout, rows: group.rows, details: details, displayedMonth: displayedMonth, now: now,
                                    reviewSources: reviewSources, clocks: clocks,
                                    open: { select($0, chatID: nil) }, inspect: { inspect($0) })
                            }
                        } else {
                            PhoneAgentsTree(items: group.agents, filter: $filter, models: models,
                                            keyboard: (keys, $agentFocus), inspect: { inspect($0) }) {
                                select($0, chatID: $1)
                            }
                        }
                    } header: {
                        HStack(spacing: PhoneTheme.Home.gap) {
                            PhoneProjectBadge(face: group.project.face, size: PhoneTheme.Home.project)
                            let detail = home.organizations[group.project]
                            VStack(alignment: .leading) {
                                Text(verbatim: group.project.name + " · " + (detail?.machine ?? group.project.machine.name))
                                if detail?.online == false {
                                    Label("Last known", systemImage: "clock").font(.footnote)
                                }
                                if page == .projects, let detail {
                                    group.repositoryHeader(detail, partial: dashboard?.partial == true)
                                    if let account = home.projectAccount(group.project) {
                                        account
                                    }
                                }
                            }
                            .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle(page.rawValue)
            .navigationDestination(item: $inspecting) { target in
                if let agent = current(target, details: details) {
                    let family = PhoneAgentFamily(target, in: details)
                    let access = family.flatMap { family in
                        controls?.toolAccess(family.id, in: home) {
                            inspecting == target && includes(agent.row) && !unavailable
                                && (selection == nil || selection?.wrappedValue == target)
                        }
                    }
                    PhoneAgentDetailView(agent: agent, family: family, access: access,
                                         openProject: projectAction(target, details: details),
                                         openProjectTools: projectToolsAction(family?.id, details: details), inspect: { next in
                        guard inspecting == target, let live = controls?.details(in: home),
                              let current = PhoneAgentFamily(target, in: live), current.id == family?.id,
                              current.members.contains(where: { $0.target == next.target }) else {
                            unavailable = true
                            return
                        }
                        inspect(next)
                    }) {
                        guard let current = controls?.details(in: home).current(target), inspecting == target else {
                            unavailable = true
                            return
                        }
                        select(current.row, chatID: current.chat.id)
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }.accessibilityIdentifier("inspect.done")
                        }
                    }
                } else {
                    ContentUnavailableView("Agent unavailable", systemImage: "person.crop.circle.badge.exclamationmark")
                }
            }
            .searchable(text: $filter.query, prompt: page == .agents ? "Find an agent, model or workspace" : "Find a project or workspace")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(page == .projects ? "Agents" : "Projects") { [visit = projectVisit, source = page] in
                        switchPage(from: source, visit: visit)
                    }
                    .accessibilityIdentifier("agents.switch")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
                Button("OK", role: .cancel) {}
            }
        }
        // The stack restores the previous search on pop. A project jump starts a new visit.
        .id(projectVisit)
        .onChange(of: agentFocus.map { !keys.contains($0) || inspecting != nil || unavailable }) { _, expired in
            if expired == true { agentFocus = nil }
        }
        .onChange(of: presentation?.order, initial: true) { _, order in
            agentOrder = order ?? PhoneAgentsOrder()
        }
        .onChange(of: inspecting) { detailVisit = UUID() }
        .onChange(of: phase) { if phase != .active { detailVisit = UUID() } }
        .sheet(item: $tools) { target in
            if let toolsModel, tools == target, currentTools(target) {
                target.sheet(in: home, model: toolsModel) {
                    tools == target && currentTools(target)
                }
            }
        }
        .onChange(of: tools.map { target in
            !currentTools(target) || (target.agent == nil && !groups.contains { $0.project == target.project })
        }) { _, expired in
            if expired == true { tools = nil }
        }
        .onChange(of: inspecting.map { current($0, details: details) == nil }) {
            if let inspecting, current(inspecting, details: details) == nil {
                self.inspecting = nil
                unavailable = true
            }
        }
        .onChange(of: selection?.wrappedValue.map { current($0, details: details) == nil }) { _, outside in
            if outside == true { selection?.wrappedValue = nil }
        }
        .onAppear {
            if page == .agents, let target = selection?.wrappedValue, current(target, details: details) != nil {
                inspecting = target
            }
        }
    }

    private func switchPage(from source: PhoneAgentsPage, visit: UUID, choosing project: PhoneProject? = nil) {
        guard projectVisit == visit, page == source, inspecting == nil, tools == nil, !unavailable else { return }
        var destination = filter.switchedPage()
        if let project {
            guard filter.includes(project, in: home.organizations) else { return }
            destination.chooseRepository(home.organizations.repository(project))
        }
        filter = destination
        selection?.wrappedValue = nil
        agentFocus = nil
        drill = nil
        page = source == .projects ? .agents : .projects
        projectVisit = UUID()
    }

    @ViewBuilder private func toolsButton(_ project: PhoneProject) -> some View {
        if let target = toolTarget(project) {
            Button {
                guard tools == nil, toolTarget(project) == target else { return }
                tools = target
            } label: {
                Label("Tools on \(project.machine.name)", systemImage: "wrench.and.screwdriver")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHint("Shows this Mac’s server status without changing access")
            .accessibilityIdentifier("project.tools." + project.id)
        }
    }

    private func toolTarget(_ project: PhoneProject) -> PhoneProjectTools? {
        guard page == .projects, phase == .active, !unavailable, inspecting == nil,
              filter.includes(project, in: home.organizations), let toolsModel else { return nil }
        return PhoneProjectTools(project, in: home, model: toolsModel, visit: projectVisit)
    }

    private func currentTools(_ target: PhoneProjectTools) -> Bool {
        guard let agent = target.agent else { return toolTarget(target.project) == target }
        return agentTools(agent) == target
    }

    private func agentTools(_ agent: PhoneAgentFamily.ID, details: PhoneAgentDetails? = nil) -> PhoneProjectTools? {
        guard page == .agents, phase == .active, !unavailable, inspecting == agent.target,
              selection == nil || selection?.wrappedValue == agent.target, let controls, let toolsModel else { return nil }
        return filter.projectTools(for: agent, in: home, controls: controls, model: toolsModel, visit: detailVisit, details: details)
    }

    private func projectToolsAction(_ agent: PhoneAgentFamily.ID?, details: PhoneAgentDetails) -> (@MainActor () -> Void)? {
        guard let agent, let target = agentTools(agent, details: details) else { return nil }
        return {
            guard tools == nil, currentTools(target) else { return }
            tools = target
        }
    }

    private func current(_ target: PhoneAgentDetails.Target, details: PhoneAgentDetails) -> PhoneAgentDetails.Agent? {
        guard let agent = details.current(target), includes(agent.row) else { return nil }
        return agent
    }

    private func projectAction(_ target: PhoneAgentDetails.Target, details: PhoneAgentDetails) -> (@MainActor () -> Void)? {
        guard let controls, let project = filter.currentProject(for: target, in: home, details: details, controls: controls) else {
            return nil
        }
        return {
            guard inspecting == target, phase == .active, !unavailable, tools == nil,
                  selection == nil || selection?.wrappedValue == target,
                  filter.currentProject(for: target, in: home, details: controls.details(in: home), controls: controls) == project
            else { return }
            // A search, a state filter or an old dashboard drill could hide this workspace.
            var destination = PhoneAgentsFilter()
            destination.chooseRepository(project)
            filter = destination
            drill = nil
            displayedMonth = nil
            layout = .list
            selection?.wrappedValue = nil
            inspecting = nil
            page = .projects
            projectVisit = UUID()
        }
    }

    private func includes(_ row: PhoneDrawerRow) -> Bool {
        let project = PhoneProject(recordID: row.recordID, projectID: row.projectID, name: "", machine: row.workspace.machine)
        return filter.includes(project, in: home.organizations)
    }

    private func inspect(_ agent: PhoneAgentDetails.Agent) {
        guard includes(agent.row), dashboardAllows(agent.row), controls?.details(in: home).current(agent.target) != nil else {
            unavailable = true
            return
        }
        selection?.wrappedValue = agent.target
        inspecting = agent.target
    }

    private func select(_ row: PhoneDrawerRow, chatID: String?) {
        if includes(row), dashboardAllows(row), open(row, chatID) { dismiss() } else { unavailable = true }
    }

    private func dashboardAllows(_ row: PhoneDrawerRow) -> Bool {
        guard page == .projects, layout == .dashboard else { return true }
        let matches = filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
        let current = PhoneProjectDashboard(home: home, matches: matches, owner: filter.organization)
        return current.groups(for: drill).contains { $0.rows.contains(row) }
            && controls?.currentDashboardRow(row, in: home) == true
    }
}

struct PhoneAgentsTree: View {
    let items: [PhoneAgentsTreeRow]
    @Environment(PhoneAgentControls.self) private var controls: PhoneAgentControls?
    @Environment(\.layoutDirection) private var layout
    @Binding var filter: PhoneAgentsFilter
    var details: PhoneAgentDetails?
    var models: [PhoneAgentsTreeRow.ID: String] = [:]
    var keyboard: (keys: PhoneAgentsKeys, focus: FocusState<PhoneAgentDetails.Target?>.Binding)?
    var inspect: (@MainActor (PhoneAgentDetails.Agent) -> Void)?
    let open: @MainActor (PhoneDrawerRow, String) -> Void

    var body: some View {
        ForEach(filter.visibleAgents(items)) { item in agent(item) }
    }

    @ViewBuilder private func detailButton(_ item: PhoneAgentsTreeRow, match: PhoneAgentDetails.Agent, id: String,
                                           inspect: @escaping @MainActor (PhoneAgentDetails.Agent) -> Void) -> some View {
        let button = PhoneAgentDetailButton(agents: [match], id: id, context: item.chat.title,
                                            title: "Agent details", choose: inspect)
            .accessibilityValue(Text(verbatim: item.spokenLevel))
        if let keyboard {
            button
                .focused(keyboard.focus, equals: match.target)
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                    guard keyboard.focus.wrappedValue == match.target,
                          let move = keyboard.keys.move(from: match.target, key: key.key,
                                                        modifiers: key.modifiers, rtl: layout == .rightToLeft)
                    else { return .ignored }
                    switch move {
                    case let .focus(target): keyboard.focus.wrappedValue = target
                    case .toggle: filter.toggle(item.id, initiallyFolded: item.folded)
                    case .stay: break
                    }
                    return .handled
                }
        } else {
            button
        }
    }

    private func agent(_ item: PhoneAgentsTreeRow) -> some View {
        let row = item.workspace
        let chat = item.chat
        let match = if let keyboard {
            keyboard.keys.agent(item)
        } else {
            details?.agents(row).first(where: { $0.id == item.id })
        }
        let key = row.id + "." + chat.id
        return HStack(alignment: .top, spacing: PhoneTheme.Home.gap) {
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Button {
                    open(row, chat.id)
                } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: chat.title).phoneFont(PhoneTheme.Home.rowSize, .semibold)
                        Text(verbatim: [chat.agent, models[item.id] ?? "", row.workspace.name].filter { !$0.isEmpty }.joined(separator: " · "))
                            .phoneFont(PhoneTheme.Home.detailSize)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Circle().fill(chat.displayState.color).frame(width: PhoneTheme.Drawer.chatDot, height: PhoneTheme.Drawer.chatDot)
                                .accessibilityHidden(true)
                            Text(verbatim: chat.outcomeLine ?? chat.state.spoken)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if match?.turnStarted == nil { Text(chat.age).foregroundStyle(.secondary) }
                        }
                        .phoneFont(PhoneTheme.Home.detailSize)
                        if let start = match?.turnStarted {
                            PhoneAgentElapsed(start: start).phoneFont(PhoneTheme.Home.detailSize).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Opens this agent’s chat")
                .accessibilityIdentifier("agent." + key)
                if let inspect, let match {
                    detailButton(item, match: match, id: "agent." + key, inspect: inspect)
                }
                if let controls, let turn = controls.target(item) {
                    PhoneAgentControl(controls: controls, item: item, turn: turn)
                }
                if let parent = item.parent {
                    Button { open(row, parent.id) } label: {
                        Label("Started by " + parent.title, systemImage: "arrow.turn.down.right")
                            .phoneFont(PhoneTheme.Home.detailSize)
                            .foregroundStyle(.tint)
                            .frame(minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Opens the parent chat")
                    .accessibilityIdentifier("agent.parent." + key)
                }
            }
            if item.childCount > 0 {
                Button { filter.toggle(item.id, initiallyFolded: item.folded) } label: {
                    HStack(spacing: PhoneTheme.Workspaces.machineGap) {
                        Image(systemName: item.folded ? "chevron.right" : "chevron.down")
                        Text(String(item.childCount)).monospacedDigit()
                    }
                    .phoneFont(PhoneTheme.Home.detailSize, .medium)
                    .foregroundStyle(.tint)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel((item.folded ? "Expand " : "Collapse ") + chat.title)
                .accessibilityValue(item.childCount == 1 ? "1 child agent" : "\(item.childCount) child agents")
                .accessibilityIdentifier("agent.fold." + key)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, min(CGFloat(item.depth) * PhoneTheme.Home.gap, PhoneTheme.Metric.tap))
    }

}

extension PhoneHomeValues {
    func parentTitle(of chat: PhoneDrawerChat, in row: PhoneDrawerRow) -> String? {
        let chats = rows.filter {
            $0.recordID == row.recordID && $0.projectID == row.projectID && $0.workspace.id == row.workspace.id
        }.flatMap(\.chats)
        return PhoneAgentsTreeRow.parents(in: chats)[chat.id]?.title
    }
}
