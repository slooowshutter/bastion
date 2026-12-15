import BastionKit
import SwiftUI

extension HomeWorkspace {
    // The sidebar groups work with no progress under In progress. A number
    // about a specific stage needs a reading for this workspace.
    var reportedStage: BNWorkspaceStage? {
        guard let progress, progress.workspaceID.utf8.elementsEqual(workspaceID.utf8),
              !NeedsYouStageWords.name(progress.stage).isEmpty else { return nil }
        return progress.stage
    }

    var reportedStageTitle: String { reportedStage.map(NeedsYouStageWords.name) ?? "Stage unknown" }
}

struct HomeWorkspaceDashboardData {
    struct Slice: Equatable, Identifiable {
        let stage: BNWorkspaceStage?
        var id: String { stage.map { String($0.rawValue) } ?? "all" }
        var title: String { stage.map(NeedsYouStageWords.name) ?? "Workspaces" }

        func rows(in layout: HomeWorkspaceLayout) -> [HomeWorkspace] {
            guard let stage else { return layout.rows }
            return layout.rows.filter { $0.reportedStage == stage }
        }
    }

    let filter: HomeWorkspaceFilter
    let layout: HomeWorkspaceLayout
    let partial: Bool
    let slices: [Slice]

    // Keep the address of a displayed row, including creation times too early
    // to show as dates. A reconnect can repeat its labels and IDs.
    struct Address: Equatable {
        let connection: ObjectIdentifier?
        let epoch: UInt32?
        let projectCreated: UInt64
        let workspaceCreated: UInt64
    }
    let addresses: [String: Address]

    @MainActor init(model: DashboardModel, work: NeedsYouWork, filter: HomeWorkspaceFilter) {
        let hosts = work.source.hosts()
        let machines = work.source.machines()
        let app = model.registeredApp()
        let ready = hosts.filter { host in
            let id = host.chip.id
            guard !HomeProjectSummary.unavailable(host: id, machines: machines),
                  machines.count(where: { $0.id == id }) <= 1 else { return false }
            guard let app, !model.isFixture else { return true }
            return model.owner?.work === app.work && LiveMachineTarget.resolve(id, in: app) != nil && app.hosts[id]?.state.epoch != nil
        }
        let rows = HomeOverviewData.workspaces(hosts: ready, agents: model.state.all, ports: { _, _ in [] })
        let layout = HomeWorkspaceLayout(hosts: hosts, workspaces: rows, filter: filter, nowMs: model.nowMs,
                                         timeZone: model.timeZone, verifiedStages: true)
        self.filter = filter
        self.layout = layout
        let selected = Set(layout.rows.map(\.id))
        var addresses = [String: Address]()
        var expected = 0
        for host in ready {
            let id = host.chip.id
            let machine = app?.hosts[id]
            let work = WorkController.withoutChief(WorkController.active(host.work))
            let projects = Dictionary(work.projects.map { ($0.projectID, $0.createdMs) }, uniquingKeysWith: { first, _ in first })
            for record in work.workspaces where NeedsYouWorkState.counts(record) {
                expected += 1
                let key = NeedsYouStageRow.key(id, record.workspaceID)
                guard selected.contains(key), let made = projects[record.projectID] else { continue }
                addresses[key] = Address(connection: machine.map { ObjectIdentifier($0.connection) },
                                         epoch: machine?.state.epoch, projectCreated: made, workspaceCreated: record.createdMs)
            }
        }
        self.addresses = addresses
        partial = hosts.isEmpty || hosts.count != ready.count || expected != layout.eligible.count
            || (filter.stage != nil && layout.eligible.contains { $0.reportedStage == nil })
            || machines.contains(where: { machine in !ready.contains { $0.chip.id == machine.id } })
            || (filter.machine.map { id in !layout.machines.contains { $0.id.hostID == id } } ?? false)
            || (filter.project.map { id in !layout.projects.contains { $0.id == id } } ?? false)
        let stages = Set(layout.rows.compactMap { $0.reportedStage?.rawValue })
        slices = layout.rows.isEmpty ? [] : [Slice(stage: nil)] + (NeedsYouStageWords.order + [.merged, .closed])
            .filter { stages.contains($0.rawValue) }.map { Slice(stage: $0) }
    }
}

private typealias M = HomeOverviewMetrics

