import BastionKit
import SwiftUI

/// The checked snapshot shared by Dashboard links and command search.
/// A workspace ID is meaningful only on the machine that supplied it.
struct ShippingReviewTarget: Equatable {
    let machine: DashboardArtifacts.Machine
    let selection: WorkSelection
    let progress: BNWorkspaceProgress
    let login: String

    @MainActor static func targets(on hostID: String, in app: AppModel) -> [String: Self] {
        guard let machine = DashboardArtifacts.Machine(hostID, app: app), machine.target != nil,
              let state = app.hosts[hostID]?.work else { return [:] }
        let spaces = Dictionary(grouping: state.workspaces, by: \.workspaceID)
        let projects = Dictionary(grouping: state.projects, by: \.projectID)
        let organizations = Dictionary(grouping: state.organizations, by: \.organizationID)
        var verified = [String: Self]()
        for (id, progress) in state.progress {
            guard !id.isEmpty, progress.updatedMs > 0, progress.workspaceID.utf8.elementsEqual(id.utf8),
                  progress.stage == .readyToMerge || progress.stage == .readyForPr || progress.stage == .inReview,
                  let matches = spaces[id], matches.count == 1, let space = matches.first,
                  space.workspaceID.utf8.elementsEqual(id.utf8),
                  space.state == .ready, !space.hasError, space.archivedMs == 0, space.createdMs > 0,
                  space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty, !space.branch.isEmpty,
                  !state.isChiefWorkspace(id), !space.projectID.isEmpty,
                  let repos = projects[space.projectID], repos.count == 1, let repo = repos.first,
                  repo.projectID.utf8.elementsEqual(space.projectID.utf8), repo.kind == .git, !repo.chief,
                  repo.createdMs > 0, !repo.organizationID.isEmpty,
                  let orgs = organizations[repo.organizationID], orgs.count == 1, let org = orgs.first,
                  org.organizationID.utf8.elementsEqual(repo.organizationID.utf8) else { continue }
            let selection = WorkSelection(hostID: hostID, workspace: space, project: repo)
            verified[id] = Self(machine: machine, selection: selection, progress: progress, login: org.gitLoginID)
        }
        return verified
    }
}

/// The stage alone cannot identify a branch or the Mac that supplied it.
struct OverviewShippingRow: Equatable, Identifiable {
    let row: NeedsYouStageRow
    let selection: WorkSelection
    let title: String?
    private let page: DashboardPageID
    private let layout: PageLayout
    private let login: String
    private let machine: DashboardArtifacts.Machine
    private let source: ObjectIdentifier
    private let owner: ObjectIdentifier
    private let visit: UUID
    private let placement: UUID
    private let home: Bool
    private let selectedHost: String?

    var id: String { row.id }

    @MainActor static func rows(
        in model: DashboardModel, work: NeedsYouWork, on page: DashboardPageID = .overview
    ) -> [Self] {
        let layout = model.layout()
        guard model.page == page, !model.showingProjects,
              page == .needsYou || (page == .overview && layout == .classic && model.filter == .all),
              !model.isFixture, let app = model.registeredApp(), !app.stopping,
              work.source.testApp?() === app, NeedsYouWork.of(model) === work,
              let owner = model.owner, owner.work === app.work, owner.chat === app.chat,
              let board = owner.dashboard, board.model === model else { return [] }
        let stages = work.state.stages.filter {
            $0.stage == .readyToMerge || $0.stage == .readyForPr || $0.stage == .inReview
        }.flatMap(\.rows)
        guard !stages.isEmpty else { return [] }
        let grouped = Dictionary(grouping: stages, by: \.hostID)
        var verified = [String: Self]()
        for (hostID, rows) in grouped {
            let targets = ShippingReviewTarget.targets(on: hostID, in: app)
            for row in rows {
                guard let target = targets[row.workspaceID], let record = target.machine.target?.record,
                      row.hostName == record.name, row.progress == target.progress,
                      target.selection.workspace.workspaceID.utf8.elementsEqual(row.workspaceID.utf8),
                      row.name == target.selection.workspace.label, row.project == target.selection.project?.name else { continue }
                let selection = target.selection
                let space = selection.workspace
                let eligible = row.review == selection && row.review?.workspace.branch.utf8.elementsEqual(space.branch.utf8) == true
                    && work.source.canReview(selection) && app.review.canReview(selection)
                verified[row.id] = Self(
                    row: row, selection: selection, title: eligible ? row.reviewTitle : nil,
                    page: page, layout: layout, login: target.login,
                    machine: target.machine, source: ObjectIdentifier(work), owner: ObjectIdentifier(owner),
                    visit: model.overviewVisit, placement: board.placement, home: board.isInHome,
                    selectedHost: app.work.currentHostID)
            }
        }
        // Keep the existing stage and workspace order.
        return stages.compactMap { verified.removeValue(forKey: $0.id) }
    }

