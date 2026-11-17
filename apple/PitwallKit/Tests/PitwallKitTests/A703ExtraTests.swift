import CryptoKit
import Foundation
import Testing
import os

@testable import PitwallKit

// Extra tests of card A703: the branches that refuse and the limits that the
// acceptance tests do not reach, against a small scripted host on loopback.

private let code = "K7QDM2XR9FTP"
private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
/// The first host of a record in "Pair again" that is not `hostID`.
private let otherHostID = "7a1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let loopback = Data([127, 0, 0, 1])
private let tailnet = Data([100, 64, 0, 1])

private func timing(offer: TimeInterval = 5, delays: [TimeInterval] = [0, 0.05]) -> PairingTiming {
    PairingTiming(handshakeTimeout: 1, pingInterval: 0.1, pingTimeout: 1, reconnectDelays: delays, offerTTL: offer)
}

/// The frames of one connection toward the phone.
private actor Pipe {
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

/// One field of a `pair_pending` that differs from the first one, which
/// every check but the byte-for-byte check of a redial passes.
private enum Variant: Sendable, CaseIterable {
    case otherKey, otherAddresses, otherName, laterExpiry, earlierExpiry, otherNonce, otherHostID
}

/// What the host answers to one `pair_request` (or keyed `hello`).
private enum Reply: Sendable {
    /// A `pair_pending`; the socket stays open.
    case pending(name: String, addresses: [Data], expiresAfterMs: Int64)
    /// The usual `pair_pending`, then a `pair_result` (signed or not), then the end.
    case pendingThen(PWPairOutcome, signed: Bool)
    /// The usual `pair_pending`, then the host closes.
    case pendingClose
    /// A `pair_pending` with one field changed; the socket stays open.
    case variant(Variant)
    case result(PWPairOutcome)
    case reject(PWRejectCode, max: UInt32)
    case goodbye(PWErrorCode)
    /// The socket opens, then closes with no frame.
    case close
    case silent
    /// A keyed `hello`: the challenge of 3.2, then `welcome`.
    case keyedWelcome
}

/// What the host does with a `pair_cancel`.
private enum OnCancel: Sendable {
    /// A signed `CANCELED`, then the end.
    case result
    /// Nothing; the socket stays open.
    case ignore
    /// The same `pair_pending` again; the socket stays open.
    case pendingAgain
}

private actor ScriptHost {
    let key = P256.Signing.PrivateKey()
    let otherKey = P256.Signing.PrivateKey()
    let hostNonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
    var replies: [Reply]
    var onCancel = OnCancel.result
    /// The name and addresses of the usual `pair_pending`.
    var name = "home"
    var addresses = [loopback]
    private(set) var dials = 0
    /// The dial of each `pair_cancel`.
    private(set) var cancelDials: [Int] = []
    /// The dials that got a keyed `hello`.
    private(set) var hellos: [Int] = []
    private var pipes: [Int: Pipe] = [:]
    private var expiresMs: UInt64?
    private var lastRequest: PWPairRequest?
    private var keyedNonces: [Int: (client: Data, host: Data)] = [:]

    init(_ replies: [Reply]) { self.replies = replies }

    var cancels: Int { cancelDials.count }

    func set(replies: [Reply]) { self.replies = replies }
    func set(onCancel: OnCancel) { self.onCancel = onCancel }
    func set(addresses: [Data]) { self.addresses = addresses }

    func accept(_ pipe: Pipe) -> Int {
        dials += 1
        pipes[dials] = pipe
        return dials
    }

    func isOpen(_ dial: Int) async -> Bool { await pipes[dial]?.open ?? false }

    /// The socket of the newest open connection breaks.
    func cut() async { await newestOpen()?.push(nil) }

    /// The owner answers on the Mac: the result goes to the newest open connection, which then ends.
    func owner(_ outcome: PWPairOutcome) async throws {
        guard let request = lastRequest, let pipe = await newestOpen() else { return }
        await pipe.push(try FrameCodec.encode(try result(outcome, request, signed: true)))
        await pipe.push(nil)
    }

    private func newestOpen() async -> Pipe? {
        for dial in pipes.keys.sorted().reversed() { if let pipe = pipes[dial], await pipe.open { return pipe } }
        return nil
    }

    private func reply(_ dial: Int) -> Reply { replies[min(dial - 1, replies.count - 1)] }

    private func result(_ outcome: PWPairOutcome, _ request: PWPairRequest, signed: Bool) throws -> PWHostMessage {
        var message = PWHostMessage()
        message.pairResult.outcome = outcome
        let input = KeyProofs.resultInput(
            hostID: hostID, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce, hostNonce: hostNonce, outcome: outcome)
        var signature = try key.signature(for: input).rawRepresentation
        if !signed { signature[signature.startIndex] ^= 1 }
        message.pairResult.signature = signature
        return message
    }

    private func pending(_ request: PWPairRequest, name: String, addresses: [Data], expiresAfterMs: Int64, variant: Variant? = nil) throws
        -> PWHostMessage
    {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        // The offer has one `expires_ms`, the same for every redial (4.3).
        let expires = expiresMs ?? UInt64(Int64(now) + expiresAfterMs)
        expiresMs = expires
        var frame = PWPairPending()
        frame.hostID = variant == .otherHostID ? otherHostID : hostID
        frame.hostName = variant == .otherName ? name + "2" : name
        frame.hostKey = (variant == .otherKey ? otherKey : key).publicKey.x963Representation
        frame.hostNonce = variant == .otherNonce ? Data(hostNonce.reversed()) : hostNonce
        frame.addresses = variant == .otherAddresses ? addresses + [tailnet] : addresses
        frame.hostTimeMs = now
        switch variant {
        case .laterExpiry: frame.expiresMs = expires + 1000
        case .earlierExpiry: frame.expiresMs = expires - 1000
        default: frame.expiresMs = expires
        }
        frame.protocol = 2
        let input = try KeyProofs.pendingInput(
            hostID: frame.hostID, hostKey: frame.hostKey, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce,
            hostNonce: frame.hostNonce, expiresMs: frame.expiresMs, addresses: frame.addresses, hostName: frame.hostName)
        frame.proof = KeyProofs.hmac(key: KeyProofs.pairKey(code: code), input)
        var message = PWHostMessage()
        message.pairPending = frame
        return message
    }

    private func usual(_ request: PWPairRequest, variant: Variant? = nil) throws -> PWHostMessage {
        try pending(request, name: name, addresses: addresses, expiresAfterMs: 300_000, variant: variant)
    }

    func answer(_ dial: Int, _ message: PWClientMessage) throws -> ([PWHostMessage], Bool) {
        var reply = PWHostMessage()
        switch message.body {
        case .pairRequest(let request):
            lastRequest = request
            switch self.reply(dial) {
            case .pending(let name, let addresses, let after):
                return ([try pending(request, name: name, addresses: addresses, expiresAfterMs: after)], false)
            case .pendingThen(let outcome, let signed):
                return ([try usual(request), try result(outcome, request, signed: signed)], true)
            case .pendingClose:
                return ([try usual(request)], true)
            case .variant(let variant):
                return ([try usual(request, variant: variant)], false)
            case .result(let outcome):
                return ([try result(outcome, request, signed: true)], true)
            case .reject(let code, let max):
                reply.reject.code = code
                reply.reject.protocolMin = max == 0 ? 0 : 1
                reply.reject.protocolMax = max
                return ([reply], true)
            case .goodbye(let code):
                reply.goodbye.error.code = code
                return ([reply], true)
            case .close:
                return ([], true)
            case .silent, .keyedWelcome:
                return ([], false)
            }
        case .pairCancel:
            cancelDials.append(dial)
            guard let request = lastRequest else { return ([], true) }
            switch onCancel {
            case .result: return ([try result(.canceled, request, signed: true)], true)
            case .ignore: return ([], false)
            case .pendingAgain: return ([try usual(request)], false)
            }
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
            return ([reply], false)
        case .hello(let hello):
            hellos.append(dial)
            guard case .keyedWelcome = self.reply(dial), !hello.clientNonce.isEmpty else { return ([], false) }
            let nonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
            keyedNonces[dial] = (hello.clientNonce, nonce)
            let input = try KeyProofs.hostProofInput(hostID: hostID, clientNonce: hello.clientNonce, hostNonce: nonce, addresses: addresses)
            reply.keyChallenge.hostID = hostID
            reply.keyChallenge.hostKey = key.publicKey.x963Representation
            reply.keyChallenge.hostNonce = nonce
            reply.keyChallenge.addresses = addresses
            reply.keyChallenge.signature = try key.signature(for: input).rawRepresentation
            return ([reply], false)
        case .keyProof(let proof):
            guard let nonces = keyedNonces[dial], let request = lastRequest else { return ([], true) }
            let input = KeyProofs.deviceProofInput(
                hostID: hostID, hostKey: key.publicKey.x963Representation, deviceID: proof.deviceID, clientNonce: nonces.client, hostNonce: nonces.host)
            guard proof.deviceID == request.deviceID, KeyProofs.verify(proof.signature, of: input, publicKey: request.publicKey) else {
                reply.reject.code = .unknownDevice
                return ([reply], true)
            }
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            return ([reply], false)
        default:
            return ([], true)
        }
    }
}

private struct ScriptTransport: Transport {
    let host: ScriptHost
    let dial: Int
    let pipe: Pipe

    func send(_ frame: Data) async throws {
        guard await pipe.open else { throw TransportError.notConnected("closed") }
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
        let (frames, close) = try await host.answer(dial, message)
        for answer in frames { await pipe.push(try FrameCodec.encode(answer)) }
        if close { await pipe.push(nil) }
    }

    func receive() async throws -> Data? { await pipe.next() }
    func close() async { await pipe.push(nil) }
}

private struct ScriptDialer: TransportDialer {
    let host: ScriptHost
    let url: URL
    var endpoint: URL? { url }
    func dial() async throws -> any Transport {
        let pipe = Pipe()
        return ScriptTransport(host: host, dial: await host.accept(pipe), pipe: pipe)
    }
}

private actor Seen {
    private(set) var states: [PairingState] = []
    func add(_ state: PairingState) { states.append(state) }
    var last: PairingState? { states.last }
    var paired: HostRecord? {
        for state in states { if case .paired(let record) = state { return record } }
        return nil
    }
}

/// A flag that a stream reader sets when its stream ends.
private actor Flag {
    private(set) var on = false
    func set() { on = true }
}

/// Counts the calls of the tailnet check: the first `allowed` say yes.
private final class TailnetCalls: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    let allowed: Int
    init(allowed: Int) { self.allowed = allowed }
    func next() -> Bool { count.withLock { $0 += 1; return $0 <= allowed } }
}

