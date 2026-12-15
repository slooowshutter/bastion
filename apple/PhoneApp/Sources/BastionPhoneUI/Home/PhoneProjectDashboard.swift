import BastionKit
import SwiftUI

/// The Projects browser coalesces chat rows. A Dashboard number must still
/// reject a workspace that was ambiguous before that coalescing.
struct PhoneProjectDashboard {
    enum Drill: Equatable {
        case view(PhoneProjectLayout)
        case stage(BNWorkspaceStage)

        var layout: PhoneProjectLayout {
            if case .view(let layout) = self { return layout }
            return .list
        }

        var isStage: Bool {
            if case .stage = self { return true }
            return false
        }
    }

    private let groups: [PhoneAgentsFilter.Group]
    let partial: Bool
    let rows: [PhoneDrawerRow]
    let stages: [BNWorkspaceStage]
    private let counts: [BNWorkspaceStage: Int]

    init(home: PhoneHomeValues, matches: [PhoneAgentsFilter.Group], owner: PhoneHomeOrganizations.ID?) {
        let machines = Dictionary(grouping: home.machines, by: \.id)
        let projects = Dictionary(grouping: home.projects, by: \.id)
        let raw = Dictionary(grouping: home.rows, by: \.id)
        let current = home.currentRecordIDs
        var missing = owner.map { id in !home.organizations.choices.contains { $0.id == id && $0.online } }
            ?? (home.machines.isEmpty || current.count != home.machines.count)
        var verified: [PhoneAgentsFilter.Group] = []
        for group in matches {
            let project = group.project
            guard !project.recordID.isEmpty, !project.projectID.isEmpty, current.contains(project.recordID),
                  let sources = machines[project.recordID], sources.count == 1, let mac = sources.first,
                  mac.id.utf8.elementsEqual(project.recordID.utf8), mac.machine == project.machine,
                  projects[project.id] == [project], let detail = home.organizations[project], detail.online,
                  owner == nil || owner == detail.owner else {
                missing = true
                continue
            }
            let active = group.rows.filter { row in
                row.fromSyncedHost && !row.workspace.id.isEmpty && row.workspace.machine == mac.machine
                    && row.recordID.utf8.elementsEqual(mac.id.utf8)
                    && row.projectID.utf8.elementsEqual(project.projectID.utf8) && raw[row.id]?.count == 1
            }
            if active.count != group.rows.count { missing = true }
            if !active.isEmpty || group.rows.isEmpty {
                verified.append(.init(project: project, rows: active))
            }
        }
        groups = verified
        partial = missing
        rows = verified.flatMap(\.rows)
        let byStage = Dictionary(grouping: rows.compactMap(\.stage), by: { $0 }).mapValues(\.count)
        counts = byStage
        stages = BNWorkspaceStage.allCases.filter { PhoneStageChip.word($0) != nil && byStage[$0] != nil }
    }

    func count(_ stage: BNWorkspaceStage) -> Int? {
        stages.contains(stage) ? counts[stage] : nil
    }

    func groups(for drill: Drill?) -> [PhoneAgentsFilter.Group] {
        guard case .stage(let stage) = drill else { return groups }
        guard count(stage) != nil else { return [] }
        return groups.compactMap { group in
            let rows = group.rows.filter { $0.stage == stage }
            return rows.isEmpty ? nil : .init(project: group.project, rows: rows, unfilteredCount: group.rows.count)
        }
    }
}

private typealias H = PhoneTheme.Home

struct PhoneProjectDashboardTiles: View {
    let data: PhoneProjectDashboard
    @Binding var drill: PhoneProjectDashboard.Drill?
    let now: Date
    var searchingProjects = false
    @Environment(\.timeZone) private var zone
    @ScaledMetric(relativeTo: .body) private var column = H.continueWidth

