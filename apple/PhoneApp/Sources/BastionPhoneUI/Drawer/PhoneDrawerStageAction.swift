import BastionKit
import SwiftUI

/// A shortcut to inspect Ship, based only on what the host stream reported.
struct PhoneDrawerStageAction: Equatable, Sendable {
    let stage: BNWorkspaceStage
    let title: String
    let detail: String
    private let origin: String
    private let loginID: String
    // The title and subtitle alone cannot distinguish a changed CI owner,
    // URL or prerequisite while a context menu stays on screen.
    private let evidence: [BNLeftRow]
    fileprivate let epoch: UInt32?
    // shipSheet rebuilds the action before presenting. A replacement project
    // or a later report can have the same branch, pull number and CI rows.
    private struct FailedReview: Equatable, Sendable {
        let projectCreated: UInt64
        let organizationID: String
        let organizationCreated: UInt64
        let updated: UInt64
        let generation: Int
        let device: String
    }
    private let failedReview: FailedReview?
    private static let failedDetail = "Checks need attention"

    @MainActor
    init?(_ workspace: BNWorkspace, on host: PhoneHost, progress: BNWorkspaceProgress?, number: UInt32?, changes: String) {
        guard PhoneMachineRow.link(of: host) == .connected, !host.catchingUp, host.record.firstHostID?.isEmpty == false,
              !workspace.branch.isEmpty, let progress, workspace.workspaceID == progress.workspaceID,
              let project = host.work.projects.first(where: { $0.projectID == workspace.projectID }),
              let organization = host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              let merge = progress.left.first(where: { $0.id == "merge" }), merge.state == .notDone
        else { return nil }

        stage = progress.stage
        origin = project.originURL
        loginID = organization.gitLoginID
        epoch = host.host.epoch
        evidence = progress.left.filter { $0.id == "pr_open" || $0.id == "ci" || $0.id == "merge" }
        if stage == .inReview, evidence.contains(where: { $0.id == "ci" && $0.state == .notDone && $0.who == .agent }) {
            failedReview = FailedReview(projectCreated: project.createdMs, organizationID: organization.organizationID,
                                        organizationCreated: organization.createdMs, updated: progress.updatedMs,
                                        generation: host.commandGeneration, device: host.record.deviceID)
        } else {
            failedReview = nil
        }
        switch stage {
        case .readyForPr:
            guard number == nil, progress.left.contains(where: { $0.id == "pr_open" && $0.state == .notDone }),
                  !progress.left.contains(where: { ["agent_done", "committed", "questions"].contains($0.id) && $0.state != .done })
            else { return nil }
            title = "Create PR"
        case .readyToMerge:
            guard progress.left.contains(where: { $0.id == "pr_open" }),
                  !progress.left.contains(where: { $0.id != "merge" && $0.state != .done })
            else { return nil }
            title = "Merge"
        case .inReview:
            guard let number else { return nil }
            title = "PR #\(number)"
        default: return nil
        }

        // A completed progress row doesn't give the check count or distinguish skipped checks.
        if let ci = progress.left.first(where: { $0.id == "ci" }) {
            switch ci.state {
            case .notDone where failedReview != nil: detail = Self.failedDetail
            case .notDone: detail = ci.text.isEmpty ? "Checks incomplete" : ci.text
            case .done: detail = changes.isEmpty ? "Checks reported complete" : changes
            default: detail = "Checks unavailable"
            }
        } else { detail = changes }
    }

    func subtitle(pending: Bool) -> String {
        if pending { return "Checks pending" }
        let checks = evidence.filter { $0.id == "ci" }
        if checks.count > 1 { return "Checks unavailable" }
        if let ci = checks.first, ci.state == .notDone {
            return ci.who == .agent ? Self.failedDetail : "Checks unavailable"
        }
        return detail
    }
}

extension PhoneDrawerRow {
    var stageAction: PhoneDrawerStageAction? {
        guard archive != nil, let next = menu?.stageAction, next.stage == stage,
              workspace.state == .idle || workspace.state == .unread else { return nil }
        return next
    }

    func pendingChecks(_ current: PhoneDrawerReview?) -> Bool {
        current?.checksPending == true && matchesReview(current)
    }

    func matchesReview(_ current: PhoneDrawerReview?) -> Bool {
        guard let current, current == review, current.stage == stage, fromSyncedHost,
              let archive, archive.id.workspaceID == workspace.id, archive.id.recordID == recordID,
              archive.projectID == projectID, !archive.branch.isEmpty, archive.branch.utf8.elementsEqual(workspace.branch.utf8),
              archive.createdMs == UInt64(exactly: workspace.created), current.number == menu?.pull else { return false }
        return true
    }
}

extension PhoneDrawerValues {
    /// Keep Status in sync with Home and Needs you. Reviews have separate check shortcuts.
    func statusShipping(_ row: PhoneDrawerRow, on source: PhoneDrawerGroups?) -> NeedsYouShipping? {
        guard let action = row.stageAction, action.stage == .readyForPr || action.stage == .readyToMerge,
              let archive = row.archive, let target = shippingTargets[archive.id], target.row == row,
              let source, source.current, source.connectionID != nil, source.recordID == row.recordID,
              source.hostID == archive.hostID, source.epoch == action.epoch,
              groupHosts.count(where: { $0.recordID == row.recordID || $0.hostID == archive.hostID }) == 1
        else { return nil }
        return target
    }
}

struct PhoneDrawerStageButton: View {
    private typealias D = PhoneTheme.Drawer
    let action: PhoneDrawerStageAction
    let row: PhoneDrawerRow
    let machine: String
    var review: PhoneDrawerReview?
    let open: @MainActor () -> Void

    var body: some View {
        let color = PhoneStageChip.color(action.stage)
        let pending = row.pendingChecks(review)
        let words = [action.title, row.workspace.name, machine, action.subtitle(pending: pending)].filter { !$0.isEmpty }
        Button(action: open) {
            HStack(spacing: D.sectionBottom) {
                if pending {
                    ProgressView().controlSize(.mini).tint(color).accessibilityHidden(true)
                } else {
                    Image(systemName: PhoneStageChip.symbol(action.stage))
                }
                Text(verbatim: action.title)
            }
            .phoneFont(D.noteSize, .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, D.rowInset)
            .padding(.vertical, PhoneTheme.Stage.side)
            .background(Capsule().fill(color.opacity(PhoneTheme.Stage.wash)))
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: words.joined(separator: ", ")))
        .accessibilityHint("Opens Ship for review before any changes.")
        .accessibilityIdentifier("drawer.stageAction.\(row.id)")
    }
}
