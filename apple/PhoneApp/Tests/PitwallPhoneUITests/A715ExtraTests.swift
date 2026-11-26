import CryptoKit
import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Extra tests of card A715: the fixture transport answered frame by frame, so
// that each branch that refuses and each stream is reached without the model;
// then the model on the fixture.

private func clientFrame(_ build: (inout PWClientMessage) -> Void) throws -> Data {
    var message = PWClientMessage()
    build(&message)
    return try FrameCodec.encode(message)
}

private func nextFrame(_ transport: FixtureTransport) async throws -> HostFrame {
    let frame = try #require(try await transport.receive(), "the transport ended")
    return try FrameCodec.decodeFromHost(frame)
}

private func nextHost(_ transport: FixtureTransport) async throws -> PWHostMessage {
    guard case .message(let message) = try await nextFrame(transport) else {
        Issue.record("a terminal frame where a message was expected")
        return PWHostMessage()
    }
    return message
}

private let nonce = Data(repeating: 7, count: Limits.authNonceBytes)

private func hello(_ edit: (inout PWHello) -> Void = { _ in }) throws -> Data {
    try clientFrame {
        $0.hello.protocol = 2
        $0.hello.protocolMin = 2
        $0.hello.clientNonce = nonce
        edit(&$0.hello)
    }
}

/// A transport that went through the hello and the proof.
private func proven(world: FixtureWorld = FixtureWorld(), maxPayload: Int = Limits.maxTerminalPayload) async throws -> FixtureTransport {
    let transport = try FixtureTransport(world: world, maxPayload: maxPayload)
    try await transport.send(hello())
    _ = try await nextHost(transport)
    try await transport.send(clientFrame { $0.keyProof.deviceID = FixtureHost.deviceID; $0.keyProof.signature = Data(repeating: 1, count: 64) })
    let welcome = try await nextHost(transport)
    #expect(welcome.welcome.protocol == 2)
    return transport
}

private func subscribe(_ transport: FixtureTransport, _ stream: String, handle: UInt32, position: (epoch: UInt32, at: UInt64)? = nil) async throws {
    try await transport.send(
        clientFrame {
            $0.subscribe.handle = handle
            $0.subscribe.stream = stream
            if let position {
                $0.subscribe.position.epoch = position.epoch
                $0.subscribe.position.at = position.at
            }
        })
}

private func expectGoodbye(_ transport: FixtureTransport, _ frame: Data, _ what: String = "") async throws {
    try await transport.send(frame)
    let reply = try await nextHost(transport)
    guard case .goodbye = reply.body else {
        Issue.record("the frame was answered, not refused \(what)")
        return
    }
    #expect(reply.goodbye.error.code == .badFrame, "\(what)")
    #expect(try await transport.receive() == nil, "the refused connection ends \(what)")
}

private func sentCommand(_ transport: FixtureTransport, _ id: String, _ build: (inout PWCommand) -> Void) async throws {
    try await transport.send(clientFrame { $0.command.commandID = id; build(&$0.command) })
}

/// The chat of the first tab with its events, as the reset of a new connection gives them.
private func replay(_ transport: FixtureTransport, chat: String, handle: UInt32 = 5) async throws -> (reset: PWSessionReset, events: [PWAgentEvent]) {
    try await subscribe(transport, "session:\(chat)", handle: handle)
    let reset = try await nextHost(transport).resumeReset.session
    var events: [PWAgentEvent] = []
    while UInt64(events.count) < reset.chat.lastSeq {
        events.append(try await nextHost(transport).sessionEvent.event)
    }
    return (reset, events)
}

@Test func a715_challengeIsSignedByTheHostKeyAndListsLoopback() async throws {
    let transport = try FixtureTransport()
    try await transport.send(hello())
    let challenge = try await nextHost(transport).keyChallenge
    #expect(challenge.hostID == FixtureHost.hostID)
    #expect(challenge.addresses == [Data([127, 0, 0, 1])])
    #expect(challenge.hostNonce.count == Limits.authNonceBytes)
    let input = try KeyProofs.hostProofInput(hostID: FixtureHost.hostID, clientNonce: nonce, hostNonce: challenge.hostNonce, addresses: challenge.addresses)
    let hostKey = try #require(KeyProofs.bytes(hex: FixtureHost.hostKeyHex))
    #expect(challenge.hostKey == hostKey)
    #expect(KeyProofs.verify(challenge.signature, of: input, publicKey: hostKey))
    // A signature over other nonces does not verify.
    let other = try KeyProofs.hostProofInput(
        hostID: FixtureHost.hostID, clientNonce: Data(repeating: 1, count: Limits.authNonceBytes), hostNonce: challenge.hostNonce, addresses: challenge.addresses)
    #expect(!KeyProofs.verify(challenge.signature, of: other, publicKey: hostKey))
}

