import CryptoKit
import Foundation
import os
import Testing

@testable import PitwallKit

// Extra tests of card A723: the branches that refuse, the limits at their
// limit and one past it, and the crash points of 4.7 that the acceptance
// tests do not name. The keys are the memory fake.

private let hostID = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-a723x-\(UUID().uuidString)")
}

private func pending(hostName: String = "Studio upstairs") -> PairingPending {
    var frame = PWPairPending()
    frame.hostID = hostID
    frame.hostName = hostName
    frame.hostKey = P256.Signing.PrivateKey().publicKey.x963Representation
    frame.hostNonce = Data(repeating: 7, count: Limits.authNonceBytes)
    frame.addresses = [Data([100, 64, 0, 1]), Data(repeating: 0xfd, count: 16)]
    frame.hostTimeMs = 1_794_400_000_000
    frame.expiresMs = 1_794_400_300_000
    frame.proof = Data(repeating: 9, count: Limits.pairProofBytes)
    return PairingPending(frame)
}

private func request(keys: any DeviceKeys, pairAgainOf record: String? = nil) throws -> PairingRequest {
    let recordID = record ?? PitwallID.make()
    let account = record.map { "\($0).new" } ?? recordID
    let now = Date(timeIntervalSince1970: 1_794_400_000)
    return PairingRequest(
        recordID: recordID, pairAgain: record != nil, deviceID: PitwallID.make(), kind: .phone, phoneName: "Phone", account: account,
        publicKey: try keys.makeKey(account: account), shownName: "home-mac", host: "100.64.0.1", port: 7433,
        clientNonce: Data(repeating: 3, count: Limits.authNonceBytes), proof: Data(repeating: 5, count: Limits.pairProofBytes),
        pairKey: Data(repeating: 1, count: 32), writtenAt: now, endsAt: now.addingTimeInterval(Limits.pairOfferTTL))
}

private func oldRecord() throws -> HostRecord {
    HostRecord(
        id: PitwallID.make(), name: "home-mac", shortName: "home", colorHex: "#f472b6",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: PitwallID.make())
}

/// Keys whose `promoteKey` fails while `failing` holds: a crash at step 2.
private final class FailingPromote: DeviceKeys {
    let inner = MemoryDeviceKeys()
    let failing = OSAllocatedUnfairLock(initialState: true)
    struct Refused: Error {}

    func makeKey(account: String) throws -> Data { try inner.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try inner.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data { try inner.sign(message, account: account) }
    func removeKey(account: String) throws { try inner.removeKey(account: account) }
    func promoteKey(from: String, to: String, expecting: Data) throws {
        if failing.withLock({ $0 }) { throw Refused() }
        try inner.promoteKey(from: from, to: to, expecting: expecting)
    }
}

/// Keys whose `removeKey` always fails.
private final class FailingRemove: DeviceKeys {
    let inner = MemoryDeviceKeys()
    struct Refused: Error {}

    func makeKey(account: String) throws -> Data { try inner.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try inner.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data { try inner.sign(message, account: account) }
    func removeKey(account: String) throws { throw Refused() }
    func promoteKey(from: String, to: String, expecting: Data) throws { try inner.promoteKey(from: from, to: to, expecting: expecting) }
}

@Test func a723_endsAtAtTheLimitAndOnePast() {
    let received = Date(timeIntervalSince1970: 1_794_400_000)
    let ttlMs = UInt64(Limits.pairOfferTTL * 1000)
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 0, expiresMs: ttlMs) == received.addingTimeInterval(Limits.pairOfferTTL))
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 0, expiresMs: ttlMs + 1) == received.addingTimeInterval(Limits.pairOfferTTL))
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 0, expiresMs: ttlMs - 1) == received.addingTimeInterval(TimeInterval(ttlMs - 1) / 1000))
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: 10, expiresMs: 11) == received.addingTimeInterval(0.001), "one past equal")
    #expect(PairingFile.endsAt(receivedAt: received, hostTimeMs: UInt64.max, expiresMs: 0) == received)
}

@Test func a723_storePendingWithNoFileWritesNothing() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    // No file at all: neither call may write one (a forgotten or paired request).
    #expect(throws: PairingFileNotThisRequest.self) { try file.storePending(pending(), in: one, receivedAt: Date()) }
    #expect(throws: PairingFileNotThisRequest.self) { try file.markCanceling(one) }
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test func a723_saveMarksNotInBackup() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("Pitwall/pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    let one = try request(keys: keys)
    try file.save(one)
    try file.save(one)
    let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true, "the mark is set again after the rename")
}

