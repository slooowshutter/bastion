import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func vault69(lists: Bool = true) -> BNVault {
    func key(_ id: String, _ name: String, _ use: String, configured: Bool = true) -> BNVaultKey {
        .with {
            $0.keyID = id
            $0.name = name
            $0.use = use
            $0.builtin = ["x_client_id", "elevenlabs", "primary"].contains(id)
            if configured {
                $0.masked = "••••"
                $0.setMs = 1
            }
        }
    }
    var vault = BNVault()
    vault.checkedOrder = true
    vault.checkedProviderEdits = true
    vault.checkedOriginalEdits = true
    vault.keys = [key("x_client_id", "X", "Bookmarks from X", configured: false),
                  key("elevenlabs", "ElevenLabs", "Talk, the voice agent", configured: lists)]
    guard lists else { return vault }
    let owner = BastionID.make()
    vault.keys.append(key(owner, "Design", "Added by you"))
    vault.pools = [
        .with {
            $0.providerID = "azure"
            $0.endpoint = "https://service.example.test"
            $0.name = "Microsoft Azure"
            $0.keys = [key(BastionID.make(), "Studio", $0.name), key("primary", "Home", $0.name)]
        },
        .with {
            $0.providerID = "elevenlabs"
            $0.name = "ElevenLabs"
            $0.keys = [key("primary", "Voice", $0.name)]
        },
        .with {
            $0.providerID = owner
            $0.name = "Design"
            $0.keys = [key("primary", "Personal", $0.name)]
        },
    ]
    vault.inactivePools = [
        .with {
            $0.providerID = "openrouter"
            $0.name = "OpenRouter"
            $0.keys = [key(BastionID.make(), "Old", $0.name)]
        },
    ]
    return vault
}

@Test func a4169_namesAndOrderOnlyIncludingMovedOriginalAndInactiveBackup() throws {
    let source = vault69()
    let report = try #require(PhoneKeyPriorities(source))
    #expect(report.groups.map(\.name) == ["Microsoft Azure", "ElevenLabs", "Design", "OpenRouter"])
    #expect(report.groups.map(\.use) == [.provider, .provider, .stored, .inactive])
    #expect(report.groups.enumerated().map { report.heading(for: $0.element, at: $0.offset) }
        == ["Microsoft Azure", "ElevenLabs", "Custom · Design", "Inactive · OpenRouter · 1"])
    #expect(report.groups.flatMap(\.keys).map(\.name) == ["Studio", "Home", "Voice", "Personal", "Old"])
    #expect(report.groups.flatMap(\.keys).map(\.original) == [false, true, true, true, false])
    let output = String(reflecting: report)
    for privateText in ["Studio", "Design", "••••", source.pools[0].endpoint, source.pools[0].keys[0].keyID] {
        #expect(!output.contains(privateText))
    }
    var empty = vault69(lists: false)
    #expect(PhoneKeyPriorities(empty)?.groups.isEmpty == true)
    #expect(PhoneKeyPriorities(empty)?.legacy == false)
    empty.checkedOrder = false
    empty.checkedOriginalEdits = false
    empty.checkedProviderEdits = false
    #expect(PhoneKeyPriorities(empty)?.legacy == true)
}

@Test func a4169_rejectIncompleteOrAmbiguousListsAsAWhole() {
    let changes: [(inout BNVault) -> Void] = [
        { $0.keys = [] },
        { $0.keys[2].name = "elevenlabs" },
        { $0.keys[2].setMs = 2 },
        { $0.pools.removeLast() },
        { $0.pools.append($0.pools[0]) },
        { $0.pools[0].keys.removeLast() },
        { $0.pools[0].keys[0].name = "HOME" },
        { $0.pools[0].keys[0].name = "line\nbreak" },
        { $0.pools[0].keys[0].name = $0.pools[0].endpoint },
        { $0.pools[0].keys[0].name = $0.pools[0].keys[0].keyID },
        { $0.pools[0].keys[0].name = "Studio (\($0.pools[0].keys[0].keyID))" },
        { $0.pools[0].keys[0].name = "Backup.\(BastionID.make().uppercased())" },
        { $0.pools[0].keys[0].name = "••••" },
        { $0.pools[0].keys[0].masked = "" },
        { $0.pools[0].keys[0].keyID = "unknown" },
        { $0.pools[0].keys[1].builtin = false },
        { $0.pools[0].endpoint = "" },
        { $0.pools[1].providerID = "other" },
        { $0.pools[2].name = "Different" },
        { $0.inactivePools[0].keys[0].keyID = $0.pools[0].keys[0].keyID },
        { $0.inactivePools[0].keys[0].keyID = "primary" },
    ]
    for (index, change) in changes.enumerated() {
        var vault = vault69()
        change(&vault)
        let rejected = PhoneKeyPriorities(vault) == nil
        #expect(rejected, "Unexpected acceptance at position \(index)")
    }
}