/// The keys of a phone whose Keychain refuses to make a key.
private struct MakeFails: DeviceKeys {
    struct Locked: Error {}
    func makeKey(account: String) throws -> Data { throw Locked() }
    func publicKey(account: String) throws -> Data? { nil }
    func sign(_ message: Data, account: String) throws -> Data { throw Locked() }
    func promoteKey(from: String, to: String, expecting: Data) throws { throw Locked() }
    func removeKey(account: String) throws {}
}

private struct Phone {
    let keys = MemoryDeviceKeys()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-a703x-\(UUID().uuidString)")
    var file: PairingFile { PairingFile(url: dir.appendingPathComponent("pairing.json")) }
    var records: HostRecordFile { HostRecordFile(url: dir.appendingPathComponent("hosts.json")) }

    func request(pairAgainOf record: String? = nil, host address: String = "127.0.0.1") throws -> PairingRequest {
        try PairingSession.makeRequest(
            code: code, phoneName: "Marc\u{2019}s iPhone", shownName: "home-mac", host: address, port: 7433, pairAgainRecordID: record, keys: keys,
            file: file, now: Date())
    }

    func bare(_ request: PairingRequest, host: ScriptHost, timing: PairingTiming = timing(), hasTailnet: @escaping @Sendable () -> Bool = { true })
        -> PairingSession
    {
        PairingSession(
            request: request, makeDialer: { ScriptDialer(host: host, url: $0) }, file: file, records: records, keys: keys, build: "b",
            colorFor: { _ in "#60a5fa" }, timing: timing, hasTailnet: hasTailnet)
    }

