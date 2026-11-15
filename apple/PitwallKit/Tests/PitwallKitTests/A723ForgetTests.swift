import Foundation
import Testing

@testable import PitwallKit

// `PairingFile.forget` while a newer request holds the file (card A707,
// second round): the file and the key of the newer request stay.

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-a723f-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try HostRecordFile(url: url.appendingPathComponent("hosts.json")).save([])
    return url
}

private func make(_ file: PairingFile, keys: MemoryDeviceKeys, pairAgainOf record: String? = nil) throws -> PairingRequest {
    try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "100.64.0.1", port: 7433, pairAgainRecordID: record,
        keys: keys, file: file, now: Date())
}

@Test func a723_forgetOfItsOwnRequestRemovesFileAndKey() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let one = try make(file, keys: keys)
    try file.forget(one, keys: keys)
    #expect(try file.load() == nil)
    #expect(try keys.publicKey(account: one.account) == nil)
}

@Test func a723_forgetLeavesANewerRequest() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let old = try make(file, keys: keys)
    let new = try make(file, keys: keys)
    // The session of the old request ends late, and forgets it.
    try file.forget(old, keys: keys)
    #expect(try file.load() == new, "the newer request stays")
    #expect(try keys.publicKey(account: new.account) == new.publicKey)
    #expect(try keys.publicKey(account: old.account) == nil, "the old key went when the new request was made")
}

@Test func a723_forgetLeavesTheSharedAccountOfANewerPairAgain() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let recordID = PitwallID.make()
    let old = try make(file, keys: keys, pairAgainOf: recordID)
    let new = try make(file, keys: keys, pairAgainOf: recordID)
    #expect(old.account == new.account, "both use <record id>.new")
    try file.forget(old, keys: keys)
    #expect(try file.load() == new)
    #expect(try keys.publicKey(account: new.account) == new.publicKey, "the key of the newer request stays")
    // The newer request is forgotten in its turn: then both go.
    try file.forget(new, keys: keys)
    #expect(try file.load() == nil)
    #expect(try keys.publicKey(account: new.account) == nil)
}

@Test func a723_forgetWithNoFileRemovesTheKey() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = PairingFile(url: dir.appendingPathComponent("pairing.json"))
    let keys = MemoryDeviceKeys()
    let one = try make(file, keys: keys)
    try FileManager.default.removeItem(at: dir.appendingPathComponent("pairing.json"))
    try file.forget(one, keys: keys)
    #expect(try keys.publicKey(account: one.account) == nil, "no newer request uses the account")
}
