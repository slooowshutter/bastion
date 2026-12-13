import BastionKit
import SwiftUI

enum HomeWorkspaceMode: String, CaseIterable {
    case overview = "Overview"
    case board = "Board"
    case table = "Table"
    case projects = "Projects"
}

private typealias M = HomeOverviewMetrics

extension HomeWorkspace {
    var statusGroup: SidebarGroup { SidebarGroup.of(progress?.stage) }

    var pullLabel: String? {
        guard let progress else { return nil }
        for step in progress.left where step.id == "pr_open" || step.id == "merge" {
            if let link = ChiefLinks.pullRequest(step.url), link.label.hasPrefix("PR #") { return link.label }
        }
        return nil
    }

    @MainActor
    func open(on model: DashboardModel, with work: NeedsYouWork, fromProject: Bool = false) {
        let matches = work.source.hosts().filter { $0.chip.id == hostID }
        guard matches.count == 1, let host = matches.first else { return }
        let state = WorkController.withoutChief(WorkController.active(host.work))
        if fromProject {
            guard !HomeProjectSummary.unavailable(host: hostID, machines: work.source.machines()),
                  state.projects.filter({ $0.projectID == projectID }).count == 1 else { return }
        }
        let spaces = state.workspaces.filter { $0.workspaceID == workspaceID }
        guard spaces.count == 1, let current = spaces.first,
            current.projectID == projectID, NeedsYouWorkState.counts(current)
        else { return }
        model.leaveHome()
        work.openWorkspace(hostID, workspaceID)
    }
}

