import CryptoKit
import Foundation
import Testing
import os

@testable import PitwallKit

// Acceptance tests of card A704: the keyed handshake of a paired device
// (CONTRACTS-7.md 3.2, device side), through `Connection(dialer:keyed:)`
// against a scripted host that signs with a key made here, and the check
// before each dial (5.2 step 0).

private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let otherHostID = "7a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d"
private let loopbackURL = URL(string: "ws://127.0.0.1:7433/v1/socket")
private let tailnetURL = URL(string: "ws://100.64.0.1:7433/v1/socket")
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 2, probeTimeout: 0.2, reconnectDelays: [0, 0.05])

/// What the scripted host does wrong on one connection.
private enum Fault: Sendable, Equatable {
    case none
    /// `key_challenge` with another host key, signed by that key.
    case otherHostKey
    case otherHostID
    /// The dialed address (127.0.0.1) is not in `addresses`.
    case addressNotListed
    case shortNonce
    case badSignature
    case welcomeFirst
    case goodbyeFirst
    case updateRequired(min: UInt32, max: UInt32)
    case unsignedReject(PWRejectCode)
    case signedReject(PWRejectCode)
    /// `welcome` after `key_proof`, with another `host_id`.
    case welcomeOfOtherHost
    /// `addresses` that break the rule of 3.2 device rule 2, with a signature
    /// that would not matter.
    case badAddresses([Data])
    /// A `pong` as the first answer.
    case otherFirstFrame
    /// `reject` with this code before `key_challenge`.
    case rejectFirst(PWRejectCode)
    /// A reject after `key_proof`, signed with the pinned key over another
    /// `client_nonce`.
    case signedRejectOtherNonce(PWRejectCode)
    /// A reject after `key_proof`, signed over the nonces of the dial before:
    /// the signed reject of that dial, replayed.
    case replayedReject(PWRejectCode)
    /// A `pong` after `key_proof`, and the socket stays open.
    case pongAfterProof
    /// A `goodbye` after `key_proof`.
    case goodbyeAfterProof
    /// Nothing after `key_proof`, and the socket stays open.
    case silentAfterProof
    /// A good `welcome` of protocol 1 after `key_proof`.
    case welcomeVersion1
    /// The dial fails as an upgrade refused with HTTP 403.
    case http403
}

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

