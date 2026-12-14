import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3760Setup() async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    var snapshot = phoneSnapshot()
    snapshot.workspaces[0].createdMs = 10
    snapshot.chats = []
    for id in ["first", "second"] {
        var reset = phoneSession(chat: id)
        reset.chat.createdMs = 20
        reset.chat.agent = "claude"
        snapshot.chats.append(reset.chat)
        await setup.host.set(session: reset, for: id)
    }
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("paired Mac") {
        setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false
    }
    return setup
}

@MainActor private func a3760Visit(
    _ chat: String, on setup: A710Setup, drafts: PhoneChatDrafts
) async throws -> PhoneChatDrafts.Visit {
    let model = setup.model
    let record = setup.record.id
    if model.chat?.chatID != chat { model.watchChat(chat, on: record) }
    await phoneEventually("the selected chat") { !model.chatCatchingUp && model.chat?.state.chat.chatID == chat }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record, workspaceID: "ws-1"))
    let files = try #require(model.attachmentTarget(recordID: record, workspaceID: "ws-1"))
    let target = try #require(drafts.target(values, files: files))
    return .init(target: target, files: files)
}

@MainActor @Test func a3760_preservesOnlyAnUnsentDraftForTheSameChatAndRoot() async throws {
    let setup = try await a3760Setup()
    defer { Task { await setup.end() } }
    let drafts = PhoneChatDrafts(setup.model)
    let first = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(first) == nil)
    drafts.leave(first, text: "My draft\nwith a line")
    setup.model.unwatchChat()
    let other = try await a3760Visit("second", on: setup, drafts: drafts)
    #expect(drafts.open(other) == nil)
    drafts.leave(other, text: "Other")
    let again = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(PhoneChatDrafts(setup.model).open(again) == nil)
    #expect(drafts.open(again) == "My draft\nwith a line")
    let newer = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(newer) == nil)
    drafts.leave(newer, text: "Edited")
    drafts.leave(again, text: "Old")
    let reopened = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(reopened) == "Edited")
    drafts.leave(reopened, text: "")
    let cleared = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(cleared) == nil)
    let second = try await a3760Visit("second", on: setup, drafts: drafts)
    #expect(drafts.open(second) == "Other")
    let commands = await setup.host.commands
    #expect(commands.allSatisfy {
        if case .sendPrompt = $0 { return false }
        if case .answerApproval = $0 { return false }
        return true
    })
}

@MainActor @Test func a3760_disappearedRecreatedAndReplacedTargetsRejectStoredText() async throws {
    let setup = try await a3760Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let drafts = PhoneChatDrafts(model)
    let visit = try await a3760Visit("first", on: setup, drafts: drafts)
    let route = visit.files.route
    #expect(drafts.open(visit) == nil)
    drafts.leave(visit, text: "Private")
    model.unwatchChat()
    try await setup.host.pushHostEvent(.with { $0.chatRemoved.id = "first" })
    await phoneEventually("chat removed") { drafts.expired.contains(route) }
    drafts.removeExpired()
    var same = phoneSession(chat: "first").chat
    same.createdMs = 20
    same.agent = "claude"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = same })
    await phoneEventually("chat recreated") { model.hosts.first?.work.chats.contains { $0.chatID == "first" } == true }
    let returned = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(returned) == nil)
    drafts.leave(returned, text: "New")
    var space = try #require(model.hosts.first?.work.workspaces.first)
    space.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("workspace replaced") { drafts.expired.contains(route) }
    let replacement = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(replacement) == nil)
    drafts.leave(replacement, text: "Another")
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(drafts.expired.contains(route))
    #expect(drafts.open(replacement) == nil)
    let reconnected = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(drafts.open(reconnected) == nil)
    drafts.leave(reconnected, text: "Text")
    same.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = same })
    await phoneEventually("chat replaced") { drafts.expired.contains(route) }
    #expect(drafts.open(reconnected) == nil)
    // The host stream can already have updated the watched record. Even
    // after a full watch reset, the new chat must not recover the old text.
    model.unwatchChat()
    var reset = phoneSession(chat: "first")
    reset.chat = same
    await setup.host.set(session: reset, for: "first")
    let replaced = try await a3760Visit("first", on: setup, drafts: drafts)
    #expect(replaced.target.source.created == same.createdMs && replaced.target != reconnected.target)
    #expect(drafts.open(replaced) == nil)
}

@MainActor @Test func a3760_sendingFailureAttachmentsAndChiefEditsNeverBecomeRecoverable() throws {
    var values = ChatValues.sample
    values.chatID = "first"
    var composer = ChatComposer(chat: "first", text: "Message")
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == "Message")
    #expect(composer.ordinaryText(chat: "first", hasFiles: true) == nil)
    let sent = composer.begin(chat: "first", values: values)
    #expect(sent == "Message")
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == nil)
    composer.finish(chat: "first", sent: "Message", delivered: false)
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == nil)
    composer.edit("Another", chat: "first")
    let retry = composer.begin(chat: "first", values: values)
    #expect(retry == "Another")
    composer.finish(chat: "first", sent: "Another", delivered: true)
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == "")
    let chief = try #require(PhoneChiefSample.draftRow)
    composer.beginEdit(chief, chat: "first")
    composer.edit("Adjusted", chat: "first")
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == nil)
    composer.stripChanged([])
    #expect(composer.text(of: "first") == "Adjusted")
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == nil)
    composer.edit("My next message", chat: "first")
    #expect(composer.ordinaryText(chat: "first", hasFiles: false) == "My next message")
}
