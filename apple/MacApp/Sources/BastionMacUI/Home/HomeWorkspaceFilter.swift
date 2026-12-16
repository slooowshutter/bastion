import BastionKit
import SwiftUI

struct HomeWorkspaceFilter: Hashable {
    enum Group: String, CaseIterable {
        case stage = "Stage"
        case project = "Project"
        case machine = "Machine"
        case agent = "Agent"
    }

    enum When: String, CaseIterable {
        case today = "Today"
        case week = "This week"
        case lastWeek = "Last week"
        case month = "This month"

        func range(nowMs: UInt64, timeZone: TimeZone) -> DateInterval? {
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = timeZone
            let now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
            switch self {
            case .today: return calendar.dateInterval(of: .day, for: now)
            case .month: return calendar.dateInterval(of: .month, for: now)
            case .week: return calendar.dateInterval(of: .weekOfYear, for: now)
            case .lastWeek:
                guard let last = calendar.date(byAdding: .weekOfYear, value: -1, to: now) else { return nil }
                return calendar.dateInterval(of: .weekOfYear, for: last)
            }
        }
    }

    var group = Group.stage
    var stage: SidebarGroup?
    var machine: String?
    var project: AgentsProject.ID?
    var when: When?
    var query = ""

    mutating func clear() {
        self = Self(group: group)
    }

    func apply(_ rows: [HomeWorkspace], nowMs: UInt64, timeZone: TimeZone, verifiedStages: Bool = false) -> [HomeWorkspace] {
        let dates = when?.range(nowMs: nowMs, timeZone: timeZone)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return rows.filter { row in
            let missing = verifiedStages && row.reportedStage == nil
            guard stage == nil || (!missing && row.statusGroup == stage),
                  machine == nil || row.hostID == machine,
                  project == nil || row.projectKey == project else { return false }
            if when != nil {
                guard let dates, let ms = row.createdMs, ms <= nowMs else { return false }
                let date = Date(timeIntervalSince1970: Double(ms) / 1000)
                guard dates.start <= date && date < dates.end else { return false }
            }
            guard !words.isEmpty else { return true }
            let terms = [row.project, row.name, row.hostName, row.branch, row.pullLabel ?? "",
                         missing ? row.reportedStageTitle : row.statusGroup.title, row.mark.label]
            return words.allSatisfy { word in terms.contains { $0.localizedStandardContains(word) } }
        }
    }
}

extension HomeWorkspace {
    var projectKey: AgentsProject.ID { .init(hostID: hostID, projectID: projectID) }
}

/// Each option is scoped to its machine. If it disappears we keep the filter
/// and show no matches until the owner clears it.
struct HomeWorkspaceLayout {
    enum Key: Hashable {
        case stage(SidebarGroup), machine(String), project(AgentsProject.ID), agent(AgentDot)
    }

    struct Column: Identifiable {
        let id: Key
        let title: String
        let rows: [HomeWorkspace]
    }

    static let stages: [SidebarGroup] = [.inProgress, .inReview, .done]
    let projects: [AgentsProject]
    let machines: [AgentsProject]
    let eligible: [HomeWorkspace]
    let rows: [HomeWorkspace]
    let columns: [Column]

    @MainActor init(hosts: [WorkHost], workspaces: [HomeWorkspace], filter: HomeWorkspaceFilter,
                    nowMs: UInt64, timeZone: TimeZone, verifiedStages: Bool = false) {
        let known = AgentsProject.ordered(hosts)
        let allowed = Set(known.map(\.id))
        let identities = Dictionary(grouping: workspaces, by: \.id)
        var unique = Set<String>()
        for host in hosts {
            let groups = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for (id, entries) in groups where entries.count == 1 && !id.isEmpty {
                unique.insert(NeedsYouStageRow.key(host.chip.id, id))
            }
        }
        let visible = workspaces.filter {
            allowed.contains($0.projectKey) && identities[$0.id]?.count == 1 && unique.contains($0.id)
        }
        let used = Set(visible.map(\.projectKey))
        let projects = known.filter { used.contains($0.id) }
        var seen = Set<String>()
        let machines = projects.filter { seen.insert($0.id.hostID).inserted }
        let rows = filter.apply(visible, nowMs: nowMs, timeZone: timeZone, verifiedStages: verifiedStages)
        self.projects = projects
        self.machines = machines
        self.eligible = visible
        self.rows = rows
        switch filter.group {
        case .stage:
            let groups = Dictionary(grouping: rows, by: \.statusGroup)
            columns = Self.stages.map { Column(id: .stage($0), title: $0.title, rows: groups[$0] ?? []) }
        case .agent:
            let groups = Dictionary(grouping: rows, by: \.mark)
            // Match the priority of AgentDot.of(workspace:) and the Agent cell's wording.
            let order: [AgentDot] = [.needsYou, .working, .error, .unread, .idle]
            columns = order.compactMap { mark in
                groups[mark].map { Column(id: .agent(mark), title: DashboardAgent.Status(mark).word, rows: $0) }
            }
        case .machine:
            let groups = Dictionary(grouping: rows, by: \.hostID)
            columns = machines.compactMap { project in
                let id = project.id.hostID
                guard let group = groups[id] else { return nil }
                return Column(id: .machine(id), title: project.machine, rows: group)
            }
        case .project:
            let groups = Dictionary(grouping: rows, by: \.projectKey)
            columns = projects.compactMap { project in
                guard let group = groups[project.id] else { return nil }
                return Column(id: .project(project.id), title: project.title, rows: group)
            }
        }
    }
}

