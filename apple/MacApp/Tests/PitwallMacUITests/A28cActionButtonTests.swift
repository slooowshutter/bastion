import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A28c: the one action button of the header, joined to a
// scripted host (`A35Support.swift`). Each step is a prompt to the chat on
// the screen through `sendPrompt`, as "Rebase" (CONTRACTS-6.md 5.6); one at
// a time; "Merge" off while a check runs; "Archive" opens the archive sheet.

private func a28cNoDiff() -> PWCommandResult.OneOf_Result {
    var diff = PWWorkspaceDiff()
    diff.base = "origin/main"
    return .diff(diff)
}

/// Every prompt is taken; the diff is empty.
private let a28cAnswer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { command in
    switch command.body {
    case .sendPrompt(let send):
        var status = PWPromptStatus()
        status.promptID = send.promptID
        return .prompt(status)
    case .diffWorkspace: return a28cNoDiff()
    default: return nil
    }
}

private func a28cGit(
    uncommitted: UInt32 = 0, unpushed: UInt32 = 0, ahead: UInt32 = 0, pullRequest state: PWPullRequestState? = nil, conflicts: Bool = false,
    checks: [(String, PWCheckState)] = []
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
        pullRequest.checks = checks.map { name, state in
            var check = PWCheck()
            check.name = name
            check.state = state
            check.url = "https://github.com/fitfight/fitfight/actions"
            return check
        }
        pullRequest.checksPassed = UInt32(checks.filter { $0.1 == .passed }.count)
        pullRequest.checksFailed = UInt32(checks.filter { $0.1 == .failed }.count)
        pullRequest.checksPending = UInt32(checks.filter { $0.1 == .pending }.count)
        git.pullRequest = pullRequest
    }
    return git
}

@MainActor
private func a28cPrompts(_ bench: A35Bench) async -> [PWSendPrompt] {
    await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }
}

@MainActor @Test func a28c_eachStepSendsItsPromptToTheChatOnTheScreen() async throws {
    try await withA35(git: a28cGit(uncommitted: 3, ahead: 2), answer: a28cAnswer) { bench in
        let root = bench.root
        let steps: [(PWGitState, String, String)] = [
            (
                a28cGit(uncommitted: 3, ahead: 2), "Commit and push",
                "Commit every change in this workspace with a short message that says what changed, then push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. If a hook fails, fix the cause and try again. Never use --no-verify or a plain --force."
            ),
            (
                a28cGit(unpushed: 1, ahead: 2), "Push",
                "Push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. Never use --no-verify or a plain --force."
            ),
            (
                a28cGit(ahead: 2), "Create PR",
                "Open a pull request of this branch into main with gh. First commit and push anything that is left. Give it a short title, and a body that says what changed and how it was tested. Then tell me its number."
            ),
            (
                a28cGit(ahead: 2, pullRequest: .open, conflicts: true), "Resolve conflicts",
                "Pull request #131 has conflicts with main. Fetch, merge origin/main into this branch, and resolve every conflict so that the work of both sides stays. Run the tests, then commit and push. Do not rebase: the branch is already on GitHub."
            ),
            (
                a28cGit(ahead: 2, pullRequest: .open, checks: [("CI / test", .failed), ("Lint", .passed), ("Typecheck", .failed)]), "Fix checks",
                "Checks failed on pull request #131. List them with gh pr checks 131, read the logs of the failed ones with gh, fix the cause, run the tests, then commit and push."
            ),
            (
                a28cGit(ahead: 2, pullRequest: .draft, checks: [("Lint", .passed)]), "Merge",
                "Merge pull request #131 with gh pr merge 131 --squash. If it is a draft, mark it ready first with gh pr ready. If GitHub refuses, tell me why and change nothing else."
            ),
        ]
        for (index, (git, label, prompt)) in steps.enumerated() {
            await bench.host.sendGit(git, of: a35Workspace)
            try await a35Until("\(label) shows") { text(root, PullRequestBarID.action) == label && isOn(root, PullRequestBarID.action) }
            // The tooltip is the first sentence of the prompt.
            let tooltip = try #require(find(root, PullRequestBarID.action)?.toolTip)
            #expect(prompt.hasPrefix(tooltip) && tooltip.hasSuffix(".") && tooltip.count < prompt.count, "\(label): \(tooltip)")
            #expect(press(root, PullRequestBarID.action))
            try await a35Until("the prompt of \(label) was sent") { await a28cPrompts(bench).count == index + 1 }
            // Sent, the button takes a click again.
            try await a35Until("\(label) is on again") { isOn(root, PullRequestBarID.action) }
        }
        let sent = await a28cPrompts(bench)
        #expect(sent.map { $0.blocks.map(\.text) } == steps.map { [$0.2] })
        #expect(sent.allSatisfy { $0.chatID == Fixture.chatIDs[0] }, "the chat on the screen")
        // The agent does each step: the app sends no git command of its own.
        let own = await bench.commands { body -> String? in
            switch body {
            case .pushBranch: "push_branch"
            case .createPullRequest: "create_pull_request"
            default: nil
            }
        }
        #expect(own.isEmpty)
    }
}

