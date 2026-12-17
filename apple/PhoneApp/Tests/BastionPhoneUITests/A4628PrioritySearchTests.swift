import Observation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

private func priorities4628(empty: Bool = false) -> BNVault {
    var vault = BNVault()
    vault.checkedOrder = true
    vault.keys = [
        .with { $0.keyID = "x_client_id"; $0.builtin = true; $0.name = "X"; $0.use = "Bookmarks from X" },
        .with { $0.keyID = "elevenlabs"; $0.builtin = true; $0.name = "ElevenLabs"; $0.use = "Talk, the voice agent" },
    ]
    if empty { return vault }
    func group(_ resource: String, labels: [String]) -> BNVaultPool {
        var pool = BNVaultPool()
        pool.providerID = "azure"
        pool.endpoint = "https://\(resource).example.test"
        pool.name = "Microsoft Azure"
        pool.keys = labels.map { label in
            .with {
                $0.builtin = label == "Studio"
                $0.keyID = $0.builtin ? "primary" : BastionID.make()
                $0.use = "Microsoft Azure"
                $0.name = label
                $0.masked = "••••"
                $0.setMs = 1
            }
        }
        return pool
    }
    vault.pools = [group("current", labels: ["Work", "Studio"])]
    vault.inactivePools = [group("previous", labels: ["Archive"]), group("older", labels: ["Spring", "Café"])]
    return vault
}

@Test func a4628_onlyDisplayedLabelsCanMatchAndOrdinalsStayIntact() throws {
    let report = try #require(PhoneKeyPriorities(priorities4628()))
    #expect(report.matchingGroups(" studio ") == [0])
    #expect(report.matchingGroups("CAFE") == [2])
    #expect(report.matchingGroups("inactive") == [1, 2])
    #expect(report.matchingGroups("Microsoft") == [0, 1, 2])
    #expect(report.matchingGroups("  ") == [0, 1, 2])
    #expect(report.matchingGroups("older").isEmpty)
    #expect(report.matchingGroups("primary").isEmpty)
    #expect(report.matchingGroups("••••").isEmpty)
    #expect(report.heading(for: report.groups[2], at: 2) == "Inactive · Microsoft Azure · 2")
    let empty = try #require(PhoneKeyPriorities(priorities4628(empty: true)))
    #expect(empty.matchingGroups("").isEmpty)
}

#if os(macOS)
@MainActor @Observable private final class Filter4628 {
    var text = "studio"
    var visible = true
}

@MainActor @Test func a4628_laterNamesRevealTheWholeListAndClearRestoresAllSections() async throws {
    @Bindable var filter = Filter4628()
    let report = try #require(PhoneKeyPriorities(priorities4628()))
    let screen = VStack { PhoneKeyPrioritiesSearch(report: report, search: $filter.text) }
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.close() }
    @MainActor func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "keyPriorities." + id }
    }
    @MainActor func label(_ id: String) -> String? {
        node(id)?.object.accessibilityLabel?() ?? nil
    }
    #expect(label("group.0.row.0") == "Work, First choice")
    #expect(label("group.0.row.1") == "Studio, Priority 2 · Original")
    #expect(node("group.1.row.0") == nil)
    filter.text = "café"
    await phoneEventually("inactive section") { node("group.2.row.1") != nil }
    #expect(node("group.0.row.0") == nil)
    #expect(label("group.2.row.0") == "Spring, Inactive backup")
    #expect(label("group.2.row.1") == "Café, Inactive backup")
    filter.text = "absent"
    await phoneEventually("no matches") { node("noMatches") != nil }
    #expect(node("group.2.row.0") == nil)
    #expect(node("clear")?.press() == true)
    await phoneEventually("all groups") {
        filter.text.isEmpty && node("group.0.row.0") != nil && node("group.1.row.0") != nil && node("group.2.row.0") != nil
    }
    #expect(node("noMatches") == nil && node("clear") == nil)
}

private actor Reads4628 {
    private(set) var count = 0
    private var pending: (PhoneTestWire, String)?

    func hold(_ command: BNCommand, on wire: PhoneTestWire) {
        count += 1
        pending = (wire, command.commandID)
    }

    func reply() async throws {
        guard let (wire, id) = pending else { throw PhoneTestFailure("Expected a manual read") }
        pending = nil
        var message = BNHostMessage()
        message.commandResult.commandID = id
        message.commandResult.vault = priorities4628()
        await wire.push(try FrameCodec.encode(message))
    }
}

private struct Dialer4628: TransportDialer {
    let host: PhoneTestHost
    let reads: Reads4628
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), reads: reads)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let reads: Reads4628

        func send(_ frame: Data) async throws {
            if case .message(let packet) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = packet.body {
                switch command.body {
                case .listVault: return await reads.hold(command, on: inner.wire)
                case .changeVaultPool, .setVaultKey, .removeVaultKey, .setVoiceProvider, .removeVoiceProvider:
                    Issue.record("Unexpected key change or check")
                default: break
                }
            }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Test func a4628_searchIsLocalAndARefreshForgetsEvenTheSameList() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    await host.set(snapshot: phoneSnapshot())
    let reads = Reads4628()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in Dialer4628(host: host, reads: reads) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("selected Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let row = try #require(rows.first)
    let target = try #require(PhoneKeyPrioritiesRead.Target(row, on: model))
    let reader = PhoneKeyPrioritiesRead(target)
    reader.open(on: model) { true }
    await phoneEventually("first read") { await reads.count == 1 }
    try await reads.reply()
    await phoneEventually("current report") { reader.state == .ready }
    let scope = Filter4628()
    let sheet = PhoneKeyPrioritiesSheet(reader: reader, model: model, visible: { scope.visible }, query: "absent")
        .environment(\.scenePhase, .active)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.close() }
    @MainActor func shown(_ name: String) -> Bool {
        root.layoutSubtreeIfNeeded()
        // An AppKit outline exposes proxy rows. Search the mounted List cells.
        func contains(_ view: NSView) -> Bool {
            if view is NSTableCellView {
                return a3012Nodes(view).contains { $0.id == "keyPriorities." + name }
            }
            for child in view.subviews where contains(child) { return true }
            return false
        }
        return contains(root)
    }
    await phoneEventually("private search") { shown("noMatches") }
    #expect(await reads.count == 1)
    reader.refresh(on: model) { true }
    await phoneEventually("retired field") { !shown("search") && !shown("noMatches") }
    await phoneEventually("explicit refresh") { await reads.count == 2 }
    try await reads.reply()
    await phoneEventually("new unfiltered report") { reader.state == .ready && shown("search") && !shown("clear") && !shown("noMatches") }
    model.setActive(false, chatID: nil)
    scope.visible = false
    await phoneEventually("retired visit") { reader.state == .closed && !shown("search") }
    #expect(reader.report == nil)
    #expect(await reads.count == 2)
}
#endif