@Test func a715_helloThatIsWrongIsRefused() async throws {
    // The nonce one byte short and one byte long.
    for count in [Limits.authNonceBytes - 1, Limits.authNonceBytes + 1] {
        try await expectGoodbye(try FixtureTransport(), try hello { $0.clientNonce = Data(repeating: 3, count: count) }, "nonce of \(count)")
    }
    try await expectGoodbye(try FixtureTransport(), try hello { $0.deviceID = FixtureHost.deviceID }, "a device ID")
    try await expectGoodbye(try FixtureTransport(), try hello { $0.token = "t" }, "a token")
    // A resume in the hello (3.2 host rule 2).
    try await expectGoodbye(try FixtureTransport(), try hello { $0.resume = [PWSubscribe()] }, "a resume")
    // A range that is not one: no version, or a lowest above the highest.
    try await expectGoodbye(try FixtureTransport(), try hello { $0.protocol = 0; $0.protocolMin = 0 }, "protocol 0")
    try await expectGoodbye(try FixtureTransport(), try hello { $0.protocol = 2; $0.protocolMin = 3 }, "min above max")
    // A second hello is refused.
    let twice = try FixtureTransport()
    try await twice.send(hello())
    _ = try await nextHost(twice)
    try await expectGoodbye(twice, try hello(), "a second hello")
}

@Test func a715_versionsThatDoNotHoldTwoAreRejected() async throws {
    // A client of protocol 1 only: no range in the reject (2.2 rule 3).
    let old = try FixtureTransport()
    try await old.send(hello { $0.protocol = 1; $0.protocolMin = 0 })
    let tooOld = try await nextHost(old).reject
    #expect(tooOld.code == .updateRequired)
    #expect(tooOld.protocolMin == 0 && tooOld.protocolMax == 0)
    #expect(try await old.receive() == nil, "the rejected connection ends")

    // A client that needs protocol 3: the reject holds the range of the host.
    let young = try FixtureTransport()
    try await young.send(hello { $0.protocol = 3; $0.protocolMin = 3 })
    let tooNew = try await nextHost(young).reject
    #expect(tooNew.code == .updateRequired)
    #expect(tooNew.protocolMin == Limits.protocolVersionMin && tooNew.protocolMax == Limits.protocolVersion)
    #expect(tooNew.message.contains("3 to 3"))
    #expect(try await young.receive() == nil)

    // A client of 2 to 3 gets the challenge.
    let both = try FixtureTransport()
    try await both.send(hello { $0.protocol = 3; $0.protocolMin = 2 })
    #expect(try await nextHost(both).keyChallenge.hostID == FixtureHost.hostID)
}

@Test func a715_nothingIsAnsweredBeforeTheProof() async throws {
    // Before `hello`, any other frame (3.2 host rule 5, and the first frame).
    let first: [(String, Data)] = [
        ("key_proof", try clientFrame { $0.keyProof.deviceID = FixtureHost.deviceID }),
        ("subscribe", try clientFrame { $0.subscribe.handle = 1; $0.subscribe.stream = "host" }),
        ("ping", try clientFrame { $0.ping.nonce = 1 }),
        ("pair_request", try clientFrame { $0.pairRequest.deviceID = FixtureHost.deviceID }),
        ("input", try FrameCodec.encodeTerminal(TerminalHeader(flags: FrameCodec.flagInput, stream: 1, epoch: 1, offset: 0), payload: Data([1]))),
    ]
    for (name, frame) in first { try await expectGoodbye(try FixtureTransport(), frame, "before hello: \(name)") }
    // After `hello`, any frame but `key_proof`.
    let second: [(String, Data)] = [
        ("subscribe", try clientFrame { $0.subscribe.handle = 1; $0.subscribe.stream = "host" }),
        ("ping", try clientFrame { $0.ping.nonce = 1 }),
        ("command", try clientFrame { $0.command.commandID = "c"; $0.command.interruptChat.chatID = "x" }),
        ("unsubscribe", try clientFrame { $0.unsubscribe.handle = 1 }),
        ("pair_request", try clientFrame { $0.pairRequest.deviceID = FixtureHost.deviceID }),
        ("pair_cancel", try clientFrame { $0.pairCancel = PWPairCancel() }),
        ("input", try FrameCodec.encodeTerminal(TerminalHeader(flags: FrameCodec.flagInput, stream: 1, epoch: 1, offset: 0), payload: Data([1]))),
    ]
    for (name, frame) in second {
        let transport = try FixtureTransport()
        try await transport.send(hello())
        _ = try await nextHost(transport)
        try await expectGoodbye(transport, frame, "after hello: \(name)")
    }
}

