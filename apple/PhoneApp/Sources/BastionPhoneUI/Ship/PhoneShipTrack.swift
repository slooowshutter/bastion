import BastionKit
import SwiftUI

// A3168. The track describes this branch. Neither the workspace list's
// counts nor a previous read of a pull request can replace its Git watch.
struct PhoneShipTrack {
    enum Mark: String {
        case done = "complete"
        case current = "current"
        case later = "next"
        case unknown = "not reported"
    }

    struct Changes: Equatable {
        let added: Int
        let removed: Int

        var spoken: String { "Changes, " + PhoneFormat.spokenCounts(added: added, removed: removed) }
    }

    /// GitHub's totals precede the detail cut. Missing rows cannot prove that all checks passed.
    struct Checks {
        let state: BNCheckState
        let summary: String

        init(_ pull: BNPullRequest) {
            let rows = pull.checks
            let failed = rows.count { $0.state == .failed }
            let running = rows.count { $0.state == .pending }
            let passed = rows.count { $0.state == .passed }
            let complete = failed == pull.checksFailed && running == pull.checksPending && passed == pull.checksPassed
                && !rows.contains(where: { $0.name.isEmpty }) && Set(rows.map(\.name)).count == rows.count
            if failed > 0 || pull.checksFailed > 0 { state = .failed }
            else if running > 0 || pull.checksPending > 0 { state = .pending }
            else if complete && passed > 0 && passed == rows.count { state = .passed }
            else { state = .unspecified }

            if !complete {
                if let totals = PhoneShip.checksLine(pull), pull.checksFailed > 0 || pull.checksPending > 0 {
                    summary = totals + " · Details incomplete"
                } else {
                    summary = "Check details incomplete"
                }
            } else if rows.isEmpty {
                summary = "No checks reported"
            } else if failed + running + passed == rows.count {
                summary = PhoneShip.checksSummary(pull) ?? "Check status unknown"
            } else {
                var parts: [String] = []
                if failed + running + passed > 0, let totals = PhoneShip.checksLine(pull) { parts.append(totals) }
                let skipped = rows.count { $0.state == .skipped }
                let cancelled = rows.count { $0.state == .cancelled }
                if skipped > 0 { parts.append("\(skipped) skipped") }
                if cancelled > 0 { parts.append("\(cancelled) cancelled") }
                if failed + running + passed + skipped + cancelled != rows.count { parts.append("Status unknown") }
                summary = parts.joined(separator: " · ")
            }
        }
    }

    let marks: [Mark]
    let stage: BNWorkspaceStage
    let title: String
    let changes: Changes?
    let next: String?

    init?(_ values: PhoneShipValues, details: BNPullRequestDetails? = nil, method: BNMergeMethod = .squash) {
        guard values.watchingBranch, values.connected, values.gitHub, values.gitEnded == nil,
            let git = values.git, !git.branch.isEmpty, git.branch.utf8.elementsEqual(values.workspace.branch.utf8),
            !git.noOrigin, git.fetchError.isEmpty, git.prError.isEmpty
        else { return nil }
        let pull = git.hasPullRequest ? git.pullRequest : nil
        if let details, details.hasPullRequest, details.pullRequest.number != pull?.number { return nil }
        if let pull {
            guard pull.number > 0, PhoneShip.isOpen(pull) || pull.state == .closed || pull.state == .merged else { return nil }
        }
        if git.hasLinesAdded, git.hasLinesRemoved {
            changes = Changes(added: Int(git.linesAdded), removed: Int(git.linesRemoved))
        } else {
            changes = nil
        }

        let step = PhoneShip.step(pull, git: git, base: values.base)
        var current = PhoneShip.track(step)
        // A merge button can be enabled before GitHub returns its verdict.
        // Only a reported approval and passing checks earn a review checkmark.
        let review = PhoneShip.track(.merge(off: WorkspaceAction.checksRunning))
        let confirmed = pull.map { $0.reviewDecision == "APPROVED" && Checks($0).state == .passed } ?? false
        switch step {
        case .nothingYet:
            next = "No commits to propose yet. Once the agent commits on this branch, Create pull request appears here."
        case .create:
            next = "Review the title and description before publishing. The pull request includes only committed changes."
        case .merge(let off):
            if pull?.state == .draft {
                current = PhoneShip.track(.create)
            } else if !confirmed || pull?.mergeState.isEmpty == true {
                current = review
            }
            if off != nil {
                next = nil // The pinned button already explains the blocker.
            } else if current == review {
                next = "Confirm the review status and checks on GitHub before merging."
            } else {
                next = PhoneShip.methodDetail(method, base: values.base)
            }
        case .merged:
            next = nil
        }
        stage = PhoneStageChip.pipeline[current]
        title = pull?.state == .draft ? "Draft pull request" : PhoneStageChip.word(stage) ?? "Branch status"
        marks = PhoneShip.trackLabels.indices.map { index in
            if index == review, step == .merged, !confirmed { return .unknown }
            return index < current ? .done : index == current ? .current : .later
        }
    }

    var spoken: String {
        zip(PhoneShip.trackLabels, marks).map { "\($0) \($1.rawValue)" }.joined(separator: ", ")
    }
}

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship

struct PhoneShipTrackView: View {
    let track: PhoneShipTrack

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(PhoneShip.trackLabels.indices, id: \.self) { index in
                    VStack(spacing: S.gap / 2) {
                        HStack(spacing: 0) {
                            line(after: index - 1)
                            marker(track.marks[index])
                            line(after: index)
                        }
                        label(index).fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: S.gap / 2) {
                ForEach(PhoneShip.trackLabels.indices, id: \.self) { index in
                    HStack(spacing: S.gap) {
                        marker(track.marks[index])
                        label(index)
                    }
                }
            }
        }
        .padding(.top, S.sectionTop)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: track.spoken))
        .accessibilityIdentifier("ship.track")
    }

    private func line(after index: Int) -> some View {
        let visible = index >= 0 && index < track.marks.count - 1
        return Rectangle()
            .fill(visible && track.marks[index] == .done ? S.pine : C.lineStrong)
            .frame(height: PhoneTheme.Metric.hairline)
            .opacity(visible ? 1 : 0)
    }

    private func marker(_ mark: PhoneShipTrack.Mark) -> some View {
        Circle()
            .fill(mark == .done ? S.pine : mark == .current ? C.text : C.hover)
            .frame(width: S.chipHeight, height: S.chipHeight)
            .overlay {
                switch mark {
                case .done:
                    Image(systemName: "checkmark").font(.system(size: S.branchSize, weight: .bold)).foregroundStyle(.white)
                case .unknown:
                    Image(systemName: "questionmark").font(.system(size: S.branchSize, weight: .bold)).foregroundStyle(C.soft)
                case .current, .later:
                    Circle().fill(mark == .current ? C.onText : C.faint).frame(width: S.gap / 2, height: S.gap / 2)
                }
            }
    }

    private func label(_ index: Int) -> some View {
        let current = track.marks[index] == .current
        return Text(PhoneShip.trackLabels[index])
            .phoneFont(S.captionSize, current ? .semibold : .medium)
            .foregroundStyle(current ? C.text : C.soft)
    }
}