/// A host of protocol 2 with its own key, answering 3.2 from the host side.
private actor KeyedHost {
    let hostKey = P256.Signing.PrivateKey().rawRepresentation
    let otherKey = P256.Signing.PrivateKey().rawRepresentation
    /// The device key that the host stored for the device.
    var deviceKey = Data()
    /// The fault of each connection, in order; the last one repeats.
    var faults: [Fault] = [.none]
    private(set) var dials = 0
    /// Every client message, by connection.
    private(set) var received: [Int: [PWClientMessage]] = [:]
    private var nonces: [Int: (client: Data, host: Data)] = [:]

    var publicKey: Data { (try? P256.Signing.PrivateKey(rawRepresentation: hostKey).publicKey.x963Representation) ?? Data() }

    func set(faults: [Fault]) { self.faults = faults }
    func set(deviceKey: Data) { self.deviceKey = deviceKey }

    func accept() -> Int {
        dials += 1
        return dials
    }

    func fault(_ dial: Int) -> Fault { faults[min(dial - 1, faults.count - 1)] }

    var hellos: [PWHello] { received.keys.sorted().flatMap { received[$0] ?? [] }.compactMap { if case .hello(let h)? = $0.body { h } else { nil } } }
    var proofs: [PWKeyProof] { received.keys.sorted().flatMap { received[$0] ?? [] }.compactMap { if case .keyProof(let p)? = $0.body { p } else { nil } } }
    func messages(_ dial: Int) -> [PWClientMessage] { received[dial] ?? [] }
    func nonces(_ dial: Int) -> (client: Data, host: Data)? { nonces[dial] }

    /// The frames to send back, and whether to close after them.
    func answer(_ dial: Int, _ message: PWClientMessage) throws -> ([PWHostMessage], Bool) {
        received[dial, default: []].append(message)
        let fault = faults[min(dial - 1, faults.count - 1)]
        var reply = PWHostMessage()
        switch message.body {
        case .hello(let hello):
            switch fault {
            case .welcomeFirst:
                reply.welcome.protocol = 2
                reply.welcome.hostID = hostID
                return ([reply], false)
            case .goodbyeFirst:
                reply.goodbye.error.code = .badFrame
                return ([reply], true)
            case .updateRequired(let min, let max):
                reply.reject.code = .updateRequired
                reply.reject.protocolMin = min
                reply.reject.protocolMax = max
                return ([reply], true)
            case .rejectFirst(let code):
                reply.reject.code = code
                return ([reply], true)
            case .otherFirstFrame:
                reply.pong.nonce = 1
                return ([reply], false)
            case .badAddresses(let addresses):
                let signer = try P256.Signing.PrivateKey(rawRepresentation: hostKey)
                let hostNonce = Data(repeating: 9, count: Limits.authNonceBytes)
                nonces[dial] = (hello.clientNonce, hostNonce)
                reply.keyChallenge.hostID = hostID
                reply.keyChallenge.hostKey = signer.publicKey.x963Representation
                reply.keyChallenge.hostNonce = hostNonce
                reply.keyChallenge.addresses = addresses
                reply.keyChallenge.signature = try signer.signature(for: Data(hostID.utf8) + hello.clientNonce + hostNonce).rawRepresentation
                return ([reply], false)
            default:
                break
            }
            let signer = try P256.Signing.PrivateKey(rawRepresentation: fault == .otherHostKey ? otherKey : hostKey)
            let hostNonce = Data((0..<(fault == .shortNonce ? 16 : Limits.authNonceBytes)).map { _ in UInt8.random(in: 0...255) })
            nonces[dial] = (hello.clientNonce, hostNonce)
            let challengeID = fault == .otherHostID ? otherHostID : hostID
            let addresses = fault == .addressNotListed ? [Data([100, 64, 0, 1])] : [Data([100, 64, 0, 1]), Data([127, 0, 0, 1])]
            let input = try KeyProofs.hostProofInput(hostID: challengeID, clientNonce: hello.clientNonce, hostNonce: hostNonce, addresses: addresses)
            var signature = try signer.signature(for: input).rawRepresentation
            if fault == .badSignature { signature[signature.startIndex + 10] ^= 1 }
            reply.keyChallenge.hostID = challengeID
            reply.keyChallenge.hostKey = signer.publicKey.x963Representation
            reply.keyChallenge.hostNonce = hostNonce
            reply.keyChallenge.addresses = addresses
            reply.keyChallenge.signature = signature
            return ([reply], false)
        case .keyProof(let proof):
            guard let pair = nonces[dial] else { return ([], true) }
            let (client, host) = pair
            switch fault {
            case .signedReject(let code), .unsignedReject(let code):
                reply.reject.code = code
                reply.reject.message = "a text that the phone never shows"
                if case .signedReject = fault {
                    let input = KeyProofs.rejectInput(hostID: hostID, clientNonce: client, hostNonce: host, code: code)
                    reply.reject.signature = try P256.Signing.PrivateKey(rawRepresentation: hostKey).signature(for: input).rawRepresentation
                }
                return ([reply], true)
            case .welcomeOfOtherHost:
                reply.welcome.protocol = 2
                reply.welcome.hostID = otherHostID
                return ([reply], false)
            case .signedRejectOtherNonce(let code), .replayedReject(let code):
                var signedClient = Data(repeating: 3, count: Limits.authNonceBytes)
                var signedHost = host
                if case .replayedReject = fault, let before = nonces[dial - 1] { (signedClient, signedHost) = before }
                let input = KeyProofs.rejectInput(hostID: hostID, clientNonce: signedClient, hostNonce: signedHost, code: code)
                reply.reject.code = code
                reply.reject.signature = try P256.Signing.PrivateKey(rawRepresentation: hostKey).signature(for: input).rawRepresentation
                return ([reply], true)
            case .pongAfterProof:
                reply.pong.nonce = 1
                return ([reply], false)
            case .goodbyeAfterProof:
                reply.goodbye.error.code = .shuttingDown
                return ([reply], true)
            case .silentAfterProof:
                return ([], false)
            case .welcomeVersion1:
                reply.welcome.protocol = 1
                reply.welcome.hostID = hostID
                return ([reply], false)
            default:
                let input = KeyProofs.deviceProofInput(hostID: hostID, hostKey: publicKey, deviceID: proof.deviceID, clientNonce: client, hostNonce: host)
                guard KeyProofs.verify(proof.signature, of: input, publicKey: deviceKey) else {
                    reply.reject.code = .unknownDevice
                    return ([reply], true)
                }
                reply.welcome.protocol = 2
                reply.welcome.hostID = hostID
                reply.welcome.hostName = "home-mac"
                return ([reply], false)
            }
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            return ([reply], false)
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
            return ([reply], false)
        default:
            return ([], false)
        }
    }
}

