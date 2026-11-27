import Testing

@testable import PitwallKit

// Review finding of part 17: the host takes the progress of a workspace out of
// its snapshot when the workspace is archived or moves, with no event of its
// own (CONTRACTS-17.md 7.6). The app's store does the same at the event of the
// workspace, so no list shows the items of a workspace that the host no
// longer answers for.

private func upserted(_ workspace: PWWorkspace) -> PWHostMessage {
    var message = PWHostMessage()
    message.hostEvent.workspaceUpserted = workspace
    return message
}

@Test func a1713_review_aWorkspaceThatIsArchivedOrMovesLosesItsProgress() {
    let states: [PWWorkspaceState] = [.archiving, .archived, .restoring, .moving, .moved, .ready, .failed, .creating]
    for state in states {
        var workspace = PWWorkspace()
        workspace.workspaceID = "w"
        var progress = PWWorkspaceProgress()
        progress.workspaceID = "w"
        var work = WorkState()
        work.workspaces = [workspace]
        work.progress["w"] = progress
        workspace.state = state
        WorkStore.reduce(&work, upserted(workspace))
        let kept = [.ready, .failed, .creating].contains(state)
        #expect((work.progress["w"] != nil) == kept, "\(state)")
    }
}
