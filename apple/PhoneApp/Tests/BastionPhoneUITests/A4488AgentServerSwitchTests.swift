import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private actor Inventory4488 {
    private(set) var reads = 0
    private(set) var writes: [BNAgentInventoryAction] = []
    private var pending: (String, PhoneTestWire)?

    func receive(_ command: BNCommand, wire: PhoneTestWire) async throws -> Bool {
        switch command.body {
        case .listAgentInventory(let read):
            reads += 1
            try await send(command.commandID, on: wire, agent: read.agent, account: read.account, off: false)
        case .agentInventoryAction(let change):
            writes.append(change)
            pending = (command.commandID, wire)
        case .beginMcpLogin, .finishMcpLogin, .finishAgentSignIn:
            Issue.record("Unexpected login")
        default: return false
        }
        return true
    }

    func answer(off: Bool, refused: Bool = false) async throws {
        guard let (id, wire) = pending, let change = writes.last else { throw PhoneTestFailure("No change to answer") }
        pending = nil
        try await send(id, on: wire, agent: change.agent, account: change.account, off: off, refused: refused)
    }

    private func send(_ id: String, on wire: PhoneTestWire, agent: String, account: String,
                      off: Bool, refused: Bool = false) async throws {
        var reply = BNHostMessage()
        reply.commandResult.commandID = id
        if refused {
            reply.commandResult.error.code = .failedPrecondition
            reply.commandResult.error.message = "private-details"
        } else {
            var inventory = BNAgentInventory()
            inventory.agent = agent
            inventory.account = account
            inventory.readMs = 1
            inventory.servers = [.with {
                $0.name = "docs"
                $0.status = off ? "off" : "configured"
                $0.off = off
                $0.transport = "http"
                $0.urlHost = "docs.example.test"
                $0.plugins = ["private-details"]
            }]
            reply.commandResult.agentInventory = inventory
        }
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct Dial4488: TransportDialer {
    let host: PhoneTestHost
    let inventory: Inventory4488
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), inventory: inventory)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let inventory: Inventory4488

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, try await inventory.receive(command, wire: inner.wire) { return }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class Scene4488 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let inventory: Inventory4488
    let model: PhoneModel
    let machine: PhoneMachineRow
    let reader = PhoneToolsInventoryRead()
    var active = true

    init() async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let inventory = Inventory4488()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot()
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.createdMs = 1
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
        }]
        await host.set(snapshot: snapshot)
        self.folder = folder
        self.host = host
        self.inventory = inventory
        machine = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                                  address: PairingAddress.text(of: record.endpoint), link: .connected)
        model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in Dial4488(host: host, inventory: inventory) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("connected agent") { self.options.count == 1 }
        reader.reset(options)
    }

    var options: [PhoneToolsInventoryRead.Choice] { PhoneToolsInventoryRead.options(machine, model: model) }

    func read() async throws {
        let choice = try #require(reader.choice)
        reader.read(choice, visit: reader.visit, on: machine, model: model, selected: { self.active })
        await phoneEventually("inspected server") { !self.reader.busy && self.reader.servers?.count == 1 }
    }

    func review() throws -> PhoneToolsInventoryRead.Review {
        let choice = try #require(reader.choice)
        let server = try #require(reader.servers?.first)
        try #require(reader.prepare(server, choice: choice, visit: reader.visit, revision: reader.revision,
                                    on: machine, model: model, selected: active))
        return try #require(reader.review)
    }

    func confirm(_ target: PhoneToolsInventoryRead.Review) {
        reader.confirm(target, on: machine, model: model, selected: { self.active })
    }

    func waitForWrite(_ count: Int) async {
        await phoneEventually("one command per confirmation") { await self.inventory.writes.count == count }
    }

    func stop() async {
        reader.reset([])
        await model.stop()
        folder.remove()
    }
}

@MainActor @Test func a4488_changesOnlyAfterConfirmationAndVerifiedReplyInBothDirections() async throws {
    let scene = try await Scene4488()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    try await scene.read()
    let cancelled = try scene.review()
    #expect(cancelled.question == "Turn off docs for Claude Code on Home Mac?")
    #expect(cancelled.detail.contains("all accounts and folders") && cancelled.detail.contains("next prompt"))
    reader.cancel(cancelled)
    let off = try scene.review()
    scene.confirm(cancelled)
    #expect(reader.review == off && !reader.busy)
    #expect(await scene.inventory.writes.isEmpty)
    scene.confirm(off)
    scene.confirm(off)
    await scene.waitForWrite(1)
    let sent = try #require(await scene.inventory.writes.first)
    #expect(sent.serverOff == "docs" && sent.agent == "claude" && sent.account == "Work")
    #expect(sent.organizationID == off.choice.keys.organizationID && sent.workspaceID.isEmpty)
    #expect(reader.confirmation == nil && reader.servers?.first?.off == false)
    try await scene.inventory.answer(off: true)
    await phoneEventually("confirmed off") { reader.confirmation == off.receipt && reader.servers?.first?.off == true }
    let on = try scene.review()
    #expect(on.question == "Turn on docs for Claude Code on Home Mac?")
    scene.confirm(on)
    await scene.waitForWrite(2)
    #expect(await scene.inventory.writes.last?.serverOn == "docs")
    #expect(reader.confirmation == nil && reader.servers?.first?.off == true)
    try await scene.inventory.answer(off: false)
    await phoneEventually("confirmed on") { reader.confirmation == on.receipt && reader.servers?.first?.off == false }
    #expect(!String(reflecting: reader.servers).contains("private-details"))
    #expect(await scene.inventory.reads == 1)
    #expect(await scene.inventory.writes.count == 2)
}

