import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A7, the part in BastionKit: host records and the
// token store.

private func record(_ name: String, _ endpoint: HostRecord.Endpoint) -> HostRecord {
    HostRecord(id: BastionID.make(), name: name, shortName: String(name.prefix(4)), colorHex: "#4ade80", endpoint: endpoint, deviceID: BastionID.make())
}

@Test func a07_hostRecordsSurviveTheFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a07-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = HostRecordFile(url: folder.appendingPathComponent("nested/hosts.json"))

    #expect(try file.load() == [], "a missing file is an empty list")

    let records = [
        record("This Mac", .local(socketPath: "/tmp/pw/state/bastiond.sock")),
        record("Home Mac", .webSocket(url: URL(string: "ws://home-mac:7433/v1/socket")!)),
    ]
    try file.save(records)
    #expect(try file.load() == records)

    try file.save([records[1]])
    #expect(try file.load() == [records[1]], "save replaces the file")
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("nested").path)
    #expect(leftovers == ["hosts.json"], "no temporary file stays behind: \(leftovers)")
}

@Test func a07_aBrokenHostFileIsAnErrorAndStaysAsItIs() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a07-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("hosts.json")
    try Data("{ not json".utf8).write(to: url)
    #expect(throws: (any Error).self) { try HostRecordFile(url: url).load() }
    #expect(try Data(contentsOf: url) == Data("{ not json".utf8))
}

@Test func a07_theHostFileHoldsNoToken() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a07-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = HostRecordFile(url: folder.appendingPathComponent("hosts.json"))
    try file.save([record("Home Mac", .webSocket(url: URL(string: "ws://home-mac:7433/v1/socket")!))])
    let text = try String(contentsOf: folder.appendingPathComponent("hosts.json"), encoding: .utf8)
    #expect(!text.lowercased().contains("token"), "a host record has no field for a token")
}

// The sandbox of a builder cannot reach the Keychain (IMPLEMENTATION.md
// section 3). There the test is left out, and the lead runs it.
@Test(.enabled(if: ProcessInfo.processInfo.environment["BASTION_SANDBOX"] != "1"))
func a07_tokensLiveInTheKeychain() throws {
    let store = KeychainTokenStore(service: "com.marclamy.bastion.tests.\(UUID().uuidString)")
    let host = BastionID.make()
    let other = BastionID.make()
    defer {
        try? store.setToken(nil, forHost: host)
        try? store.setToken(nil, forHost: other)
    }
    #expect(try store.token(forHost: host) == nil)
    try store.setToken("first-token", forHost: host)
    #expect(try store.token(forHost: host) == "first-token")
    try store.setToken("second-token", forHost: host)
    #expect(try store.token(forHost: host) == "second-token", "a new token replaces the old one")
    try store.setToken("other-token", forHost: other)
    #expect(try store.token(forHost: host) == "second-token", "each host has its own token")
    try store.setToken(nil, forHost: host)
    #expect(try store.token(forHost: host) == nil)
    try store.setToken(nil, forHost: host)  // to remove nothing is no error
    #expect(try store.token(forHost: other) == "other-token")
}
