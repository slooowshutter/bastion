import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private actor Inventory93 {
    private(set) var requests: [BNListAgentInventory] = []
    private var pending: [(String, PhoneTestWire, BNListAgentInventory)] = []

    func capture(_ command: BNCommand, on wire: PhoneTestWire) -> Bool {
        guard case .listAgentInventory(let request)? = command.body else {
            switch command.body {
            case .agentInventoryAction, .finishAgentSignIn, .beginMcpLogin, .finishMcpLogin:
                Issue.record("Unexpected inventory action")
            default: break
            }
            return false
        }
        requests.append(request)
        pending.append((command.commandID, wire, request))
        return true
    }

    func answer(refused: Bool = false) async throws {
        guard !pending.isEmpty else { throw PhoneTestFailure("Expected an inventory read") }
        let (id, wire, request) = pending.removeFirst()
        var response = BNHostMessage()
        response.commandResult.commandID = id
        if refused {
            response.commandResult.error.code = .failedPrecondition
            response.commandResult.error.message = "private-details"
        } else {
            var inventory = BNAgentInventory()
            inventory.agent = request.agent
            inventory.account = request.account
            inventory.readMs = 1
            inventory.hooks = [.with { $0.source = "private-details" }]
            inventory.servers = [
                .with {
                    $0.name = "docs"
                    $0.status = "connected"
                    $0.transport = "http"
                    $0.urlHost = "docs.example.test"
                    $0.toolCount = 3
                    $0.inBastion = true
                    $0.plugins = ["private-details"]
                },
                .with {
                    $0.name = "photos"
                    $0.status = "needs_auth"
                    $0.urlHost = "example.test/private-details"
                    $0.transport = "http"
                    $0.toolCount = 12
                },
            ]
            response.commandResult.agentInventory = inventory
        }
        await wire.push(try FrameCodec.encode(response))
    }
}

private struct Dialer93: TransportDialer {
    let host: PhoneTestHost
    let inventory: Inventory93
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), inventory: inventory)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let inventory: Inventory93

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, await inventory.capture(command, on: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class Scene93 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let inventory: Inventory93
    let model: PhoneModel
    let machine: PhoneMachineRow
    let reader = PhoneToolsInventoryRead()
    var selected = true

    init(multiple: Bool = false) async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let inventory = Inventory93()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot()
        snapshot.agents = AgentSamples.agents.filter { multiple || $0.agentID == "claude" }
        var owner = BNOrganization()
        owner.organizationID = BastionID.make()
        owner.createdMs = 1
        owner.name = "Studio"
        owner.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "First" }]
        if multiple {
            owner.accounts.append(.with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Second" })
        }
        snapshot.organizations = [owner]
        await host.set(snapshot: snapshot)
        self.folder = folder
        self.host = host
        self.inventory = inventory
        machine = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                                  address: PairingAddress.text(of: record.endpoint), link: .connected)
        model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in Dialer93(host: host, inventory: inventory) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("verified choices") { !self.options.isEmpty }
        reader.reset(options)
    }

    var options: [PhoneToolsInventoryRead.Choice] { PhoneToolsInventoryRead.options(machine, model: model) }

    func read(_ shown: PhoneToolsInventoryRead.Choice, visit: UUID? = nil) {
        reader.read(shown, visit: visit ?? reader.visit, on: machine, model: model, selected: { self.selected })
    }

    func wait(_ count: Int) async {
        await phoneEventually("explicit read") { await self.inventory.requests.count == count }
    }

    func post(_ event: BNHostEvent) async throws {
        try await host.pushHostEvent(event)
        let seq = await host.hostSeq
        await phoneEventually("source changed") { self.model.hosts.first?.host.seq == seq }
    }

    func stop() async {
        reader.reset([])
        await model.stop()
        folder.remove()
    }
}

@MainActor @Test
func a4093_explicitAccountOnOneMacAndNoReplayOrLeakedDiagnostics() async throws {
    let scene = try await Scene93(multiple: true)
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    let options = scene.options
    #expect(options.map(\.keys.agent) == ["claude", "codex", "opencode"])
    #expect(options.map(\.keys.account) == ["First", "Second", "a"])
    try #require(options.count == 3)
    let target = options[1]
    #expect(reader.choice == nil)
    scene.read(target)
    let old = reader.visit
    reader.select(target, visit: old)
    scene.read(target, visit: old)
    scene.selected = false
    scene.read(target)
    scene.selected = true
    var other = scene.machine
    other.recordID = BastionID.make()
    reader.read(target, visit: reader.visit, on: other, model: scene.model, selected: { true })
    #expect(!reader.busy)
    #expect(await scene.inventory.requests.isEmpty)
    scene.read(target)
    scene.read(target)
    await scene.wait(1)
    let sent = try #require(await scene.inventory.requests.first)
    #expect(sent.agent == "codex" && sent.account == "Second")
    #expect(sent.organizationID == target.keys.organizationID && sent.workspaceID.isEmpty && sent.refresh)
    try await scene.inventory.answer()
    await phoneEventually("sanitized list") { reader.servers?.count == 2 }
    #expect(reader.servers?.first?.inBastion == true)
    #expect(reader.servers?.first?.urlHost == "docs.example.test")
    #expect(reader.servers?.last?.toolCount == 0)
    #expect(!String(reflecting: reader.servers).contains("private-details"))
    reader.select(options[2], visit: reader.visit)
    #expect(reader.servers == nil)
    scene.read(options[2])
    await scene.wait(2)
    try await scene.inventory.answer(refused: true)
    await phoneEventually("fixed failure") { reader.problem != nil }
    #expect(reader.problem == "Couldn’t read these servers. Check the Mac and try again.")
    #expect(await scene.inventory.requests.count == 2)
}