@MainActor @Test func a4488_replacedReadVisitAccountAndSelectionRetireConfirmations() async throws {
    let scene = try await Scene4488()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    try await scene.read()
    let old = try scene.review()
    try await scene.read()
    scene.confirm(old)
    #expect(!reader.prepare(old.server, choice: old.choice, visit: old.visit, revision: old.revision,
                            on: scene.machine, model: scene.model, selected: true))
    let away = try scene.review()
    reader.reset([])
    reader.reset(scene.options)
    try await scene.read()
    scene.confirm(away)
    let inactive = try scene.review()
    scene.active = false
    scene.confirm(inactive)
    scene.active = true
    scene.confirm(inactive)
    let changed = try scene.review()
    var owner = try #require(scene.model.hosts.first?.work.organizations.first)
    owner.accounts[0].accountID = BastionID.make()
    try await scene.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("new account identity") { scene.options != reader.choices }
    scene.confirm(changed)
    #expect(reader.review == nil && reader.confirmation == nil && !reader.busy)
    #expect(await scene.inventory.writes.isEmpty)
}

@MainActor @Test func a4488_refusalInconsistentReplyAndDisconnectCannotShowSuccess() async throws {
    let scene = try await Scene4488()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    for (index, refused) in [true, false].enumerated() {
        try await scene.read()
        scene.confirm(try scene.review())
        await scene.waitForWrite(index + 1)
        try await scene.inventory.answer(off: false, refused: refused)
        await phoneEventually("must read again") { !reader.busy && reader.problem != nil }
        #expect(reader.servers == nil && reader.confirmation == nil)
        #expect(reader.problem?.contains("Read again") == true && reader.problem?.contains("private-details") == false)
    }
    try await scene.read()
    let old = try scene.review()
    scene.confirm(old)
    await scene.waitForWrite(3)
    await scene.host.dropAll()
    await phoneEventually("reconnected") { !reader.busy && !scene.options.isEmpty && scene.options.first?.link != old.choice.link }
    #expect(reader.servers == nil && reader.confirmation == nil)
    #expect(await scene.inventory.writes.count == 3)
}

#if os(macOS)
@MainActor @Test func a4488_switchAppearsOnlyInInspectedSettingsInventory() async throws {
    let scene = try await Scene4488()
    defer { Task { await scene.stop() } }
    let machine = scene.machine
    let controls = PhoneToolsInventory(machine: machine, model: scene.model, selected: { true })
        .frame(width: 284)
        .environment(\.scenePhase, .active)
    let (window, view) = PhoneSnapshot.laidOutView(of: controls, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "tools.inventory." + suffix }
    }
    await phoneEventually("explicit read available") { node("read") != nil }
    #expect(node("switch.docs") == nil)
    #expect(node("read")?.press() == true)
    await phoneEventually("switch next to existing row") { node("server.docs") != nil && node("switch.docs") != nil }
    let control = try #require(node("switch.docs"))
    #expect(control.object.accessibilityLabel?()?.contains("docs") == true)

    let project = PhoneProject(recordID: machine.id, projectID: BastionID.make(), name: "Project", machine: machine.machine)
    let projectSheet = PhoneToolsSheet(
        machines: [machine], source: { PhoneToolsSnapshot.live(recordID: $0, model: scene.model) },
        model: scene.model, selectedID: machine.id, pinnedProject: project
    ).environment(\.scenePhase, .active)
    let (other, root) = PhoneSnapshot.laidOutView(of: projectSheet, dynamicTypeSize: .large)
    defer { other.orderOut(nil) }
    let ids = a3012Nodes(root).compactMap(\.id)
    #expect(ids.contains("project.tools.scope"))
    #expect(!ids.contains(where: { $0.hasPrefix("tools.inventory.") }))
    #expect(await scene.inventory.reads == 1)
    #expect(await scene.inventory.writes.isEmpty)
}
#endif