@Test func a715_afterTheProofHandshakeFramesAreRefused() async throws {
    // As the engine does (conn.rs): a frame of a handshake after `welcome` ends the connection.
    try await expectGoodbye(try await proven(), try clientFrame { $0.pairRequest.deviceID = FixtureHost.deviceID }, "pair_request")
    try await expectGoodbye(try await proven(), try hello(), "a second hello")
    try await expectGoodbye(try await proven(), try clientFrame { $0.keyProof.deviceID = FixtureHost.deviceID }, "a second proof")
    try await expectGoodbye(try await proven(), try clientFrame { $0.pairCancel = PWPairCancel() }, "pair_cancel")
}

@Test func a715_welcomeSaysWhatTheEngineSays() async throws {
    let transport = try FixtureTransport()
    try await transport.send(hello())
    _ = try await nextHost(transport)
    try await transport.send(clientFrame { $0.keyProof.deviceID = FixtureHost.deviceID })
    let welcome = try await nextHost(transport).welcome
    #expect(welcome.protocol == 2)
    #expect(welcome.hostName == "Home Mac")
    #expect(welcome.features == ["terminals"])
}

@Test func a715_closedTransportRefusesAndEnds() async throws {
    let transport = try await proven()
    await transport.close()
    #expect(try await transport.receive() == nil)
    await #expect(throws: (any Error).self) { try await transport.send(try clientFrame { $0.ping.nonce = 1 }) }
}

@Test func a715_garbageEndsTheConnection() async throws {
    let transport = try FixtureTransport()
    try await transport.send(Data([0x7f, 1, 2]))
    let reply = try await nextHost(transport)
    #expect(reply.goodbye.error.code == .badFrame)
    #expect(try await transport.receive() == nil)
}

@Test func a715_commandsAnsweredDone() async throws {
    let transport = try await proven()
    try await transport.send(clientFrame { $0.ping.nonce = 42 })
    #expect(try await nextHost(transport).pong.nonce == 42)

    for (id, build) in [
        ("c-interrupt", { (command: inout PWCommand) in command.interruptChat.chatID = "x" }),
        ("c-presence", { (command: inout PWCommand) in command.setPresence = PWSetPresence() }),
    ] as [(String, (inout PWCommand) -> Void)] {
        try await sentCommand(transport, id, build)
        let done = try await nextHost(transport).commandResult
        #expect(done.commandID == id)
        if case .done = done.result {} else { Issue.record("\(id) gave no done") }
    }
}

@Test func a715_readEventsGivesTheEventsBeforeThePage() async throws {
    let transport = try await proven()
    let tab = PhoneChatSample.tabs[0].id
    let last = try await replay(transport, chat: tab).reset.chat.lastSeq
    // The page before the last event holds all the events before it, with no gap.
    try await sentCommand(transport, "r1") { $0.readEvents.chatID = tab; $0.readEvents.beforeSeq = last + 1 }
    let all = try await nextHost(transport).commandResult.events
    #expect(all.events.map(\.seq) == Array(1...last))
    #expect(all.firstSeq == 1)
    try await sentCommand(transport, "r2") { $0.readEvents.chatID = tab; $0.readEvents.beforeSeq = 2 }
    let first = try await nextHost(transport).commandResult.events
    #expect(first.events.map(\.seq) == [1] && first.firstSeq == 1)
    // None before the first: "older" ends.
    try await sentCommand(transport, "r3") { $0.readEvents.chatID = tab; $0.readEvents.beforeSeq = 1 }
    let none = try await nextHost(transport).commandResult.events
    #expect(none.events.isEmpty && none.firstSeq == 0)
    // A chat of no such ID.
    try await sentCommand(transport, "r4") { $0.readEvents.chatID = "nope"; $0.readEvents.beforeSeq = 5 }
    #expect(try await nextHost(transport).commandResult.error.code == .notFound)
}