private struct KeyedTransport: Transport {
    let host: KeyedHost
    let dial: Int
    let wire = Wire()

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

private struct KeyedDialer: TransportDialer {
    let host: KeyedHost
    var url: URL? = loopbackURL
    var endpoint: URL? { url }
    func dial() async throws -> any Transport {
        let dial = await host.accept()
        if await host.fault(dial) == .http403 { throw TransportError.httpStatus(403) }
        return KeyedTransport(host: host, dial: dial)
    }
}

/// The answer of the tailnet check, changed by the test.
private final class TailnetFlag: Sendable {
    private let value: OSAllocatedUnfairLock<Bool>
    init(_ on: Bool) { value = OSAllocatedUnfairLock(initialState: on) }
    func set(_ on: Bool) { value.withLock { $0 = on } }
    var on: Bool { value.withLock { $0 } }
}

/// Keys whose `sign` fails as a locked Keychain does.
private struct LockedKeys: DeviceKeys {
    struct Locked: Error {}
    func makeKey(account: String) throws -> Data { throw Locked() }
    func publicKey(account: String) throws -> Data? { throw Locked() }
    func sign(_ message: Data, account: String) throws -> Data { throw Locked() }
    func promoteKey(from: String, to: String, expecting: Data) throws { throw Locked() }
    func removeKey(account: String) throws { throw Locked() }
}

private actor States {
    private(set) var all: [ConnectionState] = []
    func add(_ state: ConnectionState) { all.append(state) }
}

private struct Device {
    let host = KeyedHost()
    let keys = MemoryDeviceKeys()
    let account = PitwallID.make()
    let deviceID = PitwallID.make()
}

/// A paired device with its key, and a keyed connection to the scripted host.
private func connect(
    _ device: Device, keys: (any DeviceKeys)? = nil, faults: [Fault] = [.none], endpoint: URL? = loopbackURL,
    hasTailnet: @escaping @Sendable () -> Bool = { true }
) async throws -> (Connection, States, Task<Void, Never>) {
    await device.host.set(deviceKey: try device.keys.makeKey(account: device.account))
    await device.host.set(faults: faults)
    let credentials = KeyedCredentials(
        deviceID: device.deviceID, build: "b", hostRecordID: device.account, account: device.account, hostID: hostID,
        hostKey: await device.host.publicKey, keys: keys ?? device.keys, hasTailnet: hasTailnet)
    let connection = Connection(dialer: KeyedDialer(host: device.host, url: endpoint), keyed: credentials, timing: fast)
    let states = States()
    let pump = Task {
        for await event in connection.events { if case .state(let state) = event { await states.add(state) } }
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

/// The connection of number `dial` sent only its `hello`: nothing after a check that failed.
private func onlyHello(_ host: KeyedHost, _ dial: Int) async -> Bool {
    let messages = await host.messages(dial)
    guard messages.count == 1, case .hello = messages[0].body else { return false }
    return true
}

// MARK: - The tests

@Test func a704_keyedHandshake() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    #expect(await states.all == [.connecting, .handshaking, .ready])
    let hello = try #require(await device.host.hellos.first)
    #expect(hello.protocol == Limits.protocolVersion)
    #expect(hello.protocolMin == 2, "a keyed hello says protocol_min 2")
    #expect(hello.clientNonce.count == Limits.authNonceBytes)
    #expect(hello.deviceID.isEmpty && hello.token.isEmpty && hello.resume.isEmpty)
    #expect(hello.build == "b")
    let proof = try #require(await device.host.proofs.first)
    #expect(proof.deviceID == device.deviceID)
    #expect(proof.resume.isEmpty, "PitwallKit subscribes after welcome")
    #expect(await connection.connectionVersion == 2)
    #expect(await connection.hostRow == nil)
    await connection.stop()
    pump.cancel()
}

@Test func a704_aFreshNonceForEachConnection() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.goodbyeFirst, .none])
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    let nonces = await device.host.hellos.map(\.clientNonce)
    #expect(nonces.count == 2)
    #expect(Set(nonces).count == 2, "a nonce is made for one use")
    await connection.stop()
    pump.cancel()
}

