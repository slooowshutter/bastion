import BastionKit
import SwiftUI

struct HomeProjectSummary: Identifiable {
    let project: AgentsProject
    let organization: String
    let kind: String
    let projectKind: BNProjectKind
    let unavailable: Bool
    let rows: [HomeWorkspace]

    var id: AgentsProject.ID { project.id }

    @MainActor static func make(hosts: [WorkHost], machines: [NeedsYouMachine], rows: [HomeWorkspace]) -> [Self] {
        let labels = AgentsProject.byID(hosts)
        let grouped = Dictionary(grouping: rows) { AgentsProject.ID(hostID: $0.hostID, projectID: $0.projectID) }
        var result: [Self] = []
        var seen = Set<AgentsProject.ID>()
        var listed = Set<String>()
        for host in hosts where !host.chip.id.isEmpty {
            let work = WorkController.withoutChief(host.work)
            let away = unavailable(host: host.chip.id, machines: machines)
            for record in work.projects {
                let key = AgentsProject.ID(hostID: host.chip.id, projectID: record.projectID)
                guard let project = labels[key], seen.insert(key).inserted else { continue }
                let organization = work.organizations.first { $0.organizationID == record.organizationID }?.name ?? ""
                let kind = switch record.kind {
                case .folder: "Folder"
                case .git: "Git repository"
                default: "Project"
                }
                let workspaces = (grouped[key] ?? []).filter { !$0.workspaceID.isEmpty && listed.insert($0.id).inserted }
                result.append(Self(project: project, organization: organization, kind: kind, projectKind: record.kind,
                                   unavailable: away, rows: workspaces))
            }
        }
        return result
    }

    static func unavailable(host: String, machines: [NeedsYouMachine]) -> Bool {
        machines.contains { $0.id == host && ($0.needsUpdate || !$0.reason.isEmpty) }
    }
}

private typealias M = HomeOverviewMetrics

struct HomeProjects<Row: View>: View {
    @ObservedObject var model: DashboardModel
    let projects: [HomeProjectSummary]
    let width: CGFloat
    @Binding var opened: AgentsProject.ID?
    @ViewBuilder let workspace: (HomeWorkspace) -> Row
    @State private var selected: AgentsProject.ID?
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        if !projects.isEmpty {
            let requested = opened ?? selected
            let current = requested == nil ? projects.first : projects.first { $0.id == requested }
            let wide = width >= M.wideFrom
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: M.columnGap))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: M.groupGap))
            layout {
                if wide {
                    VStack(alignment: .leading, spacing: M.sideGap) { choices(current, wide: true) }
                        .frame(width: M.wordsMin)
                } else {
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            HStack(spacing: M.sideGap) { choices(current, wide: false) }
                        }
                        .onAppear { if let requested { reader.scrollTo(requested, anchor: .center) } }
                    }
                }
                if let current {
                    details(current)
                } else {
                    Text("This project is no longer available.").foregroundStyle(Color(tokens.soft))
                }
            }
            .onChange(of: projects.map(\.id)) { _, ids in
                if let selected, !ids.contains(selected) { self.selected = nil }
            }
            .accessibilityIdentifier("home.projects")
        } else {
            Text("No projects yet").foregroundStyle(Color(tokens.soft))
        }
    }

    private func choices(_ current: HomeProjectSummary?, wide: Bool) -> some View {
        ForEach(projects) { item in
            let active = item.id == current?.id
            Button {
                if opened != nil { opened = item.id } else { selected = item.id }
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

    private func details(_ item: HomeProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: M.rowGap) {
            HStack(spacing: M.lineGap) {
                item.project.mark
                Text(verbatim: item.project.name).font(tokens.ui(NotionMetrics.lineFont, .semibold))
            }
            .accessibilityAddTraits(.isHeader)
            let summary = [item.organization, item.kind, item.project.machine].filter { !$0.isEmpty }.joined(separator: " · ")
            Text(verbatim: summary).foregroundStyle(Color(tokens.soft))
            if item.unavailable {
                NotionStatus("Not connected · Last known workspaces", tone: .orange)
            }
            if let controller = model.owner?.work {
                HomeProjectActions(controller: controller, model: model, item: item) {
                    (opened ?? selected ?? projects.first?.id) == item.id
                }
                .id(item.id)
            }
            Divider()
            if item.rows.isEmpty {
                Text("No active workspaces in this project").foregroundStyle(Color(tokens.soft))
            }
            ForEach(item.rows) { row in
                workspace(row).disabled(item.unavailable)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(tokens.ui(M.nameFont))
        .foregroundStyle(Color(tokens.text))
    }
}