@Test func a715_hostStreamHoldsTheSample() async throws {
    let transport = try await proven()
    try await subscribe(transport, "host", handle: 3)
    let reset = try await nextHost(transport).resumeReset
    #expect(reset.handle == 3)
    #expect(reset.reason == .snapshotOnly)
    let snapshot = reset.host.snapshot
    #expect(snapshot.organizations.map(\.name) == [PhoneSample.organization])
    #expect(snapshot.workspaces.count == PhoneSample.workspaces.count)
    #expect(snapshot.workspaces.allSatisfy { $0.state == .ready })
    #expect(snapshot.terminals.map(\.terminalID) == PhoneTerminalSample.tabs.map(\.id))
    #expect(snapshot.terminals.allSatisfy { $0.cols == 80 && $0.rows == 24 })
    // A host sends the IDs of the model and the effort, which the app turns into names.
    #expect(snapshot.chats.allSatisfy { $0.model == "opus" && $0.effort == "xhigh" })
    // The name comes from the host's list (the fixture's Claude list, as the engine gives it).
    #expect(ModelChoices.label(modelID: "opus", list: AgentSamples.claudeModels) == PhoneChatSample.model)
    #expect(ModelChoices.effortName("xhigh") == PhoneChatSample.effort)
    for sample in PhoneSample.workspaces where sample.id != PhoneSample.chatWorkspace.id {
        let chat = try #require(snapshot.chats.first { $0.workspaceID == sample.id })
        #expect(chat.chatID == "chat-\(sample.id)")
        switch sample.state {
        case .needsYou: #expect(chat.pendingApprovals == 1)
        case .working: #expect(chat.state == .running)
        case .unread: #expect(chat.lastSeq == 1 && chat.pendingApprovals == 0)
        case .idle, .failed: #expect(chat.lastSeq == 0 && chat.state == .idle)
        }
    }
    let tabs = snapshot.chats.filter { $0.workspaceID == PhoneSample.chatWorkspace.id }
    #expect(tabs.map(\.chatID).sorted() == PhoneChatSample.tabs.map(\.id).sorted())
    // The store sorts by activity, newest first: the tabs keep the order of the sample.
    #expect(tabs.sorted { $0.activeMs > $1.activeMs }.map(\.chatID) == PhoneChatSample.tabs.map(\.id))
    #expect(tabs.first { $0.chatID == PhoneChatSample.tabs[0].id }?.pendingApprovals == 1)
    #expect(tabs.first { $0.chatID == PhoneChatSample.tabs[1].id }?.state == .running)
}

@Test func a715_agesAreFixedWhenTheFixtureIsMade() async throws {
    let world = FixtureWorld()
    let first = try await proven(world: world)
    try await subscribe(first, "host", handle: 1)
    let before = try await nextHost(first).resumeReset.host.snapshot
    try await Task.sleep(for: .milliseconds(20))
    let second = try await proven(world: world)
    try await subscribe(second, "host", handle: 1)
    let after = try await nextHost(second).resumeReset.host.snapshot
    #expect(before.chats.map(\.activeMs) == after.chats.map(\.activeMs), "a reconnect does not age the chats")
    #expect(before == after)
}

@Test func a715_sessionOfTheFirstTabIsReplayedAsAHostSendsIt() async throws {
    let transport = try await proven()
    let tab = PhoneChatSample.tabs[0].id
    let (reset, events) = try await replay(transport, chat: tab)
    #expect(reset.seq == 0, "the number before the first event that follows")
    #expect(reset.chat.chatID == tab)
    #expect(reset.chat.lastSeq == UInt64(events.count) && reset.chat.lastSeq > 1)
    #expect(events.map(\.seq) == Array(1...reset.chat.lastSeq))
    #expect(reset.queue.isEmpty)
    // The approval is the last event and the one in `pending_approvals`.
    let last = try #require(events.last)
    guard case .approvalRequested(let request)? = last.body else { Issue.record("the last event is not the approval"); return }
    #expect(reset.pendingApprovals == [last])
    #expect(reset.chat.pendingApprovals == 1)
    #expect(request.toolName == "Bash")
    #expect(request.options == [.allowOnce, .deny])
    let sample = try #require(PhoneChatSample.blocks.compactMap { entry -> PhoneApproval? in
        if case .approval(let approval) = entry.block { approval } else { nil }
    }.first)
    let input = try #require(try JSONSerialization.jsonObject(with: Data(request.inputJson.utf8)) as? [String: String])
    #expect(input["command"] == sample.command)
    #expect(input["description"] == sample.detail)
    #expect(request.description_p == sample.detail)
}

@Test func a715_sessionEventsFoldToTheSampleChat() async throws {
    // What the phone makes of the replay: the texts of the sample, the owner's prompt, the end of the turn.
    let transport = try await proven()
    let (reset, events) = try await replay(transport, chat: PhoneChatSample.tabs[0].id)
    var state = ChatState()
    ChatStore.reset(&state, reset)
    for event in events { ChatStore.apply(&state, event) }
    #expect(state.lastSeq == reset.chat.lastSeq)
    #expect(state.oldestSeq == 1 && !state.hasOlder, "nothing older is left to ask for")
    #expect(state.approvals.count == 1)
    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .current, locale: Locale(identifier: "en_US"))
    var owners: [String] = []
    var texts: [String] = []
    var ends: [TurnEndRow] = []
    var tools: [ToolsRow] = []
    for row in rows {
        switch row {
        case .user(let user): owners.append(user.time)
        case .text(let text): texts.append("\(text.block)")
        case .turnEnd(let end): ends.append(end)
        case .tools(let list): tools.append(list)
        default: break
        }
    }
    #expect(owners == ["2:21 PM"])
    #expect(texts.count >= 2)
    #expect(texts.joined().contains("competitionRank"))
    #expect(texts.joined().contains("http://home-mac:3000"))
    #expect(ends.map(\.model) == [PhoneChatSample.model])
    #expect(ends.map(\.time) == ["2:15 PM"] && ends.map(\.duration) == ["48s"])
    // The title of the host is the whole row: "Ran the scoring tests", as the sample says.
    #expect(tools.map(\.title) == ["Ran the scoring tests"])
    #expect(tools.first?.lines.first?.status == .done)
}

