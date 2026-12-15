import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3658_onlyAnActiveUndoHasVisibleOrAddressableControls() async throws {
    try await withFixApp { app, _ in
        let host = "rec-box"
        let connection = try #require(app.work.connection(host))
        let generation = try #require(await connection.chatActionGeneration)
        let group = BNWorkspaceGroup.with { $0.groupID = BastionID.make(); $0.name = "Design" }
        var state = WorkState()
        state.workspaceGroups = [group]
        let offer = try #require(SidebarGroupUndo(removing: group.groupID, on: host, work: state, connection: connection, generation: generation))
        let bar = SidebarGroupUndoView()
        #expect(bar.subviews.isEmpty)
        for _ in 0..<2 {
            bar.begin(offer) { _ in Issue.record("Dismissing an offer must not restore the group") }
            #expect(find(bar, "sidebar.group.undo") != nil)
            #expect(text(bar, "sidebar.group.removed") == "Removed “Design”")
            bar.clear()
            #expect(bar.isHidden && bar.subviews.isEmpty)
            #expect(find(bar, "sidebar.group.undo") == nil)
        }
    }
}
