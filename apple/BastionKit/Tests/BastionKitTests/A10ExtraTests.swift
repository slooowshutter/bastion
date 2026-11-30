import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A10. They cover what A10WorkStoreTests.swift leaves
// open: a long run of workspace events keeps the list in its order, a project
// whose organization arrives later moves out of "No organization", and two
// workspaces with the same `createdMs` are ordered by their ID everywhere.

private func a10extraOrganization(_ id: String, _ name: String, created: UInt64) -> BNOrganization {
    var o = BNOrganization()
    o.organizationID = id
    o.name = name
    o.createdMs = created
    return o
}

private func a10extraProject(_ id: String, _ name: String, organization: String) -> BNProject {
    var p = BNProject()
    p.projectID = id
    p.name = name
    p.organizationID = organization
    p.kind = .git
    return p
}

private func a10extraWorkspace(_ id: String, project: String, created: UInt64) -> BNWorkspace {
    var w = BNWorkspace()
    w.workspaceID = id
    w.projectID = project
    w.name = id
    w.branch = id
    w.state = .ready
    w.createdMs = created
    return w
}

private func a10extraEvent(_ make: (inout BNHostEvent) -> Void) -> BNHostMessage {
    var message = BNHostMessage()
    make(&message.hostEvent)
    return message
}

@Test func a10_aThousandWorkspaceEventsKeepTheOrderOfTheList() {
    var state = WorkState()
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.projectUpserted = a10extraProject("p1", "alpha", organization: "o1") }))

    // Arrival order is the reverse of the wanted order: `createdMs` falls as
    // the IDs grow, so every event inserts before the ones already there.
    let count = 1_000
    for index in 0..<count {
        let workspace = a10extraWorkspace("w\(index)", project: "p1", created: UInt64(count - index))
        #expect(WorkStore.reduce(&state, a10extraEvent { $0.workspaceUpserted = workspace }))
    }

    #expect(state.workspaces.count == count)
    #expect(state.workspaces.first?.workspaceID == "w999")
    #expect(state.workspaces.last?.workspaceID == "w0")
    let created = state.workspaces.map(\.createdMs)
    #expect(created == created.sorted(), "the list is ordered by `createdMs` after every event")

    let expected = (0..<count)
        .map { a10extraWorkspace("w\($0)", project: "p1", created: UInt64(count - $0)) }
        .sorted { ($0.createdMs, $0.workspaceID) < ($1.createdMs, $1.workspaceID) }
        .map(\.workspaceID)
    #expect(state.workspaces.map(\.workspaceID) == expected)
}

@Test func a10_aProjectMovesOutOfNoOrganizationWhenItsOrganizationArrives() {
    var state = WorkState()
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.projectUpserted = a10extraProject("p1", "alpha", organization: "o1") }))

    let orphaned = WorkspaceList.sections(state)
    #expect(orphaned.map(\.name) == ["No organization"])
    #expect(orphaned[0].id == "")
    #expect(orphaned[0].projects.map(\.id) == ["p1"])

    #expect(WorkStore.reduce(&state, a10extraEvent { $0.organizationUpserted = a10extraOrganization("o1", "Personal", created: 1) }))

    let placed = WorkspaceList.sections(state)
    #expect(placed.map(\.name) == ["Personal"])
    #expect(placed[0].projects.map(\.id) == ["p1"])
}

@Test func a10_theSameCreatedMsIsOrderedByIDInEveryList() {
    var state = WorkState()
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.organizationUpserted = a10extraOrganization("o1", "Personal", created: 1) }))
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.projectUpserted = a10extraProject("p1", "alpha", organization: "o1") }))
    // The larger ID arrives first.
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.workspaceUpserted = a10extraWorkspace("w9", project: "p1", created: 5) }))
    #expect(WorkStore.reduce(&state, a10extraEvent { $0.workspaceUpserted = a10extraWorkspace("w2", project: "p1", created: 5) }))

    #expect(state.workspaces.map(\.workspaceID) == ["w2", "w9"])

    let sections = WorkspaceList.sections(state)
    let rows = sections[0].projects[0].rows
    #expect(rows.map(\.id) == ["w2", "w9"])
}
