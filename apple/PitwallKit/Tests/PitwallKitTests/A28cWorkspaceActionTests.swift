import Testing

@testable import PitwallKit

// Tests of card A28c, the pure part: the one action button of the header.
// CONTRACTS-6.md 5.6. The prompts are compared with the contract's text,
// character for character.

private func git(
    uncommitted: UInt32 = 0, unpushed: UInt32 = 0, ahead: UInt32 = 0, pullRequest state: PWPullRequestState? = nil,
    conflicts: Bool = false, failed: UInt32 = 0, pending: UInt32 = 0
) -> PWGitState {
    var git = PWGitState()
    git.branch = "bern/standings-tie-break"
    git.uncommitted = uncommitted
    git.unpushed = unpushed
    git.ahead = ahead
    if let state {
        var pullRequest = PWPullRequest()
        pullRequest.number = 131
        pullRequest.url = "https://github.com/fitfight/fitfight/pull/131"
        pullRequest.state = state
        pullRequest.conflicts = conflicts
        pullRequest.checksFailed = failed
        pullRequest.checksPending = pending
        git.pullRequest = pullRequest
    }
    return git
}

@Test func a28c_eachRowOfTheTable() {
    // 1. A merged pull request: Archive, whatever else is true.
    #expect(WorkspaceAction.next(git(pullRequest: .merged)) == .archive)
    // 2. Files that are not committed.
    #expect(WorkspaceAction.next(git(uncommitted: 3)) == .commitAndPush)
    // 3. Commits that origin does not have.
    #expect(WorkspaceAction.next(git(unpushed: 2, ahead: 2)) == .push)
    // 4. No pull request, or a closed one, and commits that the base does not have.
    #expect(WorkspaceAction.next(git(ahead: 2)) == .createPullRequest)
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .closed)) == .createPullRequest)
    // 5. An open or draft pull request with conflicts.
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .open, conflicts: true)) == .resolveConflicts)
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .draft, conflicts: true)) == .resolveConflicts)
    // 6. Failed checks.
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .open, failed: 1)) == .fixChecks)
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .draft, failed: 2)) == .fixChecks)
    // 7. Checks that run: Merge, off, with its reason.
    let running = git(ahead: 2, pullRequest: .open, pending: 1)
    #expect(WorkspaceAction.next(running) == .merge && WorkspaceAction.merge.offReason(running) == "Checks are still running")
    // 8. Merge, on.
    for state in [PWPullRequestState.open, .draft] {
        let ready = git(ahead: 2, pullRequest: state)
        #expect(WorkspaceAction.next(ready) == .merge && WorkspaceAction.merge.offReason(ready) == nil, "\(state)")
    }
}

@Test func a28c_noRowHoldsNoButton() {
    #expect(WorkspaceAction.next(PWGitState()) == nil, "nothing to do")
    var behind = git()
    behind.behind = 3
    #expect(WorkspaceAction.next(behind) == nil, "behind the base is Rebase's, beside the button")
    #expect(WorkspaceAction.next(git(pullRequest: .closed)) == nil, "a closed pull request and no commit to propose")
    #expect(WorkspaceAction.next(git(ahead: 2, pullRequest: .unspecified)) == nil, "a state of a pull request that this app does not know")
}

@Test func a28c_theFirstRowThatHoldsWins() {
    // Row 1 before row 2: a merged branch with files left over is archived.
    #expect(WorkspaceAction.next(git(uncommitted: 2, unpushed: 1, ahead: 1, pullRequest: .merged)) == .archive)
    // Row 2 before 3, 3 before 4, and both before an open pull request's rows.
    #expect(WorkspaceAction.next(git(uncommitted: 1, unpushed: 1, ahead: 1)) == .commitAndPush)
    #expect(WorkspaceAction.next(git(uncommitted: 1, ahead: 1, pullRequest: .open, conflicts: true, failed: 1)) == .commitAndPush)
    #expect(WorkspaceAction.next(git(unpushed: 1, ahead: 1)) == .push)
    #expect(WorkspaceAction.next(git(unpushed: 1, ahead: 1, pullRequest: .open, conflicts: true)) == .push)
    // Row 5 before 6 before 7.
    #expect(WorkspaceAction.next(git(ahead: 1, pullRequest: .open, conflicts: true, failed: 1, pending: 1)) == .resolveConflicts)
    #expect(WorkspaceAction.next(git(ahead: 1, pullRequest: .open, failed: 1, pending: 1)) == .fixChecks)
    // An open pull request is never proposed again, even with commits ahead.
    #expect(WorkspaceAction.next(git(ahead: 1, pullRequest: .open)) == .merge)
    // Only Merge is ever off.
    let running = git(pullRequest: .open, pending: 3)
    for action in WorkspaceAction.allCases where action != .merge {
        #expect(action.offReason(running) == nil, "\(action)")
    }
}

