import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship
private typealias M = PhoneTheme.Metric

private struct PhoneShipRouteKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (PhoneRootSheet) -> Void)? = nil
}

extension EnvironmentValues {
    var phoneShipRoute: (@MainActor @Sendable (PhoneRootSheet) -> Void)? {
        get { self[PhoneShipRouteKey.self] }
        set { self[PhoneShipRouteKey.self] = newValue }
    }
}

extension PhoneShip {
    /// Only the two rows that name the pull request itself. A preview or check may point elsewhere.
    static func reference(in progress: BNWorkspaceProgress) -> UInt32? {
        var result: UInt32?
        for step in progress.left where step.id == "pr_open" || step.id == "merge" {
            guard let number = reference(step.url) else { continue }
            if let result, result != number { return nil }
            result = number
        }
        return result
    }

    static func reference(_ address: String) -> UInt32? {
        guard let link = ChiefLinks.pullRequest(address), link.url.host?.lowercased() == "github.com",
            link.url.port == nil, link.label.hasPrefix("PR #"),
            let number = UInt32(link.url.lastPathComponent), number > 0 else { return nil }
        return number
    }

    @MainActor
    static func target(on hosts: [PhoneHost], _ key: PhoneGitKey) -> PhoneArchiveTarget? {
        guard PhoneChangesEntry.available(key, on: hosts),
            let host = hosts.first(where: { $0.id == key.recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
            PhoneRoot.hasGitHub(host.work.projects.first { $0.projectID == space.projectID }, in: host.work)
        else { return nil }
        return PhoneArchiveTarget(space, on: host)
    }

    /// The open Ship sheet has a Git stream of its own. Progress can trail the confirmed merge.
    @MainActor
    static func mergedTarget(on hosts: [PhoneHost], _ key: PhoneGitKey, git: PhoneGit?, pull: BNPullRequest) -> PhoneArchiveTarget? {
        guard pull.state == .merged, pull.number > 0, git?.ended == nil,
            let state = git?.state, state.prError.isEmpty, state.hasPullRequest,
            state.pullRequest.state == .merged, state.pullRequest.number == pull.number,
            let target = target(on: hosts, key), state.branch.isEmpty || state.branch == target.branch
        else { return nil }
        return target
    }
}

struct PhoneShipBar: View {
    struct Info {
        let target: PhoneArchiveTarget
        let stage: BNWorkspaceStage
        let number: UInt32?
        let title: String
        let detail: String
        let spokenDetail: String
        var checks: CheckSource?
        var progress: PhoneCompactProgress?
        var proposedStep: PhoneDrawerStageAction?
        var nextAction: String { proposedStep?.title ?? "Details" }

        /// Progress can still describe a stage after a chat starts or the branch changes.
        /// Name a proposed step only when the drawer's shortcut and this chat agree.
        @MainActor private static func suggestion(
            on host: PhoneHost, hosts: [PhoneHost], values: ChatValues, progress: BNWorkspaceProgress, git: BNGitState?
        ) -> PhoneDrawerStageAction? {
            guard progress.stage == .readyForPr || progress.stage == .readyToMerge,
                  values.recordID?.utf8.elementsEqual(host.id.utf8) == true, host.host.epoch != nil,
                  hosts.count(where: { $0.record.firstHostID == host.record.firstHostID }) == 1,
                  values.workspace.state == .idle || values.workspace.state == .unread,
                  let space = host.work.workspaces.first(where: { $0.workspaceID == progress.workspaceID }),
                  space.createdMs > 0, space.createdMs == UInt64(exactly: values.workspace.created),
                  space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
                  space.workspaceID.utf8.elementsEqual(values.workspace.id.utf8),
                  space.projectID.utf8.elementsEqual(values.projectID.utf8),
                  space.branch.utf8.elementsEqual(values.workspace.branch.utf8),
                  let project = host.work.projects.first(where: { $0.projectID == space.projectID }),
                  project.settingsError.isEmpty, let repository = GitHubOrigin.repository(project.originURL), !project.organizationID.isEmpty,
                  host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
                  host.work.chats.count(where: { $0.chatID == values.chatID }) == 1,
                  !host.work.chats.contains(where: {
                      $0.workspaceID == space.workspaceID && ($0.pendingApprovals > 0 || $0.queued > 0 || $0.hasRetry
                          || !$0.continueAtReset.isEmpty || ($0.state != .idle && $0.state != .exited))
                  }) else { return nil }
            if let git, git.noOrigin || !git.fetchError.isEmpty || !git.branch.utf8.elementsEqual(space.branch.utf8) { return nil }
            let menu = PhoneWorkspaceMenu(space, on: host, terminal: nil, progress: progress)
            let steps = Dictionary(grouping: progress.left, by: \.id)
            guard let action = menu.stageAction, steps.values.allSatisfy({ $0.count == 1 }),
                  ["agent_done", "committed", "questions"].allSatisfy({ steps[$0]?.first?.state == .done }) else { return nil }
            if action.stage == .readyForPr {
                guard ["pr_open", "merge"].allSatisfy({ steps[$0]?.first?.url.isEmpty == true }) else { return nil }
            } else {
                guard let number = PhoneDrawerReview(progress, menu: menu, project: project, epoch: host.host.epoch)?.number
                else { return nil }
                if let pull = git?.pullRequest {
                    guard pull.url == "https://github.com/\(repository)/pull/\(number)", !pull.mergeState.isEmpty,
                          pull.checks.allSatisfy({ $0.state == .passed || $0.state == .skipped }) else { return nil }
                }
            }
            return action
        }

        @MainActor
        static func current(on hosts: [PhoneHost], _ key: PhoneGitKey, values: ChatValues, git: BNGitState?) -> Self? {
            guard !values.running, !values.blocks.isEmpty, values.retry == nil,
                let tab = values.tabs.first(where: \.selected), tab.state != .working, tab.state != .needsYou,
                let target = PhoneShip.target(on: hosts, key), target.branch == values.workspace.branch,
                target.projectID == values.projectID,
                let host = hosts.first(where: { $0.id == key.recordID }),
                let chat = host.work.chats.first(where: { $0.chatID == values.chatID }),
                chat.workspaceID == key.workspaceID, chat.pendingApprovals == 0, chat.state == .idle || chat.state == .exited,
                let progress = host.work.progress[key.workspaceID],
                PhoneRoot.chatStage(on: hosts, key, values: values, git: git) != nil
            else { return nil }
            let pull = git.flatMap { $0.hasPullRequest ? $0.pullRequest : nil }
            let reported = PhoneShip.reference(in: progress)
            if let pull, let reported, pull.number != reported { return nil }
            let number = progress.stage == .readyForPr ? nil : reported ?? pull.flatMap { pr in
                PhoneShip.reference(pr.url) == pr.number ? pr.number : nil
            }
            let title: String
            switch progress.stage {
            case .readyForPr: title = "Ready for a pull request"
            case .inReview: title = "In review"
            case .readyToMerge: title = "Ready to merge"
            case .merged: title = "Merged"
            default: return nil
            }
            let counts: (Int, Int)?
            if let git, git.hasLinesAdded, git.hasLinesRemoved {
                counts = (Int(git.linesAdded), Int(git.linesRemoved))
            } else if progress.hasLinesAdded, progress.hasLinesRemoved {
                counts = (Int(progress.linesAdded), Int(progress.linesRemoved))
            } else { counts = nil }
            let detail: String
            var spoken: String?
            if let checks = pull.flatMap(PhoneShip.checksSummary) {
                detail = checks
            } else if progress.stage != .readyForPr, let ci = progress.left.first(where: { $0.id == "ci" }) {
                switch ci.state {
                case .done: detail = "Checks passed"
                case .notDone: detail = ci.text
                default: detail = "Checks unavailable"
                }
            } else if let (added, removed) = counts {
                detail = "+\(PhoneFormat.count(added)) −\(PhoneFormat.count(removed))"
                spoken = PhoneFormat.spokenCounts(added: added, removed: removed)
            } else if progress.stage == .readyForPr, let ahead = git?.ahead, ahead > 0 {
                detail = ahead == 1 ? "1 commit" : "\(ahead) commits"
            } else {
                detail = progress.next
            }
            func note(_ text: String) -> String {
                [number.map { "PR #\($0)" } ?? "", text].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            return Self(
                target: target, stage: progress.stage, number: number, title: title,
                detail: note(detail), spokenDetail: note(spoken ?? detail),
                progress: PhoneCompactProgress(progress.stage, number: number, waiting: progress.waitsOn == .you,
                                               checksRunning: (pull?.checksPending ?? 0) > 0),
                proposedStep: suggestion(on: host, hosts: hosts, values: values, progress: progress, git: git))
        }
    }

    let info: Info
    var availableHeight: CGFloat = 0
    let open: @MainActor (PhoneRootSheet) -> Void
    @State private var expanded = false

    private var mark: (icon: String, color: Color) {
        switch info.stage {
        case .readyToMerge: ("checkmark.circle", S.pine)
        case .merged: ("arrow.triangle.merge", C.accent)
        case .inReview: ("clock", C.amber)
        default: ("arrow.triangle.pull", C.accent)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            if expanded, let source = info.checks {
                PhoneShipBarChecks(source: source, height: availableHeight)
            }
        }
        .phoneFont(S.icon)
        .buttonStyle(PhonePlainStyle())
        .padding(.horizontal, S.gap)
        .padding(.vertical, PhoneTheme.Workspaces.rowLineGap)
        .background(RoundedRectangle(cornerRadius: S.cardRadius).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: S.cardRadius).stroke(C.line))
        .padding(.horizontal, PhoneTheme.Composer.side)
        .padding(.bottom, PhoneTheme.Composer.bottom)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.ship")
    }

    private func label(showAction: Bool) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: mark.icon).foregroundStyle(mark.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Text(verbatim: info.title).phoneFont(S.rowSize, .semibold).foregroundStyle(C.text).lineLimit(2)
                if !info.detail.isEmpty {
                    Text(verbatim: info.detail).phoneFont(S.captionSize).foregroundStyle(C.soft).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showAction {
                Text(verbatim: info.nextAction)
                    .phoneFont(S.detailSize, .semibold)
                    .foregroundStyle(info.proposedStep?.stage == .readyToMerge ? S.pine : C.accent)
                    .fixedSize()
            } else if info.stage != .merged {
                Image(systemName: "chevron.right").foregroundStyle(C.soft).accessibilityHidden(true)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: S.gap) {
            Button {
                expanded = false
                open(.ship(info.target.id))
            } label: {
                ViewThatFits(in: .horizontal) {
                    if info.stage != .merged { label(showAction: true) }
                    label(showAction: false)
                }
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: [info.title, info.spokenDetail, info.stage == .merged ? "" : info.nextAction]
                .filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityHint("Opens Ship for review before any changes.")
            .accessibilityIdentifier("chat.ship.open")
            if info.checks != nil {
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(C.soft)
                        .frame(width: M.tap, height: M.tap)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(expanded ? "Hide checks" : "Show checks")
                .accessibilityIdentifier("chat.ship.toggle")
            }
            if info.stage == .merged {
                Divider().frame(height: S.chipHeight)
                Button("Archive") {
                    expanded = false
                    open(.archive(info.target))
                }
                    .phoneFont(S.rowSize, .semibold)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityHint("Review what will be archived before confirming")
                    .accessibilityIdentifier("chat.ship.archive")
            }
        }
    }
}