struct HomeWorkspaceDashboard: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var selection: HomeWorkspaceSelection
    @Binding var presentation: HomeWorkspaceMode?
    let width: CGFloat
    @State private var drill: HomeWorkspaceDashboardData.Slice?
    @State private var visible = false

    private var data: HomeWorkspaceDashboardData {
        HomeWorkspaceDashboardData(model: model, work: work, filter: selection.filter)
    }

    var body: some View {
        let snapshot = data
        let layout = snapshot.layout
        let current = check(snapshot)
        VStack(alignment: .leading, spacing: M.wordsGap) {
            HomeWorkspaceFilters(filter: $selection.filter, layout: layout, grouping: false, showsCount: !snapshot.partial)
            if snapshot.partial {
                Text("Some workspace information is unavailable. Only verified workspaces are shown.")
                    .foregroundStyle(model.look.soft).accessibilityIdentifier("home.dashboard.partial")
            }
            if let drill {
                Button {
                    if current() { self.drill = nil }
                } label: {
                    Label("Back to Dashboard", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.dashboard.back")
                Text(drill.title).font(model.look.ui(M.nameFont, .semibold)).accessibilityAddTraits(.isHeader)
                let rows = drill.rows(in: layout)
                if rows.isEmpty {
                    Text("No matching workspaces to show.").foregroundStyle(model.look.soft)
                } else {
                    HomeWorkspaceViews(model: model, work: work, presentation: .list, width: width,
                                       selection: selection, preview: .init(rows: rows, current: current))
                }
            } else if layout.rows.isEmpty {
                if !snapshot.partial {
                    Text(layout.eligible.isEmpty ? HomeWorkspaces.empty : "Nothing matches this view.")
                        .foregroundStyle(model.look.soft)
                }
                if snapshot.filter != HomeWorkspaceFilter(group: snapshot.filter.group) {
                    Button("Show all") { if current() { selection.filter.clear() } }
                        .accessibilityIdentifier("home.filter.all")
                }
            } else {
                numbers(snapshot, current: current)
                let rows = Array(layout.rows.prefix(M.workspaceRows))
                // BoardScreen in jarvis/views.tsx switches at 900 points.
                if width >= 900 {
                    let half = (width - M.wordsGap) / 2
                    HStack(alignment: .top, spacing: M.wordsGap) {
                        tile(.list, "list.bullet", half, rows, current)
                        tile(.gallery, "square.grid.2x2", half, rows, current)
                    }
                } else {
                    tile(.list, "list.bullet", width, rows, current)
                    tile(.gallery, "square.grid.2x2", width, rows, current)
                }
                tile(.timeline, "chart.bar.xaxis", width, rows, current)
            }
        }
        .font(model.look.ui(M.quietFont))
        .foregroundStyle(model.look.strong)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: selection.filter) { drill = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.dashboard")
    }

    private func check(_ shown: HomeWorkspaceDashboardData) -> @MainActor () -> Bool {
        let selected = drill
        let forward = model.forward
        let visit = model.overviewVisit
        return {
            guard visible, presentation == nil, !model.showingProjects, model.forward == forward, model.overviewVisit == visit,
                  model.layout() == .notion, model.page == .overview, !model.needsYou.windowHidden,
                  !model.needsYou.cover.covered, let owner = model.owner, owner.window?.attachedSheet == nil,
                  let controller = owner.dashboard, controller.isInFront || controller.isInHome,
                  NeedsYouWork.of(model) === work, drill == selected, selection.filter == shown.filter else { return false }
            let live = data
            return live.partial == shown.partial && live.addresses == shown.addresses && live.layout.rows == shown.layout.rows
        }
    }

    private func numbers(_ snapshot: HomeWorkspaceDashboardData, current: @escaping @MainActor () -> Bool) -> some View {
        // BoardScreen's auto-fit grid fills the row with 170pt minimum stat cards.
        let fit = max(1, Int((width + M.rowGap) / (170 + M.rowGap)))
        let columns = Array(repeating: GridItem(.flexible(), spacing: M.rowGap), count: min(fit, snapshot.slices.count))
        return LazyVGrid(columns: columns, spacing: M.rowGap) {
            ForEach(snapshot.slices) { slice in
                let count = slice.rows(in: snapshot.layout).count
                Button {
                    if current() { drill = slice }
                } label: {
                    VStack(alignment: .leading, spacing: M.subTop) {
                        Text(slice.title).foregroundStyle(model.look.soft)
                        Text(String(count)).font(model.look.ui(M.icon, .semibold)).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(M.wordsGap)
                    .background(model.look.tokens.tintShade, in: RoundedRectangle(cornerRadius: M.listRadius))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(slice.title)
                .accessibilityValue(String(count))
                .accessibilityHint("Show matching workspaces")
                .accessibilityIdentifier("home.dashboard.number." + slice.id)
            }
        }
    }

    private func tile(_ mode: HomeWorkspaceMode, _ icon: String, _ width: CGFloat, _ rows: [HomeWorkspace],
                      _ current: @escaping @MainActor () -> Bool) -> some View {
        let inner = max(0, width - M.wordsGap * 2)
        return VStack(alignment: .leading, spacing: M.rowGap) {
            Button {
                if current() { presentation = mode }
            } label: {
                Label(mode.rawValue, systemImage: icon).font(model.look.ui(M.nameFont, .semibold))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open the full layout")
            .accessibilityIdentifier("home.dashboard.open." + mode.rawValue.lowercased())
            HomeWorkspaceViews(model: model, work: work, presentation: mode, width: inner, selection: selection,
                               preview: .init(rows: rows, current: current))
        }
        .frame(width: inner, alignment: .leading)
        .padding(M.wordsGap)
        .overlay(RoundedRectangle(cornerRadius: M.listRadius).strokeBorder(model.look.line))
    }
}
