import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A10: the store of projects and workspaces, and
// the list that the app shows.

private func organization(_ id: String, _ name: String, created: UInt64) -> BNOrganization {
    var o = BNOrganization()
    o.organizationID = id
    o.name = name
    o.createdMs = created
    return o
}

private func project(_ id: String, _ name: String, organization: String, kind: BNProjectKind = .git) -> BNProject {
    var p = BNProject()
    p.projectID = id
    p.name = name
    p.organizationID = organization
    p.kind = kind
    return p
}

private func workspace(_ id: String, project: String, name: String = "", state: BNWorkspaceState = .ready, step: BNWorkspaceStep = .unspecified, created: UInt64 = 0) -> BNWorkspace {
    var w = BNWorkspace()
    w.workspaceID = id
    w.projectID = project
    w.name = name
    w.branch = name
    w.state = state
    w.step = step
    w.createdMs = created
    return w
}

private func login(_ id: String, _ name: String) -> BNGitLogin {
    var l = BNGitLogin()
    l.gitLoginID = id
    l.name = name
    return l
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

@Test func a10_aSnapshotReplacesEverythingAndSortsIt() {
    var state = WorkState()
    state.projects = [project("old", "gone", organization: "o1")]
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [organization("o2", "Work", created: 20), organization("o1", "Personal", created: 10)]
    snapshot.gitLogins = [login("l2", "work"), login("l1", "Personal")]
    snapshot.projects = [project("p2", "zeta", organization: "o1"), project("p1", "Alpha", organization: "o2")]
    snapshot.workspaces = [workspace("w2", project: "p1", created: 7), workspace("w1", project: "p1", created: 7), workspace("w0", project: "p2", created: 9)]
    #expect(WorkStore.reduce(&state, reset(snapshot)))
    #expect(state.organizations.map(\.organizationID) == ["o1", "o2"])
    #expect(state.gitLogins.map(\.name) == ["Personal", "work"])
    #expect(state.projects.map(\.name) == ["Alpha", "zeta"])
    #expect(state.workspaces.map(\.workspaceID) == ["w1", "w2", "w0"])
}

@Test func a10_eventsUpsertAndRemove() {
    var state = WorkState()
    #expect(WorkStore.reduce(&state, event { $0.organizationUpserted = organization("o1", "Personal", created: 1) }))
    #expect(WorkStore.reduce(&state, event { $0.projectUpserted = project("p1", "alpha", organization: "o1") }))
    #expect(WorkStore.reduce(&state, event { $0.workspaceUpserted = workspace("w1", project: "p1", state: .creating, step: .name, created: 5) }))
    #expect(WorkStore.reduce(&state, event { $0.gitLoginUpserted = login("l1", "personal") }))
    // The same workspace again, one step on: replaced, not added.
    #expect(WorkStore.reduce(&state, event { $0.workspaceUpserted = workspace("w1", project: "p1", name: "caracas", state: .creating, step: .copy, created: 5) }))
    #expect(state.workspaces.count == 1)
    #expect(state.workspaces[0].name == "caracas")
    // The same event again changes nothing.
    #expect(!WorkStore.reduce(&state, event { $0.workspaceUpserted = workspace("w1", project: "p1", name: "caracas", state: .creating, step: .copy, created: 5) }))

    #expect(WorkStore.reduce(&state, event { $0.workspaceRemoved.id = "w1" }))
    #expect(!WorkStore.reduce(&state, event { $0.workspaceRemoved.id = "w1" }), "to remove what is not there changes nothing")
    #expect(WorkStore.reduce(&state, event { $0.projectRemoved.id = "p1" }))
    #expect(state.workspaces.isEmpty && state.projects.isEmpty && state.organizations.count == 1 && state.gitLogins.count == 1)
}

@Test func a10_messagesOfPart1ChangeNothing() {
    var state = WorkState()
    state.projects = [project("p1", "alpha", organization: "o1")]
    let before = state
    var terminal = BNHostMessage()
    terminal.hostEvent.terminalUpserted.terminalID = "t1"
    #expect(!WorkStore.reduce(&state, terminal))
    var pong = BNHostMessage()
    pong.pong.nonce = 1
    #expect(!WorkStore.reduce(&state, pong))
    // A reset of a terminal stream is not a snapshot of the host.
    var terminalReset = BNHostMessage()
    terminalReset.resumeReset.terminal.offset = 5
    #expect(!WorkStore.reduce(&state, terminalReset))
    #expect(state == before)
}

@Test func a10_theListIsByOrganizationProjectAndStatus() {
    var state = WorkState()
    state.organizations = [organization("o1", "Personal", created: 1), organization("o2", "Work", created: 2), organization("o3", "Empty", created: 3)]
    state.projects = [project("p1", "alpha", organization: "o1"), project("p2", "beta", organization: "o1", kind: .folder), project("p3", "gamma", organization: "o2"), project("p4", "lost", organization: "nobody")]
    var failed = workspace("w3", project: "p1", name: "lisbon", state: .failed, step: .shared, created: 30)
    failed.error.message = "git tracks data"
    var ready = workspace("w1", project: "p1", name: "caracas", created: 10)
    ready.portBase = 41000
    state.workspaces = [
        ready,
        workspace("w2", project: "p1", name: "nairobi", created: 20),
        failed,
        workspace("w4", project: "p1", state: .creating, step: .name, created: 40),
        workspace("w5", project: "p2", name: "beta", created: 50),
        workspace("w6", project: "p1", name: "old", state: .archived, created: 60),
    ]
    let sections = WorkspaceList.sections(state)
    #expect(sections.map(\.name) == ["Personal", "Work", "Empty", "No organization"])
    #expect(sections[3].id == "" && sections[3].projects.map(\.name) == ["lost"])
    #expect(sections[2].projects.isEmpty)
    #expect(sections[1].projects.map(\.name) == ["gamma"] && sections[1].projects[0].rows.isEmpty)

    let alpha = sections[0].projects[0]
    #expect(alpha.isGit && !sections[0].projects[1].isGit)
    // Failed first, then setting up, then ready (newest first), then the rest.
    #expect(alpha.rows.map(\.id) == ["w3", "w4", "w2", "w1", "w6"])
    #expect(alpha.rows[0] == WorkspaceRow(id: "w3", name: "lisbon", branch: "lisbon", status: .failed, detail: "Linking shared folders: git tracks data", portBase: 0))
    #expect(alpha.rows[1] == WorkspaceRow(id: "w4", name: "New workspace", branch: "", status: .settingUp, detail: "Picking a name", portBase: 0))
    #expect(alpha.rows[3] == WorkspaceRow(id: "w1", name: "caracas", branch: "caracas", status: .ready, detail: "", portBase: 41000))
    #expect(alpha.rows[4].status == .other)
}

@Test func a10_theWordsForStatesAndSteps() {
    #expect(WorkspaceList.status(.creating) == .settingUp)
    #expect(WorkspaceList.status(.ready) == .ready)
    #expect(WorkspaceList.status(.failed) == .failed)
    for other in [BNWorkspaceState.archiving, .archived, .restoring, .moved, .unspecified, .UNRECOGNIZED(99)] {
        #expect(WorkspaceList.status(other) == .other)
    }
    let texts = [BNWorkspaceStep.name, .worktree, .copy, .shared, .context, .ports, .setup].map(WorkspaceList.stepText)
    #expect(texts == ["Picking a name", "Making the worktree", "Copying files", "Linking shared folders", "Making .context", "Taking ports", "Starting setup"])
    #expect(WorkspaceList.stepText(.unspecified) == "Working")
    #expect(WorkspaceList.stepText(.UNRECOGNIZED(42)) == "Working")
}
