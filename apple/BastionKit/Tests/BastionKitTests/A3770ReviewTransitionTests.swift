import Testing
@testable import BastionKit

@Test func a3770_transitionsKeepTheReviewIdentityPrivateAndRequireTheSameBranch() throws {
    let workspace = BastionID.make()
    let project = BastionID.make()
    var work = WorkState()
    work.projects = [.with {
        $0.projectID = project
        $0.kind = .git
        $0.createdMs = 1
        $0.originURL = "git@github.com:private-team/board.git"
    }]
    work.workspaces = [.with {
        $0.workspaceID = workspace
        $0.projectID = project
        $0.createdMs = 2
        $0.branch = "private-branch"
        $0.state = .ready
    }]
    var progress = BNWorkspaceProgress()
    progress.stage = .inReview
    progress.workspaceID = workspace
    progress.updatedMs = 3
    progress.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { id in
        BNLeftRow.with {
            $0.id = id
            $0.state = id == "merge" ? .notDone : .done
            if id == "pr_open" || id == "merge" { $0.url = "https://github.com/private-team/board/pull/42" }
        }
    }
    work.progress[workspace] = progress
    let before = try #require(ReviewTransition.read(work)[workspace])
    #expect(before.message.isEmpty)
    var settings = BNReviewAlerts()
    progress.updatedMs += 1
    progress.stage = .readyToMerge
    work.progress[workspace] = progress
    let ready = try #require(ReviewTransition.read(work)[workspace])
    #expect(!ready.follows(before, settings: settings))
    settings.readyToMerge = true
    #expect(ready.follows(before, settings: settings) && ready.ready)
    #expect(ready.message == "A pull request is ready to merge.")
    progress.stage = .merged
    progress.updatedMs += 1
    progress.left[4].state = .done
    work.progress[workspace] = progress
    let merged = try #require(ReviewTransition.read(work)[workspace])
    #expect(!merged.follows(ready, settings: settings))
    settings.merged = true
    #expect(merged.follows(ready, settings: settings) && merged.follows(before, settings: settings))
    #expect(merged.message == "A pull request was merged.")
    work.workspaces[0].branch += "-other"
    let changed = try #require(ReviewTransition.read(work)[workspace])
    #expect(!changed.follows(ready, settings: settings))
    work.projects += work.projects
    #expect(ReviewTransition.read(work).isEmpty)
}
