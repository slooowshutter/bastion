import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A7: the corners that the acceptance tests do not reach.

/// One record, for the extra tests.
private func a07_record(_ name: String, _ endpoint: HostRecord.Endpoint) -> HostRecord {
    HostRecord(
        id: BastionID.make(), name: name, shortName: String(name.prefix(4)),
        colorHex: "#4ade80", endpoint: endpoint, deviceID: BastionID.make())
}

/// A file in a folder of its own, removed after the test.
private func a07_folder(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("bastion-a07-\(name)-\(UUID().uuidString)")
}

@Test func a07_aFieldFromANewerBuildStillLoads() throws {
    let folder = a07_folder("unknown")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("hosts.json")

    let record = a07_record("Home Mac", .local(socketPath: "/tmp/pw/state/bastiond.sock"))
    let encoded = try JSONEncoder().encode([record])
    var records = try #require(try JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
    var first = try #require(records.first)
    // A field that this build does not know: a newer build wrote it.
    first["future_field"] = "a value this build never read"
    records[0] = first

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: records).write(to: url)

    #expect(try HostRecordFile(url: url).load() == [record])
}

@Test func a07_bothEndpointsSurviveTheFile() throws {
    let folder = a07_folder("endpoints")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = HostRecordFile(url: folder.appendingPathComponent("hosts.json"))

    let socket = "/tmp/pw/state/bastiond.sock"
    let url = try #require(URL(string: "ws://home-mac:7433/v1/socket"))
    let records = [
        a07_record("This Mac", .local(socketPath: socket)),
        a07_record("Home Mac", .webSocket(url: url)),
    ]
    try file.save(records)
    let loaded = try file.load()
    #expect(loaded == records)
    #expect(loaded[0].endpoint == .local(socketPath: socket))
    #expect(loaded[1].endpoint == .webSocket(url: url))
}