struct HomeWorkspaceViews: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let presentation: HomeWorkspaceMode
    let width: CGFloat
    @Environment(\.notionTokens) private var tokens

    @State private var hovered: String?

    private static let groups: [SidebarGroup] = [.inProgress, .inReview, .done]

    var body: some View {
        let hosts = work.source.hosts()
        let rows = HomeOverviewData.workspaces(hosts: hosts, agents: model.state.all, ports: { _, _ in [] })
        if presentation == .projects {
            let machines = work.source.machines()
            let owners = HomeOrganization.make(hosts: hosts, machines: machines)
            let projects = HomeProjectSummary.make(hosts: hosts, machines: machines, rows: rows, organizations: owners)
            HomeProjects(model: model, work: work, organizations: owners, projects: projects, width: width, opened: $model.titleProject) { row, current in
                workspaceButton(row, current: current) {
                    VStack(alignment: .leading, spacing: M.lineGap) {
                        HStack(spacing: M.lineGap) {
                            title(row)
                            agent(row)
                        }
                        DashboardFlow(spacing: M.lineGap, lineSpacing: M.sideGap) {
                            if !row.branch.isEmpty {
                                Label(row.branch, systemImage: "arrow.triangle.branch")
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Text(row.statusGroup.title)
                            counts(row)
                        }
                        .font(tokens.ui(M.sideFont))
                        .foregroundStyle(Color(tokens.soft))
                    }
                    .padding(M.cardInsetX)
                    .overlay(RoundedRectangle(cornerRadius: M.cardRadius).strokeBorder(model.look.line))
                }
            }
        } else if rows.isEmpty {
            Text(HomeWorkspaces.empty).foregroundStyle(Color(tokens.soft))
        } else {
            let groups = Dictionary(grouping: rows, by: \.statusGroup)
            ScrollView(.horizontal) {
                if presentation == .board {
                    board(groups)
                } else {
                    table(Self.groups.flatMap { groups[$0] ?? [] })
                }
            }
            .accessibilityIdentifier("home." + presentation.rawValue.lowercased())
        }
    }

    private func tone(_ group: SidebarGroup) -> NotionTone {
        switch group {
        case .inProgress: .blue
        case .inReview: .purple
        case .done: .green
        case .archived: .gray
        }
    }

    private func board(_ groups: [SidebarGroup: [HomeWorkspace]]) -> some View {
        // v12-notion.tsx Board: three columns, each at least 276 points.
        HStack(alignment: .top, spacing: M.rowGap) {
            ForEach(Self.groups, id: \.self) { group in
                let rows = groups[group] ?? []
                VStack(alignment: .leading, spacing: M.lineGap) {
                    HStack(spacing: M.lineGap) {
                        NotionTag(group.title, tone: tone(group))
                        Text(String(rows.count)).monospacedDigit().foregroundStyle(Color(tokens.soft))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(rows) { row in
                        workspaceButton(row) {
                            VStack(alignment: .leading, spacing: M.lineGap) {
                                title(row)
                                let next = HomeOverviewData.next(row)
                                if !next.isEmpty {
                                    Text(next).foregroundStyle(Color(tokens.soft)).lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                DashboardFlow(spacing: M.lineGap, lineSpacing: M.sideGap) {
                                    agent(row)
                                    Text(row.hostName).lineLimit(1)
                                }
                                if row.pullLabel != nil || row.progress?.hasLinesAdded == true || row.progress?.hasLinesRemoved == true {
                                    HStack {
                                        if let pull = row.pullLabel { Label(pull, systemImage: "arrow.triangle.branch") }
                                        Spacer(minLength: 0)
                                        counts(row)
                                    }
                                    .font(tokens.ui(M.sideFont))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M.rowGap)
                            .overlay(RoundedRectangle(cornerRadius: M.cardRadius).strokeBorder(model.look.line))
                        }
                    }
                }
                .frame(width: max(276, (width - 2 * M.rowGap) / CGFloat(Self.groups.count)), alignment: .leading)
            }
        }
        .padding(.bottom, M.rowGap)
    }

    private func table(_ rows: [HomeWorkspace]) -> some View {
        // Column widths and distribution from Table in v12-notion.tsx.
        let width = max(width, 940)
        let flexible = width - 118 - 132 - 112 - 76
        let name = flexible * 1.6 / (1.6 + 1.2)
        let columns = [name, 118, 132, 112, flexible - name, 76]
        let headers = ["Name", "Status", "Agent", "Runs on", "Branch", "Edited"]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(headers.indices, id: \.self) { i in
                    Text(headers[i]).frame(width: columns[i], alignment: .leading)
                }
            }
            .foregroundStyle(Color(tokens.soft))
            .frame(height: 36)
            .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                workspaceButton(row) {
                    HStack(spacing: 0) {
                        HStack(spacing: M.lineGap) {
                            title(row)
                            counts(row)
                        }
                        .padding(.trailing, M.rowGap)
                        .frame(width: name, alignment: .leading)
                        NotionTag(row.statusGroup.title, tone: tone(row.statusGroup)).frame(width: columns[1], alignment: .leading)
                        agent(row).frame(width: columns[2], alignment: .leading)
                        Text(row.hostName).padding(.trailing, M.lineGap).frame(width: columns[3], alignment: .leading)
                        Text(row.branch).monospaced().truncationMode(.middle).padding(.trailing, M.lineGap)
                            .frame(width: columns[4], alignment: .leading)
                        Text(ago(row)).frame(width: columns[5], alignment: .leading)
                    }
                    .lineLimit(1)
                    .frame(height: 38)
                    .overlay(alignment: .top) { Divider() }
                }
            }
        }
        .padding(.bottom, M.rowGap)
    }

    private func ago(_ row: HomeWorkspace) -> String {
        HomeOverviewData.ago(row.touchedMs, nowMs: model.nowMs, timeZone: model.timeZone)
    }

    private func title(_ row: HomeWorkspace) -> some View {
        HStack(spacing: M.lineGap) {
            HomeProjectIcon(projectID: row.projectID.isEmpty ? nil : row.projectID, state: row.mark)
                .id(row.projectID)
                .frame(width: M.workspaceIcon, height: M.workspaceIcon)
            Text(row.name).font(tokens.ui(M.nameFont, .medium)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func agent(_ row: HomeWorkspace) -> some View {
        let status = DashboardAgent.Status(row.mark)
        let tone: NotionTone = switch status {
        case .running: .blue
        case .needsYou: .orange
        case .idle: .gray
        case .done: .green
        case .failed: .red
        }
        return NotionStatus(status.word, tone: tone)
    }

    @ViewBuilder private func counts(_ row: HomeWorkspace) -> some View {
        if let progress = row.progress, progress.hasLinesAdded || progress.hasLinesRemoved {
            HStack(spacing: M.sideGap) {
                if progress.hasLinesAdded {
                    Text(DiffCount.addedText(UInt64(progress.linesAdded))).foregroundStyle(Color(Theme.Color.add))
                }
                if progress.hasLinesRemoved {
                    Text("−" + DiffCount.compact(UInt64(progress.linesRemoved))).foregroundStyle(Color(Theme.Color.del))
                }
            }
            .fixedSize()
            .font(tokens.ui(M.sideFont)).monospacedDigit()
        }
    }

    private func workspaceButton<Content: View>(_ row: HomeWorkspace, current: @escaping @MainActor () -> Bool = { true },
                                                 @ViewBuilder label: () -> Content) -> some View {
        var parts = [row.project, row.name, row.hostName, row.statusGroup.title, DashboardAgent.Status(row.mark).word,
                     row.branch, ago(row)]
        if presentation == .board {
            parts += [HomeOverviewData.next(row), row.pullLabel ?? ""]
        }
        if let progress = row.progress {
            if progress.hasLinesAdded { parts.append("\(progress.linesAdded) lines added") }
            if progress.hasLinesRemoved { parts.append("\(progress.linesRemoved) lines removed") }
        }
        let detail = parts.filter { !$0.isEmpty }.joined(separator: ", ")
        return Button {
            guard current() else { return }
            row.open(on: model, with: work, fromProject: presentation == .projects)
        } label: {
            label().contentShape(Rectangle())
        }
        .font(tokens.ui(M.nameFont))
        .foregroundStyle(Color(tokens.text))
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(hovered == row.id ? tokens.tintShade : Color.clear))
        .onHover { inside in
            if inside { hovered = row.id }
            else if hovered == row.id { hovered = nil }
        }
        .help(detail)
        .accessibilityLabel(detail)
        .accessibilityIdentifier("home." + presentation.rawValue.lowercased() + "." + row.id)
    }
}
