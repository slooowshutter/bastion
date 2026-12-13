import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3144Groups() -> [BNWorkspaceGroup] {
    ["voice", "build", "refused", "wrong", "held"].enumerated().map { index, id in
        .with {
            $0.groupID = id
            $0.name = id.capitalized
            $0.position = .init(index)
        }
    }
}

@MainActor @Test func a3144_hostOrderPinsUnknownGroupsAndDoneStaySeparate() throws {
    var host = NeedsYouChiefSample.host
    host.record.id = "home"
    host.work.workspaceGroups = a3144Groups()
    let first = PhoneDrawerGroups(host, machine: "Home", connection: nil)
    host.record.id = "office"
    let other = PhoneDrawerGroups(host, machine: "Office", connection: nil)
    func row(_ record: String, _ id: String, _ group: String, done: Bool = false) -> PhoneDrawerRow {
        var space = PhoneSample.chatWorkspace
        space.id = id
        return PhoneDrawerRow(recordID: record, workspace: space, projectID: "repo", stage: done ? .merged : .building,
                              chats: [], groupID: group)
    }
    let pinned = row("home", "pinned", "voice")
    let unknown = row("home", "lost", "deleted")
    let rows = [pinned, row("office", "one", "build"), row("home", "one", "build"),
                row("home", "two", "voice"), row("home", "old", "voice", done: true), unknown,
                row("home", "empty", ""), row("office", "old", "", done: true)]
    var values = PhoneDrawerValues(rows: rows, pinned: [pinned.id])
    #expect(!values.hasGroups)
    values.groupHosts = [first, other]
    #expect(values.hasGroups)
    let groups = values.grouped(rows)
    #expect(Set(groups.map(\.id)).count == groups.count)
    #expect(groups.map(\.title) == ["Voice · 1 · Home", "Build · 1 · Home", "No group · 2 · Home",
                                   "Build · 1 · Office", "Done · 1 · Home", "Done · 1 · Office"])
    #expect(groups.flatMap(\.rows).map(\.workspace.id) == ["two", "one", "lost", "empty", "one", "old", "old"])
    #expect(values.grouped([unknown]).first?.rows == [unknown])
    #expect(first.selection(unknown) == "")
    #expect(PhoneDrawerGroupMove(pinned, on: first, to: "voice") == nil)
    #expect(PhoneDrawerGroupMove(pinned, on: other, to: "build") == nil)
    #expect(PhoneDrawerGroupMove(pinned, on: first, to: "removed") == nil)
    #expect(PhoneDrawerGroupMove(pinned, on: first, to: "") != nil)
}

/// Keep the scripted host's handshake and wire. Only the group command needs
/// a different reply, followed by its workspace event.
private struct A3144Transport: Transport {
    let base: PhoneTestTransport

    func send(_ frame: Data) async throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command)? = message.body, case .setWorkspaceGroup(let change)? = command.body else {
            try await base.send(frame)
            return
        }
        _ = try await base.host.answer(base.dial, message)
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        var space = phoneSnapshot().workspaces[0]
        space.groupID = change.groupID
        switch change.groupID {
        case "held": return
        case "refused":
            reply.commandResult.error.code = .notFound
            reply.commandResult.error.message = "This group was removed"
        case "wrong":
            reply.commandResult.workspace = space
            reply.commandResult.workspace.workspaceID = "different"
        default:
            reply.commandResult.workspace = space
            try await base.host.pushHostEvent(.with { $0.workspaceUpserted = space })
        }
        await base.wire.push(try FrameCodec.encode(reply))
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() async { await base.close() }
}

private struct A3144Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A3144Transport(base: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }
}

