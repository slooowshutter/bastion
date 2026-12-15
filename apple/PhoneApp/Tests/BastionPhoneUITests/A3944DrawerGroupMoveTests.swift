import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

/// Keep the test host's real handshake and stream. The test releases each
/// group reply separately, so a newer host event can arrive before it.
private struct MoveDialer44: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Held(base: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }

    private struct Held: Transport {
        let base: PhoneTestTransport
        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .setWorkspaceGroup = message.command.body {
                _ = try await base.host.answer(base.dial, message)
            } else {
                try await base.send(frame)
            }
        }
        func receive() async throws -> Data? { try await base.receive() }
        func close() async { await base.close() }
    }
}

@MainActor @Test func a3944_aMoveCannotReplayOrOutliveItsMenuAndOnlyEventsUpdateRows() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot()
    snapshot.workspaces[0].createdMs = 7
    snapshot.workspaceGroups = ["voice", "build"].map { id in
        .with { $0.groupID = id; $0.name = id.capitalized }
    }
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { MoveDialer44(host: host, endpoint: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let mover = PhoneDrawerGroupMover()
    func group() -> String? { model.hosts.first?.work.workspaces.first?.groupID }
    func choice(_ destination: String) -> PhoneDrawerGroupMove? {
        guard let source = PhoneDrawerGroups.live(model).first, source.current,
              let row = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()).first else { return nil }
        return PhoneDrawerGroupMove(row, on: source, to: destination)
    }
    func commands() async -> [BNCommand] {
        await host.messages.compactMap {
            if case .setWorkspaceGroup = $0.command.body { return $0.command }
            return nil
        }
    }
    func begin(_ move: PhoneDrawerGroupMove) async throws -> BNCommand {
        let count = await commands().count
        mover.start(move) { try await $0.perform(on: model) }
        await phoneEventually("one new move reached the Mac") { await commands().count == count + 1 }
        let sent = await commands()
        return try #require(sent.last)
    }
    func reply(_ command: BNCommand, _ result: BNCommandResult.OneOf_Result) async throws {
        var message = BNHostMessage()
        message.commandResult.commandID = command.commandID
        message.commandResult.result = result
        try await host.push(message)
        await phoneEventually("move ended") { mover.pending == nil }
    }
    func publish(_ space: BNWorkspace) async throws {
        try await host.pushHostEvent(.with { $0.workspaceUpserted = space })
        await phoneEventually("the stream changed the drawer") { group() == space.groupID }
    }

    await phoneEventually("current group menu") { choice("voice") != nil }
    let first = try #require(choice("voice"))
    let connection = try #require(model.connection(ofRecord: record.id))
    let pending = try await begin(first)
    // No view calls follow() here. The connection must discard this command itself.
    await host.dropAll()
    await phoneEventually("new socket for the same record") {
        guard let next = choice("voice") else { return false }
        return next.source.commandGeneration != first.source.commandGeneration && mover.pending == nil
    }
    let reconnected = try #require(choice("voice"))
    #expect(connection === model.connection(ofRecord: record.id))
    #expect(first.source.epoch == reconnected.source.epoch)
    #expect(mover.failure == PhoneDrawerGroupMove.disconnected.message)
    await #expect(throws: PhoneDrawerGroupMove.disconnected) { try await first.perform(on: model) }
    #expect(await commands() == [pending])

    model.add(record)
    await phoneEventually("replacement connection") { choice("voice") != nil }
    #expect(connection !== model.connection(ofRecord: record.id))
    await #expect(throws: PhoneDrawerGroupMove.disconnected) { try await reconnected.perform(on: model) }
    #expect(await commands() == [pending])

    var space = snapshot.workspaces[0]
    space.groupID = "voice"
    let add = try await begin(try #require(choice("voice")))
    try await reply(add, .workspace(space))
    #expect(mover.failure == nil && group() == "")
    try await publish(space)
    #expect(choice("voice") == nil)
    let clear = try await begin(try #require(choice("")))
    space.groupID = ""
    try await publish(space)
    try await reply(clear, .workspace(space))
    #expect(mover.failure == nil && choice("") == nil)

    let denied = try await begin(try #require(choice("voice")))
    try await reply(denied, .error(.with { $0.code = .notFound; $0.message = "This group was removed" }))
    #expect(mover.failure == "This group was removed" && group() == "")
    let late = try await begin(try #require(choice("voice")))
    space.groupID = "build"
    try await publish(space)
    space.groupID = "voice"
    try await reply(late, .workspace(space))
    #expect(mover.failure != nil && group() == "build")

    let removed = try await begin(try #require(choice("voice")))
    try await host.pushHostEvent(.with { $0.workspaceGroupRemoved.id = "voice" })
    await phoneEventually("target removed") { choice("voice") == nil }
    try await reply(removed, .workspace(space))
    #expect(mover.failure != nil && group() == "build")
    let sent = await commands()
    #expect(sent.map(\.setWorkspaceGroup.groupID) == ["voice", "voice", "", "voice", "voice", "voice"])
    #expect(sent.allSatisfy { $0.setWorkspaceGroup.workspaceID == space.workspaceID })
}