private actor VaultReads69 {
    private(set) var count = 0
    private var pending: [(String, PhoneTestWire)] = []

    func capture(_ command: BNCommand, on wire: PhoneTestWire) -> Bool {
        switch command.body {
        case .listVault:
            count += 1
            pending.append((command.commandID, wire))
            return true
        case .setVaultKey, .changeVaultPool, .removeVaultKey, .listVoiceProviders,
             .setVoiceProvider, .removeVoiceProvider, .readXAccount, .beginXLogin, .finishXLogin, .signOutX:
            Issue.record("Unexpected Vault command")
            return false
        default:
            return false
        }
    }

    func answer(_ vault: BNVault?) async throws {
        guard !pending.isEmpty else { throw PhoneTestFailure("Expected a Vault read") }
        let (id, wire) = pending.removeFirst()
        var response = BNHostMessage()
        response.commandResult.commandID = id
        if let vault {
            response.commandResult.vault = vault
        } else {
            response.commandResult.error.code = .failedPrecondition
            response.commandResult.error.message = "Private diagnostics"
        }
        await wire.push(try FrameCodec.encode(response))
    }
}

private struct VaultDialer69: TransportDialer {
    let host: PhoneTestHost
    let reads: VaultReads69
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), reads: reads)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let reads: VaultReads69

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, await reads.capture(command, on: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Test func a4169_selectedMacReadsOnceOnlyWhileCurrentAndNeverWrites() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    await host.set(snapshot: phoneSnapshot())
    let reads = VaultReads69()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in VaultDialer69(host: host, reads: reads) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("verified Mac") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let row = try #require(rows.first)
    func settings(_ choices: [PhoneMachineRow], shown: Bool = true) -> PhoneSettingsSheet<EmptyView> {
        PhoneSettingsSheet(machines: choices, actions: .none, usageSource: { _ in nil }, limitsSource: { _ in nil },
                           toolsModel: model, shown: shown, terminalVisible: { true }, selectedID: row.id) { EmptyView() }
    }
    #expect(settings([]).priorityTarget == nil)
    #expect(settings([row, row]).priorityTarget == nil)
    var offline = row
    offline.link = .connecting
    #expect(settings([offline]).priorityTarget == nil)
    #if os(macOS)
    for shown in [false, true] {
        let (window, root) = PhoneSnapshot.laidOutView(of: settings(rows, shown: shown), dynamicTypeSize: .large)
        defer { window.close() }
        #expect(!window.isVisible)
        let nodes = a3012Nodes(root)
        let entry = try #require(nodes.first { $0.id == "settings.keyPriorities" })
        #expect(entry.object.isAccessibilityEnabled?() == shown)
        #expect(nodes.contains { $0.id == "settings.notifications" })
        #expect(nodes.contains { $0.id == "settings.machines" })
    }
    #endif
    let target = try #require(settings(rows).priorityTarget)
    #expect(target.name == record.name)
    let reader = PhoneKeyPrioritiesRead(target)
    reader.refresh(on: model) { true }
    #expect(await reads.count == 0)
    reader.open(on: model) { true }
    reader.open(on: model) { true }
    reader.refresh(on: model) { true }
    await phoneEventually("one explicit read") { await reads.count == 1 }
    try await reads.answer(vault69())
    await phoneEventually("verified priorities") { reader.state == .ready }
    #expect(reader.report?.groups.first?.keys.first?.name == "Studio")
    #if os(macOS)
    let report = try #require(reader.report)
    let screen = VStack { PhoneKeyPrioritiesRows(report: report) }
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.close() }
    let nodes = a3012Nodes(root)
    let first = try #require(nodes.first { $0.id == "keyPriorities.group.0.row.0" })
    let original = try #require(nodes.first { $0.id == "keyPriorities.group.0.row.1" })
    #expect(first.object.accessibilityLabel?() == "Studio, First choice")
    #expect(original.object.accessibilityLabel?() == "Home, Priority 2 · Original")
    let labels = nodes.compactMap { $0.object.accessibilityLabel?() ?? nil }
    #expect(!labels.contains { $0.contains("••••") || $0.contains("example.test") })
    #endif
    reader.open(on: model) { true }
    #expect(await reads.count == 1)
    reader.refresh(on: model) { true }
    #expect(reader.report == nil)
    await phoneEventually("manual refresh") { await reads.count == 2 }
    try await reads.answer(nil)
    await phoneEventually("private failure") { reader.state == .failed }
    #expect(reader.report == nil)
    reader.refresh(on: model) { true }
    await phoneEventually("refresh after failure") { await reads.count == 3 }
    model.modelListsConnection[row.id, default: 0] += 1
    try await reads.answer(vault69())
    await phoneEventually("discard stale reply") { reader.state == .closed }
    #expect(reader.report == nil)
    reader.refresh(on: model) { true }
    #expect(target.connection(on: model) == nil)
    let newTarget = try #require(settings(rows).priorityTarget)
    let other = PhoneKeyPrioritiesRead(newTarget)
    other.open(on: model) { true }
    await phoneEventually("new visit") { await reads.count == 4 }
    other.close()
    try await reads.answer(vault69())
    other.open(on: model) { true }
    other.refresh(on: model) { true }
    model.setActive(false, chatID: nil)
    #expect(settings(rows).priorityTarget == nil)
    let hidden = PhoneKeyPrioritiesRead(newTarget)
    hidden.open(on: model) { true }
    #expect(hidden.state == .closed && other.state == .closed)
    #expect(other.report == nil && hidden.report == nil)
    #expect(await reads.count == 4)
}
