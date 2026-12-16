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
    let hasCheckDetails: Bool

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
        hasCheckDetails = checks != nil && !request.checks.isEmpty
    }

    struct Check: Equatable, Identifiable {
        let name: String
        let status: String

        var id: String { name }
    }

    /// The host counts before cutting the list. Never infer totals or build a timeline from these rows.
    static func checkRows(_ git: BNGitState, now: Date) -> [Check] {
        let checks = git.pullRequest.checks
        let names = Dictionary(grouping: checks, by: \.name)
        return checks.enumerated().compactMap { index, check in
            let name = check.name
            guard names[name]?.count == 1, !name.isEmpty, !BastionID.isValid(name),
                  name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil,
                  !ToolCallText.sensitive(name), ChatRows.mark(name) == name else { return nil }
            switch check.state {
            case .passed, .failed, .pending, .skipped, .cancelled: break
            default: return nil
            }
            // Filtering a name must never move its timing onto a different check.
            let duration = git.checkDuration(at: index, now: now)
            let word = check.state == .pending && duration == nil ? "pending" : CheckInfo(check).state.word
            let state = word.prefix(1).uppercased() + word.dropFirst()
            return Check(name: name, status: state + (duration.map { ", " + $0 } ?? ""))
        }
    }
}

struct FeedReviewLinks: View {
    let review: FeedReview
    let currentChecks: (@MainActor () -> [FeedReview.Check]?)?
    let open: (DrawerKind) -> Void
    @State private var expanded: FeedReview?

    init(review: FeedReview, currentChecks: (@MainActor () -> [FeedReview.Check]?)? = nil, open: @escaping (DrawerKind) -> Void) {
        self.review = review
        self.currentChecks = currentChecks
        self.open = open
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let changes = review.changes { link("Changes", changes, .changes, "feed.changes") }
            if let checks = review.checks {
                link("Checks", checks, .checks, "feed.checks")
                if review.hasCheckDetails, let currentChecks { disclosure(currentChecks) }
            }
        }
        .buttonStyle(.link)
        .font(DashboardLook(Theme.style).ui(12, .medium))
    }

    @ViewBuilder private func disclosure(_ current: @escaping @MainActor () -> [FeedReview.Check]?) -> some View {
        let rows = expanded == review ? current() : nil
        Button(rows == nil ? "Show current checks" : "Hide current checks") {
            guard current() != nil else { return }
            expanded = expanded == review ? nil : review
        }
        .accessibilityValue(rows == nil ? "Collapsed" : "Expanded")
        .accessibilityIdentifier("feed.checks.details")
        .onDisappear { expanded = nil }
        if let rows {
            if rows.isEmpty { Text("No displayable check details.") }
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: row.name).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(verbatim: row.status).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(row.name), \(row.status)"))
                .privacySensitive()
            }
        }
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