@Test func a715_everyListedChatHasAStreamAndOnlyThoseDo() async throws {
    let transport = try await proven()
    try await subscribe(transport, "host", handle: 1)
    let snapshot = try await nextHost(transport).resumeReset.host.snapshot
    var handle: UInt32 = 10
    for chat in snapshot.chats {
        handle += 1
        let (reset, events) = try await replay(transport, chat: chat.chatID, handle: handle)
        #expect(reset.chat == chat, "\(chat.chatID) holds the record of the snapshot")
        #expect(reset.seq == 0 && UInt64(events.count) == chat.lastSeq, "\(chat.chatID) replays its last_seq events")
    }
    for stream in ["session:nope", "session:", "other:1", "term:nope", "term:"] {
        handle += 1
        try await subscribe(transport, stream, handle: handle)
        let error = try await nextHost(transport).streamError
        #expect(error.handle == handle, "\(stream)")
        #expect(error.error.code == .notFound, "\(stream)")
        #expect(error.ended)
    }
}

@Test func a715_sessionResumesFromAPosition() async throws {
    let world = FixtureWorld()
    let transport = try await proven(world: world)
    let tab = PhoneChatSample.tabs[0].id
    let last = try await replay(transport, chat: tab).reset.chat.lastSeq
    // At its end: nothing was missed.
    try await subscribe(transport, "session:\(tab)", handle: 6, position: (1, last))
    let current = try await nextHost(transport)
    guard case .resumeCurrent(let body)? = current.body else { Issue.record("not resume_current"); return }
    #expect(body.handle == 6)
    // One behind: the missing event after a delta.
    try await subscribe(transport, "session:\(tab)", handle: 7, position: (1, last - 1))
    let delta = try await nextHost(transport).resumeDelta
    #expect((delta.from, delta.to) == (last - 1, last))
    #expect(try await nextHost(transport).sessionEvent.event.seq == last)
    // Past the end, and another epoch: a new reset with its reason.
    try await subscribe(transport, "session:\(tab)", handle: 8, position: (1, last + 5))
    #expect(try await nextHost(transport).resumeReset.reason == .ahead)
    for _ in 0..<last { _ = try await nextHost(transport) }
    try await subscribe(transport, "session:\(tab)", handle: 9, position: (9, 1))
    #expect(try await nextHost(transport).resumeReset.reason == .newEpoch)
    for _ in 0..<last { _ = try await nextHost(transport) }
    // With no position the reason is FIRST.
    try await subscribe(transport, "session:\(tab)", handle: 10)
    #expect(try await nextHost(transport).resumeReset.reason == .first)
}

@Test func a715_answeringTheApprovalResolvesItEverywhere() async throws {
    let world = FixtureWorld()
    let transport = try await proven(world: world)
    let tab = PhoneChatSample.tabs[0].id
    try await subscribe(transport, "host", handle: 1)
    let hostSeq = try await nextHost(transport).resumeReset.host.seq
    let (reset, _) = try await replay(transport, chat: tab, handle: 2)
    try await sentCommand(transport, "a1") {
        $0.answerApproval.chatID = tab
        $0.answerApproval.requestID = "req-1"
        $0.answerApproval.decision = .allowOnce
    }
    let done = try await nextHost(transport).commandResult
    #expect(done.commandID == "a1")
    if case .done = done.result {} else { Issue.record("answer_approval gave no done") }
    var resolved: [PWAgentEvent] = []
    for _ in 0..<2 { resolved.append(try await nextHost(transport).sessionEvent.event) }
    #expect(resolved.map(\.seq) == [reset.chat.lastSeq + 1, reset.chat.lastSeq + 2])
    guard case .approvalResolved(let outcome)? = resolved.first?.body else { Issue.record("no approval_resolved"); return }
    #expect(outcome.requestID == "req-1" && outcome.outcome == .allowOnce)
    guard case .sessionState(let state)? = resolved.last?.body else { Issue.record("no session_state"); return }
    #expect(state.state == .idle)
    let upsert = try await nextHost(transport).hostEvent
    #expect(upsert.handle == 1 && upsert.seq == hostSeq + 1)
    #expect(upsert.chatUpserted.chatID == tab)
    #expect(upsert.chatUpserted.pendingApprovals == 0)
    #expect(upsert.chatUpserted.lastSeq == reset.chat.lastSeq + 2)

    // The same request again: nothing waits for it.
    try await sentCommand(transport, "a2") { $0.answerApproval.chatID = tab; $0.answerApproval.requestID = "req-1" }
    #expect(try await nextHost(transport).commandResult.error.code == .notFound)

    // A new connection finds the answer: no approval waits, the events are kept.
    let again = try await proven(world: world)
    let (second, events) = try await replay(again, chat: tab)
    #expect(second.pendingApprovals.isEmpty && second.chat.pendingApprovals == 0)
    #expect(events.count == Int(reset.chat.lastSeq + 2))
}

