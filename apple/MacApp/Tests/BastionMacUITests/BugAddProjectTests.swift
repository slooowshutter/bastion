import BastionKit
import Testing

@testable import BastionMacUI

// Regression test of card swift-MacApp-35: a clone that failed after the owner closed "Add a project".

@MainActor @Test func bug_aCloneThatFailsAfterTheSheetClosedStillSaysWhy() async throws {
    let rig = A1703Rig()
    let cause = "gh repo clone failed with status 1: repository not found"
    _ = try await rig.connect(a1703Answer(box: A1703Box(), cloneFails: cause))
    var notices: [String] = []
    rig.work.notice = { notices.append($0) }
    rig.openSheet()
    try await waitUntil("the repositories came", seconds: 30) { rig.adding?.repos.count == 2 }
    rig.work.send(AddProjectAction.setMode(.clone))
    rig.work.send(AddProjectAction.selectRepo("\(a1703MachineLogin)/site"))
    let request = try #require(rig.adding?.request)
    rig.work.send(AddProjectAction.confirm(request))
    rig.work.send(AddProjectAction.cancel)
    try await waitUntil("the notice came", seconds: 30) { !notices.isEmpty }
    #expect(notices.first?.contains(cause) == true)
    await rig.stop()
}
