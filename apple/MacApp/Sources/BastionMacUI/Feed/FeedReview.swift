import BastionKit
import SwiftUI

/// The latest Git snapshot has no event time. Keep it separate from the Feed's dated rows.
struct FeedReview: Equatable {
    /// A workspace can be replaced under the same branch name while the stream stays open.
    struct Source: Equatable {
        let welcome: Data
        let generation: Int
        let epoch: UInt32
        let workspaceCreated: UInt64
        let projectID: String
        let projectCreated: UInt64
        let organization: String
        let base: Data

        @MainActor init?(_ selection: WorkSelection, in app: AppModel?) {
            guard let app, let machine = LiveMachineTarget.resolve(selection.hostID, in: app),
                  let host = app.hosts[selection.hostID], let epoch = host.state.epoch,
                  let generation = app.dashboardGeneration(selection.hostID),
                  let project = selection.project, project.kind == .git, !project.chief,
                  project.projectID == selection.workspace.projectID else { return nil }
            welcome = Data(machine.welcome.utf8)
            self.generation = generation
            self.epoch = epoch
            workspaceCreated = selection.workspace.createdMs
            projectID = project.projectID
            projectCreated = project.createdMs
            organization = project.organizationID
            base = Data(project.settings.baseBranch.utf8)
        }
    }

    let visit: UUID
    let revision: UUID
    let changes: String?
    let checks: String?

    init?(_ git: BNGitState, page: ChatPageReview, visit: UUID, revision: UUID) {
        guard git.fetchError.isEmpty else { return nil }
        self.visit = visit
        self.revision = revision
        // The chat page also supports a standalone diff. Feed only shows lines from this Git state.
        changes = git.hasLinesAdded && git.hasLinesRemoved ? page.changes : nil
        let request = git.pullRequest
        if !git.noOrigin, let counts = page.checks,
           request.checks.count(where: { $0.state == .passed }) <= request.checksPassed,
           request.checks.count(where: { $0.state == .failed }) <= request.checksFailed,
           request.checks.count(where: { $0.state == .pending }) <= request.checksPending {
            var words = [request.state == .draft ? "Draft PR #\(request.number)" : "Open PR #\(request.number)"]
            // The totals precede the host's cut. Skipped and cancelled checks are outside them.
            if request.checksPassed > 0 || request.checksFailed > 0 || request.checksPending > 0 {
                words.append(counts)
                if request.checksFailed > 0 { words.append("\(request.checksFailed) failed") }
                if request.checksPending > 0 { words.append("\(request.checksPending) pending") }
            }
            checks = words.joined(separator: " · ")
        } else {
            checks = nil
        }
        guard changes != nil || checks != nil else { return nil }
    }
}

struct FeedReviewLinks: View {
    let review: FeedReview
    let open: (DrawerKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let changes = review.changes { link("Changes", changes, .changes, "feed.changes") }
            if let checks = review.checks { link("Checks", checks, .checks, "feed.checks") }
        }
        .buttonStyle(.link)
        .font(DashboardLook(Theme.style).ui(12, .medium))
    }

    private func link(_ title: String, _ detail: String, _ drawer: DrawerKind, _ id: String) -> some View {
        Button { open(drawer) } label: {
            Text(verbatim: "\(title) · \(detail)")
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel(Text(verbatim: "\(title), \(detail)"))
        .accessibilityIdentifier(id)
    }
}
