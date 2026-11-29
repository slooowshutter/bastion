import CryptoKit
import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Test support of the phone cards, owned by S7e: a scripted keyed host of
// protocol 2 on a fake transport, as strict as the engine where the phone's
// tests lean on it (3.2, 4.3, 4.4, CONTRACTS.md 6). No test of its own. A
// later card does not change this file: a card that needs more adds a support
// file of its own, named with its prefix (for example `A717Support.swift`).

let phoneTestHostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
let phoneTestURL = URL(string: "ws://127.0.0.1:7433/v1/socket")
let phoneTestTiming = ConnectionTiming(pingInterval: 30, handshakeTimeout: 2, probeTimeout: 0.2, reconnectDelays: [0, 0.05])

/// The frames of one connection toward the client.
actor PhoneTestWire {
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

/// How the host answers a subscribe of `session:` that carries a position
/// (a resubscribe after a lost connection).
enum PhoneTestResume: Sendable {
    /// A new reset, as with no position.
    case reset
    /// `resume_current`: nothing was missed.
    case current
    /// `resume_delta` up to the last of these events, then the events.
    case delta([BNAgentEvent])
}

/// A host of protocol 2 with its own key.
///
/// - Keyed `hello`: a `key_challenge` signed with `hostKey` that lists
///   100.64.0.1 and 127.0.0.1, with nonces kept for each connection.
/// - `key_proof`: checked as the engine does (3.2): the device ID must be
///   registered (`register`), and the signature must hold under its key over
///   the device proof input that binds this host's ID and key and the nonces
///   of this connection. Else `reject` `UNKNOWN_DEVICE`, signed, and close.
///   `rejectCode` set: that reject, signed, and close.
/// - Subscribe: `host` gets a reset of `snapshot`; `session:<id>` a reset
///   of `sessions[id]`, or `stream_error` `NOT_FOUND` (ended) for an unknown
///   chat, or with a position the answer of `sessionResume`; `term:<id>` a
///   reset of `terminalSize` at the offset reached. A stream in `held` waits
///   for `release`.
/// - `pair_request`, as 4.3 in its order: a kept outcome of the same claim
///   gets the stored `pair_pending` again (byte for byte, but
///   `host_time_ms`) and its `pair_result`, then the host closes; the same
///   claim as the live asker gets the stored `pair_pending` again, and this
///   connection takes the place of the older one, which is closed; with no
///   offer (`openOffer`) or a proof that does not hold, `reject`
///   `PAIR_REFUSED` and close; else `pair_pending`, and the asker waits for
///   `answerPair`, which sends a signed `pair_result` and closes. Outcomes
///   are kept. `pair_cancel` with a right cancel proof: `pair_result`
///   `CANCELED` and close; any other: `goodbye` `BAD_FRAME` and close.
/// - Each command gets the result that BastionKit expects for it:
///   `send_prompt` a `prompt { prompt_id, ACCEPTED }`, `read_events` a page
///   of `older[chat]` (empty unless the test gives one), the rest `done`;
///   with `silentResize`, `resize_terminal` gets no answer. `ping` gets `pong`.
actor PhoneTestHost {
    let hostKey = P256.Signing.PrivateKey()
    var snapshot = BNHostSnapshot()
    var sessions: [String: BNSessionReset] = [:]
    var sessionResume = PhoneTestResume.reset
    var terminalSize = (cols: UInt32(80), rows: UInt32(24))
    var rejectCode: BNRejectCode?
    private(set) var dials = 0
    /// Every client message, in order, with the number of its connection.
    private(set) var received: [(dial: Int, message: BNClientMessage)] = []
    /// Every input payload, in order.
    private(set) var inputs: [Data] = []

    var wires: [Int: PhoneTestWire] = [:]
    var nonces: [Int: (client: Data, host: Data)] = [:]
    /// The handle of each stream of each connection.
    var handles: [Int: [String: UInt32]] = [:]
    var devices: [String: Data] = [:]
    var offerCode: String?
    /// The asker of the live offer (4.3 step 9), on its newest connection.
    var asker: PhoneTestClaim?
    /// Outcomes kept after the end of an offer (4.4, for `PAIR_OFFER_TTL`;
    /// a test never runs that long, so they are kept for the test).
    var kept: [PhoneTestClaim] = []
    /// Older events that `read_events` gives, by chat.
    var older: [String: [BNAgentEvent]] = [:]
    /// When true, `resize_terminal` gets no answer, as a host that is slow.
    var silentResize = false
    var held: Set<String> = []
    var waiting: [(dial: Int, subscribe: BNSubscribe)] = []
    var hostSeq: UInt64 = 1
    var termOffsets: [String: UInt64] = [:]

    var publicKey: Data { hostKey.publicKey.x963Representation }
    var messages: [BNClientMessage] { received.map(\.message) }
    /// Every command, in the order the host got them.
    var commands: [BNCommand.OneOf_Body] { messages.compactMap { if case .command(let c)? = $0.body { c.body } else { nil } } }
    var subscribes: [String] { messages.compactMap { if case .subscribe(let s)? = $0.body { s.stream } else { nil } } }
    var unsubscribes: Int { messages.filter { if case .unsubscribe? = $0.body { true } else { false } }.count }
    var resizes: [BNResizeTerminal] { commands.compactMap { if case .resizeTerminal(let r) = $0 { r } else { nil } } }
    var presences: [BNSetPresence] { commands.compactMap { if case .setPresence(let p) = $0 { p } else { nil } } }
    var pings: Int { messages.filter { if case .ping? = $0.body { true } else { false } }.count }

    func set(snapshot: BNHostSnapshot) { self.snapshot = snapshot }
    func set(session: BNSessionReset, for chatID: String) { sessions[chatID] = session }
    func set(sessionResume: PhoneTestResume) { self.sessionResume = sessionResume }
    func set(rejectCode: BNRejectCode?) { self.rejectCode = rejectCode }
    func set(silentResize: Bool) { self.silentResize = silentResize }
    func set(older events: [BNAgentEvent], for chatID: String) { older[chatID] = events }
    func set(terminalSize cols: UInt32, _ rows: UInt32) { terminalSize = (cols, rows) }
    /// A device that this host knows, as `devices.json` would.
    func register(deviceID: String, key: Data) { devices[deviceID] = key }
    /// An offer with this code lives (4.2).
    func openOffer(code: String) { offerCode = code }
    /// Subscribes of `stream` wait until `release(stream)`.
    func hold(_ stream: String) { held.insert(stream) }

    func accept(_ wire: PhoneTestWire) -> Int {
        dials += 1
        wires[dials] = wire
        return dials
    }

    func input(_ payload: Data) { inputs.append(payload) }

    /// The connections that are open now.
    func openConnections() async -> Int {
        var count = 0
        for wire in wires.values where await wire.open { count += 1 }
        return count
    }

    /// Closes every open connection, as a host that went away.
    func dropAll() async {
        for wire in wires.values { await wire.push(nil) }
    }

    /// The streams subscribed and not unsubscribed on the open connections.
    func activeStreams() async -> [String] {
        var out: [String] = []
        for (dial, streams) in handles where await wires[dial]?.open == true {
            let gone = Set(received.filter { $0.dial == dial }.compactMap { if case .unsubscribe(let u)? = $0.message.body { u.handle } else { nil } })
            out += streams.filter { !gone.contains($0.value) }.map(\.key)
        }
        return out.sorted()
    }
}

// MARK: The answers

extension PhoneTestHost {
    /// The frames to send back for one client message, and whether to close after them.
    func answer(_ dial: Int, _ message: BNClientMessage) throws -> (frames: [BNHostMessage], close: Bool) {
        received.append((dial, message))
        var reply = BNHostMessage()
        switch message.body {
        case .hello(let hello):
            let hostNonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
            let addresses = [Data([100, 64, 0, 1]), Data([127, 0, 0, 1])]
            nonces[dial] = (hello.clientNonce, hostNonce)
            let input = try KeyProofs.hostProofInput(
                hostID: phoneTestHostID, clientNonce: hello.clientNonce, hostNonce: hostNonce, addresses: addresses)
            reply.keyChallenge.hostID = phoneTestHostID
            reply.keyChallenge.hostKey = publicKey
            reply.keyChallenge.hostNonce = hostNonce
            reply.keyChallenge.addresses = addresses
            reply.keyChallenge.signature = try hostKey.signature(for: input).rawRepresentation
            return ([reply], false)
        case .keyProof(let proof):
            guard let pair = nonces[dial] else { return ([], true) }
            let input = KeyProofs.deviceProofInput(
                hostID: phoneTestHostID, hostKey: publicKey, deviceID: proof.deviceID, clientNonce: pair.client, hostNonce: pair.host)
            let known = devices[proof.deviceID].map { KeyProofs.verify(proof.signature, of: input, publicKey: $0) } ?? false
            if let code = rejectCode ?? (known ? nil : .unknownDevice) {
                reply.reject.code = code
                reply.reject.message = "a text that the phone never shows"
                let signed = KeyProofs.rejectInput(hostID: phoneTestHostID, clientNonce: pair.client, hostNonce: pair.host, code: code)
                reply.reject.signature = try hostKey.signature(for: signed).rawRepresentation
                return ([reply], true)
            }
            reply.welcome.protocol = 2
            reply.welcome.hostID = phoneTestHostID
            reply.welcome.hostName = "home-mac"
            reply.welcome.hostTimeMs = UInt64(Date().timeIntervalSince1970 * 1000)
            return ([reply], false)
        case .subscribe(let subscribe):
            handles[dial, default: [:]][subscribe.stream] = subscribe.handle
            if held.contains(subscribe.stream) {
                waiting.append((dial, subscribe))
                return ([], false)
            }
            return (subscribeAnswer(subscribe), false)
        case .pairRequest(let request):
            return try pairAnswer(dial, request)
        case .pairCancel(let cancel):
            return try cancelAnswer(dial, cancel)
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .sendPrompt(let send):
                reply.commandResult.prompt.promptID = send.promptID
                reply.commandResult.prompt.state = .accepted
            case .readEvents(let read):
                reply.commandResult.events.events = older[read.chatID] ?? []
                reply.commandResult.events.firstSeq = older[read.chatID]?.first?.seq ?? 0
            case .resizeTerminal where silentResize:
                return ([], false)
            default:
                reply.commandResult.done = BNDone()
            }
            return ([reply], false)
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
            return ([reply], false)
        default:
            return ([], false)
        }
    }

    /// The answer to one subscribe, by the rules of the type's doc.
    func subscribeAnswer(_ subscribe: BNSubscribe) -> [BNHostMessage] {
        var reply = BNHostMessage()
        reply.resumeReset.handle = subscribe.handle
        reply.resumeReset.epoch = 1
        reply.resumeReset.reason = .snapshotOnly
        if subscribe.stream == "host" {
            reply.resumeReset.host.seq = hostSeq
            reply.resumeReset.host.snapshot = snapshot
        } else if subscribe.stream.hasPrefix("session:") {
            let chatID = String(subscribe.stream.dropFirst("session:".count))
            guard let session = sessions[chatID] else {
                var error = BNHostMessage()
                error.streamError.handle = subscribe.handle
                error.streamError.error.code = .notFound
                error.streamError.ended = true
                return [error]
            }
            if subscribe.hasPosition {
                switch sessionResume {
                case .reset:
                    break
                case .current:
                    var current = BNHostMessage()
                    current.resumeCurrent.handle = subscribe.handle
                    return [current]
                case .delta(let events):
                    var delta = BNHostMessage()
                    delta.resumeDelta.handle = subscribe.handle
                    delta.resumeDelta.epoch = 1
                    delta.resumeDelta.from = subscribe.position.at
                    delta.resumeDelta.to = events.last?.seq ?? subscribe.position.at
                    return [delta] + events.map { event in
                        var message = BNHostMessage()
                        message.sessionEvent.handle = subscribe.handle
                        message.sessionEvent.event = event
                        return message
                    }
                }
            }
            reply.resumeReset.session = session
        } else if subscribe.stream.hasPrefix("term:") {
            let terminalID = String(subscribe.stream.dropFirst("term:".count))
            reply.resumeReset.terminal.offset = termOffsets[terminalID, default: 0]
            reply.resumeReset.terminal.cols = terminalSize.cols
            reply.resumeReset.terminal.rows = terminalSize.rows
        }
        return [reply]
    }

    /// Answers the subscribes of `stream` that wait, and stops holding it.
    func release(_ stream: String) async throws {
        held.remove(stream)
        let ready = waiting.filter { $0.subscribe.stream == stream }
        waiting.removeAll { $0.subscribe.stream == stream }
        for (dial, subscribe) in ready {
            for frame in subscribeAnswer(subscribe) { await wires[dial]?.push(try FrameCodec.encode(frame)) }
        }
    }
}

