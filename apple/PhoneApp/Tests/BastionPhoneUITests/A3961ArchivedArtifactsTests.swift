import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3961_archiveChoicesTrackTheCurrentMacAndVisitWithoutReadingOrRestoringAnything() async throws {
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
    var project = snapshot.projects[0]
    project.projectID = BastionID.make()
    snapshot.projects.append(project)
    var archived = snapshot.workspaces[0]
    archived.workspaceID = BastionID.make()
    archived.projectID = project.projectID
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

    await phoneEventually("Watched chat on the original Mac") { source() != nil }
    let visit = PhoneArtifacts.Visit(source: try #require(source()))
    var selected = visit.id
    let access = visit.source.saved { selected == visit.id ? source() : nil }
    let watches = await setup.host.subscribes
    let candidates = access.archives()
    try #require(candidates.count == 1)
    #expect(candidates[0].workspace == archived && candidates[0].project == project)
    let browser = ArchivedArtifactBrowser(source: candidates[0], access: access)
    #expect(browser.current)
    #expect(try await access.check(archived) == visit.source.target.machine.commandGeneration)

    var restored = archived
    restored.state = .ready
    restored.archivedMs = 0
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = restored })
    await phoneEventually("The restored workspace leaves the archive list") { access.archives().isEmpty }
    await #expect(throws: ConnectionError.stopped) { try await access.check(archived) }
    var replacement = archived
    replacement.archivedMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("Only the re-archived incarnation is available") {
        access.archives().map(\.workspace) == [replacement]
    }
    #expect(!browser.current)
    await #expect(throws: ConnectionError.stopped) { try await browser.load() }

    let newArchive = try #require(access.archives().first)
    let newBrowser = ArchivedArtifactBrowser(source: newArchive, access: access)
    #expect(newBrowser.current)
    project.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
    await phoneEventually("The project was replaced") { access.archives().first?.project.createdMs == project.createdMs }
    #expect(!newBrowser.current)
    await #expect(throws: ConnectionError.stopped) { try await newBrowser.load() }
    #expect(source()?.target == visit.source.target)
    #expect(await setup.host.subscribes == watches)
    selected = PhoneArtifacts.Visit(source: visit.source).id
    #expect(access.archives().isEmpty)

    let original = visit.source.saved { source() }
    model.add(setup.record)
    await phoneEventually("A fresh connection on the same Mac") {
        guard let latest = source() else { return false }
        return latest.target.chat.connection != visit.source.target.chat.connection
    }
    #expect(original.archives().isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await original.check(replacement) }
    let commands = await setup.host.commands.filter {
        switch $0 {
        case .listArchivedArtifacts, .readArchivedArtifact, .saveArchivedArtifact, .restoreWorkspace,
             .listSavedArtifacts, .readSavedArtifact, .changeSavedArtifact, .listFiles, .readFile, .readWorkspaceArtifact: true
        default: false
        }
    }
    #expect(commands.isEmpty)
    #expect(model.chat?.state.approvals.count == 1)
    #expect(await setup.answers().isEmpty)
}