@Test func a28c_theLabels() {
    #expect(WorkspaceAction.allCases.map(\.label) == ["Archive", "Commit and push", "Push", "Create PR", "Resolve conflicts", "Fix checks", "Merge"])
}

@Test func a28c_thePromptsOfTheContract() {
    func prompt(_ action: WorkspaceAction) -> String? {
        action.prompt(base: "main", number: 131)
    }
    #expect(prompt(.archive) == nil, "Archive opens the archive sheet, with no prompt")
    #expect(
        prompt(.commitAndPush)
            == "Commit every change in this workspace with a short message that says what changed, then push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. If a hook fails, fix the cause and try again. Never use --no-verify or a plain --force."
    )
    #expect(
        prompt(.push)
            == "Push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. Never use --no-verify or a plain --force."
    )
    #expect(
        prompt(.createPullRequest)
            == "Open a pull request of this branch into main with gh. First commit and push anything that is left. Give it a short title, and a body that says what changed and how it was tested. Then tell me its number."
    )
    #expect(
        prompt(.resolveConflicts)
            == "Pull request #131 has conflicts with main. Fetch, merge origin/main into this branch, and resolve every conflict so that the work of both sides stays. Run the tests, then commit and push. Do not rebase: the branch is already on GitHub."
    )
    #expect(
        prompt(.fixChecks)
            == "Checks failed on pull request #131. List them with gh pr checks 131, read the logs of the failed ones with gh, fix the cause, run the tests, then commit and push."
    )
    #expect(
        prompt(.merge)
            == "Merge pull request #131 with gh pr merge 131 --squash. If it is a draft, mark it ready first with gh pr ready. If GitHub refuses, tell me why and change nothing else."
    )
}

@Test func a28c_theBaseIsMainWhenEmptyAndEachValueGoesInOnce() {
    let empty = WorkspaceAction.resolveConflicts.prompt(base: "", number: 7)
    #expect(empty?.hasPrefix("Pull request #7 has conflicts with main. Fetch, merge origin/main into this branch") == true)
    let release = WorkspaceAction.createPullRequest.prompt(base: "release/2.0", number: 0)
    #expect(release?.hasPrefix("Open a pull request of this branch into release/2.0 with gh.") == true)
    // A base that holds a field is not filled again.
    let odd = WorkspaceAction.createPullRequest.prompt(base: "x<number>", number: 9)
    #expect(odd?.hasPrefix("Open a pull request of this branch into x<number> with gh.") == true)
    for action in WorkspaceAction.allCases {
        let text = action.prompt(base: "main", number: 1) ?? ""
        #expect(!text.contains("<base>") && !text.contains("<number>"), "\(action)")
    }
}

@Test func a28c_theTooltipIsTheFirstSentenceOfThePrompt() {
    func tooltip(_ action: WorkspaceAction) -> String? {
        action.tooltip(base: "main", number: 131)
    }
    #expect(tooltip(.archive) == nil)
    #expect(tooltip(.commitAndPush) == "Commit every change in this workspace with a short message that says what changed, then push this branch to origin.")
    #expect(tooltip(.push) == "Push this branch to origin.")
    #expect(tooltip(.createPullRequest) == "Open a pull request of this branch into main with gh.")
    #expect(tooltip(.resolveConflicts) == "Pull request #131 has conflicts with main.")
    #expect(tooltip(.fixChecks) == "Checks failed on pull request #131.")
    #expect(tooltip(.merge) == "Merge pull request #131 with gh pr merge 131 --squash.")
    for action in WorkspaceAction.allCases {
        let prompt = action.prompt(base: "main", number: 131)
        let first = action.tooltip(base: "main", number: 131)
        #expect(first.map { prompt?.hasPrefix($0) == true } ?? (prompt == nil), "\(action)")
    }
}