@Test func a715_sendingAPromptStoresItAndLeavesTheQueue() async throws {
    let transport = try await proven()
    let tab = PhoneChatSample.tabs[0].id
    try await subscribe(transport, "host", handle: 1)
    let hostSeq = try await nextHost(transport).resumeReset.host.seq
    let (reset, _) = try await replay(transport, chat: tab, handle: 2)
    try await sentCommand(transport, "p1") {
        $0.sendPrompt.chatID = tab
        $0.sendPrompt.promptID = "prompt-x"
        var block = PWPromptBlock()
        block.text = "hello there"
        $0.sendPrompt.blocks = [block]
    }
    let status = try await nextHost(transport).commandResult
    #expect(status.commandID == "p1")
    #expect(status.prompt.promptID == "prompt-x" && status.prompt.state == .accepted)
    var events: [PWAgentEvent] = []
    for _ in 0..<3 { events.append(try await nextHost(transport).sessionEvent.event) }
    #expect(events.map(\.seq) == [reset.chat.lastSeq + 1, reset.chat.lastSeq + 2, reset.chat.lastSeq + 3])
    guard case .prompt(let accepted)? = events[0].body, case .prompt(let delivered)? = events[1].body,
        case .itemCompleted(let message)? = events[2].body
    else { Issue.record("the events are not prompt, prompt, message"); return }
    #expect(accepted.state == .accepted && delivered.state == .delivered && accepted.promptID == "prompt-x")
    #expect(message.item.kind == .userMessage && message.item.blocks.first?.text == "hello there")
    let upsert = try await nextHost(transport).hostEvent
    #expect(upsert.seq == hostSeq + 1 && upsert.chatUpserted.lastSeq == reset.chat.lastSeq + 3)

    // The reducer: the prompt is in the queue after the answer and out after the events.
    var state = ChatState()
    ChatStore.reset(&state, reset)
    ChatStore.sending(&state, promptID: "prompt-x", blocks: [])
    ChatStore.sent(&state, status.prompt)
    #expect(state.queue.count == 1)
    for event in events { ChatStore.apply(&state, event) }
    #expect(state.queue.isEmpty)

    // A chat of no such ID.
    try await sentCommand(transport, "p2") { $0.sendPrompt.chatID = "nope"; $0.sendPrompt.promptID = "x" }
    #expect(try await nextHost(transport).commandResult.error.code == .notFound)
}

@Test func a715_resizingATerminalTellsTheNewSize() async throws {
    let world = FixtureWorld()
    let transport = try await proven(world: world)
    let id = PhoneTerminalSample.tabs[0].id
    try await subscribe(transport, "host", handle: 1)
    let hostSeq = try await nextHost(transport).resumeReset.host.seq
    try await sentCommand(transport, "z1") { $0.resizeTerminal.terminalID = id; $0.resizeTerminal.cols = 50; $0.resizeTerminal.rows = 30 }
    let done = try await nextHost(transport).commandResult
    if case .done = done.result {} else { Issue.record("resize_terminal gave no done") }
    let upsert = try await nextHost(transport).hostEvent
    #expect(upsert.handle == 1 && upsert.seq == hostSeq + 1)
    #expect(upsert.terminalUpserted.terminalID == id)
    #expect(upsert.terminalUpserted.cols == 50 && upsert.terminalUpserted.rows == 30)
    // Another terminal keeps its size, and a new connection holds the new one.
    let again = try await proven(world: world)
    try await subscribe(again, "host", handle: 1)
    let terminals = try await nextHost(again).resumeReset.host.snapshot.terminals
    #expect(terminals.first { $0.terminalID == id }.map { ($0.cols, $0.rows) } ?? (0, 0) == (50, 30))
    #expect(terminals.first { $0.terminalID == PhoneTerminalSample.tabs[1].id }.map { ($0.cols, $0.rows) } ?? (0, 0) == (80, 24))
    try await sentCommand(transport, "z2") { $0.resizeTerminal.terminalID = "nope"; $0.resizeTerminal.cols = 1; $0.resizeTerminal.rows = 1 }
    #expect(try await nextHost(transport).commandResult.error.code == .notFound)
}

