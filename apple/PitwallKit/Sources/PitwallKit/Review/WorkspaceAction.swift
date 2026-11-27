// Card A28c. The one action button of the workspace header: which step
// comes next from the `git:` stream, its label, and the prompt that it
// sends to the agent. CONTRACTS-6.md 5.6. The prompts are the contract:
// this file does not change a character of them.

public enum WorkspaceAction: Equatable, Sendable, CaseIterable {
    case archive, commitAndPush, push, createPullRequest, resolveConflicts, fixChecks, merge

    /// The words of the button.
    public var label: String {
        switch self {
        case .archive: "Archive"
        case .commitAndPush: "Commit and push"
        case .push: "Push"
        case .createPullRequest: "Create PR"
        case .resolveConflicts: "Resolve conflicts"
        case .fixChecks: "Fix checks"
        case .merge: "Merge"
        }
    }

    /// The tooltip of "Merge" while a check runs (row 7): the button is off.
    public static let checksRunning = "Checks are still running"

    /// The first row of the table of 5.6 that holds for `git`. `nil`: none
    /// holds, and no button shows. Rows 7 and 8 are both `.merge`;
    /// `offReason` tells them apart.
    public static func next(_ git: PWGitState) -> WorkspaceAction? {
        let pullRequest = git.hasPullRequest ? git.pullRequest : nil
        let state = pullRequest?.state
        if state == .merged { return .archive }
        if git.uncommitted > 0 { return .commitAndPush }
        if git.unpushed > 0 { return .push }
        if pullRequest == nil || state == .closed { return git.ahead > 0 ? .createPullRequest : nil }
        // An unknown state of a pull request takes no step: the next ask of GitHub says more.
        guard let pullRequest, state == .open || state == .draft else { return nil }
        if pullRequest.conflicts { return .resolveConflicts }
        if pullRequest.checksFailed > 0 { return .fixChecks }
        return .merge
    }

    /// Why the button of this action is off for `git`: "Merge" while a
    /// check runs (row 7). `nil`: it takes a click.
    public func offReason(_ git: PWGitState) -> String? {
        self == .merge && git.pullRequest.checksPending > 0 ? Self.checksRunning : nil
    }

    /// The prompt as 5.6 writes it, with "<base>" and "<number>" where
    /// their values go. `nil`: Archive sends no prompt. No text from GitHub
    /// goes in (a name of a check is anyone's who can push a workflow): the
    /// agent reads the failed checks itself.
    public var promptTemplate: String? {
        switch self {
        case .archive:
            nil
        case .commitAndPush:
            "Commit every change in this workspace with a short message that says what changed, then push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. If a hook fails, fix the cause and try again. Never use --no-verify or a plain --force."
        case .push:
            "Push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. Never use --no-verify or a plain --force."
        case .createPullRequest:
            "Open a pull request of this branch into <base> with gh. First commit and push anything that is left. Give it a short title, and a body that says what changed and how it was tested. Then tell me its number."
        case .resolveConflicts:
            "Pull request #<number> has conflicts with <base>. Fetch, merge origin/<base> into this branch, and resolve every conflict so that the work of both sides stays. Run the tests, then commit and push. Do not rebase: the branch is already on GitHub."
        case .fixChecks:
            "Checks failed on pull request #<number>. List them with gh pr checks <number>, read the logs of the failed ones with gh, fix the cause, run the tests, then commit and push."
        case .merge:
            "Merge pull request #<number> with gh pr merge <number> --squash. If it is a draft, mark it ready first with gh pr ready. If GitHub refuses, tell me why and change nothing else."
        }
    }

    /// The prompt that a click sends. `base`: the base branch of the
    /// project, "main" when empty. `number`: the number of the pull
    /// request.
    public func prompt(base: String, number: UInt32) -> String? {
        promptTemplate.map { Self.fill($0, base: base, number: number) }
    }

    /// The tooltip of the enabled button: the first sentence of its prompt.
    /// Cut on the template, so a ". " in the name of a branch never cuts
    /// it short.
    public func tooltip(base: String, number: UInt32) -> String? {
        promptTemplate.map { template in
            let first = template.range(of: ". ").map { String(template[..<$0.lowerBound]) + "." } ?? template
            return Self.fill(first, base: base, number: number)
        }
    }

    /// Each field replaced in one pass, so a base branch that holds
    /// "<number>" is never replaced again.
    private static func fill(_ template: String, base: String, number: UInt32) -> String {
        let values = ["<base>": base.isEmpty ? "main" : base, "<number>": "\(number)"]
        var text = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let field = String(rest[open...close])
            text += rest[..<open]
            text += values[field] ?? field
            rest = rest[rest.index(after: close)...]
        }
        return text + rest
    }
}