// MARK: Pairing (4.3, 4.4)

/// One claim of 4.3 (device ID, public key, `client_nonce`, proof) with the
/// `pair_pending` that the host sent for it, and its outcome once the offer
/// ended.
struct PhoneTestClaim: Sendable {
    var request: BNPairRequest
    var pending: BNHostMessage
    var hostNonce: Data
    var pairKey: Data
    /// The newest connection of the asker.
    var dial: Int
    var outcome: BNPairOutcome?

    func same(_ other: BNPairRequest) -> Bool {
        request.deviceID == other.deviceID && request.publicKey == other.publicKey && request.clientNonce == other.clientNonce
            && request.proof == other.proof
    }
}

extension PhoneTestHost {
    /// 4.3 in its order: a kept outcome of this claim, then the live asker
    /// of this claim (a redial takes the place of its older connection),
    /// then no offer or a wrong proof (`PAIR_REFUSED`), then a new asker.
    func pairAnswer(_ dial: Int, _ request: BNPairRequest) throws -> (frames: [BNHostMessage], close: Bool) {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        if let done = kept.last(where: { $0.same(request) }), let outcome = done.outcome {
            var pending = done.pending
            pending.pairPending.hostTimeMs = now
            return ([pending, try signedResult(done, outcome)], true)
        }
        if var live = asker, live.same(request) {
            let older = live.dial
            live.dial = dial
            asker = live
            if older != dial, let wire = wires[older] { Task { await wire.push(nil) } }
            var pending = live.pending
            pending.pairPending.hostTimeMs = now
            return ([pending], false)
        }
        var refused = BNHostMessage()
        refused.reject.code = .pairRefused
        refused.reject.message = "Pairing refused."
        guard let offerCode, asker == nil else { return ([refused], true) }
        let pairKey = KeyProofs.pairKey(code: offerCode)
        let input = try KeyProofs.requestInput(
            deviceID: request.deviceID, kind: request.kind, deviceKey: request.publicKey, clientNonce: request.clientNonce, name: request.name)
        guard KeyProofs.hmacHolds(request.proof, key: pairKey, input) else { return ([refused], true) }
        let hostNonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
        let addresses = [Data([100, 64, 0, 1]), Data([127, 0, 0, 1])]
        let expires = now + 600_000
        var pending = BNHostMessage()
        pending.pairPending.hostID = phoneTestHostID
        pending.pairPending.hostName = "home-mac"
        pending.pairPending.hostKey = publicKey
        pending.pairPending.hostNonce = hostNonce
        pending.pairPending.addresses = addresses
        pending.pairPending.hostTimeMs = now
        pending.pairPending.expiresMs = expires
        pending.pairPending.protocol = 2
        let pendingInput = try KeyProofs.pendingInput(
            hostID: phoneTestHostID, hostKey: publicKey, deviceID: request.deviceID, deviceKey: request.publicKey,
            clientNonce: request.clientNonce, hostNonce: hostNonce, expiresMs: expires, addresses: addresses, hostName: "home-mac")
        pending.pairPending.proof = KeyProofs.hmac(key: pairKey, pendingInput)
        asker = PhoneTestClaim(request: request, pending: pending, hostNonce: hostNonce, pairKey: pairKey, dial: dial)
        return ([pending], false)
    }

