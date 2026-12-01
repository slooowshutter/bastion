import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A13: the parts that the acceptance tests do not reach.

private func a13Workspace(state: BNWorkspaceState, step: BNWorkspaceStep, message: String = "") -> BNWorkspace {
    var w = BNWorkspace()
    w.workspaceID = "w1"
    w.projectID = "p1"
    w.name = "caracas-2"
    w.branch = "marc/caracas-2"
    w.state = state
    w.step = step
    w.error.message = message
    return w
}

@Test func a13_aFailedWorkspaceWithNoMessageHasNoColon() throws {
    let bar = try #require(WorkspaceBarModel.make(a13Workspace(state: .failed, step: .worktree)))
    #expect(bar.text == "Failed at making the worktree")
    #expect(bar.canRetry)
}

@MainActor @Test func a13_aLongBarTextIsCutAndNeverCoversTheButtons() throws {
    let long = "Failed at copying files: " + String(repeating: "no space left on the disk anywhere at all ", count: 40)
    let bar = WorkspaceBarView(model: WorkspaceBarModel(workspaceID: "w1", status: .failed, text: long, canRetry: true))
    let size = NSSize(width: 900, height: WorkspaceBarView.height)
    _ = host(bar, size: size)

    let field = try #require(find(bar, WorkspaceBarID.text) as? NSTextField)
    let retry = try #require(find(bar, WorkspaceBarID.retry))
    let discard = try #require(find(bar, WorkspaceBarID.discard))

    #expect(field.lineBreakMode == .byTruncatingTail, "the long text is not cut")

    let textFrame = topFrame(field, in: bar)
    let retryFrame = topFrame(retry, in: bar)
    let discardFrame = topFrame(discard, in: bar)
    #expect(textFrame.width > 0)
    #expect(textFrame.maxX <= retryFrame.minX, "the text covers the retry button")
    #expect(retryFrame.maxX <= discardFrame.minX, "Try again covers Discard")
    #expect(discardFrame.maxX <= bar.bounds.width, "the buttons run out of the bar")
}
