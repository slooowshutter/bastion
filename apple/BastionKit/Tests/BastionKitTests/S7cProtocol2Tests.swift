import Foundation
import Network
import Testing

@testable import BastionKit

// Tests of the shared change S1 of part 7, Swift side (card S7c): the version
// range of `hello`, `lastReject`, the version of a connection, the frames of
// part 7 after `welcome`, the offer in `HostStore`, the commands of part 7,
// `HostRecord.hostKey`, `TransportError.httpStatus` and the limits of
// CONTRACTS-7.md section 14. They pass with S1 alone: no card of part 7 is
// needed.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 2, probeTimeout: 0.2, reconnectDelays: [0, 0.05])

// MARK: - A scripted host

/// The frames of one connection toward the client.
private actor Wire {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private(set) var open = true

    func push(_ frame: Data?) {
        guard open else { return }
        if frame == nil { open = false }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }
}

/// What the host answers to one client message, on the connection of number
/// `dial` (from 1): frames to send, then the end when `close` is true.
private struct Reply: Sendable {
    var frames: [BNHostMessage]
    var close = false
}

/// A host that answers each client message with the reply of `answer`, and
/// keeps every message that it got.
private actor ScriptHost {
    private(set) var dials = 0
    private(set) var received: [BNClientMessage] = []
    let answer: @Sendable (Int, BNClientMessage) -> Reply

    init(_ answer: @escaping @Sendable (Int, BNClientMessage) -> Reply) {
        self.answer = answer
    }

    func accept() -> Int {
        dials += 1
        return dials
    }

    func take(_ message: BNClientMessage) { received.append(message) }

    var hellos: [BNHello] { received.compactMap { if case .hello(let hello)? = $0.body { hello } else { nil } } }
    var commands: [BNCommand] { received.compactMap { if case .command(let command)? = $0.body { command } else { nil } } }
}

private struct ScriptTransport: Transport {
    let host: ScriptHost
    let dial: Int
    let wire = Wire()

    func send(_ frame: Data) async throws {
        guard await wire.open else { throw TransportError.notConnected("closed") }
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
        await host.take(message)
        let reply = host.answer(dial, message)
        for answer in reply.frames { await wire.push(try FrameCodec.encode(answer)) }
        if reply.close { await wire.push(nil) }
    }

    func receive() async throws -> Data? { await wire.next() }
    func close() async { await wire.push(nil) }
}

private struct ScriptDialer: TransportDialer {
    let host: ScriptHost
    func dial() async throws -> any Transport { ScriptTransport(host: host, dial: await host.accept()) }
}

/// The answers of a host of today after `welcome`: a `host` snapshot, a pong,
/// and `result` for each command.
private func afterWelcome(_ message: BNClientMessage, result: BNCommandResult.OneOf_Result = .done(BNDone())) -> Reply {
    var answer = BNHostMessage()
    switch message.body {
    case .subscribe(let subscribe):
        answer.resumeReset.handle = subscribe.handle
        answer.resumeReset.reason = .snapshotOnly
    case .ping(let ping):
        answer.pong.nonce = ping.nonce
    case .command(let command):
        answer.commandResult.commandID = command.commandID
        answer.commandResult.result = result
    default:
        return Reply(frames: [])
    }
    return Reply(frames: [answer])
}

private func welcome(protocol version: UInt32) -> BNHostMessage {
    var answer = BNHostMessage()
    answer.welcome.protocol = version
    answer.welcome.hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
    answer.welcome.hostName = "home-mac"
    return answer
}

private func reject(_ code: BNRejectCode, min: UInt32 = 0, max: UInt32 = 0) -> BNHostMessage {
    var answer = BNHostMessage()
    answer.reject.code = code
    answer.reject.hostBuild = "other-build"
    answer.reject.protocolMin = min
    answer.reject.protocolMax = max
    answer.reject.message = "This client speaks protocol 1 to 2, this host \(min) to \(max)."
    return answer
}

