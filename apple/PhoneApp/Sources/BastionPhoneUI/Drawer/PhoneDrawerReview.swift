import BastionKit
import SwiftUI

/// A report of an open pull request. It need not be safe to act on it while the agent is busy.
struct PhoneDrawerReview: Equatable, Sendable {
    let stage: BNWorkspaceStage
    let epoch: UInt32
    let number: UInt32?

    init?(_ progress: BNWorkspaceProgress?, menu: PhoneWorkspaceMenu, project: BNProject?, epoch: UInt32?) {
        guard menu.canShip, let project, let epoch, let progress,
              progress.stage == .inReview || progress.stage == .readyToMerge else { return nil }
        let steps = progress.left.filter { $0.id == "pr_open" || $0.id == "merge" }
        guard steps.count == 2, steps.contains(where: { $0.id == "pr_open" && $0.state == .done }),
              steps.contains(where: { $0.id == "merge" && $0.state == .notDone }),
              progress.stage != .readyToMerge || progress.left.allSatisfy({ $0.id == "merge" || $0.state == .done })
        else { return nil }
        self.epoch = epoch
        stage = progress.stage
        // Ship extracted the number. For the drawer every reported address must also match this repository.
        if let pull = menu.pull, let repository = GitHubOrigin.repository(project.originURL),
           steps.allSatisfy({ $0.url.isEmpty || $0.url.utf8.elementsEqual("https://github.com/\(repository)/pull/\(pull)".utf8) }) {
            number = pull
        } else {
            number = nil
        }
    }

    var title: String { number.map { "In review, #\($0)" } ?? "In review" }
    var spoken: String { number.map { "In review, pull request \($0)" } ?? "In review" }
}

extension PhoneDrawerRow {
    func currentReview(in hosts: [PhoneDrawerGroups]) -> PhoneDrawerReview? {
        guard fromSyncedHost, let review, review.stage == stage, let archive,
              archive.id.recordID == recordID, archive.id.workspaceID == workspace.id, archive.projectID == projectID,
              let hostID = archive.hostID, !hostID.isEmpty else { return nil }
        let matches = hosts.filter { $0.recordID == recordID }
        guard matches.count == 1, let host = matches.first, host.recordID == recordID, host.hostID == hostID,
              host.current, host.connectionID != nil, host.epoch == review.epoch else { return nil }
        return review
    }
}

struct PhoneDrawerReviewMark: View {
    let review: PhoneDrawerReview

    var body: some View {
        let symbol = Image(systemName: PhoneStageChip.symbol(.readyForPr))
        ViewThatFits(in: .horizontal) {
            if let number = review.number {
                HStack(spacing: PhoneTheme.Drawer.rowInset) {
                    symbol
                    Text(verbatim: "#\(number)").monospacedDigit()
                }
                .fixedSize()
            }
            symbol
        }
        .phoneFont(PhoneTheme.Drawer.ageSize, .medium)
        .foregroundStyle(PhoneTheme.Color.mute)
        .accessibilityHidden(true)
    }
}