@Test func a723_loadRefusesBadFields() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    let text = try String(contentsOf: url, encoding: .utf8)
    let pairKey = KeyProofs.hex(one.pairKey)

    // A pair key that is not hex: an error that does not show the value.
    try Data(text.replacingOccurrences(of: pairKey, with: "zz" + pairKey.dropFirst(2)).utf8).write(to: url)
    do {
        _ = try file.load()
        Issue.record("a pair key that is not hex must not load")
    } catch {
        let said = String(describing: error)
        #expect(said.contains("pairKey"))
        #expect(!said.contains(pairKey.dropFirst(2)), "never a secret in an error text")
    }

    // Hex of odd length.
    try Data(text.replacingOccurrences(of: pairKey, with: pairKey + "0").utf8).write(to: url)
    #expect(throws: PairingFileFormatError.self) { try file.load() }

    // A field that is missing.
    try Data(text.replacingOccurrences(of: "\"pairKey\"", with: "\"other\"").utf8).write(to: url)
    #expect(throws: (any Error).self) { try file.load() }

    // A bad address of the pending.
    let address = KeyProofs.hex(Data([100, 64, 0, 1]))
    try Data(text.replacingOccurrences(of: "\"\(address)\"", with: "\"x\"").utf8).write(to: url)
    #expect(throws: PairingFileFormatError.self) { try file.load() }
}

@Test func a723_loadWithNoFolderIsNil() throws {
    let file = PairingFile(url: folder().appendingPathComponent("a/b/pairing.json"))
    #expect(try file.load() == nil)
}

@Test func a723_forgetPassesAKeyError() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = FailingRemove()
    let one = try request(keys: keys)
    try file.save(one)
    #expect(throws: FailingRemove.Refused.self) { try file.forget(one, keys: keys) }
}

@Test func a723_crashAtPromoteRunsAgain() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = FailingPromote()
    let old = try oldRecord()
    try records.save([old])
    let oldKey = try keys.makeKey(account: old.id)
    var one = try request(keys: keys, pairAgainOf: old.id)
    one.pending = pending()
    try file.save(one)

    // Step 2 fails: the record is saved, the key and the file stay.
    #expect(throws: FailingPromote.Refused.self) { try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" }) }
    #expect(try records.load().count == 1)
    #expect(try keys.publicKey(account: old.id) == oldKey)
    #expect(try keys.publicKey(account: one.account) == one.publicKey)
    #expect(try file.load() == one)

    keys.failing.withLock { $0 = false }
    let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" })
    #expect(try records.load() == [record])
    #expect(record.colorHex == old.colorHex && record.name == old.name)
    #expect(try keys.publicKey(account: old.id) == one.publicKey)
    #expect(try keys.publicKey(account: one.account) == nil)
    #expect(try file.load() == nil)
}

@Test func a723_brokenRecordsChangeNothing() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let hosts = dir.appendingPathComponent("hosts.json")
    let records = HostRecordFile(url: hosts)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    try Data("{ not json".utf8).write(to: hosts)
    #expect(throws: (any Error).self) { try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" }) }
    #expect(try file.load() == one, "pairing.json stays for the next start")
    #expect(try Data(contentsOf: hosts) == Data("{ not json".utf8))
}

@Test func a723_pairAgainOfAGoneRecordMakesOne() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    let gone = PitwallID.make()
    var one = try request(keys: keys, pairAgainOf: gone)
    one.pending = pending()
    try file.save(one)
    let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(record.id == gone)
    #expect(record.name == "Studio upstairs" && record.shortName == "Studio" && record.colorHex == "#60a5fa")
    #expect(try records.load() == [record])
    #expect(try keys.publicKey(account: gone) == one.publicKey)
}

@Test func a723_shortNameAtTheLimitAndOnePast() throws {
    let cases: [(String, String)] = [
        ("Abcdefgh rest", "Abcdefgh"),
        ("Abcdefghi rest", "Abcdefgh"),
        ("Abc", "Abc"),
        ("  Lead space", "Lead"),
        ("Lead\tspace", "Leadspac"),
        ("\u{00E9}t\u{00E9}\u{00E9}t\u{00E9}\u{00E9}t\u{00E9} x", "\u{00E9}t\u{00E9}\u{00E9}t\u{00E9}\u{00E9}t"),
    ]
    for (name, short) in cases {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
        let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
        let keys = MemoryDeviceKeys()
        var one = try request(keys: keys)
        one.pending = pending(hostName: name)
        let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
        #expect(record.shortName == short, "\(name)")
        #expect(record.name == PairLink.cleanName(name), "a tab is a forbidden scalar: it goes")
    }
}

