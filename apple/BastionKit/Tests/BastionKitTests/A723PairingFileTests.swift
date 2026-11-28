import CryptoKit
import Foundation
import os
import Testing

@testable import BastionKit

// Acceptance tests of card A723: `pairing.json` (CONTRACTS-7.md 9.2), the
// time `ends_at` written once (4.6), the steps of "paired" in the order of
// 4.7, and the forgetting of a request (4.6). The keys are the memory fake.

private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let code = "K7QDM2XR9FTP"

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a723-\(UUID().uuidString)")
}

private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

private func pendingFrame(hostName: String = "Studio-Mac-Mini-2026 upstairs", hostTimeMs: UInt64 = 1_794_400_000_000, expiresMs: UInt64 = 1_794_400_300_000)
    -> BNPairPending
{
    var frame = BNPairPending()
    frame.hostID = hostID
    frame.hostName = hostName
    frame.hostKey = P256.Signing.PrivateKey().publicKey.x963Representation
    frame.hostNonce = Data(repeating: 7, count: Limits.authNonceBytes)
    frame.addresses = [Data([100, 64, 0, 1])]
    frame.hostTimeMs = hostTimeMs
    frame.expiresMs = expiresMs
    frame.proof = Data(repeating: 9, count: Limits.pairProofBytes)
    frame.protocol = 2
    return frame
}

/// Whole seconds: a date goes through the file as it is written there.
private let wholeSecond = Date(timeIntervalSince1970: 1_794_400_000)

/// A request as `PairingSession.makeRequest` writes it, made here by hand.
private func request(keys: MemoryDeviceKeys, pairAgainOf record: String? = nil, host: String = "100.64.0.1", now: Date = wholeSecond) throws -> PairingRequest {
    let recordID = record ?? BastionID.make()
    let account = record.map { "\($0).new" } ?? recordID
    return PairingRequest(
        recordID: recordID, pairAgain: record != nil, deviceID: BastionID.make(), kind: .phone, phoneName: "Marc\u{2019}s iPhone", account: account,
        publicKey: try keys.makeKey(account: account), shownName: "home-mac", host: host, port: 7433,
        clientNonce: Data(repeating: 3, count: Limits.authNonceBytes), proof: Data(repeating: 5, count: Limits.pairProofBytes),
        pairKey: Data(SHA256.hash(data: Data("bastion-v2-pair-key\(code)".utf8))), writtenAt: now, endsAt: now.addingTimeInterval(Limits.pairOfferTTL))
}

@Test func a723_fileRoundTrip() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("Bastion/pairing.json"))
    #expect(try file.load() == nil, "no file: no request")

    let keys = MemoryDeviceKeys()
    let now = wholeSecond
    var first = try request(keys: keys, now: now)
    try file.save(first)
    #expect(try file.load() == first)

    first.pending = PairingPending(pendingFrame())
    first.endsAt = now.addingTimeInterval(300)
    first.canceling = true
    try file.save(first)
    #expect(try file.load() == first, "every field of the pending, ends_at and the flag")

    let again = try request(keys: keys, pairAgainOf: BastionID.make(), host: "fd7a:115c:a1e0::1", now: now)
    try file.save(again)
    #expect(try file.load() == again, "save replaces the request")
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Bastion").path)
    #expect(leftovers == ["pairing.json"], "no temporary file stays behind: \(leftovers)")

    try Data("{ not json".utf8).write(to: dir.appendingPathComponent("Bastion/pairing.json"))
    #expect(throws: (any Error).self) { try file.load() }
}

@Test func a723_endsAtWrittenOnce() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let start = try request(keys: keys)
    try file.save(start)

    let received = Date(timeIntervalSince1970: 1_794_400_010)
    let pending = PairingPending(pendingFrame(hostTimeMs: 1_794_400_000_000, expiresMs: 1_794_400_300_000))
    let stored = try file.storePending(pending, in: start, receivedAt: received)
    #expect(stored.pending == pending)
    #expect(stored.endsAt == received.addingTimeInterval(300))
    #expect(try file.load() == stored)

    // A second proven pending (a redial, or a host that says another time) changes nothing.
    let later = PairingPending(pendingFrame(hostTimeMs: 1_794_400_100_000, expiresMs: 1_794_400_500_000))
    let again = try file.storePending(later, in: stored, receivedAt: received.addingTimeInterval(60))
    #expect(again == stored)
    #expect(try file.load() == stored)
}