    func session(_ request: PairingRequest, host: ScriptHost, timing: PairingTiming = timing(), hasTailnet: @escaping @Sendable () -> Bool = { true })
        -> (PairingSession, Seen)
    {
        let session = bare(request, host: host, timing: timing, hasTailnet: hasTailnet)
        let seen = Seen()
        Task { for await state in session.states { await seen.add(state) } }
        return (session, seen)
    }

    /// A record that "Pair again" replaces, with its key.
    func oldRecord(firstHostID: String?) throws -> HostRecord {
        var old = HostRecord(
            id: PitwallID.make(), name: "Home", shortName: "Home", colorHex: "#f472b6",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: PitwallID.make())
        old.firstHostID = firstHostID
        try records.save([old])
        _ = try keys.makeKey(account: old.id)
        return old
    }

    func forgotten(_ request: PairingRequest) throws -> Bool {
        try file.load() == nil && keys.publicKey(account: request.account) == nil
    }

    func clean() { try? FileManager.default.removeItem(at: dir) }
}

private func eventually(_ what: String, seconds: Double = 10, _ condition: @Sendable () async -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("not in \(seconds) seconds: \(what)")
}

/// The usual first answer: a `pair_pending`, and the socket stays open.
private let openPending = Reply.pending(name: "home", addresses: [loopback], expiresAfterMs: 300_000)

/// Runs one request against `replies` until the state is `end`.
private func run(_ replies: [Reply], until end: PairingState, timing: PairingTiming = timing()) async throws -> (
    Phone, ScriptHost, PairingSession, PairingRequest
) {
    let phone = Phone()
    let host = ScriptHost(replies)
    let request = try phone.request()
    let (session, seen) = phone.session(request, host: host, timing: timing)
    await session.start()
    await eventually("\(end)") { await seen.last == end }
    return (phone, host, session, request)
}

@Suite(.serialized) struct A703ExtraTests {

    // MARK: - makeRequest

    @Test func a703_makeRequestForm() throws {
        let phone = Phone()
        defer { phone.clean() }
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        let request = try PairingSession.makeRequest(
            code: code, phoneName: "Marc\u{2019}s iPhone", shownName: "home-mac", host: "100.64.0.1", port: 7433, pairAgainRecordID: nil,
            keys: phone.keys, file: phone.file, now: now)
        #expect(KeyProofs.isValidID(request.recordID) && KeyProofs.isValidID(request.deviceID))
        #expect(request.account == request.recordID && !request.pairAgain)
        #expect(request.kind == .phone)
        #expect(request.clientNonce.count == Limits.authNonceBytes)
        #expect(request.pairKey == KeyProofs.pairKey(code: code))
        #expect(try phone.keys.publicKey(account: request.account) == request.publicKey)
        let input = try KeyProofs.requestInput(
            deviceID: request.deviceID, kind: .phone, deviceKey: request.publicKey, clientNonce: request.clientNonce, name: request.phoneName)
        #expect(KeyProofs.hmacHolds(request.proof, key: request.pairKey, input))
        #expect(request.writtenAt == now && request.endsAt == now.addingTimeInterval(Limits.pairOfferTTL))
        #expect(try phone.file.load() == request, "written before anything is sent")

        let other = try PairingSession.makeRequest(
            code: code, phoneName: "Marc\u{2019}s iPhone", shownName: "home-mac", host: "100.64.0.1", port: 7433, pairAgainRecordID: nil,
            keys: phone.keys, file: phone.file, now: now)
        #expect(other.clientNonce != request.clientNonce && other.deviceID != request.deviceID, "fresh for each request")
    }

