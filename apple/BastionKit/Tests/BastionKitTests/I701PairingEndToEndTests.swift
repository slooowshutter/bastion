import Foundation
import Testing
import os

@testable import BastionKit

// Card I701. One pairing from end to end: BastionKit, as the iPhone app uses
// it, against the real engine (`p7_host` of card E711), with the real tool
// for "Allow" (CONTRACTS-7.md 3, 4, 5.1 and 5.2). Each test has its own root
// and a port that the system picks (section 14). A debug build dials
// loopback, and a keyed dial to loopback skips the tailnet check (3.2 device
// rule 1): that is what makes this test possible on a Mac.

private let phoneName = "I701 iPhone"

/// Short waits where the real ones would take minutes. `offerTTL` stays above
/// the length of a test, so `ends_at` never passes while one runs.
private let pairingTiming = PairingTiming(handshakeTimeout: 10, pingInterval: 1, pingTimeout: 10, reconnectDelays: [0.1, 0.3], offerTTL: 300)
private let connectionTiming = ConnectionTiming(pingInterval: 5, handshakeTimeout: 10, probeTimeout: 5, reconnectDelays: [0.1, 0.3])

/// The limit of each wait of a test.
private let patience: Duration = .seconds(45)

/// Waits until `condition` holds; past `limit`, throws with the text of what did not come.
private func waitFor(_ what: String, limit: Duration = patience, _ condition: @Sendable () async -> Bool) async throws {
    let deadline = ContinuousClock.now + limit
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw P7Failure("not within \(limit): \(what)") }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// Every state of a session, in order.
private actor StateLog {
    private(set) var states: [PairingState] = []
    func add(_ state: PairingState) { states.append(state) }
    var last: PairingState? { states.last }
    var paired: HostRecord? {
        for state in states { if case .paired(let record) = state { return record } }
        return nil
    }
}

/// What a connection told: its states, its `welcome`s and its host snapshots.
private actor ConnectionLog {
    private(set) var states: [ConnectionState] = []
    private(set) var welcomes: [BNWelcome] = []
    private(set) var snapshots: [BNHostSnapshot] = []

    func add(_ event: ConnectionEvent) {
        switch event {
        case .state(let state): states.append(state)
        case .welcome(let welcome): welcomes.append(welcome)
        case .host(let message):
            if case .resumeReset(let reset)? = message.body, case .host(let host)? = reset.state { snapshots.append(host.snapshot) }
        default: break
        }
    }

    var state: ConnectionState? { states.last }
}

/// The phone: its keys in memory, a temp folder for `pairing.json` and the
/// records, and a tap on its wire.
private struct Phone {
    let keys = MemoryDeviceKeys()
    let tap = WireTap()
    let dir: URL