    /// `pair_cancel` (4.4): with a cancel proof that holds, the offer ends
    /// as `CANCELED`, the result goes to the asker, and the host closes.
    /// Any other: `goodbye` `BAD_FRAME`, close; the offer stays.
    func cancelAnswer(_ dial: Int, _ cancel: BNPairCancel) throws -> (frames: [BNHostMessage], close: Bool) {
        var bad = BNHostMessage()
        bad.goodbye.error.code = .badFrame
        guard let live = asker, live.dial == dial else { return ([bad], true) }
        let input = KeyProofs.cancelInput(
            hostID: phoneTestHostID, deviceID: live.request.deviceID, clientNonce: live.request.clientNonce, hostNonce: live.hostNonce)
        guard KeyProofs.hmacHolds(cancel.proof, key: live.pairKey, input) else { return ([bad], true) }
        return ([try end(.canceled)], true)
    }

    /// The signed `pair_result` of `outcome` for `claim`.
    func signedResult(_ claim: PhoneTestClaim, _ outcome: BNPairOutcome) throws -> BNHostMessage {
        var result = BNHostMessage()
        result.pairResult.outcome = outcome
        let input = KeyProofs.resultInput(
            hostID: phoneTestHostID, deviceID: claim.request.deviceID, deviceKey: claim.request.publicKey,
            clientNonce: claim.request.clientNonce, hostNonce: claim.hostNonce, outcome: outcome)
        result.pairResult.signature = try hostKey.signature(for: input).rawRepresentation
        return result
    }

