import BastionKit
import Foundation

// The Ship sheet's rules (CONTRACTS-6.md 5.2 to 5.7): where a workspace stands on its way to its base branch, what
// its pull request shows, and which step is next. The view holds none of them.

/// What the Ship sheet of one workspace shows, from the host.
struct PhoneShipValues: Equatable, Sendable {
    var workspace: PhoneWorkspace
    /// Empty when the host has not said which project holds it.
    var projectID = ""
    /// The base branch of the project, "main" when it names none.
    var base = "main"
    /// The last state of the workspace's `git:` stream; nil until it answers.
    var git: BNGitState?
    /// Why the host ended the `git:` stream (a plain folder, a workspace that is not ready); nil while it runs.
    var gitEnded: String?
    /// 5.1: the project has a GitHub origin and its organization a GitHub login. Else no PR command can work.
    var gitHub = true
    /// The connection of the host is ready: every button is off while it is not.
    var connected = true
    /// The titles of the workspace's chats, newest first, for the title and the body of a new PR (5.3).
    var chatTitles: [String] = []
    /// A closed sheet leaves its Git state cached. Only a live watch can describe the current branch.
    var watchingBranch = true
}

/// What the Ship sheet does. Each throws a `PhoneCreateError` with the host's words.
struct PhoneShipActions {
    /// `read_pull_request` (5.7.2): the body, comments, reviews and checks.
    var read: @MainActor () async throws -> BNPullRequestDetails = { BNPullRequestDetails() }
    /// `refresh_pull_request` (5.7.3): GitHub is asked now; the `git:` stream shows the answer.
    var refresh: @MainActor () async throws -> Void = {}
}

enum PhoneShip {
    // MARK: The pull request

    /// The pull request the sheet shows: the `git:` stream's (live), else the one `read_pull_request` gave.
    static func pullRequest(git: BNGitState?, details: BNPullRequestDetails?) -> BNPullRequest? {
        if let git, git.hasPullRequest { return git.pullRequest }
        if let details, details.hasPullRequest { return details.pullRequest }
        return nil
    }

    static func isOpen(_ pullRequest: BNPullRequest?) -> Bool {
        pullRequest?.state == .open || pullRequest?.state == .draft
    }

    /// The word of the state of a PR, as GitHub's chip says it.
    static func stateWord(_ state: BNPullRequestState) -> String {
        switch state {
        case .open: "Open"
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed"
        case .unspecified, .UNRECOGNIZED: "Unknown"
        }
    }

    /// GitHub's `reviewDecision` in words; nil when no review is asked for.
    static func reviewWord(_ decision: String) -> String? {
        switch decision {
        case "APPROVED": "Approved"
        case "CHANGES_REQUESTED": "Changes requested"
        case "REVIEW_REQUIRED": "Review required"
        default: nil
        }
    }

    /// What a review did, after its author's name ("approved").
    static func reviewVerb(_ state: String) -> String {
        switch state {
        case "APPROVED": "approved"
        case "CHANGES_REQUESTED": "requested changes"
        case "DISMISSED": "was dismissed"
        case "PENDING": "is writing a review"
        default: "reviewed"
        }
    }

