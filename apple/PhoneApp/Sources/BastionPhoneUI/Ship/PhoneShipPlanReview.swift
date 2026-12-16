import BastionKit
import SwiftUI

/// Chief reviews a lane before it opens a pull request. A completed step
/// has no commit hash and cannot count as a GitHub check.
struct PhoneShipPlanReview: Equatable {
    private let target: PhoneShipWriteTarget
    private let planID: String
    private let changed: UInt64
    private let laneID: String
    private let creator: String
    private let reviewer: String
    private let thread: String
    let rounds: UInt32
    let note: String?

    @MainActor init?(_ source: PhoneReviewSource, values: PhoneShipValues, details: BNPullRequestDetails?,
                     readOn: PhoneMachineLink.ID?, visible: Bool) {
        guard visible, let live = source.shipLink, live.id == readOn,
              let target = PhoneShipWriteTarget(source, values: values), target.machine == live.id,
              target.workspace.createdMs > 0, target.projectCreated > 0, target.ownerCreated > 0,
              BastionID.isValid(target.owner), BastionID.isValid(target.login), BastionID.isValid(live.id.source.hostID),
              let details, details.hasPullRequest, details.pullRequest.state == .open,
              PhoneShipTrack(values, details: details) != nil, values.git?.pullRequest == details.pullRequest,
              let number = target.pull, number > 0,
              details.pullRequest.url.utf8.elementsEqual("https://github.com/\(target.repository)/pull/\(number)".utf8)
        else { return nil }

        let work = live.host.work
        let workspaceID = source.key.workspaceID
        guard BastionID.isValid(workspaceID), BastionID.isValid(target.workspace.projectID),
              let space = work.workspaces.first(where: { $0.workspaceID == workspaceID }),
              space.level == .chiefSteers, let home = work.chief.home,
              BastionID.isValid(home.projectID), BastionID.isValid(home.workspaceID),
              work.projects.count(where: \.chief) == 1,
              work.projects.count(where: { $0.projectID == home.projectID }) == 1,
              work.projects.contains(where: { $0.chief && $0.projectID == home.projectID }),
              work.workspaces.count(where: { $0.workspaceID == home.workspaceID }) == 1,
              work.workspaces.contains(where: {
                  $0.workspaceID == home.workspaceID && $0.projectID == home.projectID && $0.state == .ready
              }) else { return nil }

        let plans = work.chief.plans
        let lanes = plans.flatMap(\.lanes)
        let matches = lanes.filter { $0.workspaceID == workspaceID || $0.pullRequestURL == details.pullRequest.url }
        guard matches.count == 1, let lane = matches.first, lane.workspaceID == workspaceID,
              lane.pullRequestURL.utf8.elementsEqual(details.pullRequest.url.utf8),
              lane.projectID == space.projectID, lane.state == .inReview, BastionID.isValid(lane.laneID),
              lanes.count(where: { $0.laneID == lane.laneID }) == 1,
              let plan = plans.first(where: { $0.lanes.contains { $0.laneID == lane.laneID } }),
              plan.state == .running,
              plan.createdMs > 0, plan.startedMs > 0, plan.endedMs == 0, BastionID.isValid(plan.planID),
              plans.count(where: { $0.planID == plan.planID }) == 1, plan.threadID == space.chiefThreadID,
              lane.steps.count(where: { $0.kind == .review }) == 1,
              let step = lane.steps.first(where: { $0.kind == .review }),
              step.state == .done, lane.chatID != step.chatID else { return nil }

        func root(_ id: String, in workspace: String) -> Bool {
            BastionID.isValid(id) && work.chats.count(where: { $0.chatID == id }) == 1
                && work.chats.contains { $0.chatID == id && $0.workspaceID == workspace && $0.parentChatID.isEmpty }
        }
        guard root(plan.threadID, in: home.workspaceID), root(lane.chatID, in: workspaceID),
              root(step.chatID, in: workspaceID) else { return nil }

        self.target = target
        planID = plan.planID
        thread = plan.threadID
        changed = plan.changedMs
        laneID = lane.laneID
        creator = lane.chatID
        reviewer = step.chatID
        // The engine increments this count on each request for fixes, not on completion.
        rounds = step.rounds
        let hidden = ToolCallText.sensitive(step.note) || step.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        note = hidden ? nil : step.note
    }

    var summary: String {
        let fixes = rounds == 1 ? "1 round of fixes" : "\(rounds) rounds of fixes"
        return "Chief plan review completed" + (rounds == 0 ? "" : " · \(fixes)")
    }
}

struct PhoneShipPlanReviewCard: View {
    let review: PhoneShipPlanReview
    let current: () -> PhoneShipPlanReview?
    @State private var revealed: PhoneShipPlanReview?
    private typealias S = PhoneTheme.Ship
    private typealias C = PhoneTheme.Color

    var body: some View {
        VStack(alignment: .leading, spacing: S.gap) {
            Text(verbatim: review.summary)
                .phoneFont(S.rowSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityIdentifier("ship.planReview")
            Text("This review happened during the plan. The reviewed commit is unknown.")
                .phoneFont(S.detailSize)
                .foregroundStyle(C.soft)
            if let note = review.note {
                let visible = revealed == review
                Button {
                    revealed = !visible && current() == review ? review : nil
                } label: {
                    Text(visible ? "Hide review note" : "Show review note")
                        .phoneFont(S.rowSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("ship.planReview.toggle")
                if visible {
                    Text(verbatim: note)
                        .phoneFont(S.detailSize)
                        .foregroundStyle(C.body)
                        .privacySensitive()
                        .accessibilityIdentifier("ship.planReview.note")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, S.gap)
        .onChange(of: review) { _, _ in revealed = nil }
        .onDisappear { revealed = nil }
    }
}
