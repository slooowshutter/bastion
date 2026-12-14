import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3822Setup(folder: Bool = false) async throws -> A710Setup {
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = folder ? .folder : .git
    if folder { snapshot.workspaces[0].branch = "" }
    snapshot.chats[0].createdMs = 3
    var reset = phoneSession()
    reset.chat = snapshot.chats[0]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("connected for a new prompt") {
        setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false
    }
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("empty synced chat") { !setup.model.chatCatchingUp && setup.model.chat?.state.chat.createdMs == 3 }
    return setup
}

@MainActor private func a3822Chat(_ setup: A710Setup) throws -> ChatLive {
    let values = try #require(PhoneRoot.chatValues(of: setup.model, recordID: setup.record.id, workspaceID: "ws-1"))
    let actions = PhoneRoot.chatActions(of: setup.model, recordID: setup.record.id, workspaceID: "ws-1", back: {}, openTerminal: {})
    return ChatLive(values: values, actions: actions)
}

@MainActor @Test(arguments: [false, true])
func a3822_draftsStayInTheComposerAndRespectTheWorkspaceKind(_ folder: Bool) async throws {
    let setup = try await a3822Setup(folder: folder)
    defer { Task { await setup.end() } }
    let live = try a3822Chat(setup)
    let choices: [ChatDraftStarter] = folder ? [.tests] : [.review, .tests, .explain]
    #expect(live.values.draftStarters == choices)
    let watches = await setup.host.subscribes
    for choice in ChatDraftStarter.allCases {
        var composer = ChatComposer()
        let inserted = composer.draftPrompt(choice, in: live, hasFiles: false, blocked: false)
        #expect(inserted == choices.contains(choice))
        #expect(composer.text(of: "chat-1") == (inserted ? choice.prompt : ""))
        #expect(!composer.isSending(chat: "chat-1"))
        #expect(composer.text(of: "other").isEmpty)
    }
    #expect(await setup.host.subscribes == watches)
    let submitted = await setup.host.commands.contains { command in
        switch command {
        case .createChat, .sendPrompt, .updateChat: true
        default: false
        }
    }
    #expect(!submitted)
}

@MainActor @Test func a3822_noPromptOverTypingFilesNotesOrBusyInput() async throws {
    let setup = try await a3822Setup()
    defer { Task { await setup.end() } }
    let live = try a3822Chat(setup)
    var composer = ChatComposer()
    func insert(blocked: Bool = false, files: Bool = false) -> Bool {
        composer.draftPrompt(.explain, in: live, hasFiles: files, blocked: blocked)
    }
    #expect(!insert(blocked: true))
    #expect(!insert(files: true))
    #expect(composer.text(of: "chat-1").isEmpty)
    composer.edit("mine", chat: "chat-1")
    #expect(!insert())
    #expect(composer.text(of: "chat-1") == "mine")
    let sent = composer.begin(chat: "chat-1", values: live.values)
    #expect(sent == "mine")
    composer.edit("", chat: "chat-1")
    #expect(!insert())
    composer.finish(chat: "chat-1", sent: "mine", delivered: true)
    #expect(insert())
    #expect(!insert())
    #expect(composer.text(of: "chat-1") == ChatDraftStarter.explain.prompt)
    composer.beginEdit(ChiefStripRow(id: "note", kind: .draft, place: "", shortPlace: "", line: ""), chat: "chat-1")
    #expect(!insert())
    #expect(composer.editingDraft(chat: "chat-1")?.actionID == "note")
    #expect(composer.text(of: "chat-1").isEmpty)
}

@MainActor @Test func a3822_changedHostRecordWatchOrConnectionInvalidatesTheMenu() async throws {
    let setup = try await a3822Setup()
    defer { Task { await setup.end() } }
    let shown = try a3822Chat(setup)
    var composer = ChatComposer()
    func insert(_ live: ChatLive) -> Bool {
        composer.draftPrompt(.review, in: live, hasFiles: false, blocked: false)
    }
    let ready = try #require(setup.model.hosts.first?.work.chats.first)
    var update = BNHostEvent()
    update.chatUpserted = ready
    update.chatUpserted.parentChatID = "lead"
    try await setup.host.pushHostEvent(update)
    await phoneEventually("child chat") { setup.model.hosts.first?.work.chats.first?.parentChatID == "lead" }
    #expect(!insert(shown))
    update.chatUpserted = ready
    update.chatUpserted.pendingApprovals = 1
    try await setup.host.pushHostEvent(update)
    await phoneEventually("pending approval") { setup.model.hosts.first?.work.chats.first?.pendingApprovals == 1 }
    #expect(!insert(shown))
    update.chatUpserted = ready
    try await setup.host.pushHostEvent(update)
    await phoneEventually("lead resumed") { shown.actions.canDraftPrompt(shown.values, .review) }
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("replacement watch") { !setup.model.chatCatchingUp && setup.model.chat?.state.chat.createdMs == 3 }
    #expect(!insert(shown))
    let fresh = try a3822Chat(setup)
    #expect(fresh.actions.canDraftPrompt(fresh.values, .review))
    setup.model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(!insert(fresh))
    #expect(composer.text(of: "chat-1").isEmpty)
}