/// The snapshot frames of a terminal after its reset, to the end of its snapshot.
private func collectSnapshot(_ transport: FixtureTransport, count: Int, stream: UInt16) async throws -> (data: Data, frames: [Int]) {
    var data = Data()
    var sizes: [Int] = []
    while data.count < count {
        guard case .output(let header, let payload) = try await nextFrame(transport) else {
            Issue.record("a message where terminal bytes were expected")
            break
        }
        #expect(header.flags & FrameCodec.flagSnapshot != 0)
        #expect(header.stream == stream)
        #expect(header.offset == UInt64(data.count))
        data.append(payload)
        sizes.append(payload.count)
    }
    return (data, sizes)
}

@Test func a715_terminalStreamsHoldTheSampleBytes() async throws {
    let transport = try await proven()
    let expected = try PhoneTerminalSample.bytes.get()
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 4)
    let reset = try await nextHost(transport).resumeReset
    #expect(reset.reason == .first)
    #expect(reset.terminal.cols == 80 && reset.terminal.rows == 24)
    #expect(reset.terminal.snapshotBytes == UInt64(expected.count) && reset.terminal.offset == UInt64(expected.count))
    let held = try await collectSnapshot(transport, count: expected.count, stream: 4)
    #expect(held.data == expected)
    // At its end a position gets resume_current.
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 5, position: (1, UInt64(expected.count)))
    guard case .resumeCurrent? = try await nextHost(transport).body else { Issue.record("not resume_current"); return }
    // The second terminal has a reset and no bytes.
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[1].id)", handle: 6)
    let empty = try await nextHost(transport).resumeReset
    #expect(empty.terminal.snapshotBytes == 0)
}

@Test func a715_aLargeSnapshotIsSplitIntoFrames() async throws {
    let expected = try PhoneTerminalSample.bytes.get()
    let size = 100
    #expect(expected.count > 3 * size, "the sample is long enough to split")
    let transport = try await proven(maxPayload: size)
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 4)
    _ = try await nextHost(transport)
    let held = try await collectSnapshot(transport, count: expected.count, stream: 4)
    #expect(held.data == expected)
    #expect(held.frames.dropLast().allSatisfy { $0 == size }, "each frame is full but the last")
    #expect(held.frames.count == (expected.count + size - 1) / size)
    #expect(held.frames.allSatisfy { $0 <= size && $0 > 0 })
    // One byte over a frame: two frames. A snapshot of exactly one frame: one.
    let exact = try await proven(maxPayload: expected.count)
    try await subscribe(exact, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 4)
    _ = try await nextHost(exact)
    #expect(try await collectSnapshot(exact, count: expected.count, stream: 4).frames == [expected.count])
    let over = try await proven(maxPayload: expected.count - 1)
    try await subscribe(over, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 4)
    _ = try await nextHost(over)
    #expect(try await collectSnapshot(over, count: expected.count, stream: 4).frames == [expected.count - 1, 1])
    await #expect(throws: (any Error).self) { _ = try FixtureTransport(maxPayload: 0) }
}

@Test func a715_typedBytesComeBackAsOutput() async throws {
    let world = FixtureWorld()
    let transport = try await proven(world: world)
    let id = PhoneTerminalSample.tabs[0].id
    let sample = try PhoneTerminalSample.bytes.get()
    try await subscribe(transport, "term:\(id)", handle: 4)
    _ = try await nextHost(transport)
    _ = try await collectSnapshot(transport, count: sample.count, stream: 4)
    let typed = Data("ls\r".utf8)
    // The fixture echoes Return as a line end, as a terminal does.
    let echoed = Data("ls\r\n".utf8)
    try await transport.send(
        FrameCodec.encodeTerminal(TerminalHeader(flags: FrameCodec.flagInput, stream: 4, epoch: 1, offset: 0), payload: typed))
    guard case .output(let header, let payload) = try await nextFrame(transport) else { Issue.record("no output"); return }
    #expect(payload == echoed && header.stream == 4)
    #expect(header.flags & FrameCodec.flagSnapshot == 0)
    #expect(header.offset == UInt64(sample.count), "the echo follows the bytes that the terminal held")
    // The next bytes follow the first, and a new connection holds both in its snapshot.
    try await transport.send(
        FrameCodec.encodeTerminal(TerminalHeader(flags: FrameCodec.flagInput, stream: 4, epoch: 1, offset: 0), payload: Data("a".utf8)))
    guard case .output(let second, _) = try await nextFrame(transport) else { Issue.record("no second output"); return }
    #expect(second.offset == UInt64(sample.count + echoed.count))
    let again = try await proven(world: world)
    try await subscribe(again, "term:\(id)", handle: 4)
    #expect(try await nextHost(again).resumeReset.terminal.snapshotBytes == UInt64(sample.count + echoed.count + 1))
    // Input to a stream that is no terminal of this connection is dropped; the connection goes on.
    try await transport.send(
        FrameCodec.encodeTerminal(TerminalHeader(flags: FrameCodec.flagInput, stream: 99, epoch: 1, offset: 0), payload: Data("x".utf8)))
    try await transport.send(clientFrame { $0.ping.nonce = 9 })
    #expect(try await nextHost(transport).pong.nonce == 9)
}