@Test func a704_proofHoldsHostKey() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device)
    await connection.start()
    await eventually("ready") { await states.all.last == .ready }
    let proof = try #require(await device.host.proofs.first)
    let (client, host) = try #require(await device.host.nonces(1))
    let deviceKey = try #require(try device.keys.publicKey(account: device.account))
    let pinned = await device.host.publicKey
    let input = KeyProofs.deviceProofInput(hostID: hostID, hostKey: pinned, deviceID: device.deviceID, clientNonce: client, hostNonce: host)
    #expect(proof.signature.count == Limits.p256SignatureBytes)
    #expect(KeyProofs.verify(proof.signature, of: input, publicKey: deviceKey))
    let otherKey = P256.Signing.PrivateKey().publicKey.x963Representation
    let forOther = KeyProofs.deviceProofInput(hostID: hostID, hostKey: otherKey, deviceID: device.deviceID, clientNonce: client, hostNonce: host)
    #expect(!KeyProofs.verify(proof.signature, of: forOther, publicKey: deviceKey), "the proof holds the key that the device checked")
    await connection.stop()
    pump.cancel()
}

@Test func a704_otherHostKeyIsUnverified() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.otherHostKey])
    await connection.start()
    await eventually("unverified") { await states.all.contains(.unverified) }
    #expect(await connection.hostRow == .unverified)
    #expect(await onlyHello(device.host, 1), "the device sends nothing after a check that failed")
    #expect(await !states.all.contains(.ready))
    await connection.stop()
    pump.cancel()
}

@Test func a704_addressNotListedIsUnverified() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.addressNotListed])
    await connection.start()
    await eventually("unverified") { await states.all.contains(.unverified) }
    #expect(await connection.hostRow == .unverified)
    #expect(await onlyHello(device.host, 1))
    await connection.stop()
    pump.cancel()
}

@Test func a704_everyCheckOfTheChallenge() async throws {
    for fault in [Fault.otherHostID, .shortNonce, .badSignature, .welcomeFirst, .welcomeOfOtherHost] {
        let device = Device()
        let (connection, states, pump) = try await connect(device, faults: [fault])
        await connection.start()
        await eventually("unverified for \(fault)") { await states.all.contains(.unverified) }
        #expect(await connection.hostRow == .unverified, "\(fault)")
        #expect(await !states.all.contains(.ready), "\(fault)")
        if fault != .welcomeOfOtherHost { #expect(await onlyHello(device.host, 1), "\(fault)") }
        await connection.stop()
        pump.cancel()
    }
}

@Test func a704_unverifiedKeepsDialing() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.otherHostKey, .addressNotListed, .none])
    await connection.start()
    await eventually("ready after two handshakes that failed") { await states.all.last == .ready }
    #expect(await device.host.dials == 3, "it dials again with the waits, and connects only when every check passes")
    #expect(await states.all.filter { $0 == .unverified }.count == 2)
    #expect(await connection.hostRow == nil)
    await connection.stop()
    pump.cancel()
}

@Test func a704_unsignedRejectRetries() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.unsignedReject(.unknownDevice), .unsignedReject(.revoked), .none])
    await connection.start()
    await eventually("ready after two unsigned rejects") { await states.all.last == .ready }
    #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } }, "an unsigned reject is a failure of the transport")
    #expect(await device.host.dials == 3)
    await connection.stop()
    pump.cancel()
}

@Test func a704_signedRejectCounts() async throws {
    let cases: [(PWRejectCode, HostRow)] = [(.unknownDevice, .unknownDevice), (.revoked, .revoked), (.UNRECOGNIZED(99), .refusedUnknownCode)]
    for (code, row) in cases {
        let device = Device()
        let (connection, states, pump) = try await connect(device, faults: [.signedReject(code)])
        await connection.start()
        await eventually("rejected with \(code)") { await states.all.last == .rejected(code) }
        #expect(await connection.hostRow == row)
        #expect(await connection.lastReject?.code == code)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await device.host.dials == 1, "no retry until the owner acts")
        await connection.stop()
        pump.cancel()
    }
}

@Test func a704_updateRequiredBeforeTheChallenge() async throws {
    // (1, 1): the host's protocol_max 1 is below the protocol_min 2 of a keyed hello.
    let cases: [(Fault, HostRow)] = [
        (.updateRequired(min: 0, max: 0), .updateHost), (.updateRequired(min: 1, max: 1), .updateHost), (.updateRequired(min: 3, max: 4), .updateThisApp),
    ]
    for (fault, row) in cases {
        let device = Device()
        let (connection, states, pump) = try await connect(device, faults: [fault])
        await connection.start()
        await eventually("rejected for \(fault)") { await states.all.last == .rejected(.updateRequired) }
        #expect(await connection.hostRow == row, "\(fault)")
        #expect(await connection.lastReject?.code == .updateRequired)
        await connection.stop()
        pump.cancel()
    }
}

