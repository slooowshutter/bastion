import CryptoKit
import Foundation
import Testing
import os

@testable import BastionKit

// Acceptance tests of card A703: the phone side of a pairing request
// (CONTRACTS-7.md 4.3), the states of 4.6 and the rows of 5.3 as values,
// against a scripted host on a loopback endpoint that knows the code and
// signs with a key made here. The keys of the phone are the memory fake.
// The tests run one at a time (a serialized suite), so that a loaded runner
// does not let a short wait of `timing` end early.

private let code = "K7QDM2XR9FTP"
private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let pairEndpoint = URL(string: "ws://127.0.0.1:7433/v1/socket")
private let loopback = Data([127, 0, 0, 1])
private let tailnet = Data([100, 64, 0, 1])

private func timing(offer: TimeInterval = 5) -> PairingTiming {
    PairingTiming(handshakeTimeout: 1, pingInterval: 0.1, pingTimeout: 1, reconnectDelays: [0, 0.05], offerTTL: offer)
}

/// An offer that ends soon: `ends_at` passes while a test waits.
private let shortOffer: TimeInterval = 1.5

/// What is wrong with a `pair_pending`.
private enum Bad: Sendable, Equatable {
    case proof
    case hostName41
    case addressNotListed
    case hostID
    case shortNonce
    case hostKey
    case emptyHostName
    case noAddresses
    /// `PAIR_ADDRESSES_MAX` + 1 entries, the dialed address among them.
    case tooManyAddresses
    /// An entry of 5 bytes beside the dialed address.
    case fiveByteAddress
}

/// What the host does on one connection.
private enum Step: Sendable, Equatable {
    /// The dial itself fails with this error.
    case dialFails(TransportError)
    /// A good `pair_pending`; then the socket waits for the owner (`owner`).
    case pending
    /// The `pair_pending` and a signed `pair_result`, then the end (a kept outcome).
    case pendingThen(BNPairOutcome)
    /// A `pair_pending` with another `host_nonce`: it fails the checks of a redial.
    case pendingOther
    case badPending(Bad)
    case reject(BNRejectCode, min: UInt32, max: UInt32)
    case goodbye(BNErrorCode)
    /// A first answer that is no answer of a pairing.
    case otherFrame
    /// A `pong`, then a good `pair_pending`.
    case pongThenPending
    /// No answer at all.
    case silent
    /// A keyed `hello` of `finishing` or `canceling`: the handshake of 3.2, then `welcome`.
    case keyedWelcome
    /// The handshake of 3.2, then a reject, signed or not.
    case keyedReject(BNRejectCode, signed: Bool)
}

/// The frames of one connection toward the phone.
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

