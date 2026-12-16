import BastionKit
import SwiftUI

enum HomeWorkspaceMode: String, CaseIterable {
    case overview = "Overview"
    case board = "Board"
    case table = "Table"
    case list = "List"
    case gallery = "Gallery"
    case calendar = "Calendar"
    case timeline = "Timeline"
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

struct HomeWorkspaceTableFacts {
    let review: String?
    let created: String?
    let edited: String?

    // Read each machine once. A workspace ID can also occur on another host.
    @MainActor static func read(_ rows: [HomeWorkspace], hosts: [WorkHost], model: DashboardModel,
                                work: NeedsYouWork) -> [String: Self] {
        let now = model.nowMs
        let dates = HomeWorkspaceDates(timeZone: model.timeZone, nowMs: now, rows: rows)
        let machines = work.source.machines()
        let app = model.isFixture ? nil : model.registeredApp()
        if !model.isFixture {
            guard let app, work.source.testApp?() === app, model.owner?.work === app.work else { return [:] }
        }
        let byHost = Dictionary(grouping: rows, by: \.hostID)
        var result = [String: Self]()
        for (id, matches) in Dictionary(grouping: hosts, by: \.chip.id) {
            guard matches.count == 1, let host = matches.first, let visible = byHost[id],
                  !HomeProjectSummary.unavailable(host: id, machines: machines),
                  machines.count(where: { $0.id == id }) <= 1 else { continue }
            if let app {
                guard LiveMachineTarget.resolve(id, in: app) != nil,
                      app.hosts[id]?.state.epoch != nil, app.hosts[id]?.work == host.work else { continue }
            }
            let targets = app.map { ShippingReviewTarget.targets(on: id, in: $0) }
            let reviews = ReviewTransition.read(host.work)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            for row in visible {
                let key = row.workspaceID
                guard spaces[key]?.count == 1, let space = spaces[key]?.first,
                      projects[row.projectID]?.count == 1, let project = projects[row.projectID]?.first,
                      space.workspaceID.utf8.elementsEqual(key.utf8),
                      project.projectID.utf8.elementsEqual(row.projectID.utf8),
                      space.projectID.utf8.elementsEqual(row.projectID.utf8),
                      space.branch.utf8.elementsEqual(row.branch.utf8),
                      space.createdMs <= now, project.createdMs <= space.createdMs,
                      row.createdMs == (space.createdMs >= DashboardState.knownFrom ? space.createdMs : nil)
                else { continue }
                let created = dates.reported(row.createdMs).map {
                    FeedDayHeading.title($0, now: dates.now, calendar: dates.calendar)
                }
                var edited: String?
                if let touched = row.touchedMs, touched >= space.createdMs, dates.reported(touched) != nil {
                    edited = HomeOverviewData.ago(touched, nowMs: now, timeZone: model.timeZone)
                }
                var review: String?
                if !space.hasError, let proof = reviews[key], let progress = row.progress, progress == host.work.progress[key],
                   targets == nil || targets?[key]?.progress == progress,
                   progress.stage == .inReview || progress.stage == .readyToMerge,
                   proof.updated >= space.createdMs, proof.updated <= now {
                    review = row.pullLabel
                }
                result[row.id] = Self(review: review, created: created, edited: edited)
            }
        }
        return result
    }
}

struct HomeWorkspaceViews: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let presentation: HomeWorkspaceMode
    let width: CGFloat
    @Environment(\.notionTokens) private var tokens

    @State private var hovered: String?

    @ObservedObject var selection = HomeWorkspaceSelection()
    struct Preview {
        let rows: [HomeWorkspace]
        let current: @MainActor () -> Bool
    }
    var preview: Preview?
    private var filter: HomeWorkspaceFilter { selection.filter }

    var body: some View {
        if let preview {
            if presentation == .timeline {
                let dates = HomeWorkspaceDates(timeZone: model.timeZone, nowMs: model.nowMs, rows: preview.rows)
                HomeWorkspaceDateView(dates: dates, width: width, mode: .timeline, look: model.look, verifiedStages: true) { [filter] row in
                    open(row, selected: filter)
                }
            } else {
                collection(preview.rows)
            }
        } else {
            full
        }
    }

