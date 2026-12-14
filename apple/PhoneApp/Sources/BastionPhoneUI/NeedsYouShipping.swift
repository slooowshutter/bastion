import BastionKit
import Foundation

/// The button only opens Ship. The title, form and publication are still owned by that sheet.
struct NeedsYouShipping: Identifiable, Equatable, Sendable {
    let id: PhoneGitKey
    let row: PhoneDrawerRow
    private let source: PhoneMachineLink.ID
    private let projectCreated: UInt64
    private let organizationID: String
    private let organizationCreated: UInt64
    private let progress: BNWorkspaceProgress
    private(set) var review: NeedsYouReview?

    var detail: String { "\(row.workspace.branch) · \(row.workspace.machine.name)" }

    @MainActor static func live(_ rows: [PhoneDrawerRow], model: PhoneModel) -> [PhoneGitKey: Self] {
        let offered = rows.compactMap { row -> Self? in
            guard let stage = row.stage, stage == .readyForPr || stage == .readyToMerge || stage == .inReview else { return nil }
            return current(row, model: model, stage: stage)
        }
        return Dictionary(grouping: offered, by: \.id).compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    @MainActor static func current(_ row: PhoneDrawerRow, model: PhoneModel, stage: BNWorkspaceStage = .readyForPr) -> Self? {
        guard row.stage == stage, let connection = model.connection(ofRecord: row.recordID),
              let link = PhoneMachineLink(row.recordID, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[row.recordID, default: 0]) else { return nil }
        return Self(row, on: link)
    }

    @MainActor init?(_ row: PhoneDrawerRow, on link: PhoneMachineLink) {
        let host = link.host
        let key = PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)
        guard row.fromSyncedHost, let action = row.stageAction, link.id.epoch != nil,
              row.shipSheet(on: host) == .ship(key),
              let project = host.work.projects.first(where: { $0.projectID == row.projectID }),
              !project.organizationID.isEmpty, let repository = GitHubOrigin.repository(project.originURL),
              host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let owner = host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              let progress = host.work.progress[key.workspaceID],
              !host.work.chats.contains(where: {
                  $0.workspaceID == key.workspaceID && ($0.queued != 0 || $0.hasRetry || !$0.continueAtReset.isEmpty)
              })
        else { return nil }

        // The stage alone cannot establish that the agent is finished or identify a review.
        let steps = Dictionary(grouping: progress.left, by: \.id)
        guard steps.values.allSatisfy({ $0.count == 1 }),
              ["agent_done", "committed", "questions"].allSatisfy({ steps[$0]?.first?.state == .done }) else { return nil }
        switch action.stage {
        case .readyForPr:
            guard ["pr_open", "merge"].allSatisfy({
                steps[$0]?.first?.state == .notDone && steps[$0]?.first?.url.isEmpty == true
            }) else { return nil }
        case .inReview:
            guard let number = PhoneHomeReview.currentNumber(row, on: host), let step = steps["reviews"]?.first,
                  let outstanding = NeedsYouReview(step, number: number, project: project.name, repository: repository)
            else { return nil }
            review = outstanding
        case .readyToMerge:
            guard let review = row.review, review.number != nil, let menu = row.menu,
                  PhoneDrawerReview(progress, menu: menu, project: project, epoch: link.id.epoch) == review else { return nil }
        default: return nil
        }
        self.id = key
        self.row = row
        source = link.id
        projectCreated = project.createdMs
        organizationID = owner.organizationID
        organizationCreated = owner.createdMs
        self.progress = progress
    }

    @MainActor func sheet(in model: PhoneModel) -> PhoneRootSheet? {
        Self.current(row, model: model, stage: progress.stage) == self ? .ship(id) : nil
    }
}