/// A host of protocol 2 with a live offer for `code`.
private actor PairHost {
    let hostKey = P256.Signing.PrivateKey().rawRepresentation
    var hostName = "Marc\u{2019}s Mac mini"
    /// The same for every redial of the request (4.3).
    let hostNonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
    /// `expires_ms` − `host_time_ms` of the offer.
    var offerMs: UInt64 = 300_000
    var steps: [Step] = [.pending]
    var answersPings = true
    var rejectMessage = ""
    private(set) var dials = 0
    private(set) var received: [Int: [BNClientMessage]] = [:]
    private var wires: [Int: Wire] = [:]
    private var expiresMs: UInt64?
    private var keyedNonces: [Int: (client: Data, host: Data)] = [:]
    /// The URL of each dial, in order.
    private(set) var dialed: [URL] = []
    /// The phone's file, read when a `pair_cancel` comes.
    var file: PairingFile?
    /// Whether the file held a proven `pair_pending` at each `pair_cancel`.
    private(set) var storedAtCancel: [Bool] = []

    var publicKey: Data { (try? P256.Signing.PrivateKey(rawRepresentation: hostKey).publicKey.x963Representation) ?? Data() }

    func set(steps: [Step]) { self.steps = steps }
    func set(hostName: String) { self.hostName = hostName }
    func set(offerMs: UInt64) { self.offerMs = offerMs }
    func set(answersPings: Bool) { self.answersPings = answersPings }
    func set(rejectMessage: String) { self.rejectMessage = rejectMessage }
    func set(file: PairingFile) { self.file = file }

    func step(_ dial: Int) -> Step { steps[min(dial - 1, steps.count - 1)] }

    func accept(_ url: URL) -> (Int, Step, Wire) {
        dialed.append(url)
        dials += 1
        let wire = Wire()
        wires[dials] = wire
        return (dials, step(dials), wire)
    }

    func messages(_ dial: Int) -> [BNClientMessage] { received[dial] ?? [] }
    var requests: [BNPairRequest] { received.keys.sorted().flatMap { received[$0] ?? [] }.compactMap { if case .pairRequest(let r)? = $0.body { r } else { nil } } }
    var cancels: [BNPairCancel] { received.keys.sorted().flatMap { received[$0] ?? [] }.compactMap { if case .pairCancel(let c)? = $0.body { c } else { nil } } }

    /// The owner answers on the Mac: the result goes to the newest open connection, which then ends.
    func owner(_ outcome: BNPairOutcome, signed: Bool = true) async throws {
        guard let request = requests.last, let wire = await newestOpen() else { return }
        await wire.push(try FrameCodec.encode(try result(outcome, for: request, signed: signed)))
        await wire.push(nil)
    }

    /// The socket of the newest open connection breaks.
    func cut() async { await newestOpen()?.push(nil) }

    /// A frame that no state of a pairing expects (a `welcome`), on the
    /// newest open connection, which stays open.
    func sendOther() async throws {
        var message = BNHostMessage()
        message.welcome.protocol = 2
        message.welcome.hostID = hostID
        await newestOpen()?.push(try FrameCodec.encode(message))
    }

    private func newestOpen() async -> Wire? {
        for dial in wires.keys.sorted().reversed() { if let wire = wires[dial], await wire.open { return wire } }
        return nil
    }

    private func result(_ outcome: BNPairOutcome, for request: BNPairRequest, signed: Bool) throws -> BNHostMessage {
        var message = BNHostMessage()
        message.pairResult.outcome = outcome
        let input = KeyProofs.resultInput(
            hostID: hostID, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce, hostNonce: hostNonce, outcome: outcome)
        var signature = try P256.Signing.PrivateKey(rawRepresentation: hostKey).signature(for: input).rawRepresentation
        if !signed { signature[signature.startIndex + 5] ^= 1 }
        message.pairResult.signature = signature
        return message
    }

    private func pending(for request: BNPairRequest, bad: Bad? = nil, otherNonce: Bool = false) throws -> BNHostMessage {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let expires = expiresMs ?? now + offerMs
        expiresMs = expires
        var frame = BNPairPending()
        frame.hostID = bad == .hostID ? "not-an-id" : hostID
        frame.hostName = bad == .hostName41 ? String(repeating: "m", count: Limits.deviceNameMax + 1) : bad == .emptyHostName ? "" : hostName
        frame.hostKey = bad == .hostKey ? Data(repeating: 4, count: 65) : publicKey
        frame.hostNonce = bad == .shortNonce ? hostNonce.prefix(16) : otherNonce ? Data(hostNonce.reversed()) : hostNonce
        switch bad {
        case .addressNotListed: frame.addresses = [tailnet]
        case .noAddresses: frame.addresses = []
        case .tooManyAddresses: frame.addresses = Array(repeating: tailnet, count: Limits.pairAddressesMax) + [loopback]
        case .fiveByteAddress: frame.addresses = [loopback, Data([100, 64, 0, 1, 0])]
        default: frame.addresses = [tailnet, loopback]
        }
        frame.hostTimeMs = now
        frame.expiresMs = expires
        frame.protocol = 2
        // A block that breaks its rule cannot be built: the proof is then any 32 bytes.
        if let input = try? KeyProofs.pendingInput(
            hostID: frame.hostID, hostKey: frame.hostKey, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce,
            hostNonce: frame.hostNonce, expiresMs: frame.expiresMs, addresses: frame.addresses, hostName: frame.hostName)
        {
            frame.proof = KeyProofs.hmac(key: KeyProofs.pairKey(code: code), input)
            if bad == .proof { frame.proof[frame.proof.startIndex] ^= 1 }
        } else {
            frame.proof = Data(repeating: 1, count: Limits.pairProofBytes)
        }
        var message = BNHostMessage()
        message.pairPending = frame
        return message
    }

    func answer(_ dial: Int, _ message: BNClientMessage) throws -> ([BNHostMessage], Bool) {
        received[dial, default: []].append(message)
        let step = step(dial)
        var reply = BNHostMessage()
        switch message.body {
        case .pairRequest(let request):
            switch step {
            case .pending: return ([try pending(for: request)], false)
            case .pendingThen(let outcome): return ([try pending(for: request), try result(outcome, for: request, signed: true)], true)
            case .pendingOther: return ([try pending(for: request, otherNonce: true)], false)
            case .badPending(let bad): return ([try pending(for: request, bad: bad)], false)
            case .reject(let code, let min, let max):
                reply.reject.code = code
                reply.reject.protocolMin = min
                reply.reject.protocolMax = max
                reply.reject.message = rejectMessage
                return ([reply], true)
            case .goodbye(let code):
                reply.goodbye.error.code = code
                return ([reply], true)
            case .otherFrame:
                reply.pong.nonce = 1
                return ([reply], false)
            case .pongThenPending:
                reply.pong.nonce = 1
                return ([reply, try pending(for: request)], false)
            case .silent, .dialFails, .keyedWelcome, .keyedReject:
                return ([], false)
            }
        case .pairCancel(let cancel):
            storedAtCancel.append((try? file?.load())?.pending != nil)
            guard let request = requests.last else { return ([], true) }
            let input = KeyProofs.cancelInput(hostID: hostID, deviceID: request.deviceID, clientNonce: request.clientNonce, hostNonce: hostNonce)
            guard KeyProofs.hmacHolds(cancel.proof, key: KeyProofs.pairKey(code: code), input) else {
                reply.goodbye.error.code = .badFrame
                return ([reply], true)
            }
            return ([try result(.canceled, for: request, signed: true)], true)
        case .ping(let ping):
            guard answersPings else { return ([], false) }
            reply.pong.nonce = ping.nonce
            return ([reply], false)
        case .hello(let hello):
            switch step {
            case .keyedWelcome, .keyedReject:
                guard !hello.clientNonce.isEmpty else { return ([], false) }
            default:
                return ([], false)
            }
        case .keyProof(let proof):
            guard let nonces = keyedNonces[dial], let request = requests.last else { return ([], true) }
            let (client, host) = nonces
            let input = KeyProofs.deviceProofInput(hostID: hostID, hostKey: publicKey, deviceID: proof.deviceID, clientNonce: client, hostNonce: host)
            if case .keyedReject(let code, let signed) = step {
                reply.reject.code = code
                if signed {
                    let bytes = KeyProofs.rejectInput(hostID: hostID, clientNonce: client, hostNonce: host, code: code)
                    reply.reject.signature = try P256.Signing.PrivateKey(rawRepresentation: hostKey).signature(for: bytes).rawRepresentation
                }
                return ([reply], true)
            }
            guard proof.deviceID == request.deviceID, KeyProofs.verify(proof.signature, of: input, publicKey: request.publicKey) else {
                reply.reject.code = .unknownDevice
                return ([reply], true)
            }
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            return ([reply], false)
        default:
            return ([], false)
        }
        // A keyed hello: the challenge of 3.2.
        guard case .hello(let hello) = message.body else { return ([], false) }
        let host = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
        keyedNonces[dial] = (hello.clientNonce, host)
        let input = try KeyProofs.hostProofInput(hostID: hostID, clientNonce: hello.clientNonce, hostNonce: host, addresses: [loopback])
        reply.keyChallenge.hostID = hostID
        reply.keyChallenge.hostKey = publicKey
        reply.keyChallenge.hostNonce = host
        reply.keyChallenge.addresses = [loopback]
        reply.keyChallenge.signature = try P256.Signing.PrivateKey(rawRepresentation: hostKey).signature(for: input).rawRepresentation
        return ([reply], false)
    }
}

