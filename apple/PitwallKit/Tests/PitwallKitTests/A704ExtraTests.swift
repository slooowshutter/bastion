import CryptoKit
import Foundation
import Testing
import os

@testable import PitwallKit

// Card A704, unit tests of what the acceptance tests do not reach:
// `KeyedHandshake.run` straight on a scripted transport, each branch that
// refuses, and each limit at its limit and one past it.

private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"

/// The seam of `KeyedHandshake.dialsLoopback`: the tests run on a Mac and
/// dial their scripted host on 127.0.0.1. Only this bundle defines the class.
@objc(PitwallKitTestsLoopbackSeam) final class A704LoopbackSeam: NSObject {}

private let endpoint = URL(string: "ws://127.0.0.1:7433/v1/socket")

/// The frames that the host gives back to each client message, and every
/// client message it got.
private actor Script {
    var received: [PWClientMessage] = []
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var closed = false
    let answer: @Sendable (PWClientMessage) throws -> [Data?]

    init(_ answer: @escaping @Sendable (PWClientMessage) throws -> [Data?]) { self.answer = answer }

    func take(_ message: PWClientMessage) throws {
        received.append(message)
        for frame in try answer(message) { push(frame) }
    }

    func push(_ frame: Data?) {
        guard !closed else { return }
        if frame == nil { closed = true }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        if closed { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    var isClosed: Bool { closed }
}

private struct ScriptedTransport: Transport {
    let script: Script
    var sendError: TransportError?
    /// The wait before each frame reaches the client.
    var receiveDelay: Duration = .zero
    /// Counts the closes, for a transport whose close does not end a wait.
    var closes: Counter?

    func send(_ frame: Data) async throws {
        if let sendError { throw sendError }
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
        try await script.take(message)
    }

    func receive() async throws -> Data? {
        if receiveDelay > .zero { try? await Task.sleep(for: receiveDelay) }
        return await script.next()
    }

    func close() async {
        if let closes { closes.add() } else { await script.push(nil) }
    }
}

private final class Counter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func add() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}

/// Memory keys that count each `sign`.
private struct CountingKeys: DeviceKeys {
    let base = MemoryDeviceKeys()
    let signs = Counter()
    func makeKey(account: String) throws -> Data { try base.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try base.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data {
        signs.add()
        return try base.sign(message, account: account)
    }
    func promoteKey(from: String, to: String, expecting: Data) throws { try base.promoteKey(from: from, to: to, expecting: expecting) }
    func removeKey(account: String) throws { try base.removeKey(account: account) }
}

/// A host with its key: builds the frames of 3.2 with the builders of A720.
private struct Host: Sendable {
    let key = P256.Signing.PrivateKey()
    var publicKey: Data { key.publicKey.x963Representation }

    func challenge(
        for hello: PWHello, hostNonce: Data = Data(repeating: 7, count: Limits.authNonceBytes),
        addresses: [Data] = [Data([127, 0, 0, 1])]
    ) throws -> Data {
        var reply = PWHostMessage()
        reply.keyChallenge.hostID = hostID
        reply.keyChallenge.hostKey = publicKey
        reply.keyChallenge.hostNonce = hostNonce
        reply.keyChallenge.addresses = addresses
        // A list that 3.3 cannot build gets a signature over the dialed address only: it must fail all the same.
        let built = try? KeyProofs.hostProofInput(hostID: hostID, clientNonce: hello.clientNonce, hostNonce: hostNonce, addresses: addresses)
        let input = try built ?? KeyProofs.hostProofInput(hostID: hostID, clientNonce: hello.clientNonce, hostNonce: hostNonce, addresses: [Data([127, 0, 0, 1])])
        reply.keyChallenge.signature = try key.signature(for: input).rawRepresentation
        return try FrameCodec.encode(reply)
    }

    func signedReject(_ code: PWRejectCode, clientNonce: Data, hostNonce: Data = Data(repeating: 7, count: Limits.authNonceBytes)) throws -> Data {
        var reply = PWHostMessage()
        reply.reject.code = code
        reply.reject.signature = try key.signature(for: KeyProofs.rejectInput(hostID: hostID, clientNonce: clientNonce, hostNonce: hostNonce, code: code))
            .rawRepresentation
        return try FrameCodec.encode(reply)
    }
}

private func welcome(_ id: String = hostID, version: UInt32 = 2) throws -> Data {
    var reply = PWHostMessage()
    reply.welcome.protocol = version
    reply.welcome.hostID = id
    return try FrameCodec.encode(reply)
}

private func credentials(_ host: Host, keys: any DeviceKeys, account: String, deviceID: String = PitwallID.make(), hostIDText: String = hostID)
    -> KeyedCredentials
{
    KeyedCredentials(
        deviceID: deviceID, build: "b", hostRecordID: account, account: account, hostID: hostIDText, hostKey: host.publicKey, keys: keys,
        hasTailnet: { true })
}

/// Runs the handshake and gives the failure, or `nil` for a `welcome`.
private func run(
    _ host: Host, url: URL? = endpoint, timeout: TimeInterval = 2, sendError: TransportError? = nil, deviceID: String = PitwallID.make(),
    hostIDText: String = hostID, keys: MemoryDeviceKeys = MemoryDeviceKeys(), account: String = PitwallID.make(), receiveDelay: Duration = .zero,
    onHello: @escaping @Sendable (PWHello) throws -> [Data?],
    onProof: @escaping @Sendable (PWHello, PWKeyProof) throws -> [Data?] = { _, _ in [try welcome()] }
) async throws -> (KeyedHandshakeFailure?, Script) {
    if try keys.publicKey(account: account) == nil { _ = try keys.makeKey(account: account) }
    let hellos = HelloBox()
    let script = Script { message in
        switch message.body {
        case .hello(let hello):
            hellos.set(hello)
            return try onHello(hello)
        case .keyProof(let proof):
            return try onProof(hellos.value, proof)
        default:
            return []
        }
    }
    let transport = ScriptedTransport(script: script, sendError: sendError, receiveDelay: receiveDelay)
    let target = try #require(url)
    do {
        _ = try await KeyedHandshake.run(
            on: transport, credentials: credentials(host, keys: keys, account: account, deviceID: deviceID, hostIDText: hostIDText), endpoint: target,
            sessionID: "s", timeout: timeout)
        return (nil, script)
    } catch let failure as KeyedHandshakeFailure {
        return (failure, script)
    }
}

/// The `hello` that the script got, for the answer to `key_proof`.
private final class HelloBox: Sendable {
    private let box = OSAllocatedUnfairLock(initialState: PWHello())
    func set(_ hello: PWHello) { box.withLock { $0 = hello } }
    var value: PWHello { box.withLock { $0 } }
}

// MARK: - beforeDial

@Test func a704_extraBeforeDialRefusesNamesAndOtherAddresses() throws {
    for text in ["ws://localhost:7433/v1/socket", "ws://example.com:7433/v1/socket", "ws://10.0.0.1:7433/v1/socket", "ws://[fe80::1]:7433/v1/socket"] {
        let url = try #require(URL(string: text))
        do {
            try KeyedHandshake.beforeDial(url, hasTailnet: { true })
            Issue.record("dialed \(text)")
        } catch let failure as KeyedHandshakeFailure {
            #expect(failure.row == .unreachable, "\(text)")
            #expect(failure.reject == nil)
        }
    }
}

@Test func a704_extraBeforeDialTailnetEdges() throws {
    // 100.64.0.0/10 at its two ends, and one past each.
    for (text, tailnet) in [("100.64.0.0", true), ("100.127.255.255", true), ("100.63.255.255", false), ("100.128.0.0", false)] {
        let url = try #require(URL(string: "ws://\(text):7433/v1/socket"))
        var asked = false
        do {
            try KeyedHandshake.beforeDial(url) {
                asked = true
                return false
            }
            Issue.record("no failure for \(text)")
        } catch let failure as KeyedHandshakeFailure {
            #expect(failure.row == (tailnet ? .noTailnet : .unreachable), "\(text)")
        }
        #expect(asked == tailnet, "the tailnet check runs only for a tailnet host: \(text)")
    }
}

// MARK: - The hello

@Test func a704_extraHelloAndLowerCaseIDs() async throws {
    let host = Host()
    let upperDevice = PitwallID.make().uppercased()
    let (failure, script) = try await run(host, deviceID: upperDevice, hostIDText: hostID.uppercased(), onHello: { [try host.challenge(for: $0)] })
    #expect(failure == nil)
    let messages = await script.received
    #expect(messages.count == 2)
    guard case .hello(let hello)? = messages.first?.body, case .keyProof(let proof)? = messages.last?.body else {
        Issue.record("not hello then key_proof")
        return
    }
    #expect(hello.protocol == Limits.protocolVersion && hello.protocolMin == KeyedHandshake.protocolMin)
    #expect(hello.sessionID == "s" && hello.clientNonce.count == Limits.authNonceBytes)
    #expect(proof.deviceID == upperDevice.lowercased(), "an ID that goes into a signed input is lower case")
}

// MARK: - The checks of the challenge, at their limits

@Test func a704_extraHostNonceLength() async throws {
    let host = Host()
    for (count, passes) in [(Limits.authNonceBytes, true), (Limits.authNonceBytes + 1, false), (Limits.authNonceBytes - 1, false), (0, false)] {
        let nonce = Data(repeating: 7, count: count)
        let (failure, script) = try await run(
            host, onHello: { [try host.challenge(for: $0, hostNonce: nonce)] },
            onProof: { _, _ in [try welcome()] })
        #expect((failure == nil) == passes, "nonce of \(count) bytes")
        if !passes {
            #expect(failure?.row == .unverified)
            #expect(await script.received.count == 1, "nothing after the hello")
            #expect(await script.isClosed, "closed at once")
        }
    }
}

@Test func a704_extraAddressListLimits() async throws {
    let host = Host()
    let loopback = Data([127, 0, 0, 1])
    let filler = Data([100, 64, 0, 1])
    let v6 = Data(repeating: 0xfd, count: 16)
    let cases: [([Data], Bool)] = [
        ([loopback], true),
        (Array(repeating: filler, count: Limits.pairAddressesMax - 1) + [loopback], true),
        (Array(repeating: filler, count: Limits.pairAddressesMax) + [loopback], false),
        ([v6, loopback], true),
        ([Data(repeating: 1, count: 15), loopback], false),
        ([Data(repeating: 1, count: 17), loopback], false),
        ([filler], false),
    ]
    for (list, passes) in cases {
        let (failure, script) = try await run(host, onHello: { [try host.challenge(for: $0, addresses: list)] })
        #expect((failure == nil) == passes, "\(list.map(\.count))")
        if !passes {
            #expect(failure?.row == .unverified)
            #expect(await script.received.count == 1)
        }
    }
}

@Test func a704_extraOutputOrGarbageFirstIsUnverified() async throws {
    let host = Host()
    let output = try FrameCodec.encodeTerminal(TerminalHeader(flags: 0, stream: 1, epoch: 1, offset: 0), payload: Data([1]))
    for frame in [output, Data([0xff, 0, 1])] {
        let (failure, script) = try await run(host, onHello: { _ in [frame] })
        #expect(failure?.row == .unverified)
        #expect(await script.received.count == 1)
    }
}

@Test func a704_extraEndOfTransport() async throws {
    let host = Host()
    let (first, _) = try await run(host, onHello: { _ in [nil] })
    #expect(first?.row == .unreachable)
    let (afterProof, _) = try await run(host, onHello: { [try host.challenge(for: $0)] }, onProof: { _, _ in [nil] })
    #expect(afterProof?.row == .unreachable)
}

// MARK: - After the proof

@Test func a704_extraSignedRejectOfAKnownOtherCodeIsRow15() async throws {
    let host = Host()
    let (failure, _) = try await run(
        host, onHello: { [try host.challenge(for: $0)] },
        onProof: { hello, _ in [try host.signedReject(.updateRequired, clientNonce: hello.clientNonce), nil] })
    #expect(failure?.row == .refusedUnknownCode)
    #expect(failure?.reject?.code == .updateRequired)
}

@Test func a704_extraRejectSignedByAnotherKeyRetries() async throws {
    let host = Host()
    let stranger = Host()
    let (failure, _) = try await run(
        host, onHello: { [try host.challenge(for: $0)] },
        onProof: { hello, _ in [try stranger.signedReject(.revoked, clientNonce: hello.clientNonce), nil] })
    #expect(failure?.row == .unreachable)
    #expect(failure?.reject == nil)
}

@Test func a704_extraRejectForAnotherCodeThanSignedRetries() async throws {
    let host = Host()
    let (failure, _) = try await run(
        host, onHello: { [try host.challenge(for: $0)] },
        onProof: { hello, _ in
            // Signed for UNKNOWN_DEVICE, sent as REVOKED.
            var reply = PWHostMessage()
            reply.reject.code = .revoked
            reply.reject.signature = try host.key.signature(
                for: KeyProofs.rejectInput(
                    hostID: hostID, clientNonce: hello.clientNonce, hostNonce: Data(repeating: 7, count: Limits.authNonceBytes), code: .unknownDevice)
            ).rawRepresentation
            return [try FrameCodec.encode(reply), nil]
        })
    #expect(failure?.row == .unreachable)
}

// MARK: - The transport and the time

@Test func a704_extraSendErrorPassesThrough() async throws {
    let host = Host()
    do {
        _ = try await run(host, sendError: .httpStatus(403), onHello: { _ in [] })
        Issue.record("no error")
    } catch let error as TransportError {
        #expect(error == .httpStatus(403))
    }
}

@Test func a704_extraTimeoutCoversTheWholeExchange() async throws {
    let host = Host()
    let started = Date()
    // The challenge comes, then nothing: the time of the hello counts, not of the proof.
    let (failure, script) = try await run(host, timeout: 0.3, onHello: { [try host.challenge(for: $0)] }, onProof: { _, _ in [] })
    #expect(failure?.row == .unreachable)
    #expect(Date().timeIntervalSince(started) >= 0.25)
    #expect(await script.isClosed, "a timeout closes the transport")
}

@Test func a704_extraNoSecretInACause() async throws {
    let host = Host()
    let hellos = HelloBox()
    let (failure, _) = try await run(
        host,
        onHello: {
            hellos.set($0)
            return [try host.challenge(for: $0, hostNonce: Data(repeating: 0xab, count: Limits.authNonceBytes + 1))]
        })
    let cause = try #require(failure?.cause)
    for secret in [hellos.value.clientNonce, Data(repeating: 0xab, count: 4), host.publicKey] {
        #expect(!cause.contains(KeyProofs.hex(secret)))
    }
}

// MARK: - Second round: the loopback, the version, the faults that no test caught

private func frame(_ build: (inout PWHostMessage) -> Void) throws -> Data {
    var reply = PWHostMessage()
    build(&reply)
    return try FrameCodec.encode(reply)
}

@Test func a704_extraLoopbackOnlyInTheSimulatorOrThroughTheSeam() throws {
    #expect(KeyedHandshake.dialsLoopback, "the test bundle defines the seam")
    for text in ["ws://127.0.0.1:7433/v1/socket", "ws://[::1]:7433/v1/socket", "ws://127.255.255.254:7433/v1/socket"] {
        let url = try #require(URL(string: text))
        try KeyedHandshake.beforeDial(url, hasTailnet: { false }, dialsLoopback: true)
        do {
            try KeyedHandshake.beforeDial(
                url,
                hasTailnet: {
                    Issue.record("no tailnet check for a loopback host")
                    return true
                }, dialsLoopback: false)
            Issue.record("a build for a device dialed \(text)")
        } catch let failure as KeyedHandshakeFailure {
            #expect(failure.row == .unreachable, "\(text)")
            #expect(failure.reject == nil)
        }
    }
    // The tailnet rule does not depend on the seam.
    let tailnet = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    try KeyedHandshake.beforeDial(tailnet, hasTailnet: { true }, dialsLoopback: false)
}

@Test func a704_extraWelcomeVersionOutsideTheRange() async throws {
    let host = Host()
    for (version, passes) in [(KeyedHandshake.protocolMin, true), (KeyedHandshake.protocolMin - 1, false), (0, false), (Limits.protocolVersion + 1, false)] {
        let (failure, _) = try await run(host, onHello: { [try host.challenge(for: $0)] }, onProof: { _, _ in [try welcome(version: version)] })
        #expect((failure == nil) == passes, "welcome of protocol \(version)")
        if !passes {
            #expect(failure?.row == .unreachable, "a bad handshake is retried as the connection does")
            #expect(failure?.reject == nil)
        }
    }
}

@Test func a704_extraGarbageAfterProofIsUnreachable() async throws {
    let host = Host()
    let output = try FrameCodec.encodeTerminal(TerminalHeader(flags: 0, stream: 1, epoch: 1, offset: 0), payload: Data([1]))
    for answer in [Data([0xff, 0, 1]), output] {
        let (failure, _) = try await run(host, onHello: { [try host.challenge(for: $0)] }, onProof: { _, _ in [answer] })
        #expect(failure?.row == .unreachable)
    }
}

@Test func a704_extraUnsignedUpdateRequiredAfterProofIsUnreachable() async throws {
    let host = Host()
    let (failure, _) = try await run(
        host, onHello: { [try host.challenge(for: $0)] },
        onProof: { _, _ in
            [
                try frame {
                    $0.reject.code = .updateRequired
                    $0.reject.protocolMin = 3
                    $0.reject.protocolMax = 3
                }, nil,
            ]
        })
    #expect(failure?.row == .unreachable)
    #expect(failure?.reject == nil, "an unsigned reject after key_proof never counts")
}

@Test func a704_extraEachUnverifiedPathClosesAtOnce() async throws {
    let host = Host()
    let stranger = Host()
    let firsts: [(String, @Sendable (PWHello) throws -> [Data?])] = [
        ("welcome first", { _ in [try welcome()] }),
        ("pong first", { _ in [try frame { $0.pong.nonce = 1 }] }),
        ("another host key", { [try stranger.challenge(for: $0)] }),
        ("address not listed", { [try host.challenge(for: $0, addresses: [Data([100, 64, 0, 1])])] }),
        (
            "bad signature",
            { hello in
                guard case .message(var reply) = try FrameCodec.decodeFromHost(try host.challenge(for: hello)) else { return [] }
                reply.keyChallenge.signature[reply.keyChallenge.signature.startIndex + 3] ^= 1
                return [try FrameCodec.encode(reply)]
            }
        ),
    ]
    for (what, onHello) in firsts {
        let (failure, script) = try await run(host, onHello: onHello)
        #expect(failure?.row == .unverified, "\(what)")
        #expect(await script.received.count == 1, "nothing after the hello: \(what)")
        #expect(await script.isClosed, "closed at once: \(what)")
    }
    let (failure, script) = try await run(host, hostIDText: "7a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d", onHello: { [try host.challenge(for: $0)] })
    #expect(failure?.row == .unverified, "another host_id")
    #expect(await script.received.count == 1)
    #expect(await script.isClosed)
}

@Test func a704_extraAFailureKeepsTheKey() async throws {
    let host = Host()
    let challenge: @Sendable (PWHello) throws -> [Data?] = { [try host.challenge(for: $0)] }
    let cases: [(HostRow, @Sendable (PWHello) throws -> [Data?], @Sendable (PWHello, PWKeyProof) throws -> [Data?])] = [
        (.unknownDevice, challenge, { hello, _ in [try host.signedReject(.unknownDevice, clientNonce: hello.clientNonce), nil] }),
        (.revoked, challenge, { hello, _ in [try host.signedReject(.revoked, clientNonce: hello.clientNonce), nil] }),
        (
            .updateThisApp,
            { _ in
                [
                    try frame {
                        $0.reject.code = .updateRequired
                        $0.reject.protocolMin = 3
                        $0.reject.protocolMax = 3
                    }, nil,
                ]
            }, { _, _ in [] }
        ),
        (.updateHost, { _ in [try frame { $0.reject.code = .updateRequired }, nil] }, { _, _ in [] }),
        (.unverified, { [try Host().challenge(for: $0)] }, { _, _ in [] }),
        (.unreachable, challenge, { _, _ in [nil] }),
    ]
    for (row, onHello, onProof) in cases {
        let keys = MemoryDeviceKeys()
        let account = PitwallID.make()
        let before = try keys.makeKey(account: account)
        let (failure, _) = try await run(host, keys: keys, account: account, onHello: onHello, onProof: onProof)
        #expect(failure?.row == row)
        #expect(try keys.publicKey(account: account) == before, "row \(row.rawValue) changed the device key")
    }
}

@Test func a704_extraUpdateRequiredRangeAtItsEdge() async throws {
    let host = Host()
    // 2.2: a top at or above protocol_min 2 says this app is too old; below it, or no range, the host.
    for (min, max, row) in [(UInt32(2), UInt32(2), HostRow.updateThisApp), (1, 1, .updateHost), (0, 0, .updateHost), (3, 4, .updateThisApp)] {
        let (failure, _) = try await run(
            host,
            onHello: { _ in
                [
                    try frame {
                        $0.reject.code = .updateRequired
                        $0.reject.protocolMin = min
                        $0.reject.protocolMax = max
                    }, nil,
                ]
            })
        #expect(failure?.row == row, "range \(min) to \(max)")
        #expect(failure?.reject?.code == .updateRequired)
    }
}

@Test func a704_extraTimeoutStartsAtTheHello() async throws {
    let host = Host()
    let started = ContinuousClock.now
    // Each frame comes 250 ms late: the challenge at 250 ms, then silence.
    // A timer that started at the challenge would end at 650 ms.
    let (failure, script) = try await run(
        host, timeout: 0.4, receiveDelay: .milliseconds(250), onHello: { [try host.challenge(for: $0)] }, onProof: { _, _ in [] })
    let elapsed = ContinuousClock.now - started
    #expect(failure?.row == .unreachable)
    #expect(await script.received.count == 2, "the proof went out before the end")
    #expect(elapsed >= .milliseconds(380))
    #expect(elapsed < .milliseconds(600), "the time counts from the hello: \(elapsed)")
}

@Test func a704_extraCancelSignsAndSendsNothingMore() async throws {
    let host = Host()
    let keys = CountingKeys()
    let account = PitwallID.make()
    _ = try keys.makeKey(account: account)
    let hellos = HelloBox()
    let script = Script { message in
        if case .hello(let hello) = message.body { hellos.set(hello) }
        return []
    }
    // A close that does not end the wait: the worker still gets the challenge after the cancel.
    let closes = Counter()
    let transport = ScriptedTransport(script: script, closes: closes)
    let target = try #require(endpoint)
    let credentials = KeyedCredentials(
        deviceID: PitwallID.make(), build: "b", hostRecordID: account, account: account, hostID: hostID, hostKey: host.publicKey, keys: keys,
        hasTailnet: { true })
    let handshake = Task { try await KeyedHandshake.run(on: transport, credentials: credentials, endpoint: target, sessionID: "s", timeout: 5) }
    let deadline = ContinuousClock.now + .seconds(5)
    while await script.received.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    handshake.cancel()
    do {
        _ = try await handshake.value
        Issue.record("a welcome after a cancel")
    } catch {
        #expect(error is CancellationError)
    }
    #expect(closes.value >= 1, "the transport is closed")
    await script.push(try host.challenge(for: hellos.value))
    try await Task.sleep(for: .milliseconds(200))
    #expect(keys.signs.value == 0, "nothing is signed after the cancel")
    let received = await script.received
    #expect(received.count == 1, "only the hello was sent")
}