@Test func a723_nameCutAtDeviceNameMax() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending(hostName: String(repeating: "a", count: Limits.deviceNameMax + 1))
    let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(record.name.unicodeScalars.count == Limits.deviceNameMax)
}

// MARK: - Second round: the findings of the check of A723

/// Keys that count the calls of `promoteKey`.
private final class CountingKeys: DeviceKeys {
    let inner = MemoryDeviceKeys()
    let promotes = OSAllocatedUnfairLock(initialState: 0)

    func makeKey(account: String) throws -> Data { try inner.makeKey(account: account) }
    func publicKey(account: String) throws -> Data? { try inner.publicKey(account: account) }
    func sign(_ message: Data, account: String) throws -> Data { try inner.sign(message, account: account) }
    func removeKey(account: String) throws { try inner.removeKey(account: account) }
    func promoteKey(from: String, to: String, expecting: Data) throws {
        promotes.withLock { $0 += 1 }
        try inner.promoteKey(from: from, to: to, expecting: expecting)
    }
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

/// Finding 1: step 1 of 4.7 ran, the app ended, and the request then ends
/// in a forget. The record keeps its key, and the file goes.
@Test func a723_crashAfterStep1ThenForgetFirstPairing() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    let record = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    try file.save(one)  // the crash came before step 3

    try file.forget(one, keys: keys)
    #expect(try records.load() == [record])
    #expect(try keys.publicKey(account: one.recordID) == one.publicKey, "never a record whose key is gone")
    #expect(try file.load() == nil)
}

@Test func a723_crashAfterStep1ThenForgetPairAgain() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = FailingPromote()
    let old = try oldRecord()
    try records.save([old])
    _ = try keys.makeKey(account: old.id)
    var one = try request(keys: keys, pairAgainOf: old.id)
    one.pending = pending()
    try file.save(one)
    // Step 1 ran, step 2 did not: the app ended there.
    #expect(throws: FailingPromote.Refused.self) { try file.paired(one, records: records, keys: keys, colorFor: { _ in "#000000" }) }
    keys.failing.withLock { $0 = false }

    try file.forget(one, keys: keys)
    let saved = try records.load()
    #expect(saved.count == 1)
    #expect(saved.first?.deviceID == one.deviceID)
    #expect(saved.first?.hostKey == KeyProofs.hex(try #require(one.pending).hostKey))
    #expect(try keys.publicKey(account: old.id) == one.publicKey, "the key that the record names is the key of the request")
    #expect(try keys.publicKey(account: one.account) == nil)
    #expect(try file.load() == nil)
}

/// Finding 2: a stale request never writes `ends_at` again.
@Test func a723_staleStorePendingKeepsEndsAt() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let start = try request(keys: keys)
    try file.save(start)
    let received = Date(timeIntervalSince1970: 1_794_400_010)
    let stored = try file.storePending(pending(), in: start, receivedAt: received)
    let again = try file.storePending(pending(), in: start, receivedAt: received.addingTimeInterval(500))
    #expect(again == stored)
    #expect(try file.load() == stored)
    #expect(try file.load()?.endsAt == received.addingTimeInterval(300))
}

@Test func a723_staleMarkCancelingKeepsPending() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let start = try request(keys: keys)
    try file.save(start)
    let stored = try file.storePending(pending(), in: start, receivedAt: Date(timeIntervalSince1970: 1_794_400_010))
    let canceling = try file.markCanceling(start)
    #expect(canceling.canceling)
    #expect(canceling.pending == stored.pending && canceling.endsAt == stored.endsAt)
    #expect(try file.load() == canceling)
    #expect(try file.markCanceling(start) == canceling, "twice changes nothing")
}