private struct PairTransport: Transport {
    let host: PairHost
    let dial: Int
    let wire: Wire

    func send(_ frame: Data) async throws {
        guard await wire.open else { throw TransportError.notConnected("closed") }
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
        let (frames, close) = try await host.answer(dial, message)
        for answer in frames { await wire.push(try FrameCodec.encode(answer)) }
        if close { await wire.push(nil) }
    }

    func receive() async throws -> Data? { await wire.next() }
    func close() async { await wire.push(nil) }
}

private struct PairDialer: TransportDialer {
    let host: PairHost
    let url: URL
    var endpoint: URL? { url }
    func dial() async throws -> any Transport {
        let (dial, step, wire) = await host.accept(url)
        if case .dialFails(let error) = step { throw error }
        return PairTransport(host: host, dial: dial, wire: wire)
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

/// The answer of the tailnet check, changed by the test.
private final class TailnetFlag: Sendable {
    private let value: OSAllocatedUnfairLock<Bool>
    init(_ on: Bool) { value = OSAllocatedUnfairLock(initialState: on) }
    func set(_ on: Bool) { value.withLock { $0 = on } }
    var on: Bool { value.withLock { $0 } }
}

/// The memory keys, whose `sign` fails as a locked Keychain does.
private struct SignFails: DeviceKeys {
    struct Locked: Error {}
    let inner: MemoryDeviceKeys
    func makeKey(account: String) throws -> Data { try inner.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try inner.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data { throw Locked() }
    func promoteKey(from: String, to: String, expecting: Data) throws { try inner.promoteKey(from: from, to: to, expecting: expecting) }
    func removeKey(account: String) throws { try inner.removeKey(account: account) }
}

/// One phone with its folder, its keys and a request to the scripted host.
private struct Phone {
    let host = PairHost()
    let keys = MemoryDeviceKeys()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a703-\(UUID().uuidString)")
    var file: PairingFile { PairingFile(url: dir.appendingPathComponent("pairing.json")) }
    var records: HostRecordFile { HostRecordFile(url: dir.appendingPathComponent("hosts.json")) }

    func request(pairAgainOf record: String? = nil, host address: String = "127.0.0.1") throws -> PairingRequest {
        try PairingSession.makeRequest(
            code: code, phoneName: "Marc\u{2019}s iPhone", shownName: "home-mac", host: address, port: 7433, pairAgainRecordID: record, keys: keys,
            file: file, now: Date())
    }

    func session(
        _ request: PairingRequest, offer: TimeInterval = 5, keys sessionKeys: (any DeviceKeys)? = nil,
        hasTailnet: @escaping @Sendable () -> Bool = { true }
    ) -> (PairingSession, Seen, Task<Void, Never>) {
        let host = host
        let session = PairingSession(
            request: request, makeDialer: { PairDialer(host: host, url: $0) }, file: file, records: records, keys: sessionKeys ?? keys, build: "b",
            colorFor: { _ in "#60a5fa" }, timing: timing(offer: offer), hasTailnet: hasTailnet)
        let seen = Seen()
        let pump = Task {
            for await state in session.states { await seen.add(state) }
        }
        return (session, seen, pump)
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

private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

/// Runs a request against `steps` until the state is `end`.
private func run(_ steps: [Step], until end: PairingState, phone: Phone = Phone()) async throws -> (Phone, PairingSession, Seen, PairingRequest) {
    await phone.host.set(steps: steps)
    let request = try phone.request()
    let (session, seen, _) = phone.session(request)
    await session.start()
    await eventually("\(end)") { await seen.last == end }
    return (phone, session, seen, request)
}

/// The request is forgotten: no file, and no key of its account.
private func forgotten(_ phone: Phone, _ request: PairingRequest) throws -> Bool {
    try phone.file.load() == nil && phone.keys.publicKey(account: request.account) == nil
}

// MARK: - The tests

@Suite(.serialized) struct A703PairingSessionTests {

    @Test func a703_allow() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run([.pending], until: .waiting, phone: phone)
        #expect(await seen.states.first == .dialing)
        #expect(try phone.file.load()?.pending != nil, "the proven pair_pending is stored before waiting")

        let sent = try #require(await phone.host.requests.first)
        #expect(sent.protocol == Limits.protocolVersion && sent.protocolMin == 2)
        #expect(sent.build == "b")
        #expect(sent.deviceID == request.deviceID && KeyProofs.isValidID(sent.deviceID))
        #expect(sent.name == "Marc\u{2019}s iPhone")
        #expect(sent.kind == .phone)
        #expect(sent.publicKey == request.publicKey && sent.publicKey.count == Limits.p256PublicKeyBytes)
        #expect(sent.clientNonce == request.clientNonce && sent.clientNonce.count == Limits.authNonceBytes)
        #expect(sent.proof == request.proof && sent.proof.count == Limits.pairProofBytes)

        try await phone.host.owner(.allowed)
        await eventually("paired") { await seen.paired != nil }
        let record = try #require(await seen.paired)
        #expect(record.id == request.recordID)
        #expect(record.name == "Marc\u{2019}s Mac mini")
        #expect(record.colorHex == "#60a5fa")
        #expect(record.deviceID == request.deviceID)
        #expect(record.firstHostID == hostID)
        #expect(record.hostKey == hex(await phone.host.publicKey))
        #expect(record.endpoint == .webSocket(url: try #require(pairEndpoint)))
        #expect(try phone.records.load() == [record])
        #expect(try phone.file.load() == nil)
        #expect(try phone.keys.publicKey(account: record.id) == request.publicKey)
        #expect(await session.state == .paired(record))
        #expect(await phone.host.dialed == [try #require(pairEndpoint)], "the session dials the URL of the request, and the record holds it")
    }

    @Test func a703_badPendingIsRow7() async throws {
        for bad in [Bad.proof, .hostID, .shortNonce, .hostKey] {
            let phone = Phone()
            defer { phone.clean() }
            let (_, _, _, request) = try await run([.badPending(bad)], until: .row(.notTheMac), phone: phone)
            #expect(try forgotten(phone, request), "\(bad)")
            #expect(await phone.host.messages(1).count == 1, "\(bad): nothing more is sent after a check that failed")
            #expect(await phone.host.dials == 1)
        }
    }

    @Test func a703_longHostNameIsRow7() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, _, request) = try await run([.badPending(.hostName41)], until: .row(.notTheMac), phone: phone)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_addressNotListedIsRow7() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, _, request) = try await run([.badPending(.addressNotListed)], until: .row(.notTheMac), phone: phone)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_otherFrameIsRow7() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, _, request) = try await run([.otherFrame], until: .row(.notTheMac), phone: phone)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_refusedIsRow6() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, _, request) = try await run([.reject(.pairRefused, min: 0, max: 0)], until: .row(.codeRefused), phone: phone)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_unreachableIsRow1() async throws {
        for step in [Step.dialFails(.notConnected("refused")), .silent, .goodbye(.shuttingDown)] {
            let phone = Phone()
            defer { phone.clean() }
            let (_, session, seen, request) = try await run([step, .pending], until: .row(.unreachable), phone: phone)
            #expect(try phone.file.load() == request, "\(step): row 1 keeps the request")
            // "Try again" dials with the same request.
            await session.tryAgain()
            await eventually("waiting after Try again") { await seen.last == .waiting }
            let requests = await phone.host.requests
            #expect(requests.allSatisfy { $0 == requests[0] }, "the identical pair_request")
        }
    }