@Test func a723_endsAtIsClamped() {
    let received = Date(timeIntervalSince1970: 1_794_400_000)
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 1_000_000, expiresMs: 1_120_000) == received.addingTimeInterval(120))
    #expect(
        PairingFile.endsAt(receivedAt: received, hostTimeMs: 1_000_000, expiresMs: 1_000_000 + 3_600_000) == received.addingTimeInterval(Limits.pairOfferTTL),
        "a host cannot make the phone wait longer than PAIR_OFFER_TTL")
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 2_000_000, expiresMs: 1_000_000) == received, "an offer that ended already")
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 2_000_000, expiresMs: 2_000_000) == received)
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 0, expiresMs: 5_000, offerTTL: 2) == received.addingTimeInterval(2))
}

@Test func a723_noCodeInFile() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = PairingPending(pendingFrame())
    try file.save(one)
    let text = try String(contentsOf: url, encoding: .utf8)
    #expect(!text.contains(code))
    #expect(!text.uppercased().contains("K7QD"))
    #expect(text.contains(hex(one.pairKey)), "the pair key is written as 64 hex characters")
}

@Test func a723_markCanceling() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let one = try request(keys: keys)
    try file.save(one)
    let canceling = try file.markCanceling(one)
    #expect(canceling.canceling)
    #expect(try file.load()?.canceling == true)
}

@Test func a723_forgetRemovesKey() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()

    // "Pair again": the key that the host knows stays, the key of the request goes.
    let record = HostRecord(
        id: BastionID.make(), name: "home-mac", shortName: "home", colorHex: "#4ade80",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))), deviceID: BastionID.make())
    try records.save([record])
    let known = try keys.makeKey(account: record.id)
    let one = try request(keys: keys, pairAgainOf: record.id)
    try file.save(one)
    try file.forget(one, keys: keys)
    #expect(try file.load() == nil)
    #expect(try keys.publicKey(account: one.account) == nil)
    #expect(try keys.publicKey(account: record.id) == known)
    #expect(try records.load() == [record], "no failure changes a host record (decision D57)")

    // A first pairing: the key of the record ID goes. Nothing left is no error.
    let first = try request(keys: keys)
    try file.save(first)
    try file.forget(first, keys: keys)
    #expect(try keys.publicKey(account: first.recordID) == nil)
    try file.forget(first, keys: keys)
}

@Test func a723_pairedNeedsAProvenPending() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let one = try request(keys: keys)
    try file.save(one)
    #expect(throws: PairingFileError.notProven) {
        try file.paired(one, records: HostRecordFile(url: dir.appendingPathComponent("hosts.json")), keys: keys, colorFor: { _ in "#ffffff" })
    }
}

@Test func a723_colorFromCaller() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    let existing = HostRecord(
        id: BastionID.make(), name: "Office", shortName: "Office", colorHex: "#4ade80",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: BastionID.make())
    try records.save([existing])

    var one = try request(keys: keys, host: "fd7a:115c:a1e0::1")
    one.pending = PairingPending(pendingFrame())
    try file.save(one)
    let seen = OSAllocatedUnfairLock(initialState: [[HostRecord]]())
    let record = try file.paired(one, records: records, keys: keys) { known in
        seen.withLock { $0.append(known) }
        return "#60a5fa"
    }
    let calls = seen.withLock { $0 }
    #expect(calls == [[existing]], "the closure gets the records that exist")
    #expect(record.colorHex == "#60a5fa")
    #expect(record.id == one.recordID)
    #expect(record.name == "Studio-Mac-Mini-2026 upstairs")
    #expect(record.shortName == "Studio-M", "the first word, at most 8 characters")
    #expect(record.endpoint == .webSocket(url: try #require(URL(string: "ws://[fd7a:115c:a1e0::1]:7433/v1/socket"))))
    #expect(record.deviceID == one.deviceID)
    #expect(record.firstHostID == hostID)
    #expect(record.hostKey == hex(try #require(one.pending).hostKey))
    #expect(try records.load() == [existing, record])
    #expect(try file.load() == nil, "pairing.json goes last")
    #expect(try keys.publicKey(account: one.recordID) == one.publicKey, "a first pairing keeps its key where it is")
}

/// Keys that check, at `promoteKey`, that the record was saved before.
private final class OrderKeys: DeviceKeys {
    let inner = MemoryDeviceKeys()
    let records: HostRecordFile
    let recordID: String
    let hostKey: String
    /// What the records file held at each `promoteKey`: the `hostKey` of the record.
    let seen = OSAllocatedUnfairLock(initialState: [String?]())

    init(records: HostRecordFile, recordID: String, hostKey: String) {
        self.records = records
        self.recordID = recordID
        self.hostKey = hostKey
    }