    var body: some View {
        if let drill {
            Button { self.drill = nil } label: {
                Label("Back to Dashboard", systemImage: "chevron.left")
                    .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .accessibilityIdentifier("projects.dashboard.back")
            if case .stage(let stage) = drill, let title = PhoneStageChip.word(stage) {
                Label(title, systemImage: PhoneStageChip.symbol(stage)).font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
        } else if !data.rows.isEmpty || !data.partial {
            ScrollView(.horizontal) {
                HStack(spacing: H.gap) {
                    number(data.partial ? "Available workspaces" : "Workspaces", data.rows.count, stage: nil)
                    ForEach(data.stages, id: \.self) { stage in
                        if let count = data.count(stage), let title = PhoneStageChip.word(stage) {
                            number(title, count, stage: stage)
                        }
                    }
                }
            }
        }
        if data.partial {
            Text("Some workspace information is unavailable. Only current, verified workspaces are shown.")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("projects.dashboard.partial")
        }
        if data.groups(for: drill).allSatisfy({ $0.rows.isEmpty }) {
            Text(data.partial ? "No verified workspaces to show." : "No workspaces match this selection.")
                .foregroundStyle(.secondary).accessibilityIdentifier("projects.dashboard.empty")
        } else if drill == nil && !searchingProjects {
            previews
        }
    }

    private func number(_ title: String, _ count: Int, stage: BNWorkspaceStage?) -> some View {
        Button {
            drill = stage.map(PhoneProjectDashboard.Drill.stage) ?? .view(.list)
        } label: {
            VStack(alignment: .leading) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(String(count)).font(.title.bold()).monospacedDigit()
                    .foregroundStyle(stage.map(PhoneStageChip.color) ?? .primary)
            }
            .padding(H.gap)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: H.cardRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(String(count))
        .accessibilityHint("Show matching workspaces")
        .accessibilityIdentifier("projects.dashboard.count." + (stage.map { String($0.rawValue) } ?? "all"))
    }

    @ViewBuilder private var previews: some View {
        let dates = WorkspaceDates(timeZone: zone, nowMs: UInt64(now.timeIntervalSince1970 * 1000), rows: data.rows)
        let created = data.rows.compactMap { dates.reported($0.createdMs) }
        let latest = dates.spans.map(\.end).max()
        let stamp = Date.FormatStyle(timeZone: zone).day().month(.abbreviated).year()
        let branches = data.rows.filter { !$0.workspace.branch.isEmpty }.count
        let projects = data.groups(for: nil).filter { !$0.rows.isEmpty }.count
        let gallery = tile(.gallery, projects == 1 ? "1 project" : "\(projects) projects")
        let table = tile(.table, branches == 1 ? "1 workspace with a branch" : "\(branches) workspaces with branches")
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: H.gap) {
                gallery.frame(minWidth: column)
                table.frame(minWidth: column)
            }
            VStack(alignment: .leading, spacing: H.gap) { gallery; table }
        }
        let stages = PhoneProjectLayout.columns(data.rows).map { "\($0.stage) · \($0.rows.count)" }
        tile(.board, stages.joined(separator: "   "))
        tile(.calendar, created.max().map { "Newest workspace created \($0.formatted(stamp))" } ?? "Creation dates unavailable")
        tile(.timeline, latest.map { "Last reported chat activity \($0.formatted(stamp))" } ?? "Activity dates unavailable")
        tile(.list, "Workspaces by project and Mac")
    }

    private func tile(_ layout: PhoneProjectLayout, _ summary: String) -> some View {
        Button { drill = .view(layout) } label: {
            VStack(alignment: .leading) {
                HStack {
                    Label(layout.rawValue, systemImage: layout.symbol).font(.headline)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                Text(verbatim: summary).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(H.gap)
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: H.cardRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(layout.rawValue))
        .accessibilityValue(Text(verbatim: summary))
        .accessibilityHint("Open full view")
        .accessibilityIdentifier("projects.dashboard." + layout.rawValue.lowercased())
    }
}