    /// Ends the offer with `outcome`: the outcome is kept, a device that is
    /// allowed is stored, and the `pair_result` for the asker is returned.
    func end(_ outcome: BNPairOutcome) throws -> BNHostMessage {
        offerCode = nil
        guard var live = asker else { return BNHostMessage() }
        asker = nil
        live.outcome = outcome
        kept.append(live)
        if outcome == .allowed { devices[live.request.deviceID] = live.request.publicKey }
        return try signedResult(live, outcome)
    }

    /// The owner answers the request that waits (4.5): the offer ends, a
    /// signed `pair_result` goes to the asker when its connection is open,
    /// and the host closes it. A redial later gets the kept outcome.
    func answerPair(_ outcome: BNPairOutcome) async throws {
        guard let dial = asker?.dial else { return }
        let result = try end(outcome)
        guard let wire = wires[dial], await wire.open else { return }
        await wire.push(try FrameCodec.encode(result))
        await wire.push(nil)
    }

    /// Whether a request waits for the owner's answer on an open connection.
    func hasAsker() async -> Bool {
        guard let dial = asker?.dial else { return false }
        return await wires[dial]?.open == true
    }
}

// MARK: Frames that the test pushes

extension PhoneTestHost {
    /// The newest open connection that subscribed `stream`, and its handle.
    func subscriber(of stream: String) async -> (wire: PhoneTestWire, handle: UInt32)? {
        for dial in wires.keys.sorted().reversed() {
            guard let wire = wires[dial], await wire.open, let handle = handles[dial]?[stream] else { continue }
            return (wire, handle)
        }
        return nil
    }

