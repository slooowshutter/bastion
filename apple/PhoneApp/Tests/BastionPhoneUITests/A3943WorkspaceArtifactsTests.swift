import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3943_theSameChatNameCannotAuthorizeANewWorkspaceOrConnection() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let chat = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: chat, chatState: .requiresAction, lastSeq: 1)
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].pendingApprovals = 1
    var reset = a710_session()
    reset.chat = snapshot.chats[0]
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: chat)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Workspace is current") { model.hosts.first?.work.chats.first?.chatID == chat }
    model.watchChat(chat, on: record)

    func source() -> PhoneArtifacts? {
        guard let values = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace),
              let calls = PhoneAgentCalls(model, values: values) else { return nil }
        return PhoneArtifacts(model, calls: calls)
    }
    func commands() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .listFiles, .readFile, .readWorkspaceArtifact: true
            default: false
            }
        }
    }

    await phoneEventually("Watched chat matches the current machine") { source() != nil }
    let first = try #require(source())
    let visit = PhoneArtifacts.Visit(source: first)
    #expect(visit.id != PhoneArtifacts.Visit(source: first).id)
    #expect(await first.ready())
    #expect(await commands().isEmpty)
    let path = ".context/artifacts/synthetic.html"
    await #expect(throws: ConnectionError.stopped) { try await first.list { false } }
    await #expect(throws: ConnectionError.stopped) { try await first.read(path) { false } }
    #expect(await commands().isEmpty)

    // This test host answers unknown commands with Done. A malformed reply
    // must not fall through to an editor read or change the approval.
    func current() -> Bool { source()?.target == first.target }
    await #expect(throws: CommandError.self) { try await first.list(whileCurrent: current) }
    await #expect(throws: CommandError.self) { try await first.read(path, whileCurrent: current) }
    let sent = await commands()
    try #require(sent.count == 2)
    guard case .listFiles(let list) = sent[0], case .readWorkspaceArtifact(let read) = sent[1] else {
        Issue.record("Only an explicit list and a checked read were expected")
        return
    }
    #expect(list.workspaceID == workspace && list.after.isEmpty)
    #expect(read.workspaceID == workspace && read.workspaceCreatedMs == 2 && read.path == path)
    #expect(model.chat?.state.approvals.count == 1)
    #expect(await setup.answers().isEmpty)

    var replacement = first.workspace
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("Same name with another creation time") { source()?.target.chat.created == replacement.createdMs }
    #expect(!current())
    await #expect(throws: ConnectionError.stopped) { try await first.read(path, whileCurrent: current) }
    let second = try #require(source())
    var project = snapshot.projects[0]
    project.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
    await phoneEventually("Project was replaced") { source()?.target.chat.projectCreated == project.createdMs }
    #expect(source()?.target != second.target)

    model.add(setup.record)
    await phoneEventually("Reconnected with the original snapshot") {
        guard let next = source() else { return false }
        return next.target.chat.connection != first.target.chat.connection && next.workspace == first.workspace
    }
    let latest = try #require(source())
    #expect(!current())
    await #expect(throws: ConnectionError.stopped) { try await first.list(whileCurrent: current) }
    await setup.host.set(rejectCode: .revoked)
    await setup.host.dropAll()
    await phoneEventually("This device was revoked") { model.hosts.first?.state == .rejected(.revoked) }
    #expect(source() == nil)
    await #expect(throws: ConnectionError.stopped) {
        try await latest.read(path) { source()?.target == latest.target }
    }
    #expect(await commands() == sent)
    #expect(await setup.answers().isEmpty)
}
