import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func start57() -> BNSessionReset {
    var reset = phoneSession(seq: 1)
    reset.chat.state = .exited
    reset.chat.lastSeq = 1
    reset.chat.queued = 1
    var head = BNQueuedPrompt()
    head.promptID = "first"
    reset.queue = [head]
    return reset
}

private func error57(_ seq: UInt64 = 2) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.notice.level = .error
    event.notice.action = "retry"
    event.notice.text = "Example host details"
    return event
}

@MainActor private func item57(_ host: PhoneHost?) throws -> PhoneAgentsTreeRow {
    let rows = PhoneRoot.drawerRows(hosts: [try #require(host)], facts: [:], now: Date())
    let row = try #require(rows.first)
    return try #require(PhoneAgentsTreeRow.tree(in: row, matches: row.chats, folded: [:]).first)
}

@MainActor @Test func a3557_anErrorDoesNotReplayACompletedTurnOrAnUnrelatedMessage() throws {
    let reset = start57()
    var state = ChatState()
    ChatStore.reset(&state, reset)
    let host = NeedsYouChiefSample.host
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    let source = PhoneDrawerGroups(host, machine: host.record.name, connection: link)
    func resolve(_ chat: ChatState, _ record: BNChat) -> PhoneAgentRetry? {
        PhoneAgentRetry(chat, record: record, source: source, generation: 1)
    }

    #expect(resolve(state, reset.chat) == nil)
    for action in ["login", "install", "", "choose_model", "other"] {
        var changed = state
        var event = error57()
        event.notice.action = action
        ChatStore.apply(&changed, event)
        #expect(resolve(changed, reset.chat) == nil)
    }
    ChatStore.apply(&state, error57())
    let retry = try #require(resolve(state, reset.chat))
    #expect(retry.sequence == 2 && retry.promptID == "first")
    let invalid: [(inout ChatState) -> Void] = [
        { $0.chat.parentChatID = "parent" }, { $0.chat.state = .running },
        { $0.chat.pendingApprovals = 1 }, { $0.startSteps = BNStartSteps() },
        { $0.queue[0].state = .sending }, { $0.queue.removeAll() },
        { $0.queue[0].id = "" }, { $0.chat.queued = 2 },
        { $0.entries[0].turnID = "old" }, { $0.chat.continuesAtMs = 1 },
        { $0.chat.lastSeq = 3 }, { $0.chat.retry = .init() }
    ]
    for mutation in invalid {
        var changed = state
        mutation(&changed)
        #expect(resolve(changed, changed.chat) == nil)
    }
    var wrong = reset.chat
    wrong.account = "different"
    #expect(resolve(state, wrong) == nil)
    for event in phoneTurn("later", from: 3, status: .failed) {
        ChatStore.apply(&state, event)
    }
    #expect(resolve(state, reset.chat) == nil)
}

@MainActor @Test func a3557_onlyOneCheckedRetryForTheExactFailureAfterLeavingTheChat() async throws {
    let reset = start57()
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let id = reset.chat.chatID
    func requests() async -> [BNCheckedChatAction] {
        await setup.host.commands.compactMap {
            if case .checkedChatAction(let command) = $0 { return command }
            return nil
        }
    }
    var update = BNHostEvent()
    update.chatUpserted = reset.chat
    try await setup.host.pushHostEvent(update)
    await phoneEventually("queued") { model.hosts.first?.work.chats.first == reset.chat }
    let item = try item57(model.hosts.first)
    #expect(controls.target(item) == nil)
    model.watchChat(id, on: setup.record.id)
    await phoneEventually("session") { model.chat?.state.lastSeq == 1 && !model.chatCatchingUp }
    #expect(controls.target(item) == nil)
    try await setup.host.pushSessionEvent(error57(), chat: id)
    await phoneEventually("failed start") { model.chat?.state.lastSeq == 2 }
    let original = try #require(controls.target(item))
    let prepared = await controls.prepare(original, item: item)
    let stale = try #require(prepared)
    #expect(await requests().isEmpty)
    try await setup.host.pushSessionEvent(error57(3), chat: id)
    await phoneEventually("a new failure") { model.chat?.state.lastSeq == 3 }
    model.unwatchChat()
    #expect(!(await controls.perform(stale, item: item)))
    #expect(await requests().isEmpty)
    let latest = try #require(controls.target(item))
    let confirmation = await controls.prepare(latest, item: item)
    let confirmed = try #require(confirmation)
    #expect(!(await controls.stop(confirmed, item: item)))
    #expect(await controls.perform(confirmed, item: item))
    #expect(!(await controls.perform(confirmed, item: item)))
    var expected = reset.chat
    expected.lastSeq = 3
    var command = BNCheckedChatAction()
    command.expected = expected
    command.retry.chatID = id
    #expect(await requests() == [command])
    #expect(await setup.host.commands.allSatisfy {
        if case .retryChat = $0 { return false }
        return true
    })
    update.chatUpserted.account = "different"
    try await setup.host.pushHostEvent(update)
    await phoneEventually("account changed") { model.hosts.first?.work.chats.first?.account == "different" }
    #expect(model.previousStarts.isEmpty)
    #expect(controls.target(item) == nil)
}
