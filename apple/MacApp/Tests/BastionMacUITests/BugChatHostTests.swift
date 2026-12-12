import BastionKit
import Testing

@testable import BastionMacUI

// Regression test of card swift-MacApp-04: the host of a workspace that moved.

@MainActor @Test func bug_aMovedWorkspaceOpensOnItsLiveHost() throws {
    let model = try Fixture.shellModel()
    func host(_ index: Int, _ state: BNWorkspaceState?) -> WorkHost {
        var work = WorkState()
        if let state {
            var workspace = BNWorkspace()
            workspace.workspaceID = "w1"
            workspace.state = state
            work.workspaces = [workspace]
        }
        return WorkHost(chip: model.hosts[index], work: work)
    }
    let dock = FixtureDock(model: model, state: WorkState())
    let (old, live) = (model.hosts[0].id, model.hosts[1].id)
    dock.chat.hosts = { [host(0, .moved), host(1, .ready)] }
    #expect(dock.chat.hostID(ofWorkspace: "w1") == live, "not the read-only old copy")
    dock.chat.hosts = { [host(0, .moved), host(1, nil)] }
    #expect(dock.chat.hostID(ofWorkspace: "w1") == old, "a lone old copy still resolves")
}
