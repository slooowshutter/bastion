import BastionKit
import Foundation

// The pull requests of the sample workspaces: the pictures of the Ship sheet, its tests, and the fixture host's
// `git:` streams and PR commands. Logins and links are made up.

enum PhoneShipSample {
    /// The time of the pictures.
    static let now = Date(timeIntervalSince1970: 1_794_500_000)
    static let repository = "https://github.com/bastion-sample/bastion"

    static func check(_ name: String, _ state: BNCheckState) -> BNCheck {
        var check = BNCheck()
        check.name = name
        check.state = state
        check.url = repository + "/actions/runs/7" + String(name.count)
        return check
    }

    static let passed = [check("CI / build", .passed), check("CI / lint", .passed), check("CI / test", .passed)]

    /// A PR as a host sends it (5.4 rule 5): its checks sorted by name, and counted.
    static func pullRequest(
        _ number: UInt32, state: BNPullRequestState = .open, checks: [BNCheck] = passed, review: String = "", mergeState: String = "CLEAN",
        conflicts: Bool = false
    ) -> BNPullRequest {
        var pullRequest = BNPullRequest()
        pullRequest.number = number
        pullRequest.url = repository + "/pull/\(number)"
        pullRequest.state = state
        pullRequest.checks = checks.sorted { $0.name < $1.name }
        pullRequest.checksPassed = UInt32(checks.filter { $0.state == .passed }.count)
        pullRequest.checksFailed = UInt32(checks.filter { $0.state == .failed }.count)
        pullRequest.checksPending = UInt32(checks.filter { $0.state == .pending }.count)
        pullRequest.reviewDecision = review
        pullRequest.mergeState = mergeState
        pullRequest.conflicts = conflicts
        return pullRequest
    }

    static func git(ahead: UInt32, unpushed: UInt32 = 0, uncommitted: UInt32 = 0, behind: UInt32 = 0, pullRequest: BNPullRequest? = nil) -> BNGitState {
        var git = BNGitState()
        git.ahead = ahead
        git.unpushed = unpushed
        git.uncommitted = uncommitted
        git.behind = behind
        if let pullRequest { git.pullRequest = pullRequest }
        return git
    }

    /// The workspace ready to merge, with words and a thread.
    static let readyID = "ws-glossary"

    /// The branch of each sample workspace, as the fixture's stages have them (`NeedsYouFixture.progress`): one
    /// ready to merge, one whose checks run, one that waits for a review, two to propose, two merged.
    static func git(of workspaceID: String) -> BNGitState {
        switch workspaceID {
        case "ws-glossary": git(ahead: 3, pullRequest: pullRequest(205, review: "APPROVED"))
        case "ws-f1":
            git(
                ahead: 4, unpushed: 1,
                pullRequest: pullRequest(209, checks: [check("CI / build", .passed), check("CI / lint", .passed), check("CI / test", .pending)], mergeState: "UNSTABLE"))
        case "ws-admin": git(ahead: 5, pullRequest: pullRequest(212, review: "REVIEW_REQUIRED", mergeState: "BLOCKED"))
        case "ws-images": git(ahead: 2, unpushed: 2, uncommitted: 1)
        case "ws-tie": git(ahead: 3, unpushed: 3, uncommitted: 4)
        case "ws-ide": git(ahead: 6, uncommitted: 3, behind: 2)
        case "ws-cap": git(ahead: 0, pullRequest: pullRequest(201, state: .merged, mergeState: ""))
        case "ws-blend": git(ahead: 0, pullRequest: pullRequest(198, state: .merged, mergeState: ""))
        default: git(ahead: 0)
        }
    }

    /// What `read_pull_request` answers for a sample workspace at `now`.
    static func details(of workspaceID: String, now: Date) -> BNPullRequestDetails {
        let git = git(of: workspaceID)
        var details = BNPullRequestDetails()
        guard git.hasPullRequest else { return details }
        let name = PhoneSample.workspaces.first { $0.id == workspaceID }?.name ?? workspaceID
        details.pullRequest = git.pullRequest
        details.title = name
        guard workspaceID == readyID else {
            details.body = "Made with Bastion.\n\nChats:\n- `\(name)`"
            return details
        }
        details.title = "Police Nationale glossary: 212 terms in French and English"
        details.body = """
            Adds the glossary of the Police Nationale: 212 terms, each with its French and English form and its source.

            - `glossary.json`: the terms, sorted by their French form
            - `glossary.test.ts`: every term has both forms and a source

            Tested with `npm test -- glossary`: 14 passed.
            """
        details.comments = [
            comment("lea-m", "Is \"brigadier\" kept as is in English? The UK rank is sergeant.", ago: 3 * 3600, now: now),
            comment("tom-k", "It maps to `sergeant` now, with the French form kept as a note. The same for `gardien de la paix`.", ago: 2 * 3600, now: now),
        ]
        var review = BNPullRequestReview()
        review.author = "lea-m"
        review.state = "APPROVED"
        review.body = "Thanks, the ranks read well now."
        review.submittedAt = time(ago: 40 * 60, now: now)
        details.reviews = [review]
        return details
    }

    static func comment(_ author: String, _ body: String, ago: TimeInterval, now: Date) -> BNPullRequestComment {
        var comment = BNPullRequestComment()
        comment.author = author
        comment.body = body
        comment.createdAt = time(ago: ago, now: now)
        comment.url = repository + "/pull/205#issuecomment-\(Int(ago))"
        return comment
    }

    /// A time as GitHub writes it.
    static func time(ago: TimeInterval, now: Date) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-ago))
    }

    // MARK: The pictures

    static func values(of workspaceID: String, git: BNGitState? = nil) -> PhoneShipValues {
        let workspace = PhoneSample.workspaces.first { $0.id == workspaceID } ?? PhoneSample.chatWorkspace
        return PhoneShipValues(
            workspace: workspace, projectID: "p-ide", base: "main", git: git ?? self.git(of: workspaceID), gitHub: true, connected: true,
            chatTitles: [workspace.name])
    }

    /// The workspace that was ready, after its merge.
    static var merged: (values: PhoneShipValues, details: BNPullRequestDetails) {
        var git = git(of: readyID)
        git.pullRequest.state = .merged
        git.pullRequest.mergeState = ""
        var details = details(of: readyID, now: now)
        details.pullRequest = git.pullRequest
        return (values(of: readyID, git: git), details)
    }

    /// The row of the Chats sheet of the chat's workspace.
    static var entry: PhoneShipEntry {
        PhoneShipEntry(
            summary: PhoneShip.summary(git: git(of: PhoneSample.chatWorkspace.id), stage: .building),
            sheet: { .init(PhoneShipSheet(values: values(of: PhoneSample.chatWorkspace.id), details: BNPullRequestDetails(), now: now)) })
    }
}