private typealias M = HomeOverviewMetrics

struct HomeWorkspaceFilters: View {
    @Binding var filter: HomeWorkspaceFilter
    let layout: HomeWorkspaceLayout
    let grouping: Bool
    var showsCount = true
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: M.lineGap) {
            HStack(spacing: M.lineGap) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color(tokens.soft)).accessibilityHidden(true)
                TextField("Search workspaces", text: $filter.query)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("home.filter.search")
                if !filter.query.isEmpty {
                    Button { filter.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
                if showsCount {
                    Text("\(layout.rows.count) of \(layout.eligible.count)")
                        .foregroundStyle(Color(tokens.soft)).monospacedDigit().fixedSize()
                        .accessibilityLabel("\(layout.rows.count) of \(layout.eligible.count) workspaces")
                }
            }
            .padding(M.quietInsetX)
            .overlay(RoundedRectangle(cornerRadius: M.quietRadius).strokeBorder(Color(tokens.soft)))
            DashboardFlow(spacing: M.wrapGap, lineSpacing: M.lineGap) {
                if grouping {
                    Menu("Group by \(filter.group.rawValue.lowercased())") {
                        Picker("Group", selection: $filter.group) {
                            ForEach(HomeWorkspaceFilter.Group.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                    }
                    .fixedSize()
                    .accessibilityIdentifier("home.filter.group")
                }
                Menu("Stage") {
                    ForEach(HomeWorkspaceLayout.stages, id: \.self) { stage in
                        Button(stage.title) { filter.stage = stage }
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("home.filter.stage")
                Menu("Machine") {
                    ForEach(layout.machines) { host in
                        Button(host.machine) { filter.machine = host.id.hostID }
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("home.filter.machine")
                Menu("Project") {
                    ForEach(layout.projects) { project in
                        Button(project.title) { filter.project = project.id }
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("home.filter.project")
                Menu("When") {
                    Section("Created") {
                        ForEach(HomeWorkspaceFilter.When.allCases, id: \.self) { when in
                            Button(when.rawValue) { filter.when = when }
                        }
                    }
                }
                .fixedSize().help("When the workspace was created")
                .accessibilityIdentifier("home.filter.when")
                if let stage = filter.stage {
                    chip(stage.title, id: "stage") { filter.stage = nil }
                }
                if let id = filter.machine {
                    chip(layout.machines.first { $0.id.hostID == id }?.machine ?? "Unavailable machine", id: "machine") {
                        filter.machine = nil
                    }
                }
                if let id = filter.project {
                    chip(layout.projects.first { $0.id == id }?.title ?? "Unavailable project", id: "project") {
                        filter.project = nil
                    }
                }
                if let when = filter.when {
                    chip("Created \(when.rawValue.lowercased())", id: "when") { filter.when = nil }
                }
            }
            .menuStyle(.borderlessButton)
        }
        .font(tokens.ui(M.quietFont))
        .padding(.bottom, M.rowGap)
    }

    private func chip(_ text: String, id: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: M.sideGap) {
                Text(text).lineLimit(1).truncationMode(.middle)
                Image(systemName: "xmark")
            }
            .padding(.horizontal, M.quietInsetX)
            .padding(.vertical, M.quietInsetY)
            .background(tokens.tintShade, in: RoundedRectangle(cornerRadius: M.quietRadius))
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel("Remove filter \(text)")
        .accessibilityIdentifier("home.clear." + id)
    }
}