@MainActor @Test func a3144_movesClearRepeatRefusalStaleTargetsAndDisconnectOnTheActualConnection() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.workspaceGroups = a3144Groups()
    var records: [HostRecord] = []
    for (name, host) in [("home", home), ("office", office)] {
        await host.set(snapshot: snapshot)
        let url = try #require(URL(string: "ws://127.0.0.1:\(name == "home" ? 7433 : 7434)/v1/socket"))
        records.append(try await pairedRecord(id: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A3144Dialer(host: $0.port == 7434 ? office : home, endpoint: $0) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("paired hosts") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    #expect(Set(PhoneDrawerGroups.live(model).map(\.machine)).count == 2)
    func move(_ id: String) throws -> PhoneDrawerGroupMove {
        let source = try #require(PhoneDrawerGroups.live(model).first { $0.recordID == "office" })
        let row = try #require(PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()).first { $0.recordID == "office" })
        return try #require(PhoneDrawerGroupMove(row, on: source, to: id))
    }
    func current() -> String? { model.hosts.first { $0.id == "office" }?.work.workspaces.first?.groupID }
    let mover = PhoneDrawerGroupMover()
    let send: @MainActor (PhoneDrawerGroupMove) async throws -> Void = { try await $0.perform(on: model) }
    let stale = try move("build")
    for id in ["voice", "", "voice"] {
        let next = try move(id)
        mover.start(next, using: send)
        mover.start(next, using: send)
        await phoneEventually("host confirms assignment") { mover.pending == nil && current() == id }
        #expect(mover.failure == nil)
    }
    await #expect(throws: PhoneCreateError.self) { try await stale.perform(on: model) }
    for id in ["refused", "wrong"] {
        mover.start(try move(id), using: send)
        await phoneEventually("move refused") { mover.pending == nil }
        #expect(mover.failure?.contains(id == "refused" ? "This group was removed" : "did not confirm") == true)
        #expect(current() == "voice")
    }
    let deleted = try move("build")
    try await office.pushHostEvent(.with { $0.workspaceGroupRemoved.id = "build" })
    await phoneEventually("group removed") { PhoneDrawerGroups.live(model).first { $0.recordID == "office" }?.groups.count == 4 }
    await #expect(throws: PhoneCreateError.self) { try await deleted.perform(on: model) }

    let connection = try #require(model.connection(ofRecord: "office"))
    let late = try move("held")
    mover.start(late, using: send)
    await phoneEventually("unanswered move") {
        await office.commands.contains {
            if case .setWorkspaceGroup(let change) = $0 { return change.groupID == "held" }
            return false
        }
    }
    mover.follow(PhoneDrawerGroups.live(model).filter { $0.recordID != "office" })
    await phoneEventually("cancelled on removal") { await connection.waitingCommands == 0 && mover.pending == nil }
    #expect(mover.failure?.contains("connection changed") == true)
    let changes = await office.commands.compactMap { if case .setWorkspaceGroup(let move) = $0 { move } else { nil } }
    #expect(changes.map(\.groupID) == ["voice", "", "voice", "refused", "wrong", "held"])
    #expect(changes.allSatisfy { $0.workspaceID == "ws-1" })
    #expect(await home.commands.allSatisfy { if case .setWorkspaceGroup = $0 { false } else { true } })
    await model.stop()
    await #expect(throws: PhoneCreateError.self) { try await late.perform(on: model) }
}

#if os(macOS)
import AppKit

@MainActor @Test func a3144_drawerOffersGroupingOnlyWithReportedGroups() throws {
    var values = PhoneDrawerSample.values
    var host = NeedsYouChiefSample.host
    host.record.id = "sample"
    host.work.workspaceGroups = a3144Groups()
    for offered in [false, true] {
        if offered { values.groupHosts = [PhoneDrawerGroups(host, machine: "Home", connection: nil)] }
        let drawer = PhoneDrawer(values: values, actions: PhoneDrawerActions())
            .environment(\.phoneStillPicture, true)
            .frame(width: PhoneTheme.Drawer.width)
        let (window, view) = PhoneSnapshot.laidOutView(of: drawer, dynamicTypeSize: .large)
        defer { withExtendedLifetime(window) {} }
        let ids = a3012Nodes(view).compactMap(\.id)
        #expect(ids.contains("drawer.grouping") == offered)
        #expect(ids.contains("drawer.search") && ids.contains("drawer.newWorkspace"))
        if offered, let folder = ProcessInfo.processInfo.environment["A3144_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("drawer.png"))
        }
    }
}
#endif