/// A host that answers `hello` with `first` and serves like a host of today after a welcome.
private func host(answering first: BNHostMessage, result: BNCommandResult.OneOf_Result = .done(BNDone())) -> ScriptHost {
    ScriptHost { _, message in
        if case .hello = message.body {
            if case .reject = first.body { return Reply(frames: [first], close: true) }
            return Reply(frames: [first])
        }
        return afterWelcome(message, result: result)
    }
}

/// Collects the states of a connection.
private actor States {
    private(set) var all: [ConnectionState] = []
    /// `lastReject` as the connection held it when each state came.
    private(set) var rejectAtState: [BNReject?] = []
    func add(_ state: ConnectionState, _ reject: BNReject?) {
        all.append(state)
        rejectAtState.append(reject)
    }
}

private func connect(_ host: ScriptHost) -> (Connection, States, Task<Void, Never>) {
    let connection = Connection(
        dialer: ScriptDialer(host: host), credentials: Credentials(deviceID: BastionID.make(), token: "t", build: "b"), timing: fast)
    let states = States()
    let pump = Task {
        for await event in connection.events {
            if case .state(let state) = event { await states.add(state, await connection.lastReject) }
        }
    }
    return (connection, states, pump)
}

private func eventually(_ what: String, seconds: Double = 10, _ condition: @Sendable () async -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("not in \(seconds) seconds: \(what)")
}

// MARK: - The version range (CONTRACTS-7.md 2.2)

@Test func s7c_helloSendsTheRange() async throws {
    let host = host(answering: welcome(protocol: 2))
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    let hello = try #require(await host.hellos.first)
    #expect(hello.protocol == 2)
    #expect(hello.protocolMin == 1)
    #expect(hello.clientNonce.isEmpty, "a token hello is not keyed")
    #expect(hello.token == "t")
    #expect(await connection.connectionVersion == 2)
    #expect(await connection.lastReject == nil)
    #expect(await connection.hostRow == nil, "a token connection has no row of the phone")
    await connection.stop()
    #expect(await connection.connectionVersion == nil, "the version lives as long as its connection")
    pump.cancel()
}

