import Foundation
import Testing

@testable import BastionKit

// To-do 116 (CONTRACTS-2.md 6.8): the owner's groups of workspaces, as the
// app keeps them from the `host` stream.

private func group(_ id: String, _ name: String, position: UInt32, created: UInt64 = 0) -> BNWorkspaceGroup {
    var g = BNWorkspaceGroup()
    g.groupID = id
    g.name = name
    g.position = position
    g.createdMs = created
    return g
}

private func workspace(_ id: String, group: String = "") -> BNWorkspace {
    var w = BNWorkspace()
    w.workspaceID = id
    w.projectID = "p1"
    w.groupID = group
    return w
}

private func reset(_ snapshot: BNHostSnapshot) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeReset.handle = 1
    message.resumeReset.host.seq = 1
    message.resumeReset.host.snapshot = snapshot
    return message
}

private func event(_ make: (inout BNHostEvent) -> Void) -> BNHostMessage {
    var message = BNHostMessage()
    make(&message.hostEvent)
    return message
}

@Test func a116_aSnapshotGivesTheGroupsInTheirOrder() {
    var state = WorkState()
    state.workspaceGroups = [group("old", "Gone", position: 0)]
    var snapshot = BNHostSnapshot()
    snapshot.workspaceGroups = [
        group("g3", "Infra", position: 1, created: 5),
        group("g2", "Voice", position: 1, created: 3),
        group("g1", "UI", position: 0, created: 9),
    ]
    #expect(WorkStore.reduce(&state, reset(snapshot)))
    #expect(state.workspaceGroups.map(\.name) == ["UI", "Voice", "Infra"])
}

@Test func a116_eventsMakeChangeAndRemoveAGroup() {
    var state = WorkState()
    #expect(WorkStore.reduce(&state, event { $0.workspaceGroupUpserted = group("g1", "UI", position: 0) }))
    #expect(WorkStore.reduce(&state, event { $0.workspaceGroupUpserted = group("g2", "Voice", position: 1) }))
    // A reorder: each group that moved comes again with its place.
    #expect(WorkStore.reduce(&state, event { $0.workspaceGroupUpserted = group("g2", "Voice", position: 0) }))
    #expect(WorkStore.reduce(&state, event { $0.workspaceGroupUpserted = group("g1", "Design", position: 1) }))
    #expect(state.workspaceGroups.map(\.name) == ["Voice", "Design"])
    // The same group again changes nothing.
    #expect(!WorkStore.reduce(&state, event { $0.workspaceGroupUpserted = group("g1", "Design", position: 1) }))

    #expect(WorkStore.reduce(&state, event { $0.workspaceGroupRemoved.id = "g2" }))
    #expect(state.workspaceGroups.map(\.groupID) == ["g1"])
    // To remove what is not there is no error, and no change.
    #expect(!WorkStore.reduce(&state, event { $0.workspaceGroupRemoved.id = "g2" }))
}

@Test func a116_aWorkspaceIsInItsGroupOrInNone() {
    var state = WorkState()
    state.workspaceGroups = [group("g1", "UI", position: 0)]
    #expect(WorkStore.reduce(&state, event { $0.workspaceUpserted = workspace("w1", group: "g1") }))
    #expect(state.group(of: state.workspaces[0])?.name == "UI")
    #expect(state.group(of: workspace("w2")) == nil, "no group")
    // A group that this state does not know, for example one removed just now: no group.
    #expect(state.group(of: workspace("w3", group: "gone")) == nil)
}