@Test func a715_unreadableSampleBytesEndOnlyThatStream() async throws {
    struct Broken: Error {}
    let world = FixtureWorld(terminalSample: .failure(Broken()))
    let transport = try await proven(world: world)
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[0].id)", handle: 4)
    let error = try await nextHost(transport).streamError
    #expect(error.handle == 4 && error.error.code == .internal && error.ended)
    // The connection and the other streams are alive.
    try await subscribe(transport, "term:\(PhoneTerminalSample.tabs[1].id)", handle: 5)
    #expect(try await nextHost(transport).resumeReset.terminal.snapshotBytes == 0)
    try await subscribe(transport, "host", handle: 6)
    _ = try await nextHost(transport)
    try await transport.send(clientFrame { $0.ping.nonce = 1 })
    #expect(try await nextHost(transport).pong.nonce == 1)
}

@Test func a715_folderHoldsTheRecordAlone() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    #expect(try folder.records.load() == [FixtureHost.record])
    #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("pairing.json").path))
    // A second start removes what the first left.
    let marker = folder.url.appendingPathComponent("marker")
    try Data("x".utf8).write(to: marker)
    _ = try FixtureHost.folder(in: temp.url)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    #expect(FixtureHost.record.deviceID == FixtureHost.deviceID)
}

// MARK: The model on the fixture

@MainActor private func fixtureModel() async throws -> (PhoneModel, PhoneTempFolder) {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready with its workspaces") {
        model.hosts.first?.state == .ready && !(model.hosts.first?.work.workspaces.isEmpty ?? true)
    }
    return (model, temp)
}

@MainActor @Test func a715_everyChatOfTheFixtureIsCurrentAndHasNothingOlder() async throws {
    let (model, temp) = try await fixtureModel()
    defer { temp.remove() }
    let recordID = FixtureHost.recordID
    // The first tab, a second tab, a chat of another workspace, and a chat with a stored text.
    for chat in [PhoneChatSample.tabs[0].id, PhoneChatSample.tabs[1].id, "chat-ws-admin", "chat-ws-blend"] {
        model.watchChat(chat, on: recordID)
        await phoneEventually("\(chat) is current") { model.chat?.state.chat.chatID == chat && !model.chatCatchingUp }
        #expect(model.chat?.state.hasOlder == false, "\(chat) has nothing older")
    }
    model.watchChat(PhoneChatSample.tabs[0].id, on: recordID)
    await phoneEventually("the sample approval") { model.chat?.state.approvals.count == 1 && !model.chatCatchingUp }
    #expect(model.chat?.state.entries.count ?? 0 >= 5)
    await model.stop()
}

@MainActor @Test func a715_sendingAndAnsweringChangeTheChatOfTheFixture() async throws {
    let (model, temp) = try await fixtureModel()
    defer { temp.remove() }
    model.watchChat(PhoneChatSample.tabs[0].id, on: FixtureHost.recordID)
    await phoneEventually("the sample approval") { model.chat?.state.approvals.count == 1 && !model.chatCatchingUp }
    let before = model.chat?.state.entries.count ?? 0

    try await model.send("hello fixture")
    await phoneEventually("the prompt left the queue and shows in the chat") {
        model.chat?.state.queue.isEmpty == true && (model.chat?.state.entries.count ?? 0) > before
    }

    model.answer(chatID: PhoneChatSample.tabs[0].id, requestID: "req-1", decision: .allowOnce, choiceID: "")
    await phoneEventually("the approval is resolved and the answer is no longer on its way") {
        model.chat?.state.approvals.isEmpty == true && model.answersOnTheirWay.isEmpty
    }
    #expect(model.chat?.state.chat.pendingApprovals == 0)
    await model.stop()
}
