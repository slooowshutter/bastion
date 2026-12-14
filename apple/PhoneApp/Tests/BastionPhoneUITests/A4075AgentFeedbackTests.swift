import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func item75(_ model: PhoneModel, _ id: String = "chat-1") throws -> PhoneAgentsTreeRow {
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: .now)
    let row = try #require(rows.first)
    let items = PhoneAgentsTreeRow.tree(in: row, matches: row.chats, folded: [:])
    return try #require(items.first { $0.chat.id == id })
}

@MainActor private func confirmed75(
    _ controls: PhoneAgentControls, _ item: PhoneAgentsTreeRow
) async throws -> PhoneAgentControls.Confirmation {
    let turn = try #require(controls.target(item))
    let pending = await controls.prepare(turn, item: item)
    return try #require(pending)
}

private func checked75(_ host: PhoneTestHost) async -> [BNCheckedChatAction] {
    await host.commands.compactMap {
        if case .checkedChatAction(let request) = $0 { return request }
        return nil
    }
}

@MainActor @Test
func a4075_sameChatOnReconnectedOrReplacedMacDoesNotInheritStop() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record
    let controls = PhoneAgentControls(model)
    await setup.host.set(snapshot: phoneSnapshot(chatState: .running, lastSeq: 1))
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("first live generation") { model.agentSource(on: record.id) != nil }
    let original = try #require(model.connection(ofRecord: record.id))
    let item = try item75(model)
    let first = try await confirmed75(controls, item)
    #expect(await controls.stop(first, item: item))
    #expect(controls.status(first.turn) == "Stop requested. Waiting for the Mac.")
    #expect(await controls.stop(first, item: item) == false)
    await setup.host.dropAll()
    await phoneEventually("same connection, fresh generation") {
        guard let source = model.agentSource(on: record.id) else { return false }
        return source.2 != first.turn.generation
    }
    #expect(original === model.connection(ofRecord: record.id))
    #expect(controls.status(first.turn) == nil)
    let second = try await confirmed75(controls, item)
    #expect(first.turn.expected == second.turn.expected)
    #expect(controls.status(second.turn) == nil)
    #expect(await controls.stop(second, item: item))
    model.add(record)
    await phoneEventually("replacement with the same snapshot") { model.agentSource(on: record.id) != nil }
    #expect(original !== model.connection(ofRecord: record.id))
    let third = try await confirmed75(controls, item)
    #expect(third.turn.expected == second.turn.expected)
    #expect(controls.status(second.turn) == nil)
    #expect(controls.status(third.turn) == nil)
    #expect(await checked75(setup.host) == [first.turn.request, second.turn.request])
}

@MainActor @Test
func a4075_unrelatedStopDoesNotForgetARetryAheadOfTheHostStream() async throws {
    var snapshot = phoneSnapshot(chatState: .exited, lastSeq: 1)
    snapshot.chats[0].queued = 1
    snapshot.chats.append(phoneSnapshot(chat: "other", chatState: .running, lastSeq: 1).chats[0])
    var reset = phoneSession(seq: 1)
    reset.chat = snapshot.chats[0]
    reset.queue = [.with { $0.promptID = "original" }]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("both chats") { model.agentSource(on: setup.record.id)?.0.work.chats.count == 2 }
    let chat = reset.chat.chatID
    model.watchChat(chat, on: setup.record.id)
    await phoneEventually("current session") { !model.chatCatchingUp && model.chat?.state.lastSeq == 1 }
    var failure = BNAgentEvent()
    failure.seq = 2
    failure.notice.level = .error
    failure.notice.action = "retry"
    failure.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(failure, chat: chat)
    await phoneEventually("retryable start") { model.watchedRetry()?.sequence == 2 }
    let item = try item75(model)
    let retry = try await confirmed75(controls, item)
    #expect(retry.turn.expected.lastSeq > reset.chat.lastSeq)
    model.unwatchChat()
    #expect(await controls.perform(retry, item: item))
    let other = try item75(model, "other")
    let stop = try await confirmed75(controls, other)
    #expect(await controls.stop(stop, item: other))
    #expect(controls.status(retry.turn) == "Retry requested. Waiting for the Mac.")
    #expect(await controls.perform(retry, item: item) == false)
    #expect(await checked75(setup.host) == [retry.turn.request, stop.turn.request])
}

// Only the first turn's response is delayed. Both turns reach the paired test host.
private struct Delayed75: TransportDialer {
    let host: PhoneTestHost
    let held: A707HeldResults
    let endpoint: URL?

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), held: held)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let held: A707HeldResults

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .checkedChatAction(let request) = message.command.body, request.expected.lastSeq == 1 {
                await held.watch(message.command.commandID)
            }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? {
            while let data = try await inner.receive() {
                if await held.keep(data, from: inner.wire) { continue }
                return data
            }
            return nil
        }
        func close() async { await inner.close() }
    }
}

@MainActor @Test
func a4075_lateRefusalCannotReplaceTheNextTurnsReceipt() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let held = A707HeldResults()
    var snapshot = phoneSnapshot(chatState: .running, lastSeq: 1)
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { Delayed75(host: host, held: held, endpoint: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let controls = PhoneAgentControls(model)
    await phoneEventually("first turn") { model.agentSource(on: record.id) != nil }
    let item = try item75(model)
    let first = try await confirmed75(controls, item)
    let pending = Task { await controls.stop(first, item: item) }
    await phoneEventually("first stop awaiting a reply") { await held.count == 1 }
    #expect(controls.status(first.turn) == "Requesting stop…")
    #expect(await controls.stop(first, item: item) == false)
    snapshot.chats[0].lastSeq = 3
    snapshot.chats[0].turnStartedMs = 10
    try await host.pushHostEvent(.with { $0.chatUpserted = snapshot.chats[0] })
    await phoneEventually("next turn") { model.hosts.first?.work.chats.first == snapshot.chats[0] }
    #expect(controls.status(first.turn) == nil)
    let next = try await confirmed75(controls, try item75(model))
    #expect(await controls.stop(next, item: item))
    try await held.releaseFirst(asError: true)
    #expect(await pending.value)
    #expect(controls.status(next.turn) == "Stop requested. Waiting for the Mac.")
    #expect(controls.status(first.turn) == nil)
    #expect(await checked75(host) == [first.turn.request, next.turn.request])
}