@Test func a704_aGoodbyeIsRetried() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.goodbyeFirst])
    await connection.start()
    await eventually("a retry") { await device.host.dials >= 3 }
    #expect(await connection.hostRow == .unreachable)
    #expect(await !states.all.contains(.unverified))
    await connection.stop()
    pump.cancel()
}

@Test func a704_noKeyIsKeyMissing() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device)
    try device.keys.removeKey(account: device.account)
    await connection.start()
    await eventually("keyMissing") { await states.all.last == .keyMissing }
    #expect(await connection.hostRow == .keyMissing)
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await device.host.dials == 1, "no retry until the owner acts")
    #expect(await device.host.proofs.isEmpty)
    await connection.stop()
    pump.cancel()
}

@Test func a704_aFailureOfTheKeysIsSecureStorage() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, keys: LockedKeys())
    await connection.start()
    await eventually("row 13") { await connection.hostRow == .secureStorage }
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await device.host.dials == 1, "retried when the owner presses Try again")
    #expect(await states.all.last == .disconnected)
    #expect(await !states.all.contains(.keyMissing))
    await connection.stop()
    pump.cancel()
}

@Test func a704_beforeDialNeedsTailnet() throws {
    let tailnet = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let tailnet6 = try #require(URL(string: "ws://[fd7a:115c:a1e0::1]:7433/v1/socket"))
    for url in [tailnet, tailnet6] {
        #expect(throws: KeyedHandshakeFailure.self) { try KeyedHandshake.beforeDial(url, hasTailnet: { false }) }
        do {
            try KeyedHandshake.beforeDial(url, hasTailnet: { false })
        } catch let failure as KeyedHandshakeFailure {
            #expect(failure.row == .noTailnet)
        } catch {
            Issue.record("another error: \(error)")
        }
        try KeyedHandshake.beforeDial(url, hasTailnet: { true })
    }
    // A keyed device dials only the tailnet or the loopback.
    let lan = try #require(URL(string: "ws://192.168.1.2:7433/v1/socket"))
    #expect(throws: KeyedHandshakeFailure.self) { try KeyedHandshake.beforeDial(lan, hasTailnet: { true }) }
}

@Test func a704_loopbackSkipsTailnetCheck() throws {
    for text in ["ws://127.0.0.1:7433/v1/socket", "ws://[::1]:7433/v1/socket", "ws://127.0.0.1:49000/v1/socket"] {
        let url = try #require(URL(string: text))
        try KeyedHandshake.beforeDial(url) {
            Issue.record("no tailnet check for \(text)")
            return false
        }
    }
}

// MARK: - The rules of 3.2 that a wrong card could pass by another way

/// Row 2 through `Connection`: no tailnet address on the phone stops the
/// connection with no dial, until the owner's "Try again" (`start()`).
@Test func a704_noTailnetStopsUntilTryAgain() async throws {
    let device = Device()
    let flag = TailnetFlag(false)
    let (connection, states, pump) = try await connect(device, endpoint: tailnetURL, hasTailnet: { flag.on })
    await connection.start()
    await eventually("row 2") { await connection.hostRow == .noTailnet }
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await device.host.dials == 0, "no dial with no tailnet")
    #expect(await states.all.last == .disconnected)
    #expect(await connection.hostRow == .noTailnet)
    flag.set(true)
    await connection.start()
    await eventually("ready after Try again") { await states.all.last == .ready }
    #expect(await device.host.dials == 1)
    await connection.stop()
    pump.cancel()
}

/// A signed reject counts only for this `client_nonce` and `host_nonce`: one
/// signed over another nonce, or the signed reject of the dial before, is a
/// failure of the transport, retried.
@Test func a704_replayedSignedRejectRetries() async throws {
    let device = Device()
    let faults: [Fault] = [.unsignedReject(.unknownDevice), .replayedReject(.revoked), .signedRejectOtherNonce(.unknownDevice), .none]
    let (connection, states, pump) = try await connect(device, faults: faults)
    await connection.start()
    await eventually("ready after rejects that do not verify") { await states.all.last == .ready }
    #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } })
    #expect(await device.host.dials == 4)
    await connection.stop()
    pump.cancel()
}