@MainActor @Test func a28c_theButtonIsOffWhileItsPromptIsOnItsWay() async throws {
    try await withA35(git: a28cGit(uncommitted: 2, ahead: 1), answer: a28cAnswer) { bench in
        let root = bench.root
        try await a35Until("Commit and push shows") { isOn(root, PullRequestBarID.action) }
        await bench.host.hold { if case .sendPrompt = $0.body { true } else { false } }
        #expect(press(root, PullRequestBarID.action))
        try await a35Until("the prompt is at the host") { await a28cPrompts(bench).count == 1 }
        bench.layout()
        #expect(isShown(root, PullRequestBarID.action) && !isOn(root, PullRequestBarID.action), "off while the prompt is on its way")
        #expect(text(root, PullRequestBarID.action) == "Commit and push", "its label stays")
        #expect(!press(root, PullRequestBarID.action))
        bench.review.send(PullRequestBarAction.run(.commitAndPush))
        try await Task.sleep(for: .milliseconds(300))
        #expect(await a28cPrompts(bench).count == 1, "one at a time: the second click sent nothing")

        await bench.host.release()
        try await a35Until("on again once the prompt was sent") { isOn(root, PullRequestBarID.action) }
        #expect(await a28cPrompts(bench).count == 1)
        #expect(press(root, PullRequestBarID.action))
        try await a35Until("a new click sends again") { await a28cPrompts(bench).count == 2 }
    }
}

@MainActor @Test func a28c_mergeIsOffWhileACheckRunsAndOnlyTheShownStepSends() async throws {
    try await withA35(git: a28cGit(ahead: 2, pullRequest: .open, checks: [("Lint", .passed), ("iOS build", .pending)]), answer: a28cAnswer) { bench in
        let root = bench.root
        try await a35Until("Merge shows") { text(root, PullRequestBarID.action) == "Merge" }
        let merge = try #require(find(root, PullRequestBarID.action) as? NSButton)
        #expect(!merge.isEnabled && merge.toolTip == "Checks are still running")
        #expect(close(merge.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.mute))
        #expect(!press(root, PullRequestBarID.action))
        // Called directly, neither "Merge" nor a step that does not show sends.
        for action in WorkspaceAction.allCases { bench.review.send(PullRequestBarAction.run(action)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await a28cPrompts(bench).isEmpty)

        // The check passed: "Merge" is on, its tooltip the first sentence of its prompt.
        await bench.host.sendGit(a28cGit(ahead: 2, pullRequest: .open, checks: [("Lint", .passed), ("iOS build", .passed)]), of: a35Workspace)
        try await a35Until("Merge is on") { isOn(root, PullRequestBarID.action) }
        #expect(find(root, PullRequestBarID.action)?.toolTip == "Merge pull request #131 with gh pr merge 131 --squash.")
        bench.layout()
        try shoot(root, size: Theme.Metric.referenceSize, as: "a28c-merge.png")
    }
}

@MainActor @Test func a28c_archiveOpensTheArchiveSheetAndSendsNoPrompt() async throws {
    try await withA35(git: a28cGit(uncommitted: 1, pullRequest: .merged), answer: a28cAnswer) { bench in
        let root = bench.root
        try await a35Until("Archive shows") { text(root, PullRequestBarID.action) == "Archive" && isOn(root, PullRequestBarID.action) }
        #expect(find(root, PullRequestBarID.action)?.toolTip == nil, "Archive has no prompt to quote")
        #expect(!bench.window.archive.hasSheet)
        #expect(press(root, PullRequestBarID.action))
        #expect(bench.window.archive.hasSheet, "the sheet of \"Archive Workspace…\"")
        try await Task.sleep(for: .milliseconds(300))
        #expect(await a28cPrompts(bench).isEmpty)

        // Through the closure only: one call for each click.
        let archives = Shared(0)
        bench.review.archiveWorkspace = { archives.change { $0 += 1 } }
        bench.review.send(PullRequestBarAction.run(.archive))
        #expect(archives.value == 1)
    }
}

@MainActor @Test func a28c_noButtonWithoutAGitHubLoginOrAConnectedHost() async throws {
    try await withA35(git: a28cGit(unpushed: 2, ahead: 2), answer: a28cAnswer) { bench in
        let root = bench.root
        try await a35Until("Push shows") { isOn(root, PullRequestBarID.action) }

        // The host is not connected: no button.
        bench.review.isReady = { _ in false }
        bench.review.render()
        bench.layout()
        #expect(find(root, PullRequestBarID.action)?.isHidden != false)
        bench.review.send(PullRequestBarAction.run(.push))
        bench.review.isReady = { _ in true }

        // The organization has no GitHub login: no button.
        a35ChangeWork(bench) { work in
            for index in work.organizations.indices { work.organizations[index].gitLoginID = "" }
        }
        bench.review.render()
        bench.layout()
        #expect(find(root, PullRequestBarID.action)?.isHidden != false)
        bench.review.send(PullRequestBarAction.run(.push))
        try await Task.sleep(for: .milliseconds(300))
        #expect(await a28cPrompts(bench).isEmpty)
    }
}
