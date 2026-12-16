import BastionKit
import SwiftUI

struct HomeProjectSummary: Identifiable {
    let project: AgentsProject
    let organization: String
    let organizationID: String
    let organizationKey: HomeOrganization.ID?
    let ambiguous: Bool
    let kind: String
    let projectKind: BNProjectKind
    let createdMs: UInt64
    let origin: Data
    let repository: String?
    let unavailable: Bool
    let rows: [HomeWorkspace]

    var id: AgentsProject.ID { project.id }

    @MainActor static func make(hosts: [WorkHost], machines: [NeedsYouMachine], rows: [HomeWorkspace],
                                organizations: [HomeOrganization]? = nil) -> [Self] {
        let labels = AgentsProject.byID(hosts)
        let owners = organizations ?? HomeOrganization.make(hosts: hosts, machines: machines)
        let byKey = Dictionary(owners.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hostIDs = Dictionary(grouping: hosts, by: \.chip.id)
        let grouped = Dictionary(grouping: rows) { AgentsProject.ID(hostID: $0.hostID, projectID: $0.projectID) }
        var result: [Self] = []
        var seen = Set<AgentsProject.ID>()
        var listed = Set<String>()
        for host in hosts where !host.chip.id.isEmpty {
            let work = WorkController.withoutChief(host.work)
            let projectIDs = Dictionary(grouping: work.projects, by: \.projectID)
            let workspaceIDs = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let away = unavailable(host: host.chip.id, machines: machines)
            for record in work.projects {
                let key = AgentsProject.ID(hostID: host.chip.id, projectID: record.projectID)
                guard let project = labels[key], seen.insert(key).inserted else { continue }
                let ambiguous = hostIDs[key.hostID]?.count != 1 || projectIDs[key.projectID]?.count != 1
                let owner = ambiguous ? nil : byKey[.init(hostID: key.hostID, organizationID: record.organizationID)]
                let kind = switch record.kind {
                case .folder: "Folder"
                case .git: "Git repository"
                default: "Project"
                }
                let repository = record.kind == .git && !ambiguous ? GitHubOrigin.repository(record.originURL) : nil
                let workspaces = (grouped[key] ?? []).filter { row in
                    guard !row.workspaceID.isEmpty, let matches = workspaceIDs[row.workspaceID], matches.count == 1,
                          let current = matches.first, current.projectID == record.projectID,
                          current.workspaceID != work.chief.home?.workspaceID, NeedsYouWorkState.counts(current) else { return false }
                    return listed.insert(row.id).inserted
                }
                result.append(Self(project: project, organization: owner?.name ?? "", organizationID: record.organizationID,
                                   organizationKey: owner?.id, ambiguous: ambiguous, kind: kind, projectKind: record.kind,
                                   createdMs: record.createdMs, origin: Data(record.originURL.utf8),
                                   repository: repository, unavailable: away || ambiguous,
                                   rows: ambiguous ? [] : workspaces))
            }
        }
        return result
    }

    @MainActor func current(in work: NeedsYouWork) -> Bool {
        guard !unavailable else { return false }
        let items = Self.make(hosts: work.source.hosts(), machines: work.source.machines(), rows: [])
        guard let fresh = items.first(where: { $0.id == id }), !fresh.unavailable else { return false }
        return fresh.project == project && fresh.projectKind == projectKind && fresh.organizationID == organizationID
            && fresh.organizationKey == organizationKey && fresh.organization == organization && fresh.repository == repository
    }

    static func unavailable(host: String, machines: [NeedsYouMachine]) -> Bool {
        machines.contains { $0.id == host && ($0.needsUpdate || !$0.reason.isEmpty) }
    }
}

private typealias M = HomeOverviewMetrics

struct HomeProjects<Row: View>: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let organizations: [HomeOrganization]
    let projects: [HomeProjectSummary]
    let width: CGFloat
    @Binding var opened: AgentsProject.ID?
    @ViewBuilder let workspace: (HomeWorkspace, @escaping @MainActor () -> Bool) -> Row
    @State private var selected: AgentsProject.ID?
    @State private var organization: HomeOrganization.ID?
    @State private var titleWhenPicked: AgentsProject.ID?
    @Environment(\.notionTokens) private var tokens

