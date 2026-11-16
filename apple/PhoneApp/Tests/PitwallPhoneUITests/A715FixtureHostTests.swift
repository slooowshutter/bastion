import CryptoKit
import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Acceptance tests of card A715: fixture mode (CONTRACTS-7.md 9.3). The
// fixture host answers a keyed connection from the sample data of card A701,
// so `--fixture` runs the real path. They run bodies of A707 and A709 (built
// before) and of A715 only; the terminal bytes of the fixture are checked by
// card A717. Each test first asks `FixtureHost`, so before the card it stops
// at `notBuilt("A715")`.

@MainActor @Test func a715_fixtureRunsTheRealPath() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready with its workspaces") {
        model.hosts.first?.state == .ready && !(model.hosts.first?.work.workspaces.isEmpty ?? true)
    }
    let host = try #require(model.hosts.first)
    #expect(model.hosts.map(\.record) == [FixtureHost.record])
    #expect(host.work.workspaces.map(\.workspaceID).sorted() == PhoneSample.workspaces.map(\.id).sorted(), "the IDs of the sample")
    for sample in PhoneSample.workspaces {
        let space = host.work.workspaces.first { $0.workspaceID == sample.id }
        #expect(space?.name == sample.name)
        #expect(space?.branch == sample.branch)
    }
    #expect(host.work.organizations.map(\.name) == [PhoneSample.organization])
    let tabs = host.work.chats(ofWorkspace: PhoneSample.chatWorkspace.id)
    #expect(tabs.map(\.chatID) == PhoneChatSample.tabs.map(\.id))
    #expect(tabs.map(\.title) == PhoneChatSample.tabs.map(\.title))
    #expect(host.host.terminals.map(\.id) == PhoneTerminalSample.tabs.map(\.id))

    // The chat of the sample, with its approval.
    model.watchChat(PhoneChatSample.tabs[0].id, on: host.record.id)
    await phoneEventually("the sample approval") { model.chat?.state.approvals.count == 1 }
    #expect(model.chat?.state.approvals.first?.request.toolName == "Bash")

    // A command is answered.
    try await model.send("hello")
    await model.stop()
}

@MainActor @Test func a715_fixtureIsKeyed() async throws {
    let record = FixtureHost.record
    #expect(record.id == FixtureHost.recordID)
    #expect(record.name == "Home Mac")
    #expect(record.firstHostID == FixtureHost.hostID)
    #expect(record.hostKey == FixtureHost.hostKeyHex)
    guard case .webSocket(let url) = record.endpoint else {
        Issue.record("the fixture record has no WebSocket endpoint")
        return
    }
    #expect(url == FixtureHost.endpoint)
    #expect(url.host == "127.0.0.1" && url.port == Limits.portStable)

    // The constants are the pair `host` of tests/fixtures/keys/vectors.json.
    let scalar = try #require(KeyProofs.bytes(hex: FixtureHost.hostScalarHex))
    let hostKey = try #require(KeyProofs.bytes(hex: FixtureHost.hostKeyHex))
    #expect(try P256.Signing.PrivateKey(rawRepresentation: scalar).publicKey.x963Representation == hostKey)

    // A keyed connection with the pinned key of the record reaches ready:
    // the fixture signs its challenge with that key and lists 127.0.0.1.
    let keys = try FixtureHost.keys()
    #expect(try keys.publicKey(account: FixtureHost.recordID) != nil)
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: FixtureHost.hostID, hostKey: hostKey,
        keys: keys, hasTailnet: { true })
    let connection = Connection(dialer: FixtureDialer(), keyed: credentials, timing: phoneTestTiming)
    let drain = Task { for await _ in connection.events {} }
    await connection.start()
    await phoneEventually("welcome of version 2") { await connection.connectionVersion == 2 }
    #expect(await connection.hostRow == nil)
    await connection.stop()
    drain.cancel()
}

@Test func a715_fixtureFolderStartsClean() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let left = temp.url.appendingPathComponent("fixture/pairing.json")
    try FileManager.default.createDirectory(at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("left by an older start".utf8).write(to: left)
    let folder = try FixtureHost.folder(in: temp.url)
    #expect(folder.url.standardizedFileURL.path == temp.url.appendingPathComponent("fixture").standardizedFileURL.path)
    #expect(!FileManager.default.fileExists(atPath: left.path), "what an older start left is removed")
    #expect(try folder.records.load().map(\.id) == [FixtureHost.recordID])
    #expect(FixtureHost.parent.path.hasPrefix(FileManager.default.temporaryDirectory.path), "a temporary folder")
}
