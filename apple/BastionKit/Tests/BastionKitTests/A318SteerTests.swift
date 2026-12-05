import Foundation
import Testing

@testable import BastionKit

// Tests of card A318: steering in BastionKit (CONTRACTS-3.md section 18): the
// capability, the two commands on the wire, the answer of `steer_prompt` in
// the queue, and a steered prompt that the stream gives mid-turn.

private let chatID = "a318-chat"

/// A host in memory that answers the handshake, the pings, the `host`
/// stream and each command with `answer` (`done` when it gives `nil`).
private actor SteerHost {
    private var waiter: CheckedContinuation<Data?, Never>?
    private var queue: [Data?] = []
    private(set) var commands: [BNCommand] = []
    private var answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { _ in nil }

    func set(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) { self.answer = answer }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func close() { push(nil) }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct SteerDialer: TransportDialer {
    let host: SteerHost
    func dial() async throws -> any Transport { SteerTransport(host: host) }
}

private struct SteerTransport: Transport {
    let host: SteerHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.close() }
}

@MainActor
private func connected() async -> (SteerHost, Connection) {
    let host = SteerHost()
    let connection = Connection(
        dialer: SteerDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"),
        timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
    await connection.start()
    return (host, connection)
}

private func status(_ promptID: String, _ state: BNPromptState) -> BNPromptStatus {
    var status = BNPromptStatus()
    status.promptID = promptID
    status.state = state
    return status
}

private func text(_ words: String) -> BNPromptBlock {
    var block = BNPromptBlock()
    block.text = words
    return block
}

/// A stored `prompt` event of the turn `turn`.
private func promptEvent(_ seq: UInt64, _ promptID: String, _ state: BNPromptState, turn: String = "", blocks: [BNPromptBlock] = []) -> BNAgentEvent {
    var prompt = BNPromptEvent()
    prompt.promptID = promptID
    prompt.state = state
    prompt.blocks = blocks
    var event = BNAgentEvent()
    event.seq = seq
    event.turnID = turn
    event.body = .prompt(prompt)
    return event
}

/// A state with these prompts accepted in its queue.
private func queued(_ ids: [String], in state: ChatState = ChatState()) -> ChatState {
    var state = state
    for id in ids { ChatStore.apply(&state, promptEvent(state.lastSeq + 1, id, .accepted, blocks: [text("Then \(id)")])) }
    return state
}

@Test func a318_canSteerIsTheCapabilitySteer() {
    #expect(ChatCapabilities(["images", "model_list", "effort", "deny_message", "account", "limits", "steer"]).canSteer)
    #expect(ChatCapabilities(["steer"]).canSteer)
    // ACP has no message into a prompt that runs (CONTRACTS-3.md 18.3).
    #expect(!ChatCapabilities(["model_list", "effort"]).canSteer)
    #expect(!ChatCapabilities([]).canSteer)
    #expect(!ChatCapabilities(["Steer", "steering"]).canSteer)
}

@Test func a318_theAnswerOfSteerPromptLeavesOrKeepsTheQueuedPrompt() {
    var state = queued(["a", "b", "c"])
    // A Codex steer waits for its answer: the prompt stays where it is.
    ChatStore.steered(&state, status("b", .accepted))
    #expect(state.queue.map(\.id) == ["a", "b", "c"])
    // Given to the agent: out of the queue, the others stay in their order.
    ChatStore.steered(&state, status("b", .delivered))
    #expect(state.queue.map(\.id) == ["a", "c"])
    // A prompt that the queue does not hold changes nothing, nor does an answer again.
    ChatStore.steered(&state, status("b", .delivered))
    ChatStore.steered(&state, status("x", .delivered))
    #expect(state.queue.map(\.id) == ["a", "c"])
    // A prompt that this client still sends is the answer of `send_prompt` (`sent`), not of a steer.
    ChatStore.sending(&state, promptID: "d", blocks: [text("d")])
    ChatStore.steered(&state, status("d", .delivered))
    #expect(state.queue.map(\.id) == ["a", "c", "d"] && state.queue.last?.state == .sending)
    // A steered prompt that the stream gave already: nothing left to take out.
    ChatStore.apply(&state, promptEvent(state.lastSeq + 1, "a", .delivered, turn: "t2"))
    ChatStore.steered(&state, status("a", .delivered))
    #expect(state.queue.map(\.id) == ["c", "d"])
}

@Test func a318_aSteeredPromptLeavesTheQueueAndShowsWhereItWasSent() {
    // The reference chat while its turn t2 runs, with one prompt in the queue.
    var state = queued(["s1"], in: ChatSamples.streaming())
    #expect(state.sessionState == .running && state.queue.map(\.id) == ["s1"])
    let before = state.entries.map(\.id)

    // The note `steer` gives `prompt` DELIVERED, then the owner's message, both of the open turn (18.5 rule 3).
    ChatStore.apply(&state, promptEvent(state.lastSeq + 1, "s1", .delivered, turn: "t2"))
    #expect(state.queue.isEmpty)
    var message = BNItem()
    message.itemID = "prompt-s1"
    message.kind = .userMessage
    message.blocks = [text("Then s1")]
    var completed = BNItemCompleted()
    completed.item = message
    var event = BNAgentEvent()
    event.seq = state.lastSeq + 1
    event.turnID = "t2"
    event.itemID = message.itemID
    event.body = .itemCompleted(completed)
    ChatStore.apply(&state, event)

    // Mid-turn, after what the agent did so far; the turn goes on.
    #expect(state.entries.map(\.id) == before + ["prompt-s1"])
    #expect(state.entries.last?.turnID == "t2" && state.sessionState == .running)
    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let user = rows.lastIndex { if case .user(let row) = $0 { row.id == "prompt-s1" } else { false } }
    let firstPrompt = rows.firstIndex { if case .user(let row) = $0 { row.id == "prompt-p2" } else { false } }
    #expect(user != nil && firstPrompt != nil && (user ?? 0) > (firstPrompt ?? 0), "the steered message is a message of the owner, after the one that opened the turn")
}

@Test @MainActor func a318_theCommandsCarrySteerOnTheWire() async throws {
    let (host, connection) = await connected()
    await host.set { command in
        switch command.body {
        case .sendPrompt(let send): .prompt(status(send.promptID, send.steer ? .delivered : .accepted))
        case .steerPrompt(let steer): .prompt(status(steer.promptID, .delivered))
        default: nil
        }
    }
    #expect(try await connection.sendPrompt([text("Queue it")], to: chatID, promptID: "p1").state == .accepted)
    #expect(try await connection.sendPrompt([text("Steer it")], to: chatID, promptID: "p2", steer: true).state == .delivered)
    #expect(try await connection.steerPrompt("p3", in: chatID) == status("p3", .delivered))

    let sent = await host.commands
    try #require(sent.count == 3)
    #expect(sent[0].sendPrompt.steer == false && sent[0].sendPrompt.promptID == "p1")
    #expect(sent[1].sendPrompt.steer == true && sent[1].sendPrompt.blocks == [text("Steer it")])
    #expect(sent[2].steerPrompt == { var c = BNSteerPrompt(); c.chatID = chatID; c.promptID = "p3"; return c }())

    // An answer of another kind is an error, not a status.
    await host.set { _ in .done(BNDone()) }
    await #expect(throws: CommandError.self) { _ = try await connection.steerPrompt("p3", in: chatID) }
    await connection.stop()
}

@Test @MainActor func a318_theChatModelSteersAPromptOfItsQueue() async throws {
    let (host, connection) = await connected()
    let model = ChatModel(chatID: chatID, connection: connection)
    for id in ["q1", "q2", "q3"] {
        model.receive(.event(chatID: chatID, promptEvent(model.state.lastSeq + 1, id, .accepted, blocks: [text(id)])))
    }
    #expect(model.state.queue.map(\.id) == ["q1", "q2", "q3"])

    // Claude: given at once.
    await host.set { command in
        guard case .steerPrompt(let steer) = command.body else { return nil }
        return steer.promptID == "q3"
            ? .error({ var e = BNError(); e.code = .failedPrecondition; e.message = "No turn runs that can take it: it waits in the queue."; return e }())
            : .prompt(status(steer.promptID, steer.promptID == "q1" ? .delivered : .accepted))
    }
    try await model.steer(promptID: "q1")
    #expect(model.state.queue.map(\.id) == ["q2", "q3"])
    // Codex: on its way, still in the queue.
    try await model.steer(promptID: "q2")
    #expect(model.state.queue.map(\.id) == ["q2", "q3"])
    // Refused: the error is thrown, and the prompt stays.
    await #expect(throws: CommandError(code: .failedPrecondition, message: "No turn runs that can take it: it waits in the queue.")) {
        try await model.steer(promptID: "q3")
    }
    #expect(model.state.queue.map(\.id) == ["q2", "q3"])

    // A prompt sent to steer and given at once is never left in the queue.
    await host.set { command in
        guard case .sendPrompt(let send) = command.body else { return nil }
        return .prompt(status(send.promptID, send.steer ? .delivered : .accepted))
    }
    try await model.send([text("Also the footnote")], promptID: "s1", steer: true)
    #expect(model.state.queue.map(\.id) == ["q2", "q3"])
    try await model.send([text("Then the docs")], promptID: "s2")
    #expect(model.state.queue.map(\.id) == ["q2", "q3", "s2"])
    let sends = await host.commands.compactMap { if case .sendPrompt(let send)? = $0.body { send } else { nil } }
    #expect(sends.map(\.steer) == [true, false])
    await connection.stop()
}