/// `addresses` must hold 1 to `PAIR_ADDRESSES_MAX` entries of 4 or 16 bytes,
/// even when the dialed address is among them.
@Test func a704_badAddressListIsUnverified() async throws {
    let loopback = Data([127, 0, 0, 1])
    let lists: [[Data]] = [
        [],
        Array(repeating: Data([100, 64, 0, 1]), count: Limits.pairAddressesMax) + [loopback],
        [loopback, Data([100, 64, 0, 1, 0])],
    ]
    for list in lists {
        let device = Device()
        let (connection, states, pump) = try await connect(device, faults: [.badAddresses(list)])
        await connection.start()
        await eventually("unverified for \(list.count) addresses") { await states.all.contains(.unverified) }
        #expect(await connection.hostRow == .unverified)
        #expect(await onlyHello(device.host, 1))
        await connection.stop()
        pump.cancel()
    }
}

/// A first answer that is not `key_challenge`, `reject` or `goodbye` is
/// handled as a `welcome` first answer.
@Test func a704_otherFirstFrameIsUnverified() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.otherFirstFrame])
    await connection.start()
    await eventually("unverified") { await states.all.contains(.unverified) }
    #expect(await connection.hostRow == .unverified)
    #expect(await onlyHello(device.host, 1))
    await connection.stop()
    pump.cancel()
}

/// After `key_proof`, another frame or a `goodbye` is a failure of the
/// transport: retried, never `unverified`, never `rejected`.
@Test func a704_otherFrameAfterProofRetries() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.pongAfterProof, .goodbyeAfterProof, .none])
    await connection.start()
    await eventually("ready on the third dial") { await states.all.last == .ready }
    #expect(await device.host.dials == 3)
    #expect(await !states.all.contains(.unverified))
    #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } })
    await connection.stop()
    pump.cancel()
}

/// A first `reject` other than `UPDATE_REQUIRED` is a failure of the
/// transport: retried, and it is not `lastReject`.
@Test func a704_firstRejectOtherThanUpdateRetries() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.rejectFirst(.unknownDevice)])
    await connection.start()
    await eventually("a retry") { await device.host.dials >= 3 }
    #expect(await connection.lastReject == nil)
    #expect(await connection.hostRow == .unreachable)
    #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } })
    #expect(await !states.all.contains(.unverified))
    await connection.stop()
    pump.cancel()
}

/// No `welcome` within `HANDSHAKE_TIMEOUT` of the `hello` (2 s in `fast`):
/// a failure of the transport, retried.
@Test func a704_noWelcomeInTimeRetries() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.silentAfterProof])
    let started = Date()
    await connection.start()
    await eventually("a second dial", seconds: 15) { await device.host.dials >= 2 }
    #expect(Date().timeIntervalSince(started) >= fast.handshakeTimeout * 0.9, "the try ends at the timeout, not before")
    #expect(await connection.hostRow == .unreachable)
    #expect(await !states.all.contains(.unverified))
    await connection.stop()
    pump.cancel()
}

/// A keyed `welcome` of protocol 1 is outside the range 2 to 2 of a keyed
/// `hello`: a bad handshake, retried (2.2 client rule 1).
@Test func a704_welcomeOfVersion1Retries() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.welcomeVersion1, .none])
    await connection.start()
    await eventually("ready on the second dial") { await states.all.last == .ready }
    #expect(await device.host.dials == 2)
    #expect(await states.all.filter { $0 == .ready }.count == 1, "the welcome of version 1 never made the connection ready")
    #expect(await connection.connectionVersion == 2)
    await connection.stop()
    pump.cancel()
}

/// Row 3 for a paired host: HTTP 403 at the upgrade shows the row while the
/// connection keeps dialing with the waits; never `rejected`.
@Test func a704_forbiddenKeepsDialing() async throws {
    let device = Device()
    let (connection, states, pump) = try await connect(device, faults: [.http403])
    await connection.start()
    await eventually("two refused dials") { await device.host.dials >= 2 }
    #expect(await connection.hostRow == .forbidden)
    await device.host.set(faults: [.none])
    await eventually("ready once the host lets it in") { await states.all.last == .ready }
    #expect(await connection.hostRow == nil)
    #expect(await !states.all.contains { if case .rejected = $0 { true } else { false } })
    await connection.stop()
    pump.cancel()
}