@MainActor @Test
func a4093_lateRepliesDoNotFollowVisitsAccountsRegistriesOrConnections() async throws {
    let scene = try await Scene93()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    let first = try #require(reader.choice)
    scene.read(first)
    await scene.wait(1)
    reader.reset([])
    reader.reset(scene.options)
    try await scene.inventory.answer()
    scene.read(first)
    await scene.wait(2)
    scene.selected = false
    try await scene.inventory.answer()
    await phoneEventually("hidden sheet") { !reader.busy }
    #expect(reader.servers == nil && reader.problem == nil)
    scene.selected = true
    scene.read(first)
    await scene.wait(3)
    var owner = try #require(scene.model.hosts.first?.work.organizations.first)
    owner.accounts[0].accountID = BastionID.make()
    try await scene.post(.with { $0.organizationUpserted = owner })
    try await scene.inventory.answer()
    await phoneEventually("replacement account") { !reader.busy }
    #expect(reader.servers == nil && reader.problem == nil)
    reader.reset(scene.options)
    let second = try #require(reader.choice)
    #expect(first != second)
    scene.read(second)
    await scene.wait(4)
    var agent = try #require(scene.model.hosts.first?.work.agents.first)
    agent.command.append("private-details")
    try await scene.post(.with { $0.agentUpserted = agent })
    try await scene.inventory.answer()
    await phoneEventually("replacement agent") { !reader.busy }
    #expect(reader.servers == nil && reader.problem == nil)
    #expect(!String(reflecting: scene.options).contains("private-details"))
    reader.reset(scene.options)
    let third = try #require(reader.choice)
    #expect(second != third)
    scene.read(third)
    await scene.wait(5)
    await scene.host.dropAll()
    await phoneEventually("reconnected with fresh generation") {
        !reader.busy && !scene.options.isEmpty && scene.options.first?.link != third.link
    }
    #expect(reader.servers == nil && reader.problem == nil)
    #expect(await scene.inventory.requests.count == 5)
}

#if os(macOS)
@MainActor @Observable private final class Visibility93 {
    var phase = ScenePhase.active
}

private struct Mounted93: View {
    let scene: Scene93
    let visibility: Visibility93

    var body: some View {
        PhoneToolsInventory(machine: scene.machine, model: scene.model, selected: { true })
            .frame(width: 284)
            .environment(\.scenePhase, visibility.phase)
    }
}

@MainActor @Test
func a4093_narrowMountedToolsOpensReadOnlyAndDropsTheResultWhileInactive() async throws {
    let scene = try await Scene93()
    defer { Task { await scene.stop() } }
    let visibility = Visibility93()
    let content = Mounted93(scene: scene, visibility: visibility)
    let (window, view) = PhoneSnapshot.laidOutView(of: content, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "tools.inventory." + suffix }
    }
    await phoneEventually("read button and Claude disclosure") { node("read") != nil && node("claude") != nil }
    #expect(await scene.inventory.requests.isEmpty)
    #expect(node("read")?.press() == true)
    await scene.wait(1)
    try await scene.inventory.answer()
    await phoneEventually("connected server") { node("server.docs") != nil }
    let row = try #require(node("server.docs"))
    let value: (() -> Any?)? = row.object.accessibilityValue
    let spoken = value?() as? String ?? row.object.accessibilityLabel?() ?? ""
    #expect(spoken.contains("docs.example.test") && spoken.contains("3 tools") && spoken.contains("Also in the hub"))
    #expect(!spoken.contains("private-details"))
    #expect(node("read")?.press() == true)
    await scene.wait(2)
    visibility.phase = .inactive
    await phoneEventually("inactive") { node("read") == nil && node("server.docs") == nil }
    try await scene.inventory.answer()
    visibility.phase = .active
    await phoneEventually("new visit") { node("read") != nil }
    #expect(node("server.docs") == nil)
    #expect(await scene.inventory.requests.count == 2)
}
#endif