    // The heading describes all verified workspaces, including those outside the current filter.
    private var database: HomeWorkspaceDashboardData? {
        guard presentation == .board || presentation == .table else { return nil }
        return HomeWorkspaceDashboardData(model: model, work: work, filter: HomeWorkspaceFilter())
    }

    private func workspaceRows(_ data: HomeWorkspaceDashboardData?, hosts: [WorkHost]) -> [HomeWorkspace] {
        data?.layout.eligible ?? HomeOverviewData.workspaces(hosts: hosts, agents: model.state.all, ports: { _, _ in [] })
    }

    @ViewBuilder private var full: some View {
        let hosts = work.source.hosts()
        let data = database
        let rows = workspaceRows(data, hosts: hosts)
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
            VStack(alignment: .leading, spacing: M.lineGap) {
                if let data { databaseHeading(data, hosts: hosts) }
                if data?.partial != true { Text(HomeWorkspaces.empty).foregroundStyle(Color(tokens.soft)) }
            }
        } else {
            let layout = currentLayout(data, hosts: hosts, rows: rows)
            VStack(alignment: .leading, spacing: M.lineGap) {
                if let data { databaseHeading(data, hosts: hosts) }
                HomeWorkspaceFilters(filter: $selection.filter, layout: layout,
                                     grouping: presentation != .calendar && presentation != .timeline,
                                     showsCount: data?.partial != true)
                if layout.rows.isEmpty {
                    Text("Nothing matches this view.").foregroundStyle(Color(tokens.soft))
                    Button("Show all") { selection.filter.clear() }
                        .accessibilityIdentifier("home.filter.all")
                } else {
                    switch presentation {
                    case .list, .gallery:
                        sections(layout.columns)
                    case .board:
                        ScrollView(.horizontal) { board(layout.columns) }
                    case .table:
                        let facts = HomeWorkspaceTableFacts.read(layout.rows, hosts: hosts, model: model, work: work)
                        ScrollView(.horizontal) { table(layout.columns, facts: facts) }
                    case .calendar, .timeline:
                        let dates = HomeWorkspaceDates(timeZone: model.timeZone, nowMs: model.nowMs, rows: layout.rows)
                        HomeWorkspaceDateView(dates: dates, width: width, mode: presentation, look: model.look) { [filter] row in
                            open(row, selected: filter)
                        }
                    case .projects, .overview:
                        EmptyView()
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home." + presentation.rawValue.lowercased())
        }
    }

    private func currentLayout(_ data: HomeWorkspaceDashboardData?, hosts: [WorkHost], rows: [HomeWorkspace]) -> HomeWorkspaceLayout {
        if let data, data.filter == filter { return data.layout }
        return HomeWorkspaceLayout(hosts: hosts, workspaces: rows, filter: filter, nowMs: model.nowMs, timeZone: model.timeZone)
    }

    private func databaseHeading(_ data: HomeWorkspaceDashboardData, hosts: [WorkHost]) -> some View {
        let rows = data.layout.eligible
        return VStack(alignment: .leading, spacing: M.subTop) {
            Text("Workspaces").font(tokens.ui(NotionMetrics.lineFont, .semibold))
                .foregroundStyle(Color(tokens.text)).accessibilityAddTraits(.isHeader)
            if !data.partial || !rows.isEmpty {
                let noun = rows.count == 1 ? "workspace" : "workspaces"
                let needs = DashboardModel.needYou(rows.count { $0.mark == .needsYou })
                let scope = data.partial ? "verified " : ""
                Text(verbatim: "\(rows.count) \(scope)\(noun), \(needs)")
                    .monospacedDigit().accessibilityIdentifier("home.workspaces.count")
            }
            if data.partial {
                let unavailable = hosts.isEmpty || work.source.machines().contains { machine in
                    machine.needsUpdate || !machine.reason.isEmpty || !hosts.contains { $0.chip.id == machine.id }
                }
                Text(unavailable ? "A Mac hasn’t reported its workspaces." : "Some workspace details are missing or ambiguous.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.workspaces.partial")
            }
        }
        .font(tokens.ui(M.sinceFont))
        .foregroundStyle(Color(tokens.soft))
        .padding(.bottom, M.lineGap)
    }

    private func sections(_ columns: [HomeWorkspaceLayout.Column]) -> some View {
        VStack(alignment: .leading, spacing: M.headGap) {
            ForEach(columns.filter { !$0.rows.isEmpty }) { column in
                heading(column)
                collection(column.rows)
            }
        }
    }

    @ViewBuilder private func collection(_ rows: [HomeWorkspace]) -> some View {
        if presentation == .gallery {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(width, M.wordsMin)), spacing: M.rowGap)],
                      alignment: .leading, spacing: M.rowGap) {
                ForEach(rows) { row in
                    workspaceButton(row) {
                        VStack(alignment: .leading, spacing: M.rowGap) {
                            title(row)
                            HStack {
                                agent(row)
                                Spacer(minLength: 0)
                                stage(row)
                            }
                            .lineLimit(1)
                            Text([row.project, row.hostName].filter { !$0.isEmpty }.joined(separator: " · "))
                                .foregroundStyle(Color(tokens.soft)).lineLimit(1)
                            HStack {
                                counts(row)
                                Spacer(minLength: 0)
                                Text(ago(row)).foregroundStyle(Color(tokens.soft))
                            }
                            .font(tokens.ui(M.sideFont))
                        }
                        .padding(M.rowGap)
                        .overlay(RoundedRectangle(cornerRadius: M.cardRadius).strokeBorder(model.look.line))
                    }
                }
            }
        } else {
            ForEach(rows) { row in
                workspaceButton(row) {
                    HStack(spacing: M.lineGap) {
                        title(row)
                        if width >= M.runningMin + M.wordsMin {
                            Text(row.project).lineLimit(1).foregroundStyle(Color(tokens.soft))
                            agent(row)
                        }
                        stage(row)
                        Text(ago(row)).font(tokens.ui(M.sideFont)).foregroundStyle(Color(tokens.soft))
                            .monospacedDigit().fixedSize()
                    }
                    .padding(.vertical, M.lineGap)
                    .overlay(alignment: .bottom) { Rectangle().fill(model.look.line).frame(height: 1) }
                }
            }
        }
    }

    private func stage(_ row: HomeWorkspace) -> some View {
        NotionTag(preview == nil ? row.statusGroup.title : row.reportedStageTitle,
                  tone: preview != nil && row.reportedStage == nil ? .gray : tone(row.statusGroup))
    }

    private func heading(_ column: HomeWorkspaceLayout.Column) -> some View {
        HStack(spacing: M.lineGap) {
            if case .stage(let stage) = column.id {
                NotionTag(column.title, tone: tone(stage))
            } else {
                Text(column.title).font(tokens.ui(M.nameFont, .medium)).lineLimit(1).truncationMode(.middle)
            }
            Text(String(column.rows.count)).monospacedDigit().foregroundStyle(Color(tokens.soft))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func tone(_ group: SidebarGroup) -> NotionTone {
        switch group {
        case .inProgress: .blue
        case .inReview: .purple
        case .done: .green
        case .archived: .gray
        }
    }

    private func board(_ columns: [HomeWorkspaceLayout.Column]) -> some View {
        // v12-notion.tsx Board: three columns, each at least 276 points.
        HStack(alignment: .top, spacing: M.rowGap) {
            ForEach(columns) { column in
                VStack(alignment: .leading, spacing: M.lineGap) {
                    heading(column)
                    ForEach(column.rows) { row in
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
                .frame(width: max(276, (width + M.rowGap) / CGFloat(max(columns.count, 1)) - M.rowGap), alignment: .leading)
            }
        }
        .padding(.bottom, M.rowGap)
    }

    private func table(_ groups: [HomeWorkspaceLayout.Column], facts: [String: HomeWorkspaceTableFacts]) -> some View {
        // Preserve the original six columns' minimum widths when scrolling.
        let status: CGFloat = 118, agentWidth: CGFloat = 132
        let width = max(width - status - agentWidth, 940)
        let flexible = width - status - agentWidth - 112 - 76
        let name = flexible * 1.6 / (1.6 + 1.2)
        let columns = [name, status, agentWidth, 112, flexible - name, 76, status, agentWidth]
        let headers = ["Name", "Status", "Agent", "Runs on", "Branch", "Edited", "Review", "Created"]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(headers.indices, id: \.self) { i in
                    Text(headers[i]).frame(width: columns[i], alignment: .leading)
                }
            }
            .foregroundStyle(Color(tokens.soft))
            .frame(height: 36)
            .accessibilityAddTraits(.isHeader)
            ForEach(groups.filter { !$0.rows.isEmpty }) { group in
                let count = group.rows.count
                heading(group)
                    .frame(maxWidth: self.width, alignment: .leading)
                    .padding(.vertical, M.lineGap)
                    .accessibilityLabel("\(group.title), \(count) \(count == 1 ? "workspace" : "workspaces")")
                    .accessibilityIdentifier("home.table.heading")
                ForEach(group.rows) { row in
                    let cells = facts[row.id]
                    workspaceButton(row, table: cells) {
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
                            Text(verbatim: cells?.edited ?? "—").frame(width: columns[5], alignment: .leading)
                            Text(verbatim: cells?.review ?? "—").monospacedDigit().frame(width: columns[6], alignment: .leading)
                            Text(verbatim: cells?.created ?? "—").frame(width: columns[7], alignment: .leading)
                        }
                        .lineLimit(1)
                        .frame(height: 38)
                        .overlay(alignment: .top) { Rectangle().fill(model.look.line).frame(height: 1) }
                    }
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
        if let progress = row.progress, preview == nil || progress.workspaceID.utf8.elementsEqual(row.workspaceID.utf8),
           progress.hasLinesAdded || progress.hasLinesRemoved {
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

    private func open(_ row: HomeWorkspace, selected: HomeWorkspaceFilter) {
        if let preview {
            guard preview.current(), preview.rows.contains(row) else { return }
        } else if presentation != .projects {
            guard selected == filter else { return }
            let hosts = work.source.hosts()
            let data = database
            let live = currentLayout(data, hosts: hosts, rows: workspaceRows(data, hosts: hosts))
            guard live.rows.contains(where: {
                $0.id == row.id && $0.createdMs == row.createdMs && $0.projectKey == row.projectKey
            }) else { return }
        }
        row.open(on: model, with: work, fromProject: presentation == .projects)
    }

    private func workspaceButton<Content: View>(_ row: HomeWorkspace, current: @escaping @MainActor () -> Bool = { true },
                                                 table: HomeWorkspaceTableFacts? = nil,
                                                 @ViewBuilder label: () -> Content) -> some View {
        let selected = filter
        let stage = preview == nil ? row.statusGroup.title : row.reportedStageTitle
        var parts = [row.project, row.name, row.hostName, stage, DashboardAgent.Status(row.mark).word, row.branch]
        if presentation == .table {
            if let edited = table?.edited { parts.append("Edited \(edited)") }
            if let review = table?.review { parts.append("Review \(review)") }
            if let created = table?.created { parts.append("Created \(created)") }
        } else {
            parts.append(ago(row))
        }
        if presentation == .board {
            parts += [HomeOverviewData.next(row), row.pullLabel ?? ""]
        }
        if let progress = row.progress, preview == nil || progress.workspaceID.utf8.elementsEqual(row.workspaceID.utf8) {
            if progress.hasLinesAdded { parts.append("\(progress.linesAdded) lines added") }
            if progress.hasLinesRemoved { parts.append("\(progress.linesRemoved) lines removed") }
        }
        let detail = parts.filter { !$0.isEmpty }.joined(separator: ", ")
        return Button {
            guard current() else { return }
            open(row, selected: selected)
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