    init(in folder: P7Folder) throws {
        dir = folder.url.appendingPathComponent("phone")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    var file: PairingFile { PairingFile(url: dir.appendingPathComponent("pairing.json")) }
    var records: HostRecordFile { HostRecordFile(url: dir.appendingPathComponent("hosts.json")) }

    /// The owner's "Pair": the request of 4.3, written before anything is sent.
    func request(code: String, shownName: String, host: String, port: Int) throws -> PairingRequest {
        try PairingSession.makeRequest(
            code: code, phoneName: phoneName, shownName: shownName, host: host, port: port, pairAgainRecordID: nil, keys: keys, file: file, now: Date())
    }

    /// A started session for `request`, with its states pumped into a log.
    func start(_ request: PairingRequest) async -> (PairingSession, StateLog) {
        let tap = tap
        let session = PairingSession(
            request: request, makeDialer: { TapDialer(url: $0, tap: tap) }, file: file, records: records, keys: keys, build: "i701",
            colorFor: { _ in "#60a5fa" }, timing: pairingTiming, hasTailnet: { false })
        let log = StateLog()
        Task {
            for await state in session.states { await log.add(state) }
        }
        await session.start()
        return (session, log)
    }

    /// A keyed connection made from `record` with the same keys, started, its
    /// events pumped into a log.
    func connect(_ record: HostRecord) async throws -> (Connection, ConnectionLog) {
        guard case .webSocket(let url) = record.endpoint else { throw P7Failure("the record has no WebSocket endpoint: \(record.endpoint)") }
        let credentials = KeyedCredentials(
            deviceID: record.deviceID, build: "i701", hostRecordID: record.id, account: record.id, hostID: try #require(record.firstHostID),
            hostKey: try #require(record.hostKey.flatMap(KeyProofs.bytes(hex:)), "the record holds a host key"), keys: keys, hasTailnet: { false })
        let connection = Connection(dialer: TapDialer(url: url, tap: tap), keyed: credentials, timing: connectionTiming)
        let log = ConnectionLog()
        Task {
            for await event in connection.events { await log.add(event) }
        }
        await connection.start()
        return (connection, log)
    }
}

// MARK: - The steps that several tests share

/// `bastion pair new`: the link, and the code as the Mac shows it ("K7QD-M2XR-9FTP").
private func newOffer(_ host: P7Host) async throws -> (link: URL, shownCode: String) {
    let out = try await host.toolOK(["pair", "new"], secret: true)
    let lines = out.split(separator: "\n").map(String.init)
    guard let linkLine = lines.first(where: { $0.hasPrefix("bastion://") }), let link = URL(string: linkLine) else {
        throw P7Failure("bastion pair new printed no link line")
    }
    guard let codeLine = lines.first(where: { $0.hasPrefix("Code: ") }), let shown = codeLine.split(separator: " ").dropFirst().first else {
        throw P7Failure("bastion pair new printed no code line")
    }
    return (link, String(shown))
}

/// The link of `pair new` read by `PairLink.parse`, as the phone reads a scanned code.
private func parsed(_ link: URL) throws -> PairLink {
    guard case .link(let pair) = PairLink.parse(link, allowLoopback: true) else { throw P7Failure("PairLink.parse refused the link of bastion pair new") }
    return pair
}

/// Fails with the frames of the wire as hex when `state` does not come: that
/// is the place where the two sides would disagree.
private func waitState(_ log: StateLog, _ tap: WireTap, _ what: String, _ condition: @escaping @Sendable (PairingState) -> Bool) async throws {
    do {
        try await waitFor(what) { await log.states.contains(where: condition) }
    } catch {
        throw P7Failure("\(error)\nstates: \(await log.states)\nframes:\n\(tap.dump())")
    }
}

private func waitConnection(_ log: ConnectionLog, _ tap: WireTap, _ what: String, _ condition: @escaping @Sendable (ConnectionLog) async -> Bool)
    async throws
{
    do {
        try await waitFor(what) { await condition(log) }
    } catch {
        throw P7Failure("\(error)\nstates: \(await log.states)\nframes:\n\(tap.dump())")
    }
}

/// From the request to paired: the session waits ("Click Allow on your
/// Mac."), `pair list` shows the phone by its name, `pair allow` with the
/// first 8 characters of the device ID, and the session ends as paired with
/// one record whose host key is the key of the root.
private func pairAndAllow(_ host: P7Host, _ phone: Phone, _ request: PairingRequest) async throws -> HostRecord {
    let (session, log) = await phone.start(request)
    defer { Task { await session.stop() } }
    try await waitState(log, phone.tap, "the session waits for Allow (the screen \"Click Allow on your Mac.\")") { $0 == .waiting }
    #expect(await log.states.first == .dialing)

    let listed = try await host.toolOK(["pair", "list"])
    #expect(listed.contains("\(phoneName) (phone") && listed.contains(request.deviceID), "pair list shows the phone by its name: \(listed)")
    try await host.toolOK(["pair", "allow", String(request.deviceID.prefix(8))])

    try await waitState(log, phone.tap, "the session ends as paired") { if case .paired = $0 { true } else { false } }
    let record = try #require(await log.paired)
    #expect(try phone.file.load() == nil, "pairing.json is gone after paired")

    let records = try phone.records.load()
    #expect(records == [record], "the records file holds the one record of the pairing")
    #expect(record.deviceID == request.deviceID && record.id == request.recordID)
    #expect(record.endpoint == .webSocket(url: try #require(host.socketURL)), "the record keeps the dialed address")
    let hostKey = try #require(record.hostKey.flatMap(KeyProofs.bytes(hex:)), "the record holds a host key")
    let doctor = try await host.doctorFingerprint()
    #expect(KeyProofs.fingerprint(hostKey) == doctor, "the pinned host key is the key of p7_host: \(KeyProofs.fingerprint(hostKey)) vs \(doctor)")
    #expect(try phone.keys.publicKey(account: record.id) == request.publicKey, "the key of the request is the key of the record")
    return record
}

/// A keyed connection from `record` reaches `ready` with protocol 2, and its
/// `host` snapshot holds the project and the workspace of `p7_host`.
private func connectsAndSeesTheWorkspace(_ phone: Phone, _ record: HostRecord) async throws {
    let (connection, log) = try await phone.connect(record)
    defer { Task { await connection.stop() } }
    try await waitConnection(log, phone.tap, "the keyed connection is ready") { await $0.state == .ready }
    let welcome = try #require(await log.welcomes.last)
    #expect(welcome.protocol == 2, "welcome.protocol is 2")
    #expect(welcome.hostID == record.firstHostID, "the welcome names the pinned host")
    #expect(await connection.connectionVersion == 2)

    try await waitConnection(log, phone.tap, "the snapshot of the host stream") { await !$0.snapshots.isEmpty }
    let snapshot = try #require(await log.snapshots.last)
    let project = snapshot.projects.first { $0.name == "bastion-p7" }
    #expect(project != nil, "the snapshot holds the project of p7_host: \(snapshot.projects.map(\.name))")
    #expect(snapshot.workspaces.contains { $0.projectID == project?.projectID }, "the snapshot holds the workspace of p7_host")
    await connection.stop()
}

/// The line of `bastion token list` for a device: `<id>  <name>  key  phone  <date>`.
private func tokenLine(_ host: P7Host, _ deviceID: String) async throws -> String {
    let tokens = try await host.toolOK(["token", "list"])
    guard let line = tokens.split(separator: "\n").first(where: { $0.hasPrefix(deviceID) }) else {
        throw P7Failure("token list does not hold \(deviceID):\n\(tokens)")
    }
    return String(line)
}

/// One test with its folder and its host, both gone at the end, also when it fails.
private func withHost(_ body: (P7Folder, P7Host) async throws -> Void) async throws {
    let folder = try P7Folder().make()
    defer { folder.remove() }
    let host = try await P7Host.start(root: folder.root("root"))
    do {
        try await body(folder, host)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - The tests

@Suite struct I701PairingEndToEndTests {

    @Test func i701_aPhonePairsWithTheLinkAndConnectsWithItsKey() async throws {
        try await withHost { folder, host in
            let phone = try Phone(in: folder)
            let offer = try await newOffer(host)
            let link = try parsed(offer.link)
            #expect(link.host == "127.0.0.1" && link.port == host.port, "the link names the listener of p7_host: \(link.host):\(link.port)")
            let request = try phone.request(code: link.code, shownName: link.name, host: link.host, port: link.port)
            let record = try await pairAndAllow(host, phone, request)

            try await connectsAndSeesTheWorkspace(phone, record)
            let line = try await tokenLine(host, record.deviceID)
            #expect(line.contains("  \(phoneName)  key  phone  ") && !line.hasSuffix("revoked"), "token list shows a keyed phone: \(line)")
        }
    }

    @Test func i701_theTypedCodeWorksAsTheLink() async throws {
        try await withHost { folder, host in
            let phone = try Phone(in: folder)
            let offer = try await newOffer(host)
            // As a person types it: lower case, with its dashes.
            let typed = offer.shownCode.lowercased()
            #expect(typed.contains("-"))
            let code = try #require(PairLink.readCode(typed), "the reading rule takes the typed code")
            #expect(code == (try parsed(offer.link)).code, "the typed code reads as the code of the link")
            let request = try phone.request(code: code, shownName: "127.0.0.1", host: "127.0.0.1", port: host.port)
            let record = try await pairAndAllow(host, phone, request)

            try await connectsAndSeesTheWorkspace(phone, record)
            let line = try await tokenLine(host, record.deviceID)
            #expect(line.contains("  key  phone  "), "token list shows a keyed phone: \(line)")
        }
    }

    @Test func i701_aWrongCodeIsRefusedAndStoresNothing() async throws {
        try await withHost { folder, host in
            let phone = try Phone(in: folder)
            let offer = try await newOffer(host)
            let good = try parsed(offer.link)
            // One character of the code changed, in the link itself.
            var text = offer.link.absoluteString
            let range = try #require(text.range(of: "code=\(good.code)"))
            let at = text.index(range.lowerBound, offsetBy: "code=".count)
            text.replaceSubrange(at...at, with: text[at] == "Z" ? "Y" : "Z")
            let wrong = try parsed(try #require(URL(string: text)))
            #expect(wrong.code != good.code && wrong.host == good.host && wrong.port == good.port)

            let request = try phone.request(code: wrong.code, shownName: wrong.name, host: wrong.host, port: wrong.port)
            let (session, log) = await phone.start(request)
            defer { Task { await session.stop() } }
            try await waitState(log, phone.tap, "the row of a code that the host did not take") { $0 == .row(.codeRefused) }
            #expect(!(await log.states.contains(.waiting)), "a wrong code never waits for Allow")
            let reject = phone.tap.hostMessages.compactMap { if case .reject(let r) = $0 { r } else { nil } }
            #expect(reject.map(\.code) == [.pairRefused], "the host answered PAIR_REFUSED")

            #expect(try phone.file.load() == nil, "no pairing.json left")
            #expect(try phone.keys.publicKey(account: request.account) == nil, "no key left")
            #expect(try phone.records.load().isEmpty, "no record")
            let listed = try await host.toolOK(["pair", "list"])
            #expect(listed.contains("no phone asks yet"), "pair list shows no asker: \(listed)")
        }
    }

    @Test func i701_denyEndsWithItsRow() async throws {
        try await withHost { folder, host in
            let phone = try Phone(in: folder)
            let doctor = try await host.doctorFingerprint()

            // The plain path: "Deny" on the host, the signed DENIED, row 8.
            let first = try await denyOnce(host, phone, spoil: false)
            #expect(!first.states.contains(.redialing), "a signed result ends the request at once: \(first.states)")
            #expect(first.results.count == 1)
            #expect(KeyProofs.fingerprint(first.pending.hostKey) == doctor, "the result is signed by the key of p7_host")

            // The check of the signature ran: the tap changes one bit of the
            // signature of the first `pair_result`. A session without the
            // check would end on it as denied; this one takes it as nothing,
            // closes and redials (4.6 `waiting`), and ends only on the
            // DENIED that the host sends again with a good signature.
            let second = try await denyOnce(host, phone, spoil: true)
            #expect(second.results.count == 2, "the host sent the kept outcome again on the redial")
            let changedAt = try #require(second.states.firstIndex(of: .redialing), "the changed signature sent the session to redialing: \(second.states)")
            #expect(second.states[changedAt...].contains(.waiting), "the redial was proven again")
            #expect(second.states.last == .row(.denied))
        }
    }

    @Test func i701_aRevokedPhoneIsRefusedAndKeepsItsRecord() async throws {
        try await withHost { folder, host in
            let phone = try Phone(in: folder)
            let link = try parsed(try await newOffer(host).link)
            let request = try phone.request(code: link.code, shownName: link.name, host: link.host, port: link.port)
            let record = try await pairAndAllow(host, phone, request)

            try await host.toolOK(["token", "revoke", record.deviceID])
            #expect(try await tokenLine(host, record.deviceID).hasSuffix("  revoked"))

            let (connection, log) = try await phone.connect(record)
            defer { Task { await connection.stop() } }
            try await waitConnection(log, phone.tap, "the keyed connection is refused as revoked") { await $0.state == .rejected(.revoked) }
            #expect(await connection.hostRow == .revoked, "the phone shows the row of a revoked phone")
            let reject = try #require(await connection.lastReject)
            #expect(reject.code == .revoked)
            // The phone took it because it is signed: check that signature
            // here too, over this handshake's nonces, with the pinned key.
            let hello = try #require(phone.tap.phoneMessages.compactMap { if case .hello(let h) = $0 { h } else { nil } }.last)
            let challenge = try #require(phone.tap.hostMessages.compactMap { if case .keyChallenge(let c) = $0 { c } else { nil } }.last)
            let input = KeyProofs.rejectInput(hostID: challenge.hostID, clientNonce: hello.clientNonce, hostNonce: challenge.hostNonce, code: .revoked)
            let pinned = try #require(record.hostKey.flatMap(KeyProofs.bytes(hex:)))
            #expect(KeyProofs.verify(reject.signature, of: input, publicKey: pinned), "the reject is signed by the pinned key")
            await connection.stop()

            #expect(try phone.records.load() == [record], "the record stays as it was")
            #expect(try phone.keys.publicKey(account: record.id) == request.publicKey, "the key stays")
        }
    }

    @Test func i701_theHostKeyStaysAndAnotherHostIsNotTrusted() async throws {
        let folder = try P7Folder().make()
        defer { folder.remove() }
        let root = folder.root("root")
        var running: P7Host? = try await P7Host.start(root: root)
        do {
            let first = try #require(running)
            let phone = try Phone(in: folder)
            let link = try parsed(try await newOffer(first).link)
            let request = try phone.request(code: link.code, shownName: link.name, host: link.host, port: link.port)
            let record = try await pairAndAllow(first, phone, request)
            let pinned = try #require(record.hostKey.flatMap(KeyProofs.bytes(hex:)))

            let (connection, log) = try await phone.connect(record)
            defer { Task { await connection.stop() } }
            try await waitConnection(log, phone.tap, "the first keyed connection is ready") { await $0.state == .ready }

            // The same root again, on the same port: the same host key, and the phone connects again.
            await first.stop()
            running = nil
            try await waitConnection(log, phone.tap, "the connection sees the host go") { await $0.state != .ready }
            // Only a `welcome` after the old process is gone counts.
            let welcomesBefore = await log.welcomes.count
            let again = try await P7Host.start(root: root, port: first.port)
            running = again
            #expect(try await again.doctorFingerprint() == KeyProofs.fingerprint(pinned), "the restarted host keeps its key")
            try await waitConnection(log, phone.tap, "the connection is ready again with the restarted host") {
                let welcomes = await $0.welcomes.count
                let state = await $0.state
                return welcomes > welcomesBefore && state == .ready
            }

            // Another root (another host key) on the same port: not trusted.
            await again.stop()
            running = nil
            try await waitConnection(log, phone.tap, "the connection sees the host go again") { await $0.state != .ready }
            let sentBefore = phone.tap.seen.count
            let other = try await P7Host.start(root: folder.root("other"), port: first.port)
            running = other
            let otherKey = try await other.doctorFingerprint()
            #expect(otherKey != KeyProofs.fingerprint(pinned), "the other root has another host key")
            try await waitConnection(log, phone.tap, "the keyed connection to the other host is unverified") { await $0.state == .unverified }
            #expect(await connection.hostRow == .unverified, "the phone shows the row of a host that cannot be verified")

            let after = phone.tap.seen[sentBefore...]
            let challenges = after.compactMap { seen -> BNKeyChallenge? in
                guard seen.way == .got, case .message(let m)? = try? FrameCodec.decodeFromHost(seen.frame), case .keyChallenge(let c)? = m.body else { return nil }
                return c
            }
            #expect(!challenges.isEmpty && challenges.allSatisfy { KeyProofs.fingerprint($0.hostKey) == otherKey }, "the other host sent its own key")
            let signed = after.filter { seen in
                guard seen.way == .sent, case .message(let m)? = try? FrameCodec.decodeFromClient(seen.frame) else { return false }
                if case .keyProof? = m.body { return true }
                if case .pairCancel? = m.body { return true }
                return false
            }
            #expect(signed.isEmpty, "nothing that the phone's key signed went to the other host:\n\(phone.tap.dump())")
            await connection.stop()

            #expect(try phone.records.load() == [record], "the record is unchanged")
            #expect(try phone.keys.publicKey(account: record.id) == request.publicKey, "the key is unchanged")
        } catch {
            await running?.stop()
            throw error
        }
        await running?.stop()
    }
}

/// One request that the host denies: its states, the `pair_result`s that
/// reached the tap (as the host sent them), and the proven `pair_pending`.
private func denyOnce(_ host: P7Host, _ phone: Phone, spoil: Bool) async throws -> (
    states: [PairingState], results: [BNPairResult], pending: BNPairPending
) {
    let link = try parsed(try await newOffer(host).link)
    let request = try phone.request(code: link.code, shownName: link.name, host: link.host, port: link.port)
    let seenBefore = phone.tap.seen.count
    if spoil { phone.tap.spoilPairResults(1) }
    let (session, log) = await phone.start(request)
    defer { Task { await session.stop() } }
    try await waitState(log, phone.tap, "the session waits for Allow") { $0 == .waiting }
    try await host.toolOK(["pair", "deny", String(request.deviceID.prefix(8))])
    try await waitState(log, phone.tap, "the row of a denied request") { $0 == .row(.denied) }
    #expect(try phone.file.load() == nil && phone.keys.publicKey(account: request.account) == nil, "a denied request is forgotten")
    #expect(try phone.records.load().isEmpty, "a denied request stores no record")

    let mine = phone.tap.seen[seenBefore...].filter { $0.way == .got }
    let messages = mine.compactMap { seen -> (BNHostMessage.OneOf_Body, BNHostMessage.OneOf_Body?)? in
        guard case .message(let got)? = try? FrameCodec.decodeFromHost(seen.frame), let body = got.body else { return nil }
        let before = seen.before.flatMap { try? FrameCodec.decodeFromHost($0) }.flatMap { if case .message(let m) = $0 { m.body } else { nil } }
        return (body, before)
    }
    let pending = try #require(messages.compactMap { if case .pairPending(let p) = $0.0 { p } else { nil } }.first)
    // As the host sent them: the frame before the tap when the tap changed it.
    var results: [BNPairResult] = []
    for (body, before) in messages {
        guard case .pairResult(let got) = body else { continue }
        var sent = got
        if case .pairResult(let original)? = before { sent = original }
        results.append(sent)
        #expect(sent.outcome == .denied)
        let input = KeyProofs.resultInput(
            hostID: pending.hostID, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce,
            hostNonce: pending.hostNonce, outcome: sent.outcome)
        #expect(KeyProofs.verify(sent.signature, of: input, publicKey: pending.hostKey), "the host signed DENIED:\n\(phone.tap.dump())")
        if before != nil {
            #expect(!KeyProofs.verify(got.signature, of: input, publicKey: pending.hostKey), "the changed signature does not verify")
        }
    }
    await session.stop()
    return (await log.states, results, pending)
}