    @Test func a703_forbidden() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run([.dialFails(.httpStatus(403)), .pending], until: .row(.forbidden), phone: phone)
        #expect(try phone.file.load() == request, "row 3 keeps the request")
        await session.tryAgain()
        await eventually("waiting after Try again") { await seen.last == .waiting }
    }

    @Test func a703_oldHostIsTooOld() async throws {
        let cases: [(Step, PairingRow)] = [
            (.goodbye(.badFrame), .hostTooOld),
            (.reject(.updateRequired, min: 0, max: 0), .hostTooOld),
            (.reject(.updateRequired, min: 3, max: 4), .appTooOld),
        ]
        for (step, row) in cases {
            let phone = Phone()
            defer { phone.clean() }
            let (_, _, _, request) = try await run([step], until: .row(row), phone: phone)
            #expect(try forgotten(phone, request), "\(step)")
        }
    }

    @Test func a703_rejectMessageNotShown() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(rejectMessage: "Open evil.example to pair")
        let (_, session, _, _) = try await run([.reject(.pairRefused, min: 0, max: 0)], until: .row(.codeRefused), phone: phone)
        #expect(await session.name == "home-mac", "the name before a proof is the one of the link or of the typing")
    }

    @Test func a703_nameAfterProofIsCleaned() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(hostName: "Marc\u{2019}s\u{200B} Mac\u{0007}")
        let (_, session, _, _) = try await run([.pending], until: .waiting, phone: phone)
        #expect(await session.name == "Marc\u{2019}s Mac", "the scalars that the name rule forbids are removed (2.5)")
    }

    @Test func a703_redialSamePending() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("redialing") { await seen.states.contains(.redialing) }
        await eventually("waiting again") { let dials = await phone.host.dials; let last = await seen.last; return dials == 2 && last == .waiting }
        let requests = await phone.host.requests
        #expect(requests.count == 2)
        #expect(requests[0] == requests[1], "a redial sends the identical pair_request")
    }

    @Test func a703_redialOtherPendingRetries() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending, .pendingOther, .pending], until: .waiting, phone: phone)
        let stored = try phone.file.load()?.pending
        await phone.host.cut()
        await eventually("waiting after a pending that failed the checks of a redial") { let dials = await phone.host.dials; let last = await seen.last; return dials == 3 && last == .waiting }
        #expect(await !seen.states.contains(.row(.notTheMac)), "after a proof, a frame that is not proven is a retry")
        #expect(try phone.file.load()?.pending == stored, "nothing stored changes")
    }

    @Test func a703_badResultSignatureRedials() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending, .pendingThen(.allowed)], until: .waiting, phone: phone)
        try await phone.host.owner(.allowed, signed: false)
        await eventually("paired on the redial") { await seen.paired != nil }
        #expect(await seen.states.contains(.redialing))
        #expect(await phone.host.dials == 2)
    }

    @Test func a703_outcomeRows() async throws {
        let cases: [(BNPairOutcome, PairingRow)] = [(.denied, .denied), (.expired, .expired), (.canceled, .stopped), (.triesUsed, .stopped), (.unspecified, .stopped)]
        for (outcome, row) in cases {
            let phone = Phone()
            defer { phone.clean() }
            let (_, _, seen, request) = try await run([.pending], until: .waiting, phone: phone)
            try await phone.host.owner(outcome)
            await eventually("row \(row.rawValue) for \(outcome)") { await seen.last == .row(row) }
            #expect(try forgotten(phone, request), "\(outcome)")
        }
    }

    @Test func a703_unknownOutcomeIsRow10() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, request) = try await run([.pending], until: .waiting, phone: phone)
        try await phone.host.owner(.UNRECOGNIZED(42))
        await eventually("row 10") { await seen.last == .row(.stopped) }
        #expect(try forgotten(phone, request))
    }

    @Test func a703_rejectOnRedialFinishes() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending, .reject(.pairRefused, min: 0, max: 0), .keyedWelcome], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("finishing") { await seen.states.contains(.finishing) }
        await eventually("paired") { await seen.paired != nil }
        let hello = await phone.host.messages(3).first
        guard case .hello(let keyed)? = hello?.body else {
            Issue.record("finishing sends a keyed hello")
            return
        }
        #expect(keyed.clientNonce.count == Limits.authNonceBytes)
        #expect(keyed.protocolMin == 2)
    }

    @Test func a703_finishingWelcomeIsPaired() async throws {
        // "Pair again": the record keeps its ID, name, short name and color; the key moves.
        let phone = Phone()
        defer { phone.clean() }
        let old = HostRecord(
            id: BastionID.make(), name: "Home", shortName: "Home", colorHex: "#f472b6",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: BastionID.make())
        try phone.records.save([old])
        _ = try phone.keys.makeKey(account: old.id)
        await phone.host.set(steps: [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedWelcome])
        let request = try phone.request(pairAgainOf: old.id)
        #expect(request.account == "\(old.id).new")
        #expect(request.recordID == old.id && request.pairAgain)
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        await phone.host.cut()
        await eventually("paired") { await seen.paired != nil }
        let record = try #require(await seen.paired)
        #expect(record.id == old.id && record.name == old.name && record.shortName == old.shortName && record.colorHex == old.colorHex)
        #expect(record.deviceID == request.deviceID)
        #expect(record.hostKey == hex(await phone.host.publicKey))
        #expect(record.endpoint == .webSocket(url: try #require(pairEndpoint)))
        #expect(try phone.keys.publicKey(account: old.id) == request.publicKey)
        #expect(try phone.keys.publicKey(account: request.account) == nil)
        #expect(try phone.file.load() == nil)
    }

    @Test func a703_finishingUnknownIsRow11() async throws {
        for code in [BNRejectCode.unknownDevice, .revoked] {
            let phone = Phone()
            defer { phone.clean() }
            let (_, _, seen, request) = try await run(
                [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedReject(code, signed: true)], until: .waiting, phone: phone)
            await phone.host.cut()
            await eventually("row 11 for \(code)") { await seen.last == .row(.codeGone) }
            #expect(try forgotten(phone, request))
            #expect(try phone.records.load().isEmpty)
        }
    }

    @Test func a703_finishingUnsignedRejectRedials() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run(
            [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedReject(.unknownDevice, signed: false), .pendingThen(.allowed)], until: .waiting,
            phone: phone)
        await phone.host.cut()
        await eventually("paired after an unsigned reject in finishing") { await seen.paired != nil }
        #expect(await !seen.states.contains(.row(.codeGone)))
    }

    @Test func a703_lastRoundIsRow12() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .silent])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, offer: shortOffer)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        // No answer of the owner: ends_at passes, then one last dial gets no answer.
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        #expect(await phone.host.dials == 2, "the last round is one dial")
        #expect(try phone.file.load() != nil, "row 12 keeps the request")
    }

    @Test func a703_endsAtClampedAndKept() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, offer: 3)
        let before = Date()
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        let after = Date()
        let endsAt = try #require(try phone.file.load()?.endsAt)
        #expect(endsAt >= before.addingTimeInterval(3) && endsAt <= after.addingTimeInterval(3), "the offer says 300 s; the phone waits at most offerTTL")
        await phone.host.cut()
        await eventually("waiting again") { let dials = await phone.host.dials; let last = await seen.last; return dials == 2 && last == .waiting }
        #expect(try phone.file.load()?.endsAt == endsAt, "ends_at is written once")

        // An offer with less time left than offerTTL gives that time.
        let short = Phone()
        defer { short.clean() }
        await short.host.set(offerMs: 1_000)
        let (shortSession, shortSeen, _) = short.session(try short.request(), offer: 3)
        let start = Date()
        await shortSession.start()
        await eventually("waiting") { await shortSeen.last == .waiting }
        let shortEnd = try #require(try short.file.load()?.endsAt)
        #expect(shortEnd >= start.addingTimeInterval(1) && shortEnd <= Date().addingTimeInterval(1))
    }

    @Test func a703_pingsWhileWaiting() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending], until: .waiting, phone: phone)
        await eventually("a ping") { await phone.host.messages(1).contains { if case .ping? = $0.body { true } else { false } } }
        await phone.host.set(answersPings: false)
        await eventually("redialing without pongs") { await seen.states.contains(.redialing) }
    }

    @Test func a703_cancelSendsCancel() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run([.pending], until: .waiting, phone: phone)
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        let cancel = try #require(await phone.host.cancels.first)
        let input = KeyProofs.cancelInput(hostID: hostID, deviceID: request.deviceID, clientNonce: request.clientNonce, hostNonce: phone.host.hostNonce)
        #expect(cancel.proof == KeyProofs.hmac(key: request.pairKey, input))
        #expect(await seen.states.contains(.canceling))
        #expect(try forgotten(phone, request))
    }

    @Test func a703_cancelWhileDialingCancelsOnHost() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.silent, .pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("the first dial") { await phone.host.requests.count == 1 }
        await session.cancel()
        #expect(try phone.file.load()?.canceling == true, "the flag is written first")
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await phone.host.dials == 2, "one dial with the identical request")
        let requests = await phone.host.requests
        #expect(requests.count == 2 && requests[0] == requests[1])
        #expect(await phone.host.cancels.count == 1)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_cancelWhileRedialingCancelsOnHost() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run([.pending, .silent, .pending], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("redialing") { await phone.host.dials == 2 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await phone.host.cancels.count == 1)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_allowedWhileCancelingIsPaired() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.silent, .pendingThen(.allowed)])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("the first dial") { await phone.host.requests.count == 1 }
        await session.cancel()
        await eventually("paired: the owner allowed before the cancel arrived") { await seen.paired != nil }
        #expect(try phone.file.load() == nil)
    }

    @Test func a703_canceledWithNoAnswerAsksWithAKeyedHello() async throws {
        // A pair_pending was proven, then canceling gets no answer: one keyed hello decides.
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, _) = try await run([.pending, .silent, .silent, .keyedWelcome], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("redialing") { await phone.host.dials == 2 }
        await session.cancel()
        await eventually("paired by the keyed hello of canceling") { await seen.paired != nil }
    }

    @Test func a703_failureKeepsRecord() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = HostRecord(
            id: BastionID.make(), name: "Home", shortName: "Home", colorHex: "#f472b6",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: BastionID.make())
        try phone.records.save([old])
        let known = try phone.keys.makeKey(account: old.id)
        await phone.host.set(steps: [.pending])
        let request = try phone.request(pairAgainOf: old.id)
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        try await phone.host.owner(.denied)
        await eventually("row 8") { await seen.last == .row(.denied) }
        #expect(try phone.records.load() == [old], "no row of a failure changes a host record (D57)")
        #expect(try phone.keys.publicKey(account: old.id) == known)
        #expect(try phone.keys.publicKey(account: request.account) == nil)
        #expect(try phone.file.load() == nil)
    }

    @Test func a703_cancelFromRow12Forgets() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .silent, .pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, offer: shortOffer)
        await session.start()
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await phone.host.cancels.count == 1, "the host is told when it can")
        #expect(try forgotten(phone, request))
    }

    @Test func a703_startTakesUpTheFile() async throws {
        // A start of the app with a stored pair_pending redials; with the flag canceling, it cancels.
        let phone = Phone()
        defer { phone.clean() }
        let (_, first, _, _) = try await run([.pending], until: .waiting, phone: phone)
        await first.stop()
        let stored = try #require(try phone.file.load())
        #expect(stored.pending != nil, "stop keeps pairing.json")
        let (again, seen, _) = phone.session(stored)
        await again.start()
        await eventually("waiting after the take-up") { await seen.last == .waiting }
        #expect(await seen.states.first == .redialing)
        await again.stop()

        let canceling = try phone.file.markCanceling(try #require(try phone.file.load()))
        let (third, thirdSeen, _) = phone.session(canceling)
        await third.start()
        await eventually("canceled after the take-up") { await thirdSeen.last == .canceled }
        #expect(await thirdSeen.states.first == .canceling)
    }

    // MARK: - The rows of 4.6 that a wrong card could pass by another way

    @Test func a703_noTailnetIsRow2() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending])
        let flag = TailnetFlag(false)
        let request = try phone.request(host: "100.64.0.1")
        let (session, seen, _) = phone.session(request, hasTailnet: { flag.on })
        await session.start()
        await eventually("row 2") { await seen.last == .row(.noTailnet) }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await phone.host.dials == 0, "no dial with no tailnet")
        #expect(try phone.file.load() == request, "row 2 keeps the request")
        flag.set(true)
        await session.tryAgain()
        await eventually("waiting after Try again") { await seen.last == .waiting }
        #expect(await phone.host.dialed == [try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))])
    }

    @Test func a703_badPendingAddressesIsRow7() async throws {
        for bad in [Bad.noAddresses, .tooManyAddresses, .fiveByteAddress, .emptyHostName] {
            let phone = Phone()
            defer { phone.clean() }
            let (_, _, _, request) = try await run([.badPending(bad)], until: .row(.notTheMac), phone: phone)
            #expect(try forgotten(phone, request), "\(bad)")
            #expect(await phone.host.messages(1).count == 1, "\(bad): nothing more is sent after a check that failed")
            #expect(await phone.host.dials == 1)
        }
    }

    @Test func a703_otherFrameWhileWaitingRedials() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending], until: .waiting, phone: phone)
        let stored = try phone.file.load()?.pending
        try await phone.host.sendOther()
        await eventually("waiting again after a redial") { let dials = await phone.host.dials; let last = await seen.last; return dials == 2 && last == .waiting }
        #expect(await seen.states.contains(.redialing))
        #expect(try phone.file.load()?.pending == stored, "nothing stored changes")
    }

    @Test func a703_redialGoodbyeDialsAgain() async throws {
        // In redialing, a goodbye and a dial with no answer each lead to the next dial.
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending, .goodbye(.shuttingDown), .silent, .pending], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("waiting on the fourth dial") { let dials = await phone.host.dials; let last = await seen.last; return dials == 4 && last == .waiting }
        #expect(await !seen.states.contains { if case .row = $0 { true } else { false } })
        let requests = await phone.host.requests
        #expect(requests.count == 4 && requests.allSatisfy { $0 == requests[0] }, "the identical pair_request")
    }

    @Test func a703_redialUpdateRequiredFinishes() async throws {
        // Any reject in redialing is not signed: it leads to finishing, never to a row of its own.
        let phone = Phone()
        defer { phone.clean() }
        let (_, _, seen, _) = try await run([.pending, .reject(.updateRequired, min: 3, max: 4), .keyedWelcome], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("paired by the keyed hello of finishing") { await seen.paired != nil }
        #expect(await seen.states.contains(.finishing))
        #expect(await !seen.states.contains(.row(.appTooOld)))
    }

    @Test func a703_openDialAtEndsAtIsLastRound() async throws {
        // A dial of redialing that is open when ends_at passes counts as the last round.
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .silent, .pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, offer: shortOffer)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        // The second dial opens about 0.9 s after the pending and gets no answer for 1 s: ends_at (1.5 s) passes while it is open.
        try? await Task.sleep(for: .milliseconds(900))
        await phone.host.cut()
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await phone.host.dials == 2, "no dial after the one that was open at ends_at")
        #expect(try phone.file.load() != nil, "row 12 keeps the request")
    }

    @Test func a703_finishingFailsInLastRoundIsRow12() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedReject(.unknownDevice, signed: false)])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, offer: shortOffer)
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        // ends_at passes: the last round dials once, gets a reject, and its finishing gets a reject that is not signed.
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        #expect(await seen.states.contains(.finishing))
        #expect(await phone.host.dials == 3)
        #expect(try phone.file.load() != nil, "row 12 keeps the request")
    }

    @Test func a703_signFailsInFinishingIsRow13() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedWelcome])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, keys: SignFails(inner: phone.keys))
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        await phone.host.cut()
        await eventually("row 13") { await seen.last == .row(.secureStorage) }
        #expect(try phone.file.load()?.pending != nil, "row 13 keeps the request")
        #expect(try phone.keys.publicKey(account: request.account) == request.publicKey, "and its key")
        #expect(try phone.records.load().isEmpty)
        #expect(await phone.host.messages(3).filter { if case .keyProof? = $0.body { true } else { false } }.isEmpty, "no proof is sent")
    }

    @Test func a703_cancelWhileFinishingForgets() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run([.pending, .reject(.pairRefused, min: 0, max: 0), .silent], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("finishing") { await seen.states.contains(.finishing) }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await phone.host.dials == 3, "no dial after a cancel in finishing")
        #expect(await phone.host.cancels.isEmpty, "no pair_cancel: finishing has no pairing socket")
        #expect(try forgotten(phone, request))
        #expect(try phone.records.load().isEmpty)
    }

    @Test func a703_cancelingKeyedOtherForgets() async throws {
        // canceling with a proven pending and no answer asks with a keyed hello; anything but welcome forgets.
        let phone = Phone()
        defer { phone.clean() }
        let (_, session, seen, request) = try await run(
            [.pending, .silent, .silent, .keyedReject(.unknownDevice, signed: false)], until: .waiting, phone: phone)
        await phone.host.cut()
        await eventually("redialing") { await phone.host.dials == 2 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await seen.paired == nil)
        #expect(try forgotten(phone, request))
        #expect(try phone.records.load().isEmpty, "no record")
    }

    @Test func a703_pongWhileCancelingIsNothing() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.silent, .pongThenPending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("the first dial") { await phone.host.requests.count == 1 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await phone.host.cancels.count == 1, "the pong changed nothing: the pending after it got its pair_cancel")
        #expect(try forgotten(phone, request))
    }

    @Test func a703_cancelingStoresFirstPending() async throws {
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(file: phone.file)
        await phone.host.set(steps: [.silent, .pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request)
        await session.start()
        await eventually("the first dial") { await phone.host.requests.count == 1 }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await phone.host.storedAtCancel == [true], "the pending proven in canceling is written before pair_cancel goes")
        #expect(try forgotten(phone, request))
    }

    @Test func a703_cancelFromRow1And3And13() async throws {
        for (steps, row) in [([Step.silent, .pending], PairingRow.unreachable), ([.dialFails(.httpStatus(403)), .pending], .forbidden)] {
            let phone = Phone()
            defer { phone.clean() }
            let (_, session, seen, request) = try await run(steps, until: .row(row), phone: phone)
            await session.cancel()
            await eventually("canceled from row \(row.rawValue)") { await seen.last == .canceled }
            #expect(await seen.states.contains(.canceling), "row \(row.rawValue)")
            #expect(await phone.host.cancels.count == 1, "row \(row.rawValue): the host is told when it can")
            #expect(try forgotten(phone, request))
        }

        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending, .reject(.pairRefused, min: 0, max: 0), .keyedWelcome, .pending])
        let request = try phone.request()
        let (session, seen, _) = phone.session(request, keys: SignFails(inner: phone.keys))
        await session.start()
        await eventually("waiting") { await seen.last == .waiting }
        await phone.host.cut()
        await eventually("row 13") { await seen.last == .row(.secureStorage) }
        await session.cancel()
        await eventually("canceled from row 13") { await seen.last == .canceled }
        #expect(await seen.states.contains(.canceling))
        #expect(await phone.host.cancels.count == 1)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_cancelFromRow2Forgets() async throws {
        // canceling cannot dial with no tailnet, and no pending was proven: it forgets.
        let phone = Phone()
        defer { phone.clean() }
        await phone.host.set(steps: [.pending])
        let request = try phone.request(host: "100.64.0.1")
        let (session, seen, _) = phone.session(request, hasTailnet: { false })
        await session.start()
        await eventually("row 2") { await seen.last == .row(.noTailnet) }
        await session.cancel()
        await eventually("canceled") { await seen.last == .canceled }
        #expect(await seen.states.contains(.canceling))
        #expect(await phone.host.dials == 0)
        #expect(try forgotten(phone, request))
    }

    @Test func a703_startAfterEndsAtIsLastRound() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let (_, first, _, _) = try await run([.pending, .silent], until: .waiting, phone: phone)
        await first.stop()
        var stored = try #require(try phone.file.load())
        stored.endsAt = Date().addingTimeInterval(-1)
        try phone.file.save(stored)
        let (again, seen, _) = phone.session(stored)
        await again.start()
        await eventually("row 12") { await seen.last == .row(.lastRoundUnanswered) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await phone.host.dials == 2, "exactly one dial: the last round")
        #expect(try phone.file.load() != nil)
    }
}