    /// One event of the `host` stream, numbered after the last one. Throws
    /// when no open connection subscribed `host`.
    func pushHostEvent(_ event: BNHostEvent) async throws {
        guard let to = await subscriber(of: "host") else { throw PhoneTestFailure("no host subscriber") }
        hostSeq += 1
        var message = BNHostMessage()
        message.hostEvent = event
        message.hostEvent.handle = to.handle
        message.hostEvent.seq = hostSeq
        await to.wire.push(try FrameCodec.encode(message))
    }

    /// One event of `session:<chatID>`; the test numbers it (`event.seq`).
    func pushSessionEvent(_ event: BNAgentEvent, chat chatID: String) async throws {
        guard let to = await subscriber(of: "session:\(chatID)") else { throw PhoneTestFailure("no subscriber of \(chatID)") }
        var message = BNHostMessage()
        message.sessionEvent.handle = to.handle
        message.sessionEvent.event = event
        await to.wire.push(try FrameCodec.encode(message))
    }

    /// Output of a terminal, at the offset reached.
    func pushOutput(_ bytes: Data, terminal terminalID: String) async throws {
        guard let to = await subscriber(of: "term:\(terminalID)"), let stream = UInt16(exactly: to.handle) else {
            throw PhoneTestFailure("no subscriber of \(terminalID)")
        }
        let wire = to.wire
        let offset = termOffsets[terminalID, default: 0]
        termOffsets[terminalID] = offset + UInt64(bytes.count)
        await wire.push(try FrameCodec.encodeTerminal(TerminalHeader(flags: 0, stream: stream, epoch: 1, offset: offset), payload: bytes))
    }

    /// Any message, as it is, on the newest open connection.
    func push(_ message: BNHostMessage) async throws {
        for dial in wires.keys.sorted().reversed() {
            guard let wire = wires[dial], await wire.open else { continue }
            await wire.push(try FrameCodec.encode(message))
            return
        }
        throw PhoneTestFailure("no open connection")
    }
}

/// The transport of one connection to `PhoneTestHost`.
struct PhoneTestTransport: Transport {
    let host: PhoneTestHost
    let dial: Int
    let wire: PhoneTestWire

    func send(_ frame: Data) async throws {
        guard await wire.open else { throw TransportError.notConnected("closed") }
        switch try FrameCodec.decodeFromClient(frame) {
        case .message(let message):
            let (frames, close) = try await host.answer(dial, message)
            for answer in frames { await wire.push(try FrameCodec.encode(answer)) }
            if close { await wire.push(nil) }
        case .input(_, let payload):
            await host.input(payload)
        }
    }

    func receive() async throws -> Data? { await wire.next() }
    func close() async { await wire.push(nil) }
}

/// Dials `PhoneTestHost` at the endpoint it is given, 127.0.0.1 by default
/// (a debug build dials loopback with no tailnet check).
struct PhoneTestDialer: TransportDialer {
    let host: PhoneTestHost
    var url: URL? = phoneTestURL
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return PhoneTestTransport(host: host, dial: dial, wire: wire)
    }
}