    func makeKey(account: String) throws -> Data { try inner.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try inner.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data { try inner.sign(message, account: account) }
    func removeKey(account: String) throws { try inner.removeKey(account: account) }
    func promoteKey(from: String, to: String, expecting: Data) throws {
        let saved = try records.load().first { $0.id == recordID }?.hostKey
        seen.withLock { $0.append(saved) }
        try inner.promoteKey(from: from, to: to, expecting: expecting)
    }
}

@Test func a723_recordSavedBeforePromote() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let old = HostRecord(
        id: BastionID.make(), name: "home-mac", shortName: "home", colorHex: "#f472b6",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: BastionID.make())
    try records.save([old])
    let pending = PairingPending(pendingFrame())
    let keys = OrderKeys(records: records, recordID: old.id, hostKey: hex(pending.hostKey))
    _ = try keys.makeKey(account: old.id)
    let account = "\(old.id).new"
    var one = PairingRequest(
        recordID: old.id, pairAgain: true, deviceID: BastionID.make(), kind: .phone, phoneName: "Marc\u{2019}s iPhone", account: account,
        publicKey: try keys.makeKey(account: account), shownName: "home-mac", host: "100.64.0.1", port: 7433,
        clientNonce: Data(repeating: 3, count: Limits.authNonceBytes), proof: Data(repeating: 5, count: Limits.pairProofBytes),
        pairKey: Data(repeating: 1, count: 32), writtenAt: Date(), endsAt: Date().addingTimeInterval(60))
    one.pending = pending
    try file.save(one)

    let record = try file.paired(one, records: records, keys: keys) { _ in
        Issue.record("Pair again keeps the color of the record")
        return "#000000"
    }
    let seenAtPromote = keys.seen.withLock { $0 }
    #expect(seenAtPromote == [hex(pending.hostKey)], "the record is saved before the key moves")
    #expect(record.id == old.id)
    #expect(record.name == old.name && record.shortName == old.shortName && record.colorHex == old.colorHex, "Pair again keeps name, short name and color")
    #expect(record.deviceID == one.deviceID)
    #expect(record.firstHostID == hostID)
    #expect(record.endpoint == .webSocket(url: try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))))
    #expect(try records.load() == [record])
    #expect(try keys.publicKey(account: old.id) == one.publicKey)
    #expect(try keys.publicKey(account: account) == nil)
    #expect(try file.load() == nil)
}

@Test func a723_crashAfterPromoteFinishes() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    let old = HostRecord(
        id: BastionID.make(), name: "home-mac", shortName: "home", colorHex: "#f472b6",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: BastionID.make())
    try records.save([old])
    _ = try keys.makeKey(account: old.id)
    var one = try request(keys: keys, pairAgainOf: old.id)
    one.pending = PairingPending(pendingFrame())
    try file.save(one)

    // The app ended after steps 1 and 2 of 4.7, before pairing.json went.
    let first = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" })
    try file.save(one)
    let second = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" })
    #expect(second == first)
    #expect(try records.load() == [first])
    #expect(try keys.publicKey(account: old.id) == one.publicKey)
    #expect(try file.load() == nil)
}

/// A first pairing that runs again after a crash (4.7) ends in the same
/// state: one record of that ID, with the first color.
@Test func a723_pairedTwiceKeepsOneRecord() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = PairingPending(pendingFrame())
    try file.save(one)

    let calls = OSAllocatedUnfairLock(initialState: 0)
    let colors = ["#60a5fa", "#f472b6"]
    let colorFor: @Sendable ([HostRecord]) -> String = { _ in calls.withLock { count in
        defer { count += 1 }
        return colors[min(count, colors.count - 1)]
    } }
    let first = try file.paired(one, records: records, keys: keys, colorFor: colorFor)
    // The app ended after step 1 of 4.7, before pairing.json went.
    try file.save(one)
    let second = try file.paired(one, records: records, keys: keys, colorFor: colorFor)
    #expect(second == first)
    #expect(try records.load() == [first], "never a second record of one ID")
    #expect(first.colorHex == "#60a5fa")
    #expect(calls.withLock { $0 } == 1, "colorFor is not called for a record that exists")
    #expect(try file.load() == nil)
}

/// The name of a record is the host name cleaned by the name rule (section
/// 1, 4.7), and its short name comes from that cleaned name.
@Test func a723_recordNameIsCleaned() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = PairingPending(pendingFrame(hostName: "\u{202E}Studio\u{200B}Mac\u{0007} upstairs"))
    try file.save(one)
    let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(record.name == "StudioMac upstairs")
    #expect(record.shortName == "StudioMa")
}

/// The one URL of a request: the session dials it and the record holds it.
@Test func a723_endpointOfTheRequest() throws {
    let keys = MemoryDeviceKeys()
    #expect(try request(keys: keys).endpoint == URL(string: "ws://100.64.0.1:7433/v1/socket"))
    #expect(try request(keys: keys, host: "fd7a:115c:a1e0::1").endpoint == URL(string: "ws://[fd7a:115c:a1e0::1]:7433/v1/socket"))
    #expect(try request(keys: keys, host: "127.0.0.1").endpoint == URL(string: "ws://127.0.0.1:7433/v1/socket"))
}