@Test func s7c_aHostOfProtocol1RejectsWithNoRange() async {
    let host = host(answering: reject(.updateRequired))
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("rejected") { await states.all.last == .rejected(.updateRequired) }
    let last = await connection.lastReject
    #expect(last?.code == .updateRequired)
    #expect(last?.protocolMax == 0, "a host of protocol 1 sends no range: the host is too old")
    #expect(await states.rejectAtState.last??.code == .updateRequired, "lastReject is set before the state turns rejected")
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await host.dials == 1, "no retry after UPDATE_REQUIRED")
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aHostOfProtocol3To4RejectsWithItsRange() async {
    let host = host(answering: reject(.updateRequired, min: 3, max: 4))
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("rejected") { await states.all.last == .rejected(.updateRequired) }
    let last = await connection.lastReject
    #expect(last?.protocolMin == 3)
    #expect(last?.protocolMax == 4, "protocol_max is above the protocol_min that this client sent: this app is too old")
    #expect(last?.hostBuild == "other-build")
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aWelcomeOfVersion1IsKept() async {
    let host = host(answering: welcome(protocol: 1))
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    #expect(await connection.connectionVersion == 1)
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aWelcomeOutsideTheRangeIsABadHandshake() async {
    for version: UInt32 in [3, 0] {
        let host = host(answering: welcome(protocol: version))
        let (connection, states, pump) = connect(host)
        await connection.start()
        await eventually("a retry after a welcome of version \(version)") { await host.dials >= 3 }
        #expect(await !states.all.contains(.ready), "a welcome of version \(version) is refused")
        #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } }, "it is a failure of the transport, retried")
        #expect(await connection.lastFailure?.contains("protocol \(version)") == true)
        #expect(await connection.connectionVersion == nil)
        await connection.stop()
        pump.cancel()
    }
}

@Test func s7c_aWelcomeClearsTheLastReject() async {
    // The first try is refused; the owner acts; the second gets welcome.
    let host = ScriptHost { dial, message in
        if case .hello = message.body {
            return dial == 1 ? Reply(frames: [reject(.revoked)], close: true) : Reply(frames: [welcome(protocol: 2)])
        }
        return afterWelcome(message)
    }
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("rejected") { await states.all.last == .rejected(.revoked) }
    #expect(await connection.lastReject?.code == .revoked)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    #expect(await connection.lastReject == nil)
    await connection.stop()
    pump.cancel()
}

@Test func s7c_framesOfPart7AfterWelcomeAreDropped() async throws {
    let host = ScriptHost { _, message in
        switch message.body {
        case .hello:
            return Reply(frames: [welcome(protocol: 2)])
        case .subscribe:
            // A host that sends the frames of a handshake and of a pairing after welcome.
            var challenge = BNHostMessage()
            challenge.keyChallenge.hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
            var pending = BNHostMessage()
            pending.pairPending.hostName = "home-mac"
            var result = BNHostMessage()
            result.pairResult.outcome = .allowed
            return Reply(frames: [challenge, pending, result] + afterWelcome(message).frames)
        default:
            return afterWelcome(message)
        }
    }
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    // The connection still serves: a command gets its answer.
    _ = try await connection.run(.listTerminals(BNListTerminals()))
    #expect(await states.all == [.connecting, .handshaking, .ready])
    #expect(await host.dials == 1)
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aFirstAnswerOfPart7IsABadHandshakeForAToken() async {
    let host = ScriptHost { _, message in
        var challenge = BNHostMessage()
        challenge.keyChallenge.hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
        if case .hello = message.body { return Reply(frames: [challenge]) }
        return afterWelcome(message)
    }
    let (connection, states, pump) = connect(host)
    await connection.start()
    await eventually("a retry") { await host.dials >= 2 }
    #expect(await !states.all.contains(.ready))
    #expect(await !states.all.contains(.unverified), "a token connection never reaches unverified")
    #expect(await connection.hostRow == nil)
    await connection.stop()
    pump.cancel()
}

// MARK: - The commands of part 7 (CONTRACTS-7.md section 8)

@Test func s7c_beginPairingGivesTheOffer() async throws {
    var offer = BNPairingOffer()
    offer.offerID = "0c9d8e7f-6a5b-4c3d-9e2f-1a0b9c8d7e6f"
    offer.code = "K7QDM2XR9FTP"
    offer.link = "bastion://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP"
    offer.expiresMs = 1_794_400_600_000
    let host = host(answering: welcome(protocol: 2), result: .pairingOffer(offer))
    let (connection, _, pump) = connect(host)
    await connection.start()
    #expect(try await connection.beginPairing() == offer)
    let sent = try #require(await host.commands.last)
    #expect(sent.body == .beginPairing(BNBeginPairing()))
    await connection.stop()
    pump.cancel()
}

@Test func s7c_commandsOfPart7SendTheirBodies() async throws {
    let host = host(answering: welcome(protocol: 2))
    let (connection, _, pump) = connect(host)
    await connection.start()

    try await connection.endPairing(offerID: "offer-1")
    try await connection.answerPair(offerID: "offer-1", deviceID: "device-1", decision: .allow)
    try await connection.registerPush(token: "0a1b", environment: .sandbox, topic: "com.marclamy.bastion")
    try await connection.removePush()
    try await connection.setPresence(active: true, chatID: "chat-1")
    try await connection.setPresence(active: false)

    var end = BNEndPairing()
    end.offerID = "offer-1"
    var answer = BNAnswerPair()
    answer.offerID = "offer-1"
    answer.deviceID = "device-1"
    answer.decision = .allow
    var register = BNRegisterPush()
    register.token = "0a1b"
    register.environment = .sandbox
    register.topic = "com.marclamy.bastion"
    var present = BNSetPresence()
    present.active = true
    present.chatID = "chat-1"
    let bodies = await host.commands.map(\.body)
    #expect(
        bodies == [
            .endPairing(end), .answerPair(answer), .registerPush(register), .removePush(BNRemovePush()), .setPresence(present),
            .setPresence(BNSetPresence()),
        ])
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aCommandErrorOfPart7IsThrown() async throws {
    var error = BNError()
    error.code = .failedPrecondition
    error.message = "Add a phone from a Mac."
    let host = host(answering: welcome(protocol: 2), result: .error(error))
    let (connection, _, pump) = connect(host)
    await connection.start()
    await #expect(throws: CommandError(code: .failedPrecondition, message: "Add a phone from a Mac.")) { try await connection.beginPairing() }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "Add a phone from a Mac.")) { try await connection.removePush() }
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aResultOfAnotherKindIsAnError() async throws {
    let other = host(answering: welcome(protocol: 2), result: .done(BNDone()))
    let (connection, _, pump) = connect(other)
    await connection.start()
    await #expect(throws: Connection.otherKind) { try await connection.beginPairing() }
    await connection.stop()
    pump.cancel()

    let offering = host(answering: welcome(protocol: 2), result: .pairingOffer(BNPairingOffer()))
    let (second, _, secondPump) = connect(offering)
    await second.start()
    await #expect(throws: Connection.otherKind) { try await second.setPresence(active: true) }
    await second.stop()
    secondPump.cancel()
}

// MARK: - The offer in the host stream (CONTRACTS-7.md 4.5)

private func offer(_ id: String, asker: String? = nil) -> BNPairOfferInfo {
    var offer = BNPairOfferInfo()
    offer.offerID = id
    offer.expiresMs = 1_794_400_600_000
    offer.createdBy = "mac-device"
    if let asker {
        offer.asker.deviceID = asker
        offer.asker.name = "Marc\u{2019}s iPhone"
        offer.asker.kind = .phone
        offer.asker.connected = true
    }
    return offer
}

private func snapshot(seq: UInt64, offer: BNPairOfferInfo?) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeReset.epoch = 1
    message.resumeReset.host.seq = seq
    if let offer { message.resumeReset.host.snapshot.pairOffer = offer }
    return message
}

private func event(seq: UInt64, _ body: BNHostEvent.OneOf_Event) -> BNHostMessage {
    var message = BNHostMessage()
    message.hostEvent.seq = seq
    message.hostEvent.event = body
    return message
}

private func ended(_ id: String, _ outcome: BNPairOutcome) -> BNPairOfferEnded {
    var end = BNPairOfferEnded()
    end.offerID = id
    end.outcome = outcome
    return end
}

@Test func s7c_theSnapshotGivesTheOffer() {
    var state = HostState()
    #expect(state.pairOffer == nil && state.lastPairEnd == nil)
    #expect(HostStore.reduce(&state, snapshot(seq: 5, offer: offer("o1"))) == .none)
    #expect(state.pairOffer == offer("o1"))

    // A new snapshot with no offer (the engine restarted): no offer, and no end of the stream before it.
    #expect(HostStore.reduce(&state, event(seq: 6, .pairOfferEnded(ended("o1", .expired)))) == .none)
    #expect(state.lastPairEnd == ended("o1", .expired))
    #expect(HostStore.reduce(&state, snapshot(seq: 1, offer: nil)) == .none)
    #expect(state.pairOffer == nil)
    #expect(state.lastPairEnd == nil)
}

@Test func s7c_anUpsertTakesThePlaceOfTheOffer() {
    var state = HostState()
    _ = HostStore.reduce(&state, snapshot(seq: 1, offer: nil))
    #expect(HostStore.reduce(&state, event(seq: 2, .pairOfferUpserted(offer("o1")))) == .none)
    #expect(state.pairOffer == offer("o1"))
    #expect(HostStore.reduce(&state, event(seq: 3, .pairOfferUpserted(offer("o1", asker: "phone-1")))) == .none)
    #expect(state.pairOffer?.asker.deviceID == "phone-1")
    #expect(state.seq == 3)
    #expect(state.terminals.isEmpty, "the offer changes no terminal")
}

@Test func s7c_anEndRemovesItsOfferOnly() {
    var state = HostState()
    _ = HostStore.reduce(&state, snapshot(seq: 1, offer: offer("o2")))
    // The end of an older offer leaves the one that lives.
    #expect(HostStore.reduce(&state, event(seq: 2, .pairOfferEnded(ended("o1", .replaced)))) == .none)
    #expect(state.pairOffer == offer("o2"))
    #expect(state.lastPairEnd == ended("o1", .replaced))
    #expect(HostStore.reduce(&state, event(seq: 3, .pairOfferEnded(ended("o2", .allowed)))) == .none)
    #expect(state.pairOffer == nil)
    #expect(state.lastPairEnd == ended("o2", .allowed))
}

@Test func s7c_offerEventsFollowTheSequence() {
    var state = HostState()
    #expect(HostStore.reduce(&state, event(seq: 1, .pairOfferUpserted(offer("o1")))) == .subscribeAgain, "an event before the snapshot")
    #expect(state.pairOffer == nil)
    _ = HostStore.reduce(&state, snapshot(seq: 1, offer: nil))
    #expect(HostStore.reduce(&state, event(seq: 3, .pairOfferUpserted(offer("o1")))) == .subscribeAgain, "a gap")
    #expect(state.pairOffer == nil)
    #expect(HostStore.reduce(&state, event(seq: 2, .pairOfferUpserted(offer("o1")))) == .none)
    #expect(HostStore.reduce(&state, event(seq: 2, .pairOfferEnded(ended("o1", .denied)))) == .none, "a duplicate changes nothing")
    #expect(state.pairOffer == offer("o1"))
    #expect(state.lastPairEnd == nil)
}

// MARK: - The host record (CONTRACTS-7.md 9.2)

@Test func s7c_aRecordFileOfTodayStillDecodes() throws {
    // The form that HostRecordFile wrote before part 7: no "hostKey".
    let today = """
        [
          {
            "colorHex" : "#4ade80",
            "deviceID" : "2b3c4d5e-6f70-4a81-9b2c-3d4e5f607182",
            "deviceTool" : {
              "allowAlways" : false,
              "enabled" : true
            },
            "endpoint" : {
              "webSocket" : {
                "url" : "ws:\\/\\/home-mac:7433\\/v1\\/socket"
              }
            },
            "firstHostID" : "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5",
            "id" : "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d",
            "name" : "home-mac",
            "shortName" : "home"
          },
          {
            "colorHex" : "#60a5fa",
            "deviceID" : "3c4d5e6f-7081-4b92-8c3d-4e5f60718293",
            "endpoint" : {
              "local" : {
                "socketPath" : "\\/tmp\\/pw\\/state\\/bastiond.sock"
              }
            },
            "id" : "8b7c6d5e-4f3a-4b2c-9d1e-0f9a8b7c6d5e",
            "name" : "This Mac",
            "shortName" : "Mac"
          }
        ]
        """
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-s7c-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("hosts.json")
    try Data(today.utf8).write(to: url)
    let records = try HostRecordFile(url: url).load()
    #expect(records.count == 2)
    #expect(records.allSatisfy { $0.hostKey == nil }, "a record of today is a token device")
    #expect(records[0].firstHostID == "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5")
    #expect(records[0].deviceTool?.enabled == true)
    #expect(records[0].endpoint == .webSocket(url: try #require(URL(string: "ws://home-mac:7433/v1/socket"))))
    #expect(records[1].endpoint == .local(socketPath: "/tmp/pw/state/bastiond.sock"))
}

@Test func s7c_theHostKeySurvivesTheFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-s7c-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = HostRecordFile(url: folder.appendingPathComponent("hosts.json"))
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    var record = HostRecord(
        id: BastionID.make(), name: "home-mac", shortName: "home", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: BastionID.make())
    #expect(record.hostKey == nil)
    record.hostKey = "04" + String(repeating: "ab", count: 64)
    record.firstHostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
    try file.save([record])
    #expect(try file.load() == [record])
}

// MARK: - The refused upgrade (CONTRACTS-7.md 5.3 row 3)

/// A listener on the loopback that answers every upgrade with HTTP 403, as
/// a host does for a peer that checks 2 to 5 of CONTRACTS.md 11.1 refuse.
private func refusingListener() async throws -> (NWListener, URL) {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let answer = Data("HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\nconnection: close\r\n\r\n".utf8)
    listener.newConnectionHandler = { peer in
        peer.start(queue: .global())
        peer.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { _, _, _, _ in
            peer.send(content: answer, completion: .contentProcessed { _ in peer.cancel() })
        }
    }
    listener.start(queue: .global())
    await eventually("the port of the listener") { (listener.port?.rawValue ?? 0) != 0 }
    let port = try #require(listener.port?.rawValue)
    return (listener, try #require(URL(string: "ws://127.0.0.1:\(port)\(Limits.socketPath)")))
}

@Test func s7c_anHTTPAnswerToTheUpgradeIsItsStatus() async throws {
    let (listener, url) = try await refusingListener()
    defer { listener.cancel() }
    let dialer = WebSocketDialer(url: url)
    #expect(dialer.endpoint == url)
    let transport = try await dialer.dial()
    await #expect(throws: TransportError.httpStatus(403)) { _ = try await transport.receive() }
    await transport.close()
}

/// The Mac shows the cause of a failed try in its menu: a refused upgrade
/// reads as the status, not as the name of a Swift case.
@Test func s7c_aRefusedUpgradeReadsWell() async throws {
    let (listener, url) = try await refusingListener()
    defer { listener.cancel() }
    let connection = Connection(
        dialer: WebSocketDialer(url: url), credentials: Credentials(deviceID: BastionID.make(), token: "t", build: "b"), timing: fast)
    let pump = Task { for await _ in connection.events {} }
    await connection.start()
    await eventually("the cause of the failure") { await connection.lastFailure != nil }
    #expect(await connection.lastFailure == "the host answered HTTP 403")
    #expect(await connection.hostRow == nil, "a token connection has no row")
    await connection.stop()
    pump.cancel()
}

@Test func s7c_aDialerHasNoEndpointUnlessItSaysSo() {
    #expect(LocalSocketDialer(path: "/tmp/pw/state/bastiond.sock").endpoint == nil)
    #expect(ScriptDialer(host: ScriptHost { _, _ in Reply(frames: []) }).endpoint == nil)
}

// MARK: - The limits (CONTRACTS-7.md section 14)

@Test func s7c_theLimitsOfPart7() {
    #expect(Limits.protocolVersion == 2)
    #expect(Limits.protocolVersionMin == 1)
    #expect(Limits.authNonceBytes == 32)
    #expect(Limits.p256PublicKeyBytes == 65)
    #expect(Limits.p256SignatureBytes == 64)
    #expect(Limits.pairProofBytes == 32)
    #expect(Limits.pairCodeChars == 12)
    #expect(Limits.pairOfferTTL == 600)
    #expect(Limits.pairAddressesMax == 8)
    #expect(Limits.pairLinkMaxBytes == 1_024)
    #expect(Limits.deviceNameMax == 40)
    #expect(Limits.presenceIdle == 120)
    #expect(Limits.phoneBackgroundKeep == 20)
    #expect(Limits.notifyActionWait == 25)
    #expect(Limits.notifyApprovalWait == 5)
    #expect(Limits.notifyApprovalTextMax == 160)
    #expect(Limits.terminalZoomMax == 4)
    #expect(Limits.phoneTerminalFitFont == 11)
    #expect(Limits.portStable == 7_433)
    #expect(KeyedHandshake.protocolMin == 2)
}

// MARK: - The rows of CONTRACTS-7.md 5.3

@Test func s7c_rowsCarryTheirNumbers() {
    #expect(HostRow.allCases.map(\.rawValue) == [2, 3, 5, 13, 15, 19, 20, 21, 22, 23, 24])
    #expect(PairingRow.allCases.map(\.rawValue) == Array(1...13))
    #expect(PairingRow.allCases.filter(\.keeps).map(\.rawValue) == [1, 2, 3, 12, 13])
}
