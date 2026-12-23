import BastionKit
import SwiftUI

/// A report of an open pull request. It need not be safe to act on it while the agent is busy.
struct PhoneDrawerReview: Equatable, Sendable {
    let stage: BNWorkspaceStage
    let epoch: UInt32
    let number: UInt32?
    let checksPending: Bool
    let checksFailed: Bool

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
        number = Self.verified(menu.pull, in: progress, project: project)
        // The host puts both queued and running checks in this state. A
        // failure is also notDone but belongs to the agent, not GitHub.
        let checks = progress.left.filter { $0.id == "ci" }
        if stage == .inReview, let number, let address = Self.address(number, project: project),
           checks.count == 1, let check = checks.first, check.state == .notDone {
            checksPending = check.who == .github && (check.url.utf8.elementsEqual(address.utf8)
                || check.url.utf8.elementsEqual((address + "/checks").utf8))
            // A failed check can point to a job on a different service. Only
            // the open and merge steps identify the destination of Ship.
            checksFailed = check.who == .agent && steps.allSatisfy {
                $0.url.utf8.elementsEqual(address.utf8) && ($0.who == .unspecified || ($0.id == "merge" && $0.who == .you))
            }
                && Set(progress.left.map(\.id)).count == progress.left.count
                && !progress.left.contains { ($0.id == "questions" || $0.id == "agent_done") && $0.state != .done }
        } else {
            checksPending = false
            checksFailed = false
        }
    }

    private static func address(_ number: UInt32, project: BNProject) -> String? {
        guard let repository = GitHubOrigin.repository(project.originURL) else { return nil }
        return "https://github.com/\(repository)/pull/\(number)"
    }

    /// Every address of the pull itself must match the repository shown in the drawer.
    static func verified(_ number: UInt32?, in progress: BNWorkspaceProgress, project: BNProject) -> UInt32? {
        guard let number, let address = address(number, project: project) else { return nil }
        for step in progress.left where step.id == "pr_open" || step.id == "merge" {
            if !step.url.isEmpty && !step.url.utf8.elementsEqual(address.utf8) { return nil }
        }
        return number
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
        guard matches.count == 1, hosts.count(where: { $0.hostID == hostID }) == 1,
              let host = matches.first, host.recordID == recordID, host.hostID == hostID,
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