@Test func a723_lateWritesDoNotResurrect() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()

    // Paired, then a Cancel that was already on its way.
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    _ = try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(throws: PairingFileNotThisRequest.self) { try file.markCanceling(one) }
    #expect(!exists(url))
    try file.forget(one, keys: keys)
    #expect(try keys.publicKey(account: one.recordID) == one.publicKey, "the record keeps its key")

    // Forgotten, then a late pending.
    let two = try request(keys: keys)
    try file.save(two)
    try file.forget(two, keys: keys)
    #expect(throws: PairingFileNotThisRequest.self) { try file.storePending(pending(), in: two, receivedAt: Date()) }
    #expect(!exists(url))

    // Forgotten, then a late paired: no record whose key is gone.
    var three = try request(keys: keys)
    three.pending = pending()
    try file.save(three)
    try file.forget(three, keys: keys)
    #expect(throws: DeviceKeysError.noKey(account: three.account)) {
        try file.paired(three, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    }
    #expect(try records.load().count == 1)
}

@Test func a723_otherRequestInFileIsNotWritten() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let one = try request(keys: keys)
    try file.save(one)
    var other = one
    other.deviceID = PitwallID.make()
    #expect(throws: PairingFileNotThisRequest.self) { try file.storePending(pending(), in: other, receivedAt: Date()) }
    #expect(throws: PairingFileNotThisRequest.self) { try file.markCanceling(other) }
    var otherNonce = one
    otherNonce.clientNonce = Data(repeating: 4, count: Limits.authNonceBytes)
    #expect(throws: PairingFileNotThisRequest.self) { try file.markCanceling(otherNonce) }
    #expect(try file.load() == one)
}

/// Finding 3: nothing left after the name rule gives `host`.
@Test func a723_emptyNameAfterCleaningIsHost() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending(hostName: "\u{200B}\u{202E}")
    let record = try file.paired(one, records: HostRecordFile(url: dir.appendingPathComponent("hosts.json")), keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(record.name == "host" && record.shortName == "host")
}

/// Finding 4: every field is checked at a load; a file that fails is moved aside.
@Test func a723_loadRefusesEachBadField() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let broken = dir.appendingPathComponent("pairing.json.broken")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    let good = try Data(contentsOf: url)

    func refused(_ field: String, _ change: (inout [String: Any]) -> Void) throws {
        var object = try #require(try JSONSerialization.jsonObject(with: good) as? [String: Any])
        change(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        do {
            _ = try file.load()
            Issue.record("a file with a bad \(field) must not load")
        } catch let error as PairingFileFormatError {
            #expect(error.field == field)
        }
        #expect(!exists(url) && exists(broken), "moved aside: \(field)")
        #expect(try file.load() == nil, "the app goes on as with no request")
    }
    func inPending(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { object in
            var inner = object["pending"] as? [String: Any] ?? [:]
            change(&inner)
            object["pending"] = inner
        }
    }

    try refused("host") { $0["host"] = "evil.example" }
    try refused("host") { $0["host"] = "8.8.8.8" }
    try refused("host") { $0["host"] = "[100.64.0.1]" }
    try refused("host") { $0["host"] = "100.064.0.1" }
    try refused("port") { $0["port"] = 0 }
    try refused("port") { $0["port"] = 65536 }
    try refused("pairKey") { $0["pairKey"] = "01" }
    try refused("kind") { $0["kind"] = 99 }
    try refused("account") { $0["account"] = "someone-else" }
    try refused("account") { $0["pairAgain"] = true }
    try refused("recordID") { $0["recordID"] = "X" }
    try refused("deviceID") { $0["deviceID"] = (($0["deviceID"] as? String) ?? "").uppercased() }
    try refused("phoneName") { $0["phoneName"] = "" }
    try refused("phoneName") { $0["phoneName"] = "a\u{200B}b" }
    try refused("phoneName") { $0["phoneName"] = String(repeating: "a", count: Limits.deviceNameMax + 1) }
    try refused("shownName") { $0["shownName"] = "a\u{202E}b" }
    try refused("publicKey") { $0["publicKey"] = String(repeating: "04", count: Limits.p256PublicKeyBytes - 1) }
    try refused("publicKey") { $0["publicKey"] = String(repeating: "04", count: Limits.p256PublicKeyBytes) }
    try refused("clientNonce") { $0["clientNonce"] = String(repeating: "03", count: Limits.authNonceBytes - 1) }
    try refused("proof") { $0["proof"] = String(repeating: "05", count: Limits.pairProofBytes + 1) }
    try refused("pending.hostID", inPending { $0["hostID"] = "nope" })
    try refused("pending.hostName", inPending { $0["hostName"] = "" })
    try refused("pending.hostName", inPending { $0["hostName"] = String(repeating: "a", count: Limits.deviceNameMax + 1) })
    try refused("pending.hostKey", inPending { $0["hostKey"] = String(repeating: "04", count: Limits.p256PublicKeyBytes) })
    try refused("pending.hostNonce", inPending { $0["hostNonce"] = "07" })
    try refused("pending.addresses", inPending { $0["addresses"] = [String]() })
    try refused("pending.addresses", inPending { $0["addresses"] = Array(repeating: "64400001", count: Limits.pairAddressesMax + 1) })
    try refused("pending.addresses", inPending { $0["addresses"] = ["6440000101"] })
    try refused("pending.proof", inPending { $0["proof"] = "09" })
}

