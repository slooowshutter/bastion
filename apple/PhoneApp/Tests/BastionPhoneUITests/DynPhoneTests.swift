import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// A host can be Linux (charlot): the lines name the host's record, and say
// "your Mac" only for a host with no name. The model names come from the
// host's lists.

@MainActor @Test func dyn_theLinesNameTheHostNotYourMac() {
    #expect(ChatScreen.sendFailedLine(host: "charlot") == "Your message did not reach charlot. Try again.")
    #expect(ChatScreen.stopFailedLine(host: "charlot") == "The turn was not stopped: charlot is not connected.")
    #expect(PhoneCreateError.notConnected("charlot").message == "charlot is not connected")
    #expect(PhoneCreateError.of(CancellationError(), host: "charlot").message == "charlot did not answer")
    #expect(ChatScreen.pickFailedLine(model: true, PhoneCreateError.notConnected("charlot").message) == "The model was not changed: charlot is not connected.")
    #expect(PhoneRoot.nothingToShow(host: "charlot") == "Nothing to show here yet. Open this workspace on charlot to start a chat or a terminal.")
    #expect(NewWorkspaceSheet.names(["charlot"]) == "charlot")
    #expect(NewWorkspaceSheet.names(["charlot", "Home Mac"]) == "charlot and Home Mac")
    #expect(NewWorkspaceSheet.names(["a", "b", "c"]) == "a, b and c")
    // With no name, as before.
    #expect(ChatScreen.sendFailedLine(host: "") == ChatScreen.sendFailedLine && ChatScreen.stopFailedLine(host: "") == ChatScreen.stopFailedLine)
    #expect(NewWorkspaceSheet.names([]) == "your Mac" && PhoneRoot.nothingToShow(host: "") == PhoneRoot.nothingToShow)
}

@MainActor @Test func dyn_aHostAwayIsNamedAndAChatNamesItsModelFromTheHostsList() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let record = FixtureHost.recordID
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let name = try #require(model.hosts.first { $0.id == record }?.record.name)
    #expect(!name.isEmpty && model.notConnected(record).message == "\(name) is not connected", "the record's own name")
    let chat = try #require(model.hosts.first?.work.chats.first { $0.agent == "claude" })
    // The menus take the host's Claude list, and keep it for the name of the chat's model.
    #expect(model.modelLists.name(of: "opus", agent: "claude", host: record) == "opus", "no list yet: the id as it is")
    let choices = try await model.choices(ofChat: chat.chatID, on: record)
    #expect(choices.newChatModels.filter { $0.agent == "claude" }.map(\.name) == ["Default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
    #expect(model.modelLists.name(of: "opus", agent: "claude", host: record) == "Opus 5.5")
    await model.stop()
}

@MainActor @Test func dyn_aChatOnScreenNamesItsModelBeforeAnyMenu() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let record = FixtureHost.recordID
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let chat = try #require(model.hosts.first?.work.chats.first { $0.agent == "claude" && $0.model == "opus" })
    #expect(model.modelLists.list(host: record, agent: "claude") == nil)
    // The chat comes on screen: Claude Code's own list is asked, and the chat reads "Opus 5.5", no menu opened.
    model.watchChat(chat.chatID, on: record)
    await phoneEventually("the list came") { model.modelLists.list(host: record, agent: "claude") != nil }
    #expect(model.modelLists.name(of: chat.model, agent: chat.agent, host: record) == "Opus 5.5")
    #expect(model.modelListsAsked == ["\(record)/claude"], "once for this connection")
    await model.stop()
}