    // A title-bar request takes precedence over a previous local filter.
    // Keeping the request also lets an empty organization stay open in Home.
    private var focus: HomeOrganization.ID? {
        guard model.showsProjectOrganizations else { return nil }
        if opened == titleWhenPicked { return organization }
        return projects.first { $0.id == opened }?.organizationKey
    }

    private func pick(_ id: HomeOrganization.ID?) {
        let choices = projects.filter { id == nil || $0.organizationKey == id }
        let target = choices.first { $0.id == (opened ?? selected) } ?? choices.first
        organization = id
        if opened != nil, let target { opened = target.id } else { selected = target?.id }
        titleWhenPicked = opened
    }

    private func currentProject(in items: [HomeProjectSummary]) -> AgentsProject.ID? {
        if let requested = opened ?? selected { return requested }
        if focus == nil, let preferred = WorkspaceMachineDefault.preferred(in: items, model: model) { return preferred }
        return items.first?.id
    }

    private func stillSelected(_ item: HomeProjectSummary) -> Bool {
        guard currentProject(in: projects) == item.id, focus == nil || focus == item.organizationKey else { return false }
        return item.current(in: work)
    }

    var body: some View {
        let notion = model.layout() == .notion
        let showOwners = model.showsProjectOrganizations && (!organizations.isEmpty || focus != nil || (notion && model.owner?.work != nil))
        if !projects.isEmpty || showOwners {
            let scope = focus
            let items = projects.filter { scope == nil || $0.organizationKey == scope }
            let requested = currentProject(in: items)
            let current = items.first { $0.id == requested }
            let wide = width >= M.wideFrom
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: M.columnGap))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: M.groupGap))
            layout {
                if showOwners {
                    VStack(alignment: .leading, spacing: M.rowGap) {
                        let keys = DashboardPageKeys(model)
                        HomeOrganizationChoices(organizations: organizations, projects: projects, picked: scope, wide: wide) { id in
                            guard notion || keys.canPress else { return }
                            pick(id)
                        }
                        if notion, let controller = model.owner?.work {
                            HomeOrganizationCreate(controller: controller, model: model, organizations: organizations, select: { pick($0) })
                                .id(current?.id)
                                .id(scope)
                        }
                    }
                    .frame(width: wide ? M.wordsMin : nil, alignment: .leading)
                }
                if let scope {
                    if let owner = organizations.first(where: { $0.id == scope }) {
                        let hasGit = items.contains { $0.projectKind == .git }
                        HomeRepositories(model: model, owner: owner, items: items, current: current, wide: wide, hasGit: hasGit,
                                         selected: { focus == scope }, choose: { choose($0) }) {
                            details($0, showAdd: hasGit)
                        }
                    } else {
                        Text("This organization is no longer available.").foregroundStyle(Color(tokens.soft))
                    }
                } else {
                    if wide {
                        VStack(alignment: .leading, spacing: M.sideGap) { choices(items, current, wide: true) }
                            .frame(width: M.wordsMin)
                    } else {
                        ScrollViewReader { reader in
                            ScrollView(.horizontal) {
                                HStack(spacing: M.sideGap) { choices(items, current, wide: false) }
                            }
                            .onChange(of: current?.id, initial: true) { _, id in
                                if let id { reader.scrollTo(id, anchor: .center) }
                            }
                        }
                    }
                    if let current {
                        details(current)
                    } else if items.isEmpty {
                        Text("No projects yet").foregroundStyle(Color(tokens.soft))
                    } else {
                        Text("This project is no longer available.").foregroundStyle(Color(tokens.soft))
                    }
                }
            }
            .onAppear {
                if notion, opened == nil, selected == nil { selected = current?.id }
            }
            .onChange(of: projects.map(\.id)) { _, ids in
                if !notion, let selected, !ids.contains(selected) { self.selected = nil }
            }
            // Give the group its own identifier without replacing the controls inside it.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.projects")
        } else {
            Text("No projects yet").foregroundStyle(Color(tokens.soft))
        }
    }

    private func choose(_ item: HomeProjectSummary) {
        guard projects.contains(where: { $0.id == item.id }), focus == nil || focus == item.organizationKey else { return }
        organization = focus
        if opened != nil { opened = item.id } else { selected = item.id }
        titleWhenPicked = opened
    }

    private func choices(_ items: [HomeProjectSummary], _ current: HomeProjectSummary?, wide: Bool) -> some View {
        ForEach(items) { item in
            let active = item.id == current?.id
            Button {
                choose(item)
            } label: {
                HStack(spacing: M.lineGap) {
                    item.project.mark
                    VStack(alignment: .leading, spacing: M.sideGap) {
                        Text(verbatim: item.project.name).font(tokens.ui(M.nameFont, .medium))
                        Text(verbatim: item.project.machine).font(tokens.ui(M.hostFont)).foregroundStyle(Color(tokens.soft))
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    if wide { Spacer(minLength: 0) }
                    Text("\(item.rows.count)").monospacedDigit().foregroundStyle(Color(tokens.soft))
                }
                .foregroundStyle(Color(tokens.text))
                .padding(.horizontal, M.cardInsetX)
                .padding(.vertical, M.lineGap)
                .background(active ? tokens.tintShade : Color.clear, in: RoundedRectangle(cornerRadius: M.cardRadius))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.project.title)
            .accessibilityLabel(item.project.title)
            .accessibilityValue("\(item.rows.count) workspaces")
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private func details(_ item: HomeProjectSummary, showAdd: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: M.rowGap) {
            HStack(spacing: M.lineGap) {
                item.project.mark
                Text(verbatim: item.project.name).font(tokens.ui(NotionMetrics.lineFont, .semibold))
            }
            .accessibilityAddTraits(.isHeader)
            let summary = [item.organization, item.kind, item.project.machine, item.activeCount]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            Text(verbatim: summary).foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
            if let account = item.firstClaude(in: model, work: work) {
                Text(verbatim: "First choice for new Claude chats · \(account)")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: "First choice for new Claude chats in \(item.organization) on \(item.project.machine) is \(account)"))
                    .accessibilityIdentifier("home.project.firstClaude")
            }
            if item.ambiguous {
                Text("The Mac or project could not be identified.").foregroundStyle(Color(tokens.soft))
            } else if item.unavailable {
                NotionStatus("Not connected · Last known workspaces", tone: .orange)
            }
            if let controller = model.owner?.work {
                HomeProjectActions(controller: controller, model: model, item: item, showAdd: showAdd) {
                    stillSelected(item)
                }
                .id(item.id)
                if !item.unavailable, !item.ambiguous, item.projectKind == .git {
                    VStack(alignment: .leading, spacing: M.rowGap) {
                        HomeProjectMerges(controller: controller, model: model, item: item) { stillSelected(item) }
                        HomeBranchLines(controller: controller, model: model, item: item) { stillSelected(item) }
                    }
                    .id(item.id)
                }
            }
            if model.offersProjectTools, !item.unavailable, !item.ambiguous,
               let source = DashboardToolsSource.of(model), source.hub != nil {
                HomeProjectTools(model: model, source: source, item: item) { stillSelected(item) }
                    .id(item.id)
            }
            Divider()
            if item.rows.isEmpty && !item.ambiguous {
                Text("No active workspaces in this project").foregroundStyle(Color(tokens.soft))
            }
            ForEach(item.rows) { row in
                workspace(row, { stillSelected(item) }).disabled(item.unavailable)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(tokens.ui(M.nameFont))
        .foregroundStyle(Color(tokens.text))
    }
}