    @MainActor func open(in model: DashboardModel, work: NeedsYouWork) {
        guard title != nil, model.activeAtWorkMenu == nil, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              let board = model.owner?.dashboard, board.isInHome || board.isInFront, board.presentationWindow != nil,
              board.canOpenWindow, board.allowsPresentationAction, !board.view.isHiddenOrHasHiddenAncestor,
              !board.view.visibleRect.isEmpty, !PageCover.isCovered(board.view),
              let current = Self.rows(in: model, work: work, on: page).first(where: { $0.id == id }), current == self,
              current.login.utf8.elementsEqual(login.utf8),
              current.selection.workspace.branch.utf8.elementsEqual(selection.workspace.branch.utf8) else { return }
        work.review(row)
    }
}

struct OverviewShipping: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var controller: WorkController
    let wide: Bool

    var body: some View {
        let rows = OverviewShippingRow.rows(in: model, work: work)
        let look = model.look
        if !rows.isEmpty, model.owner?.work === controller {
            VStack(alignment: .leading, spacing: NeedsYouStagesMetrics.rowGap) {
                Text("Ready to ship")
                    .font(look.ui(NeedsYouStagesMetrics.headFont, .medium)).foregroundStyle(look.strong)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rows) { item in
                    Divider().overlay(look.hairline)
                    line(item, look: look)
                }
            }
            .padding(NeedsYouStagesMetrics.headInset)
            .dashboardCard(look)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("overview.shipping")
        }
    }

    private func line(_ item: OverviewShippingRow, look: DashboardLook) -> some View {
        let row = item.row
        let layout = wide
            ? AnyLayout(HStackLayout(spacing: NeedsYouStagesMetrics.rowGap))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: NeedsYouStagesMetrics.rowGap))
        return layout {
            VStack(alignment: .leading, spacing: NeedsYouStagesMetrics.groupGap) {
                Text(verbatim: row.name).font(look.ui(NeedsYouStagesMetrics.nameFont, .medium)).foregroundStyle(look.strong)
                Text(verbatim: "\(row.hostName) · \(row.project) · \(item.selection.workspace.branch)")
                    .font(look.ui(NeedsYouStagesMetrics.lineFont)).foregroundStyle(look.muted)
                    .accessibilityIdentifier("overview.shipping.branch.\(row.id)")
                Text(verbatim: NeedsYouStageWords.line(row.progress))
                    .font(look.ui(NeedsYouStagesMetrics.smallFont))
                    .foregroundStyle(row.progress.stage == .readyToMerge ? look.green : look.body)
                    .accessibilityIdentifier("overview.shipping.stage.\(row.id)")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let title = item.title {
                DashboardSmallButton(title: title, look: look) { item.open(in: model, work: work) }
                    .fixedSize()
                    .help("Open the workspace to review checks and choose the next step.")
                    .accessibilityLabel("\(title) \(row.name) on \(row.hostName)")
                    .accessibilityIdentifier("overview.shipping.review.\(row.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview.shipping.row.\(row.id)")
    }
}