    @Test func a703_makeRequestKeyThrowWritesNothing() throws {
        let phone = Phone()
        defer { phone.clean() }
        #expect(throws: MakeFails.Locked.self) {
            try PairingSession.makeRequest(
                code: code, phoneName: "iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil, keys: MakeFails(),
                file: phone.file, now: Date())
        }
        #expect(try phone.file.load() == nil)
    }

    @Test func a703_makeRequestNameAtTheLimit() throws {
        let phone = Phone()
        defer { phone.clean() }
        let fits = String(repeating: "\u{2019}", count: Limits.deviceNameMax)
        let request = try PairingSession.makeRequest(
            code: code, phoneName: fits, shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil, keys: phone.keys,
            file: phone.file, now: Date())
        #expect(request.phoneName == fits)

        // One past the limit: refused, nothing written, and the key made for it is gone.
        let other = Phone()
        defer { other.clean() }
        let recordID = PitwallID.make()
        #expect(throws: (any Error).self) {
            try PairingSession.makeRequest(
                code: code, phoneName: fits + "m", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: recordID,
                keys: other.keys, file: other.file, now: Date())
        }
        #expect(try other.file.load() == nil)
        #expect(try other.keys.publicKey(account: "\(recordID).new") == nil)
    }

    // MARK: - The checks of a pair_pending at their limits

    @Test func a703_hostNameOfFortyPasses() async throws {
        let name = String(repeating: "m", count: Limits.deviceNameMax)
        let (phone, _, session, _) = try await run([.pending(name: name, addresses: [loopback], expiresAfterMs: 300_000)], until: .waiting)
        defer { phone.clean() }
        #expect(await session.name == name)
        await session.stop()
    }

    @Test func a703_eightAddressesPass() async throws {
        let addresses = Array(repeating: Data([100, 64, 0, 1]), count: Limits.pairAddressesMax - 1) + [loopback]
        let (phone, _, session, _) = try await run([.pending(name: "home", addresses: addresses, expiresAfterMs: 300_000)], until: .waiting)
        defer { phone.clean() }
        #expect(try phone.file.load()?.pending?.addresses == addresses)
        await session.stop()
    }

    @Test func a703_nameWithNothingLeftIsHost() async throws {
        let (phone, _, session, _) = try await run([.pending(name: "\u{200B}\u{0007}", addresses: [loopback], expiresAfterMs: 300_000)], until: .waiting)
        defer { phone.clean() }
        #expect(await session.name == "host")
        await session.stop()
    }

    @Test func a703_offerAlreadyOverIsLastRound() async throws {
        // expires_ms not above host_time_ms: ends_at is the receipt, so the wait ends at once with one last dial.
        let (phone, host, _, _) = try await run(
            [.pending(name: "home", addresses: [loopback], expiresAfterMs: -1), .silent], until: .row(.lastRoundUnanswered))
        defer { phone.clean() }
        #expect(await host.dials == 2)
        #expect(try phone.file.load() != nil)
    }

    // MARK: - The first answers of dialing

    @Test func a703_updateRequiredAtTheEdge() async throws {
        // protocol_max equal to the protocol_min of pair_request (2): this app is too old; one below: the host is.
        for (max, row) in [(UInt32(2), PairingRow.appTooOld), (1, .hostTooOld)] {
            let (phone, _, _, request) = try await run([.reject(.updateRequired, max: max)], until: .row(row))
            defer { phone.clean() }
            #expect(try phone.forgotten(request))
        }
    }

    @Test func a703_otherRejectInDialingIsRow7() async throws {
        let (phone, _, _, request) = try await run([.reject(.unknownDevice, max: 0)], until: .row(.notTheMac))
        defer { phone.clean() }
        #expect(try phone.forgotten(request))
    }

    @Test func a703_resultInDialingProvesNothing() async throws {
        // An ALLOWED with no proven pair_pending is another frame: row 7, no record.
        let (phone, _, _, request) = try await run([.result(.allowed)], until: .row(.notTheMac))
        defer { phone.clean() }
        #expect(try phone.forgotten(request))
        #expect(try phone.records.load().isEmpty)
    }

    @Test func a703_noAddressIsRow1() async throws {
        let phone = Phone()
        defer { phone.clean() }
        var request = try phone.request()
        request.host = "not a host"
        #expect(request.endpoint == nil)
        let host = ScriptHost([.silent])
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("row 1") { await seen.last == .row(.unreachable) }
        #expect(await host.dials == 0)
    }

    // MARK: - canceling

    @Test func a703_unsignedAllowedWhileCancelingForgets() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([.silent, .pendingThen(.allowed, signed: false)])
        let request = try phone.request()
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("the first dial") { await host.dials == 1 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(try phone.forgotten(request))
        #expect(try phone.records.load().isEmpty)
    }

    @Test func a703_resultWithNoPendingWhileCancelingForgets() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([.silent, .result(.allowed)])
        let request = try phone.request()
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("the first dial") { await host.dials == 1 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(try phone.records.load().isEmpty, "an ALLOWED with no proven pair_pending proves nothing")
        #expect(try phone.forgotten(request))
    }

    // MARK: - Calls that do nothing

    @Test func a703_callsOutOfTurnDoNothing() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([.pending(name: "home", addresses: [loopback], expiresAfterMs: 300_000)])
        let request = try phone.request()
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        await session.tryAgain()
        #expect(await session.state == .waiting, "Try again is only for a row that keeps")
        #expect(await host.dials == 1, "a second start does nothing")

        await session.stop()
        await session.cancel()
        await session.tryAgain()
        await session.start()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await host.dials == 1, "nothing after stop")
        #expect(await host.cancels == 0)
        #expect(try phone.file.load()?.canceling == false)
        #expect(try phone.file.load()?.pending != nil, "stop keeps the request")
    }

    @Test func a703_cancelAfterAnEndDoesNothing() async throws {
        let (phone, host, session, _) = try await run([.reject(.pairRefused, max: 0)], until: .row(.codeRefused))
        defer { phone.clean() }
        await session.cancel()
        await session.tryAgain()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await session.state == .row(.codeRefused))
        #expect(await host.dials == 1)
    }

    // MARK: - The last round and the waits (CHECK findings 1 and 2)

    @Test func a703_lastRoundRedialThatClosesIsRow12() async throws {
        // The last-round dial gets the proven pair_pending, then the socket ends: row 12, never one more dial.
        let (phone, host, _, _) = try await run([openPending, .pendingClose], until: .row(.lastRoundUnanswered), timing: timing(offer: 1))
        defer { phone.clean() }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await host.dials == 2)
        #expect(try phone.file.load() != nil, "row 12 keeps the request")
    }

    @Test func a703_noPongInLastRoundIsRow12() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([openPending, openPending])
        let request = try phone.request()
        let (session, seen) = phone.session(
            request, host: host, timing: PairingTiming(handshakeTimeout: 1, pingInterval: 5, pingTimeout: 0.3, reconnectDelays: [0], offerTTL: 1))
        await session.start()
        // Pings go every 5 s, so no pong ever comes: each waiting ends at PING_TIMEOUT.
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await host.dials <= 5, "the last round is one dial")
        #expect(await seen.last == .row(.lastRoundUnanswered))
    }

    @Test func a703_hostThatProvesAndClosesIsNotDialedInALoop() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([.pendingClose])
        let (session, _) = phone.session(try phone.request(), host: host, timing: timing(offer: 60, delays: [0, 0.2]))
        await session.start()
        try? await Task.sleep(for: .seconds(1))
        let dials = await host.dials
        await session.stop()
        // 0, 0, then 0.2 s each: about 7 dials in a second, never thousands.
        #expect(dials >= 2 && dials <= 9, "\(dials) dials")
    }

    @Test func a703_tryAgainAfterRow12IsOneDial() async throws {
        let (phone, host, session, _) = try await run([openPending, .silent], until: .row(.lastRoundUnanswered), timing: timing(offer: 1))
        defer { phone.clean() }
        let before = await host.dials
        await session.tryAgain()
        await eventually("row 12 again") { let dials = await host.dials; let state = await session.state; return dials == before + 1 && state == .row(.lastRoundUnanswered) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await host.dials == before + 1)
    }

    @Test func a703_lastRoundOutcomeAfterThePendingPairs() async throws {
        // In the last round's waiting, the outcome may come a moment after the pair_pending.
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([openPending, openPending])
        let (session, seen) = phone.session(try phone.request(), host: host, timing: timing(offer: 1))
        await session.start()
        await eventually("the last round waits") { let dials = await host.dials; let last = await seen.last; return dials == 2 && last == .waiting }
        try await host.owner(.allowed)
        await eventually("paired") { await seen.paired != nil }
    }

    // MARK: - The byte-for-byte check of a redial (finding 4)

    @Test func a703_redialChecksEveryField() async throws {
        for variant in Variant.allCases {
            let phone = Phone()
            defer { phone.clean() }
            let host = ScriptHost([openPending, .variant(variant), openPending])
            let (session, seen) = phone.session(try phone.request(), host: host, timing: timing(offer: 60))
            await session.start()
            await eventually("waiting") { await seen.last == .waiting }
            let stored = try phone.file.load()
            await host.cut()
            await eventually("\(variant): a retry, then waiting", seconds: 2) { let dials = await host.dials; let last = await seen.last; return dials == 3 && last == .waiting }
            #expect(try phone.file.load() == stored, "\(variant): nothing stored changes")
            #expect(await !seen.states.contains { if case .row = $0 { true } else { false } }, "\(variant)")
            await session.stop()
        }
    }

    // MARK: - canceling (finding 5 and the faults of finding 9)

    @Test func a703_cancelFromWaitingWithSilentHostEnds() async throws {
        let (phone, host, session, request) = try await run([openPending, .silent], until: .waiting)
        defer { phone.clean() }
        await host.set(onCancel: .ignore)
        await session.cancel()
        await eventually("the keyed hello after HANDSHAKE_TIMEOUT", seconds: 1.8) { await host.hellos == [2] }
        await eventually("canceled") { await session.state == .canceled }
        #expect(try phone.forgotten(request))
    }

    @Test func a703_cancelFromWaitingUsesTheOpenSocket() async throws {
        let (phone, host, session, request) = try await run([openPending], until: .waiting)
        defer { phone.clean() }
        await session.cancel()
        await eventually("canceled") { await session.state == .canceled }
        #expect(await host.cancelDials == [1], "pair_cancel on the socket of waiting")
        #expect(await host.dials == 1)
        #expect(try phone.forgotten(request))
    }

    @Test func a703_pairCancelGoesOnce() async throws {
        let (phone, host, session, _) = try await run([openPending, .silent], until: .waiting)
        defer { phone.clean() }
        await host.set(onCancel: .pendingAgain)
        await session.cancel()
        await eventually("canceled") { await session.state == .canceled }
        #expect(await host.cancelDials == [1])
    }

    /// A request with a proven pair_pending and the flag canceling, as a start after a crash finds it.
    private func cancelingTakeUp(_ second: Reply) async throws -> (Phone, ScriptHost, PairingSession, Seen, PairingRequest) {
        let phone = Phone()
        let host = ScriptHost([openPending, second])
        let (first, _) = phone.session(try phone.request(), host: host)
        await first.start()
        await eventually("waiting") { await first.state == .waiting }
        await first.stop()
        let stored = try phone.file.markCanceling(try #require(try phone.file.load()))
        let (session, seen) = phone.session(stored, host: host)
        await session.start()
        await eventually("canceled") { await seen.last == .canceled }
        return (phone, host, session, seen, stored)
    }

    @Test func a703_goodbyeWhileCancelingForgets() async throws {
        let (phone, host, _, seen, request) = try await cancelingTakeUp(.goodbye(.shuttingDown))
        defer { phone.clean() }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await host.dials == 2, "no keyed hello after a goodbye")
        #expect(await host.hellos.isEmpty)
        #expect(await seen.states == [.canceling, .canceled])
        #expect(try phone.forgotten(request))
    }

    @Test func a703_otherPendingWhileCancelingForgets() async throws {
        let (phone, host, _, _, request) = try await cancelingTakeUp(.variant(.otherNonce))
        defer { phone.clean() }
        #expect(await host.cancels == 0, "no pair_cancel for a pair_pending that is not the stored one")
        #expect(try phone.forgotten(request))
    }

    // MARK: - Dials and sockets

    @Test func a703_hostClosesInDialingIsRow1() async throws {
        let (phone, _, _, request) = try await run([.close], until: .row(.unreachable))
        defer { phone.clean() }
        #expect(try phone.file.load() == request, "row 1 keeps the request")
    }

    @Test func a703_stopClosesTheSocket() async throws {
        let (phone, host, session, _) = try await run([openPending], until: .waiting)
        defer { phone.clean() }
        #expect(await host.isOpen(1))
        await session.stop()
        await eventually("the host sees the close") { await !host.isOpen(1) }
    }

    @Test func a703_releasedSessionClosesAndEndsItsStream() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([openPending])
        var session: PairingSession? = phone.bare(try phone.request(), host: host)
        let ended = Flag()
        if let states = session?.states {
            Task {
                for await _ in states {}
                await ended.set()
            }
        }
        await session?.start()
        await eventually("waiting") { let dials = await host.dials; let open = await host.isOpen(1); return dials == 1 && open }
        try? await Task.sleep(for: .milliseconds(100))
        session = nil
        await eventually("the socket closes") { await !host.isOpen(1) }
        await eventually("the stream ends") { await ended.on }
    }

    @Test func a703_noTailnetBeforeTheKeyedHelloRedials() async throws {
        // finishing asks beforeDial too: with no tailnet it does not dial, and the request ends in row 12.
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([.pending(name: "home", addresses: [tailnet], expiresAfterMs: 300_000), .reject(.pairRefused, max: 0), .keyedWelcome])
        await host.set(addresses: [tailnet])
        let calls = TailnetCalls(allowed: 2)
        let (session, seen) = phone.session(try phone.request(host: "100.64.0.1"), host: host, timing: timing(offer: 1.5), hasTailnet: { calls.next() })
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        await host.cut()
        await eventually("finishing") { await seen.states.contains(.finishing) }
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        #expect(await host.dials == 2, "no keyed hello with no tailnet")
        #expect(await host.hellos.isEmpty)
    }

    // MARK: - Crashes and the take-up (findings 3, 6 and 7)

    @Test func a703_pairAgainAfterCrashPastStepTwoFinishes() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: nil)
        let host = ScriptHost([openPending, .reject(.pairRefused, max: 0), .keyedWelcome])
        let request = try phone.request(pairAgainOf: old.id)
        let (first, _) = phone.session(request, host: host)
        await first.start()
        await eventually("waiting") { await first.state == .waiting }
        await first.stop()
        let stored = try #require(try phone.file.load())
        let pending = try #require(stored.pending)
        // Steps 1 and 2 of 4.7 ran, then the app ended before step 3.
        var record = old
        record.deviceID = stored.deviceID
        record.firstHostID = pending.hostID
        record.hostKey = KeyProofs.hex(pending.hostKey)
        try phone.records.save([record])
        try phone.keys.promoteKey(from: stored.account, to: old.id, expecting: stored.publicKey)

        let (again, seen) = phone.session(stored, host: host)
        await again.start()
        await eventually("paired by the keyed hello under the moved key") { await seen.paired != nil }
        #expect(try phone.file.load() == nil)
        #expect(try phone.keys.publicKey(account: old.id) == stored.publicKey)
        #expect(try phone.records.load().count == 1)
    }

    @Test func a703_endsAtFarAheadDoesNotTrap() async throws {
        let (phone, host, first, _) = try await run([openPending], until: .waiting)
        defer { phone.clean() }
        await first.stop()
        var stored = try #require(try phone.file.load())
        stored.endsAt = Date(timeIntervalSinceNow: 1e30)
        try phone.file.save(stored)
        let (again, seen) = phone.session(try #require(try phone.file.load()), host: host)
        await again.start()
        await eventually("waiting") { await seen.last == .waiting }
        await again.stop()
    }

    @Test func a703_keyGoneAtStartIsRow11() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([openPending])
        let request = try phone.request()
        try phone.keys.removeKey(account: request.account)
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("row 11") { await seen.last == .row(.codeGone) }
        #expect(await host.dials == 0)
        #expect(try phone.file.load() == nil, "the request is forgotten")
    }

    @Test func a703_keyGoneAtAllowedIsRow11() async throws {
        let (phone, host, session, request) = try await run([openPending], until: .waiting)
        defer { phone.clean() }
        try phone.keys.removeKey(account: request.account)
        try await host.owner(.allowed)
        await eventually("row 11") { await session.state == .row(.codeGone) }
        #expect(try phone.file.load() == nil)
        #expect(try phone.records.load().isEmpty)
    }

    @Test func a703_recordWriteFailsIsRow13AndKeeps() async throws {
        let (phone, host, session, request) = try await run([openPending], until: .waiting)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: phone.dir.path)
            phone.clean()
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: phone.dir.path)
        try await host.owner(.allowed)
        await eventually("row 13") { await session.state == .row(.secureStorage) }
        #expect(try phone.file.load()?.deviceID == request.deviceID, "the request stays")
        #expect(try phone.keys.publicKey(account: request.account) == request.publicKey)
        #expect(try phone.records.load().isEmpty)
    }

    @Test func a703_makeRequestForgetsTheOneThatLives() throws {
        let phone = Phone()
        defer { phone.clean() }
        let first = try phone.request()
        let second = try phone.request()
        #expect(try phone.keys.publicKey(account: first.account) == nil, "the key of the first request is gone")
        #expect(try phone.keys.publicKey(account: second.account) == second.publicKey)
        #expect(try phone.file.load() == second)
    }

    // MARK: - "Pair again" with another host (finding 11)

    @Test func a703_otherHostHoldsUntilYes() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let host = ScriptHost([.pendingThen(.allowed, signed: true)])
        let request = try phone.request(pairAgainOf: old.id)
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("the question") { await seen.last == .otherHost("home") }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await session.state == .otherHost("home"), "an ALLOWED before the yes stores nothing")
        #expect(try phone.records.load() == [old])
        #expect(await host.dials == 1)
        #expect(await !host.isOpen(1), "no socket while the owner reads the question")

        await session.confirmOtherHost(true)
        await eventually("paired after the yes") { await seen.paired != nil }
        let record = try #require(await seen.paired)
        #expect(record.id == old.id && record.firstHostID == hostID)
        #expect(try phone.keys.publicKey(account: old.id) == request.publicKey)
    }

    @Test func a703_otherHostNoCancels() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let known = try phone.keys.publicKey(account: old.id)
        let host = ScriptHost([.pendingThen(.allowed, signed: true)])
        let request = try phone.request(pairAgainOf: old.id)
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("the question") { await seen.last == .otherHost("home") }
        await session.confirmOtherHost(false)
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await seen.states.contains(.canceling))
        #expect(await seen.paired == nil, "the ALLOWED of the canceling dial stores nothing")
        #expect(try phone.records.load() == [old])
        #expect(try phone.keys.publicKey(account: old.id) == known)
        #expect(try phone.forgotten(request))
    }

    @Test func a703_otherHostWelcomeWaitsForYes() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let host = ScriptHost([openPending, .reject(.pairRefused, max: 0), .keyedWelcome])
        let (first, firstSeen) = phone.session(try phone.request(pairAgainOf: old.id), host: host)
        await first.start()
        await eventually("the question") { await firstSeen.last == .otherHost("home") }
        await first.stop()

        // A start after iOS ended the app: the redial gets a reject, finishing gets a welcome.
        let (again, seen) = phone.session(try #require(try phone.file.load()), host: host)
        await again.start()
        await eventually("the question after the welcome") { let states = await seen.states; return states.contains(.finishing) && states.last == .otherHost("home") }
        #expect(try phone.records.load() == [old])
        await again.confirmOtherHost(true)
        await eventually("paired") { await seen.paired != nil }
    }

    @Test func a703_sameHostDoesNotAsk() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: hostID)
        let host = ScriptHost([openPending])
        let (session, seen) = phone.session(try phone.request(pairAgainOf: old.id), host: host)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        #expect(await !seen.states.contains { if case .otherHost = $0 { true } else { false } })
        await session.stop()
    }

    @Test func a703_otherHostHoldClosesTheSocket() async throws {
        // The host keeps its socket open: the phone closes it while it asks.
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let host = ScriptHost([openPending])
        let (session, seen) = phone.session(try phone.request(pairAgainOf: old.id), host: host, timing: timing(offer: 60))
        await session.start()
        await eventually("the question") { await seen.last == .otherHost("home") }
        // At once, not at the end of the hold.
        await eventually("the phone closes the socket", seconds: 1) { await !host.isOpen(1) }
        #expect(await seen.last == .otherHost("home"))
        await session.stop()
    }

    @Test func a703_unreadableRecordsAsk() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: hostID)
        let request = try phone.request(pairAgainOf: old.id)
        try Data("not json".utf8).write(to: phone.dir.appendingPathComponent("hosts.json"))
        let host = ScriptHost([openPending])
        let (session, seen) = phone.session(request, host: host)
        await session.start()
        await eventually("records that cannot be read ask") { await seen.last == .otherHost("home") }
        await session.stop()
    }

    @Test func a703_otherHostHoldEndsAtEndsAt() async throws {
        // No answer of the owner by ends_at: the request ends as a cancel does
        // (pair_cancel on the one dial), then row 9. The ALLOWED of that dial stores nothing.
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let known = try phone.keys.publicKey(account: old.id)
        let host = ScriptHost([openPending, .pending(name: "home", addresses: [loopback], expiresAfterMs: 300_000)])
        let request = try phone.request(pairAgainOf: old.id)
        let (session, seen) = phone.session(request, host: host, timing: timing(offer: 0.5))
        await session.start()
        await eventually("the question") { await seen.last == .otherHost("home") }
        await eventually("row 9 after ends_at") { await seen.last == .row(.expired) }
        #expect(await seen.states.contains(.canceling))
        #expect(await host.cancelDials == [2], "the host is told on the one dial of canceling")
        #expect(await seen.paired == nil)
        #expect(try phone.records.load() == [old])
        #expect(try phone.keys.publicKey(account: old.id) == known)
        #expect(try phone.forgotten(request))
    }

    @Test func a703_otherHostAllowedAfterEndsAtStoresNothing() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let host = ScriptHost([openPending, .pendingThen(.allowed, signed: true)])
        let request = try phone.request(pairAgainOf: old.id)
        let (session, seen) = phone.session(request, host: host, timing: timing(offer: 0.5))
        await session.start()
        await eventually("row 9 after ends_at") { await seen.last == .row(.expired) }
        #expect(await seen.paired == nil, "the owner never said yes")
        #expect(try phone.records.load() == [old])
        #expect(try phone.forgotten(request))
        await session.confirmOtherHost(true)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await session.state == .row(.expired), "a yes after the end does nothing")
    }

    @Test func a703_otherHostYesBeforeEndsAtStopsTheEnd() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try phone.oldRecord(firstHostID: otherHostID)
        let host = ScriptHost([openPending, openPending])
        let (session, seen) = phone.session(try phone.request(pairAgainOf: old.id), host: host, timing: timing(offer: 1))
        await session.start()
        await eventually("the question") { await seen.last == .otherHost("home") }
        await session.confirmOtherHost(true)
        await eventually("waiting after the yes") { await seen.last == .waiting }
        #expect(await !seen.states.contains(.row(.expired)))
        await session.stop()
    }

    // MARK: - The last round's waiting with a live host (CHECK-2 finding 2)

    @Test func a703_lastRoundWaitingWithLiveHostEnds() async throws {
        // The host answers every ping and never sends an outcome: the last round still ends, once.
        let (phone, host, _, _) = try await run([openPending, openPending], until: .row(.lastRoundUnanswered), timing: timing(offer: 1))
        defer { phone.clean() }
        try? await Task.sleep(for: .milliseconds(500))
        #expect(await host.dials == 2)
    }

    // MARK: - The waits start again after STABLE_AFTER (CHECK-2 finding 6)

    @Test func a703_waitsStartAgainAfterStableSocket() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let host = ScriptHost([openPending])
        let (session, seen) = phone.session(try phone.request(), host: host, timing: timing(offer: 60, delays: [0, 3]))
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        // A short socket: the next wait is the second one (3 s) from now on.
        await host.cut()
        await eventually("the first redial waits") { let dials = await host.dials; let state = await session.state; return dials == 2 && state == .waiting }
        try? await Task.sleep(for: .seconds(Limits.stableAfter + 0.2))
        await host.cut()
        // The socket lived STABLE_AFTER: the first wait (0 s) again, not 3 s.
        await eventually("a dial with no wait", seconds: 1.5) { await host.dials == 3 }
        await session.stop()
    }

    @Test func a703_confirmOutOfTurnDoesNothing() async throws {
        let (phone, host, session, _) = try await run([openPending], until: .waiting)
        defer { phone.clean() }
        await session.confirmOtherHost(false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await session.state == .waiting)
        #expect(await host.cancels == 0)
        await session.stop()
    }
}