    /// "3 passed · 1 failed · 2 running", counted by the host before its cut (5.4 rule 5). Nil with no check.
    static func checksLine(_ pullRequest: BNPullRequest) -> String? {
        var parts: [String] = []
        if pullRequest.checksPassed > 0 { parts.append("\(pullRequest.checksPassed) passed") }
        if pullRequest.checksFailed > 0 { parts.append("\(pullRequest.checksFailed) failed") }
        if pullRequest.checksPending > 0 { parts.append("\(pullRequest.checksPending) running") }
        // The three host counters omit cancelled and skipped checks.
        let rows = pullRequest.checks
        let skipped = rows.count { $0.state == .skipped }
        let cancelled = rows.count { $0.state == .cancelled }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        if cancelled > 0 { parts.append("\(cancelled) cancelled") }
        if rows.contains(where: { ![BNCheckState.passed, .failed, .pending, .skipped, .cancelled].contains($0.state) }) {
            parts.append("Status unknown")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Concise summary for the collapsible Checks row: "All 3 passed" when clean, else `checksLine`.
    static func checksSummary(_ pullRequest: BNPullRequest) -> String? {
        guard !pullRequest.checks.isEmpty || pullRequest.checksFailed > 0 || pullRequest.checksPending > 0
                || pullRequest.checksPassed > 0 else { return nil }
        return PhoneShipTrack.Checks(pullRequest).summary
    }

    /// Mobbin GitHub iOS pattern: passing checks start collapsed; failed or running checks open inline at once.
    static func checksOpenByDefault(_ pullRequest: BNPullRequest) -> Bool {
        pullRequest.checksFailed > 0 || pullRequest.checksPending > 0
    }

    // MARK: The merge

    /// Why "Merge" is off now, in the order the host checks (5.7.1 rules 4 and 5); nil when it takes a tap. The
    /// host checks again and refuses with its own words: this only spares a tap that cannot work.
    static func mergeOff(_ pullRequest: BNPullRequest, git: BNGitState?, base: String) -> String? {
        if pullRequest.state == .draft { return "A draft cannot be merged. Mark it ready for review on GitHub first." }
        if pullRequest.conflicts || pullRequest.mergeState == "DIRTY" { return "It has conflicts with \(base). Ask the agent to resolve them." }
        if pullRequest.checksFailed > 0 { return pullRequest.checksFailed == 1 ? "A check failed." : "\(pullRequest.checksFailed) checks failed." }
        if pullRequest.checksPending > 0 { return WorkspaceAction.checksRunning + "." }
        if let git, git.unpushed > 0 { return "Push first: GitHub merges only the last commit of this branch." }
        switch pullRequest.mergeState {
        case "", "CLEAN", "HAS_HOOKS", "UNSTABLE": return nil
        case "BEHIND": return "The branch is behind \(base). Update it on GitHub first."
        case "BLOCKED":
            return pullRequest.reviewDecision == "APPROVED"
                ? "GitHub blocks it: a rule of \(base) is not met yet." : "GitHub blocks it until a review approves it."
        default: return "GitHub does not allow this merge yet."
        }
    }

    /// The three ways GitHub merges, in the order of its own button.
    static let methods: [BNMergeMethod] = [.squash, .merge, .rebase]

    /// The short name of a way to merge, for the picker.
    static func methodName(_ method: BNMergeMethod) -> String {
        switch method {
        case .merge: "Merge"
        case .rebase: "Rebase"
        default: "Squash"
        }
    }

    /// The words of the button and of the confirmation, as GitHub's.
    static func mergeLabel(_ method: BNMergeMethod) -> String {
        switch method {
        case .merge: "Create a merge commit"
        case .rebase: "Rebase and merge"
        default: "Squash and merge"
        }
    }

    /// What a way to merge does to `base`.
    static func methodDetail(_ method: BNMergeMethod, base: String) -> String {
        switch method {
        case .merge: "Every commit lands in \(base), with a merge commit."
        case .rebase: "Every commit lands in \(base) one by one, with no merge commit."
        default: "Every commit lands in \(base) as one commit."
        }
    }

    /// The question of the confirmation.
    static func mergeQuestion(_ method: BNMergeMethod, number: UInt32, base: String) -> String {
        "\(mergeLabel(method)) pull request #\(number) into \(base)?"
    }

    // MARK: The next step

    /// Where a workspace stands on its way to its base, from the `git:` stream and its PR.
    enum Step: Equatable, Sendable {
        /// No PR (or a closed one) and a commit to propose: Create pull request.
        case create
        /// No PR and nothing to propose yet.
        case nothingYet
        /// An open or draft PR: Merge, off with its reason.
        case merge(off: String?)
        case merged
    }

    static func step(_ pullRequest: BNPullRequest?, git: BNGitState?, base: String) -> Step {
        if let pullRequest, pullRequest.state == .merged { return .merged }
        if let pullRequest, isOpen(pullRequest) { return .merge(off: mergeOff(pullRequest, git: git, base: base)) }
        guard let git else { return .nothingYet }
        return git.ahead > 0 || git.unpushed > 0 ? .create : .nothingYet
    }

    /// The four marks of the design's track, from a branch to its base: Build, PR, Review, Merge. The index of the
    /// one where the work is; 4 once merged.
    static func track(_ step: Step) -> Int {
        switch step {
        case .nothingYet: 0
        case .create: 1
        case .merge(let off): off == nil ? 3 : 2
        case .merged: 4
        }
    }

    static let trackLabels = ["Build", "PR", "Review", "Merge"]

    // MARK: A new pull request (5.3)

    /// The title of a new PR: the title of the newest chat, cut at `PR_TITLE_MAX`.
    static func defaultTitle(_ chatTitles: [String], workspace: String) -> String {
        let title = chatTitles.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? workspace
        return String(clean(title).prefix(Limits.prTitleMax))
    }

    /// "Made with Bastion." and the titles of the chats, each in a code span, so an `@name` in a title notifies
    /// nobody. A backtick would end the span: it becomes a quote.
    static func defaultBody(_ chatTitles: [String]) -> String {
        let titles = chatTitles.map { clean($0).replacingOccurrences(of: "`", with: "'") }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { return "Made with Bastion." }
        return "Made with Bastion.\n\nChats:\n" + titles.map { "- `\($0)`" }.joined(separator: "\n")
    }

    /// Why Create is off for this title and body (5.3); nil when the host takes them.
    static func createOff(title: String, body: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Give it a title." }
        if trimmed.count > Limits.prTitleMax { return "The title is longer than \(Limits.prTitleMax) characters." }
        if trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "The title holds a line break." }
        if body.utf8.count > Limits.prBodyMaxBytes { return "The description is longer than \(Limits.prBodyMaxBytes / 1024) KB." }
        return nil
    }

    /// One line, with no control character: a chat title can hold a line break.
    private static func clean(_ text: String) -> String {
        String(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : Character($0) })
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: The row of the Chats sheet

    /// What the row of the Chats sheet says of the workspace's PR: from the `git:` stream once it is watched, else
    /// from the workspace's stage, which the host sends for every workspace.
    struct Summary: Equatable, Sendable {
        enum Tone: Equatable, Sendable { case plain, ready, working, merged, failed }
        var title: String
        var detail: String
        var tone: Tone
    }

    /// Only describes the review. The live sheet still checks the exact commit before a merge.
    static func readyToMerge(_ git: BNGitState) -> Bool {
        let pull = git.pullRequest
        return git.hasPullRequest && !git.noOrigin && git.fetchError.isEmpty && git.prError.isEmpty && git.uncommitted == 0
            && pull.state == .open && reference(pull.url) == pull.number && !pull.mergeState.isEmpty
            && (pull.reviewDecision.isEmpty || pull.reviewDecision == "APPROVED")
            && mergeOff(pull, git: git, base: "") == nil && PhoneShipTrack.Checks(pull).permitsMerge
    }

    static func summary(git: BNGitState?, stage: BNWorkspaceStage?) -> Summary {
        if let git, git.noOrigin || !git.fetchError.isEmpty || !git.prError.isEmpty {
            return Summary(title: "Pull request", detail: "Status unavailable", tone: .plain)
        }
        if let git, git.hasPullRequest {
            let pullRequest = git.pullRequest
            let title = "Pull request #\(pullRequest.number)"
            switch pullRequest.state {
            case .merged: return Summary(title: title, detail: "Merged", tone: .merged)
            case .closed: return Summary(title: title, detail: "Closed", tone: .plain)
            default: break
            }
            if pullRequest.conflicts || pullRequest.mergeState == "DIRTY" {
                return Summary(title: title, detail: "Conflicts with the base branch", tone: .failed)
            }
            let report = PhoneShipTrack.Checks(pullRequest)
            if report.state == .failed { return Summary(title: title, detail: report.summary, tone: .failed) }
            if report.state == .pending { return Summary(title: title, detail: report.summary, tone: .working) }
            if pullRequest.state == .draft { return Summary(title: title, detail: "Draft", tone: .plain) }
            if !report.permitsMerge { return Summary(title: title, detail: report.summary, tone: .plain) }
            guard (stage == nil || stage == .readyToMerge) && readyToMerge(git) else {
                let review = pullRequest.reviewDecision
                let detail = review == "APPROVED" ? nil : reviewWord(review)
                return Summary(title: title, detail: detail ?? "In review", tone: .working)
            }
            let checks = checksLine(pullRequest).map { $0 + " · " } ?? ""
            return Summary(title: title, detail: checks + "ready to merge", tone: .ready)
        }
        if let git, git.ahead > 0, stage != .readyForPr {
            return Summary(title: "Pull request", detail: git.ahead == 1 ? "1 commit, no pull request yet" : "\(git.ahead) commits, no pull request yet", tone: .plain)
        }
        switch stage {
        case .readyForPr?: return Summary(title: "Pull request", detail: "Ready for a pull request", tone: .ready)
        case .inReview?: return Summary(title: "Pull request", detail: "In review", tone: .working)
        case .readyToMerge? where git == nil: return Summary(title: "Pull request", detail: "Ready to merge", tone: .ready)
        case .merged?: return Summary(title: "Pull request", detail: "Merged", tone: .merged)
        default: return Summary(title: "Pull request", detail: "Checks, review and merge", tone: .plain)
        }
    }

    // MARK: Times

    /// "2h" for a GitHub time ("2026-12-05T10:00:00Z", maybe with a fraction or an offset); empty for none.
    static func age(_ time: String, now: Date) -> String {
        guard let date = date(time) else { return "" }
        return PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince(date))))
    }

    static func date(_ time: String) -> Date? {
        guard !time.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: time) { return date }
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fraction.date(from: time)
    }

    /// The comments and reviews of a PR in one thread, oldest first. A review with no words and no verdict
    /// ("COMMENTED" with an empty body: the frame of comments on lines) says nothing here and is left out.
    struct Entry: Identifiable, Equatable, Sendable {
        var id: String
        var author: String
        /// "commented", "approved"…
        var verb: String
        var time: String
        var body: String
        /// A review's verdict, for its color.
        var review: String?
    }

    static func thread(_ details: BNPullRequestDetails) -> [Entry] {
        var entries: [Entry] = []
        for (index, comment) in details.comments.enumerated() {
            entries.append(Entry(id: "c\(index)", author: comment.author, verb: "commented", time: comment.createdAt, body: comment.body))
        }
        for (index, review) in details.reviews.enumerated() {
            if review.state == "COMMENTED" && review.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            entries.append(
                Entry(id: "r\(index)", author: review.author, verb: reviewVerb(review.state), time: review.submittedAt, body: review.body, review: review.state))
        }
        // Stable: two entries of the same time keep GitHub's order.
        return entries.enumerated().sorted { left, right in
            let l = date(left.element.time) ?? .distantPast
            let r = date(right.element.time) ?? .distantPast
            return l == r ? left.offset < right.offset : l < r
        }.map(\.element)
    }
}
