import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A13: the header of a workspace and its bar.

private func workspace(name: String = "caracas-2", state: BNWorkspaceState = .ready, step: BNWorkspaceStep = .unspecified, port: UInt32 = 41010) -> BNWorkspace {
    var w = BNWorkspace()
    w.workspaceID = "w1"
    w.projectID = "p1"
    w.name = name
    w.branch = name.isEmpty ? "" : "marc/\(name)"
    w.state = state
    w.step = step
    w.portBase = port
    return w
}

private var project: BNProject {
    var p = BNProject()
    p.projectID = "p1"
    p.name = "ide"
    return p
}

@Test func a13_theHeaderNamesTheWorkspaceItsProjectBranchAndPort() throws {
    #expect(WorkspaceHeader.title(workspace()) == "caracas-2")
    #expect(WorkspaceHeader.title(workspace(name: "")) == "New workspace")
    #expect(WorkspaceHeader.subtitle(workspace(), project: project) == "ide · marc/caracas-2 · port 41010")
    #expect(WorkspaceHeader.subtitle(workspace(port: 0), project: project) == "ide · marc/caracas-2")
    #expect(WorkspaceHeader.subtitle(workspace(name: "", port: 0), project: project) == "ide")
    #expect(WorkspaceHeader.subtitle(workspace(), project: nil) == "marc/caracas-2 · port 41010")

    let before = try Fixture.shellModel()
    let after = WorkspaceHeader.apply(to: before, workspace: workspace(), project: project, hostID: "h9")
    var expected = before
    expected.title = "caracas-2"
    expected.subtitle = "ide · marc/caracas-2 · port 41010"
    expected.headerHostID = "h9"
    #expect(after == expected)
}

@Test func a13_theBarIsThereOnlyWhileTheWorkspaceNeedsIt() {
    #expect(WorkspaceBarModel.make(workspace()) == nil)
    #expect(WorkspaceBarModel.make(workspace(state: .archived)) == nil)
    #expect(WorkspaceBarModel.make(workspace(state: .creating, step: .copy)) == WorkspaceBarModel(workspaceID: "w1", status: .settingUp, text: "Setting up: Copying files", canRetry: false))
    var failed = workspace(state: .failed, step: .worktree)
    failed.error.message = "git worktree add failed with status 128"
    #expect(
        WorkspaceBarModel.make(failed)
            == WorkspaceBarModel(workspaceID: "w1", status: .failed, text: "Failed at making the worktree: git worktree add failed with status 128", canRetry: true))
}

@MainActor @Test func a13_theBarShowsItsTextAndItsButtons() throws {
    let failed = WorkspaceBarModel(workspaceID: "w1", status: .failed, text: "Failed at copying files: no space left", canRetry: true)
    let bar = WorkspaceBarView(model: failed)
    let size = NSSize(width: 900, height: WorkspaceBarView.height)
    _ = host(bar, size: size)
    var actions: [WorkspaceBarAction] = []
    bar.onAction = { actions.append($0) }
    #expect(text(bar, WorkspaceBarID.text) == failed.text)
    #expect(press(bar, WorkspaceBarID.retry) && press(bar, WorkspaceBarID.discard))
    #expect(actions == [.retry(workspaceID: "w1"), .discard(workspaceID: "w1")])
    let png = try Snapshotter.png(of: bar, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a13-bar.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)

    bar.model = WorkspaceBarModel(workspaceID: "w1", status: .settingUp, text: "Setting up: Copying files", canRetry: false)
    bar.layoutSubtreeIfNeeded()
    #expect(text(bar, WorkspaceBarID.text) == "Setting up: Copying files")
    #expect(!press(bar, WorkspaceBarID.retry) && !press(bar, WorkspaceBarID.discard), "no buttons while it is setting up")
}
