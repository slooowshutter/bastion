import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// The phone makes a workspace and a chat (owner, 21 Nov 2026), on the real
// path through the fixture host of card A715.

@MainActor private func fixtureModel() throws -> (PhoneModel, PhoneTempFolder) {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    return (model, temp)
}

@MainActor @Test func create_phoneMakesAWorkspaceThenItsFirstChat() async throws {
    let (model, temp) = try fixtureModel()
    defer { temp.remove() }
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let record = FixtureHost.recordID

    // "New workspace" offers the git projects of the connected host, by name.
    #expect(PhoneRoot.projects(of: model.hosts).map(\.name) == ["fitfight", "bastion"])

    let workspaceID = try await model.newWorkspace(projectID: "proj-fixture", on: record)
    // Listed before the call returns: the screen that opens is not closed as gone.
    let made = try #require(model.hosts.first?.work.workspaces.first { $0.workspaceID == workspaceID })
    #expect(made.state == .creating)
    #expect(PhoneRoot.pruned([.chat(recordID: record, workspaceID: workspaceID)], hosts: model.hosts).count == 1)
    guard case .settingUp? = PhoneRoot.startValues(of: model, recordID: record, workspaceID: workspaceID)?.phase else {
        Issue.record("a workspace that sets up shows its step")
        return
    }

    // No chat before it is ready: the host's reason comes back in words.
    do {
        try await model.newChat(inWorkspace: workspaceID, on: record)
        Issue.record("a chat was made in a workspace that is not ready")
    } catch let error as PhoneCreateError {
        #expect(error.message == "this workspace is not ready")
    }

    await phoneEventually("the workspace is ready") {
        model.hosts.first?.work.workspaces.first { $0.workspaceID == workspaceID }?.state == .ready
    }
    #expect(PhoneRoot.startValues(of: model, recordID: record, workspaceID: workspaceID)?.phase == .ready)

    // Its first chat is made and comes on screen.
    try await model.newChat(inWorkspace: workspaceID, on: record)
    let chatID = try #require(model.chat?.chatID)
    #expect(model.chatRecordID == record)
    await phoneEventually("the host lists the chat") {
        model.hosts.first?.work.chats(ofWorkspace: workspaceID).map(\.chatID) == [chatID]
    }
    #expect(PhoneRoot.startValues(of: model, recordID: record, workspaceID: workspaceID) == nil, "a workspace with a chat shows the chat")
    await phoneEventually("the chat screen has values") {
        PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspaceID)?.chatID == chatID
    }
    await model.stop()
}

@MainActor @Test func create_plusAddsAChatToAWorkspaceWithChats() async throws {
    let (model, temp) = try fixtureModel()
    defer { temp.remove() }
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let record = FixtureHost.recordID
    let workspaceID = PhoneSample.chatWorkspace.id
    let before = model.hosts.first?.work.chats(ofWorkspace: workspaceID).count ?? 0
    model.watchChat(PhoneChatSample.tabs[0].id, on: record)

    // "+" of the tabs, as the chat screen wires it.
    let actions = PhoneRoot.chatActions(of: model, recordID: record, workspaceID: workspaceID, back: {}, openTerminal: {})
    try await actions.newChat()
    let made = try #require(model.chat?.chatID)
    #expect(made != PhoneChatSample.tabs[0].id, "the new chat is on screen")
    await phoneEventually("a new tab") {
        PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspaceID)?.tabs.count == before + 1
    }
    let tab = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspaceID)?.tabs.first { $0.id == made }
    #expect(tab?.title == "New chat")
    #expect(tab?.selected == true)
    await model.stop()
}

@Test func create_errorsReadForPeople() {
    #expect(PhoneCreateError.of(CommandError(code: .failedPrecondition, message: "this workspace is not ready")).message == "this workspace is not ready")
    #expect(PhoneCreateError.of(CancellationError()).message == "your Mac did not answer")
    #expect(ChatScreen.newChatFailedLine("this workspace is not ready") == "No chat was started: this workspace is not ready.")
}

@MainActor @Test func pick_phoneChangesTheModelAndEffortOfAChat() async throws {
    let (model, temp) = try fixtureModel()
    defer { temp.remove() }
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let record = FixtureHost.recordID
    let chatID = PhoneChatSample.tabs[0].id
    let workspaceID = PhoneSample.chatWorkspace.id
    model.watchChat(chatID, on: record)

    // A Claude chat offers the host's Claude list (the fixture's, as the engine gives it), as the Mac's pickers.
    let choices = try await model.choices(ofChat: chatID, on: record)
    #expect(choices.models.map(\.id) == ["", "fable", "opus", "sonnet", "haiku"])
    #expect(choices.efforts.map(\.name) == ["Default", "Low", "Medium", "High", "Extra high", "Max"])

    // A pick reaches the host and comes back on the menus.
    try await model.pick(model: "sonnet", chat: chatID, on: record)
    try await model.pick(effort: "high", chat: chatID, on: record)
    await phoneEventually("the chat runs with the picks") {
        let values = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspaceID)
        return values?.modelID == "sonnet" && values?.effortID == "high" && values?.model == "Sonnet 5.5" && values?.effort == "High"
    }
    await model.stop()
}

@Test func pick_failureReadsForPeople() {
    #expect(ChatScreen.pickFailedLine(model: true, "your Mac is not connected") == "The model was not changed: your Mac is not connected.")
    #expect(ChatScreen.pickFailedLine(model: false, "no") == "The effort was not changed: no.")
}
