import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3955_savedWorkspaceNeedsOneSourceAndOneProjectOnThisMac() {
    var work = WorkState()
    let snapshot = phoneSnapshot(workspace: BastionID.make())
    work.projects = snapshot.projects
    work.projects[0].createdMs = 1
    work.projects[0].projectID = BastionID.make()
    work.workspaces = snapshot.workspaces
    work.workspaces[0].projectID = work.projects[0].projectID
    work.workspaces[0].createdMs = 2
    let id = work.workspaces[0].workspaceID
    let ready = work
    #expect(PhoneArtifacts.savedWorkspace(id, in: work) == ready.workspaces[0])
    let changes: [(inout WorkState) -> Void] = [
        { $0.workspaces.append(ready.workspaces[0]) }, { $0.projects.append(ready.projects[0]) },
        { $0.projects.removeAll() }, { $0.projects[0].chief = true },
        { $0.workspaces[0].moveID = BastionID.make() }, { $0.workspaces[0].state = .archiving },
        { $0.workspaces[0].state = .archived }, { $0.workspaces[0].archivedMs = 3 }
    ]
    for change in changes {
        change(&work)
        #expect(PhoneArtifacts.savedWorkspace(id, in: work) == nil)
        work = ready
    }
}

@MainActor @Test func a3955_savedAccessFollowsTheWatchedVisitAndRejectsLateOrReconnectedSources() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let chat = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: chat, chatState: .requiresAction, lastSeq: 1)
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].pendingApprovals = 1
    var archived = snapshot.workspaces[0]
    archived.workspaceID = BastionID.make()
    archived.state = .archived
    archived.archivedMs = 4
    snapshot.workspaces.append(archived)
    var reset = a710_session()
    reset.chat = snapshot.chats[0]
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: chat)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current workspace") { model.hosts.first?.work.chats.first?.chatID == chat }
    model.watchChat(chat, on: record)

    func source() -> PhoneArtifacts? {
        guard let values = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace),
              let calls = PhoneAgentCalls(model, values: values) else { return nil }
        return PhoneArtifacts(model, calls: calls)
    }
    func commands() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .listSavedArtifacts, .changeSavedArtifact, .readSavedArtifact, .readWorkspaceArtifact, .readFile: true
            default: false
            }
        }
    }

    await phoneEventually("Watched chat on the original Mac") { source() != nil }
    let visit = PhoneArtifacts.Visit(source: try #require(source()))
    let watches = await setup.host.subscribes
    var selected = visit.id
    let access = visit.source.saved { selected == visit.id ? source() : nil }
    #expect(access.resolve(workspace) == visit.source.workspace)
    #expect(access.resolve(archived.workspaceID) == archived)
    #expect(try await access.check(archived) == visit.source.target.machine.commandGeneration)
    let library = SavedArtifactLibrary(access: access, current: { selected == visit.id })
    #expect(await commands().isEmpty)
    library.open()
    await library.task?.value
    let sent = await commands()
    #expect(sent == [.listSavedArtifacts(.init())])
    // The test transport has no saved list. A missing reply must not read a live file.
    #expect(library.list == nil && library.message != nil)
    #expect(await setup.host.subscribes == watches)
    var moved = archived
    moved.moveID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = moved })
    await phoneEventually("Archived source became unavailable") { access.resolve(archived.workspaceID) == nil }
    await #expect(throws: ConnectionError.stopped) { try await access.check(archived) }
    selected = PhoneArtifacts.Visit(source: visit.source).id
    #expect(!library.active && access.resolve(workspace) == nil)
    await #expect(throws: ConnectionError.stopped) { try await access.check(visit.source.workspace) }
    let next = visit.source.saved { source() }
    model.setActive(false, chatID: nil)
    #expect(next.resolve(workspace) == nil)
    model.setActive(true, chatID: nil)
    model.add(setup.record)
    await phoneEventually("New connection to the same host") {
        guard let latest = source() else { return false }
        return latest.target.chat.connection != visit.source.target.chat.connection
    }
    #expect(next.resolve(workspace) == nil)
    await #expect(throws: ConnectionError.stopped) { try await next.check(visit.source.workspace) }
    #expect(await commands() == sent)
    #expect(model.chat?.state.approvals.count == 1)
    #expect(await setup.answers().isEmpty)
}