@Test func a723_limitsAtTheirLimitLoad() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    for port in [1, 65535] {
        var one = try request(keys: keys)
        one.port = port
        var frame = PWPairPending()
        let base = pending(hostName: String(repeating: "a", count: Limits.deviceNameMax))
        frame.hostID = base.hostID
        frame.hostName = base.hostName
        frame.hostKey = base.hostKey
        frame.hostNonce = base.hostNonce
        frame.addresses = Array(repeating: Data([100, 64, 0, 1]), count: Limits.pairAddressesMax)
        frame.hostTimeMs = base.hostTimeMs
        frame.expiresMs = base.expiresMs
        frame.proof = base.proof
        one.pending = PairingPending(frame)
        try file.save(one)
        #expect(try file.load() == one)
    }
    var loopback = try request(keys: keys)
    loopback.host = "::1"
    try file.save(loopback)
    #expect(try file.load() == loopback, "a loopback literal loads (the Simulator)")
}

@Test func a723_saveRefusesWhatLoadRefuses() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.account = PitwallID.make()
    #expect(throws: PairingFileFormatError.self) { try file.save(one) }
    #expect(throws: PairingFileFormatError.self) { try file.forget(one, keys: keys) }
    #expect(!exists(url))
}

/// Finding 5: a file that does not parse is moved aside, and the key that
/// it names goes at the next forget, unless a record uses it.
@Test func a723_brokenFileKeyIsRemovedLater() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let broken = dir.appendingPathComponent("pairing.json.broken")
    let file = PairingFile(url: url)
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    let lost = try request(keys: keys)
    try file.save(lost)
    let text = try String(contentsOf: url, encoding: .utf8)
    let bad = Data(text.replacingOccurrences(of: KeyProofs.hex(lost.proof), with: "05").utf8)
    try bad.write(to: url)
    #expect(throws: PairingFileFormatError.self) { try file.load() }
    #expect(try Data(contentsOf: broken) == bad, "one named copy, so nothing is lost for a look")
    #expect(try file.load() == nil)
    #expect(try keys.publicKey(account: lost.account) != nil)

    let next = try request(keys: keys)
    try file.save(next)
    try file.forget(next, keys: keys)
    #expect(try keys.publicKey(account: lost.account) == nil, "the key of the broken request goes")

    // A copy whose account a record uses keeps that key.
    let kept = try oldRecord()
    try records.save([kept])
    let keptKey = try keys.makeKey(account: kept.id)
    try Data(#"{"account":"\#(kept.id)"}"#.utf8).write(to: url)
    #expect(throws: PairingFileFormatError.self) { try file.load() }
    var third = try request(keys: keys)
    third.pending = pending()
    try file.save(third)
    _ = try file.paired(third, records: records, keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(try keys.publicKey(account: kept.id) == keptKey)

    // A copy that is not JSON names no account: nothing goes, no error.
    try Data("{ not json".utf8).write(to: url)
    #expect(throws: PairingFileFormatError.self) { try file.load() }
    let fourth = try request(keys: keys)
    try file.save(fourth)
    try file.forget(fourth, keys: keys)
    #expect(try keys.publicKey(account: kept.id) == keptKey)
}

/// Findings 7 and 8: both files get the protection class and "not in a
/// backup" at every save.
@Test func a723_bothFilesAreMarked() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let hosts = dir.appendingPathComponent("hosts.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey, .fileProtectionKey])
    #expect(values.isExcludedFromBackup == true)
    #expect(values.fileProtection == .completeUntilFirstUserAuthentication)
    _ = try file.paired(one, records: HostRecordFile(url: hosts), keys: keys, colorFor: { _ in "#60a5fa" })
    let hostValues = try hosts.resourceValues(forKeys: [.isExcludedFromBackupKey, .fileProtectionKey])
    #expect(hostValues.isExcludedFromBackup == true)
    #expect(hostValues.fileProtection == .completeUntilFirstUserAuthentication)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["hosts.json"], "no temporary file stays")
}

/// Finding 11: a decode error shows the name of a field, never a character of a value.
@Test func a723_decodeErrorShowsNoValue() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pairKey = Data(repeating: 0xab, count: 32)
    try file.save(one)
    let text = try String(contentsOf: url, encoding: .utf8)
    let pairKey = KeyProofs.hex(one.pairKey)
    let damaged = [
        text.replacingOccurrences(of: "\"\(pairKey)\"", with: pairKey),
        text.replacingOccurrences(of: "\"\(pairKey)\"", with: "true"),
        String(text.prefix(text.count / 2)),
        "",
    ]
    for bad in damaged {
        try Data(bad.utf8).write(to: url)
        do {
            _ = try file.load()
            Issue.record("a damaged file must not load")
        } catch let error as PairingFileFormatError {
            let said = String(describing: error)
            #expect(said.hasPrefix("pairing.json: the field "))
            #expect(!said.contains("'") && !said.contains("ab"), "no character of a value: \(said)")
        }
    }
}

