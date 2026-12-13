import BastionKit
import SwiftUI

/// A shortcut to inspect Ship, based only on what the host stream reported.
struct PhoneDrawerStageAction: Equatable, Sendable {
    let stage: BNWorkspaceStage
    let title: String
    let detail: String
    private let origin: String
    private let loginID: String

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
            case .notDone: detail = ci.text.isEmpty ? "Checks incomplete" : ci.text
            case .done: detail = changes.isEmpty ? "Checks reported complete" : changes
            default: detail = "Checks unavailable"
            }
        } else { detail = changes }
    }
}

extension PhoneDrawerRow {
    var stageAction: PhoneDrawerStageAction? {
        guard archive != nil, let next = menu?.stageAction, next.stage == stage,
              workspace.state == .idle || workspace.state == .unread else { return nil }
        return next
    }
}

struct PhoneDrawerStageButton: View {
    private typealias D = PhoneTheme.Drawer
    let action: PhoneDrawerStageAction
    let row: PhoneDrawerRow
    let machine: String
    let open: @MainActor () -> Void

    var body: some View {
        let color = PhoneStageChip.color(action.stage)
        let words = [action.title, row.workspace.name, machine, action.detail].filter { !$0.isEmpty }
        Button(action: open) {
            HStack(spacing: D.sectionBottom) {
                Image(systemName: PhoneStageChip.symbol(action.stage))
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
