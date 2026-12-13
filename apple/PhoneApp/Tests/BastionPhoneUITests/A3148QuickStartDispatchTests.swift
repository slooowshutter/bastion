import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3148_sameChatOnAnotherMacNeverReusesAQuickStartTarget() throws {
    var chat = ChatValues.sample
    chat.recordID = "home"
    chat.blocks = []
    chat.tabs = [PhoneChatTab(id: chat.chatID, title: "New chat", state: .idle, selected: true)]
    let home = PhoneAttachmentTarget.Route(recordID: "home", workspaceID: chat.workspace.id, chatID: chat.chatID)
    let work = PhoneAttachmentTarget.Route(recordID: "work", workspaceID: chat.workspace.id, chatID: chat.chatID)
    var composer = ChatComposer()
    func allowed(on route: PhoneAttachmentTarget.Route) -> Bool {
        PhoneChatStarter.canSend(chat, route: route, composer: composer, hasFiles: false)
    }

    #expect(allowed(on: home))
    #expect(!allowed(on: work))
    composer.edit(PhoneChatStarter.tests.rawValue, chat: chat.chatID)
    let attempt = composer.begin(chat: chat.chatID, values: chat)
    let text = try #require(attempt)
    composer.finish(chat: chat.chatID, sent: text, delivered: false)
    #expect(composer.text(of: chat.chatID) == text)
    composer.edit("", chat: chat.chatID)
    #expect(allowed(on: home))
    chat.recordID = "work"
    #expect(allowed(on: work))
    #expect(!allowed(on: home))
}

@MainActor @Test func a3148_dispatchChecksTheCurrentWatchAndBothStreams() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let first = PhoneTestHost()
    let second = PhoneTestHost()
    var records: [HostRecord] = []
    for (port, host) in [(7433, first), (7434, second)] {
        await host.set(snapshot: phoneSnapshot())
        await host.set(session: phoneSession(), for: "chat-1")
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: "rec-\(port)", url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? second : first, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("both Macs") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    func watch(_ record: HostRecord) async {
        model.watchChat("chat-1", on: record.id)
        await phoneEventually("watched the selected chat") { model.chatRecordID == record.id && !model.chatCatchingUp }
    }
    func values() throws -> ChatValues {
        try #require(PhoneRoot.chatValues(of: model, recordID: model.chatRecordID, workspaceID: "ws-1"))
    }
    func actions() -> ChatActions {
        PhoneRoot.chatActions(of: model, recordID: model.chatRecordID, workspaceID: "ws-1", back: {}, openTerminal: {})
    }

    await watch(records[0])
    let stale = try values()
    let old = actions()
    #expect(PhoneChatStarter.shows(stale))
    #expect(old.canStartPrompt(.tests))
    await watch(records[1])
    #expect(actions().canStartPrompt(.tests))
    let wrongHost = try await PhoneChatStarter.tests.send(values: stale, actions: actions())
    #expect(!wrongHost)
    await watch(records[0])
    let staleWatch = try await PhoneChatStarter.tests.send(values: stale, actions: old)
    #expect(!staleWatch)

    let current = actions()
    let empty = try values()
    var update = BNHostEvent()
    update.chatUpserted = phoneSnapshot().chats[0]
    update.chatUpserted.queued = 1
    try await first.pushHostEvent(update)
    await phoneEventually("host queue has a prompt") { !current.canStartPrompt(.tests) }
    let queued = try await PhoneChatStarter.tests.send(values: empty, actions: current)
    #expect(!queued)
    update.chatUpserted.queued = 0
    try await first.pushHostEvent(update)
    await phoneEventually("host queue is empty") { current.canStartPrompt(.tests) }
    let tap = Task { try await PhoneChatStarter.tests.send(values: empty, actions: current) }
    let repeatTap = Task { try await PhoneChatStarter.tests.send(values: empty, actions: current) }
    let results = try await [tap.value, repeatTap.value]
    #expect(results.filter { $0 }.count == 1)
    let pending = try #require(model.chat?.state.queue.first)
    #expect(pending.state == .accepted)
    let accepted = try values()
    #expect(accepted.blocks.isEmpty && !accepted.running)
    #expect(!PhoneChatStarter.shows(accepted))
    #expect(ChatScreen.canSend("My own question", values: accepted))
    let duplicate = try await PhoneChatStarter.review.send(values: empty, actions: current)
    #expect(!duplicate)
    var delivered = BNAgentEvent()
    delivered.seq = 1
    delivered.prompt.promptID = pending.id
    delivered.prompt.state = .delivered
    try await first.pushSessionEvent(delivered, chat: "chat-1")
    await phoneEventually("delivered before the owner message") { model.chat?.state.lastSeq == 1 && model.chat?.state.queue.isEmpty == true }
    let beforeMessage = try values()
    #expect(beforeMessage.blocks.isEmpty)
    #expect(!PhoneChatStarter.shows(beforeMessage))
    #expect(!current.canStartPrompt(.review))
    let prompts = await first.commands.compactMap { if case .sendPrompt(let request) = $0 { request } else { nil } }
    #expect(prompts.count == 1)
    #expect(prompts.first?.blocks.first?.text == PhoneChatStarter.tests.rawValue)
    #expect(await !second.commands.contains { if case .sendPrompt = $0 { true } else { false } })
    await model.stop()
}