/// Finding 9, M04: a save is a new file and a rename, never a write in place.
@Test func a723_saveIsANewFile() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("pairing.json")
    let link = dir.appendingPathComponent("link")
    let file = PairingFile(url: url)
    let keys = MemoryDeviceKeys()
    let one = try request(keys: keys)
    try file.save(one)
    let before = try Data(contentsOf: url)
    try FileManager.default.linkItem(at: url, to: link)
    var two = one
    two.canceling = true
    try file.save(two)
    #expect(try Data(contentsOf: link) == before, "the old file is untouched")
    #expect(try file.load() == two)
}

/// Finding 9, M07: a file that cannot be removed is an error of `forget`
/// and `paired`, never a success.
@Test func a723_removeFailureIsAnError() throws {
    let dir = folder()
    let locked = dir.appendingPathComponent("p")
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        try? FileManager.default.removeItem(at: dir)
    }
    let url = locked.appendingPathComponent("pairing.json")
    let file = PairingFile(url: url)
    let records = HostRecordFile(url: dir.appendingPathComponent("hosts.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)

    #expect(throws: (any Error).self) { try file.paired(one, records: records, keys: keys, colorFor: { _ in "#60a5fa" }) }
    #expect(exists(url))

    let two = try request(keys: keys)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    try file.save(two)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    #expect(throws: (any Error).self) { try file.forget(two, keys: keys) }
    // Finding 6: the key goes first; the request left has no key, and the
    // next forget finishes it.
    #expect(try keys.publicKey(account: two.account) == nil)
    #expect(try file.load() == two)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    try file.forget(two, keys: keys)
    #expect(try file.load() == nil)
}

/// Finding 6: when the key cannot be removed, the file stays, so the request
/// is never lost with its key still there.
@Test func a723_forgetKeepsTheFileWhenTheKeyStays() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = FailingRemove()
    let one = try request(keys: keys)
    try file.save(one)
    #expect(throws: FailingRemove.Refused.self) { try file.forget(one, keys: keys) }
    #expect(try file.load() == one)
}

/// Finding 9, M13: the short name counts scalars, not characters.
@Test func a723_shortNameCountsScalars() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    var one = try request(keys: keys)
    one.pending = pending(hostName: String(repeating: "e\u{301}", count: 5) + " x")
    let record = try file.paired(one, records: HostRecordFile(url: dir.appendingPathComponent("hosts.json")), keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(Array(record.shortName.unicodeScalars) == Array(String(repeating: "e\u{301}", count: 4).unicodeScalars))
}

/// Finding 9, M24: a first pairing moves no key.
@Test func a723_firstPairingPromotesNothing() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = CountingKeys()
    var one = try request(keys: keys)
    one.pending = pending()
    try file.save(one)
    _ = try file.paired(one, records: HostRecordFile(url: dir.appendingPathComponent("hosts.json")), keys: keys, colorFor: { _ in "#60a5fa" })
    #expect(keys.promotes.withLock { $0 } == 0)
}
