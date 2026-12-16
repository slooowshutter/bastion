import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private actor Inventory4645 {
    private(set) var reads = 0
    private(set) var requests: [BNCheckAgentServerCopy] = []
    private var pending: (String, PhoneTestWire)?

    func receive(_ command: BNCommand, on wire: PhoneTestWire) async throws -> Bool {
        switch command.body {
        case .listAgentInventory(let read):
            reads += 1
            var reply = BNHostMessage()
            reply.commandResult.commandID = command.commandID
            var inventory = BNAgentInventory()
            inventory.agent = read.agent
            inventory.account = read.account
            inventory.readMs = 1
            inventory.servers = [.with {
                $0.name = "docs"
                $0.transport = "http"
                $0.urlHost = "docs.example.test"
                $0.copyable = true
                $0.status = "connected"
                $0.toolCount = 3
                $0.plugins = ["private-details"]
            }]
            reply.commandResult.agentInventory = inventory
            await wire.push(try FrameCodec.encode(reply))
        case .checkAgentServerCopy(let request):
            requests.append(request)
            pending = (command.commandID, wire)
        case .agentInventoryAction, .beginMcpLogin, .finishMcpLogin, .finishAgentSignIn:
            Issue.record("Unexpected inventory or login action")
        default: return false
        }
        return true
    }

    enum Response { case valid, denied, wrongHost, wrongRevision }

    func answer(_ response: Response = .valid) async throws {
        guard let (id, wire) = pending, let request = requests.last else { throw PhoneTestFailure("No pending copy") }
        pending = nil
        var reply = BNHostMessage()
        reply.commandResult.commandID = id
        if response == .denied {
            reply.commandResult.error.code = .failedPrecondition
            reply.commandResult.error.message = "private-details"
        } else {
            var copy = BNAgentServerCopy()
            copy.target = request
            copy.hubName = "docs"
            copy.revision = request.expectedRevision.isEmpty ? BastionID.make() : request.expectedRevision
            if !request.expectedRevision.isEmpty { copy.serverID = BastionID.make() }
            if response == .wrongHost { copy.target.urlHost = "other.example.test" }
            if response == .wrongRevision { copy.revision = BastionID.make() }
            reply.commandResult.agentServerCopy = copy
        }
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct Dial4645: TransportDialer {
    let host: PhoneTestHost
    let inventory: Inventory4645
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), inventory: inventory)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let inventory: Inventory4645

        func send(_ frame: Data) async throws {
            if case .message(let packet) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = packet.body, try await inventory.receive(command, on: inner.wire) { return }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class Scene4645 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let inventory: Inventory4645
    let model: PhoneModel
    let machine: PhoneMachineRow
    let reader = PhoneToolsInventoryRead()
    var active = true

    init(supported: Bool = true) async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let inventory = Inventory4645()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot()
        snapshot.supportsCheckedServerCopy = supported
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
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in Dial4645(host: host, inventory: inventory) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("connected agent") { self.options.count == 1 }
        reader.reset(options)
    }

    var options: [PhoneToolsInventoryRead.Choice] { PhoneToolsInventoryRead.options(machine, model: model) }

    func read() async throws {
        let choice = try #require(reader.choice)
        reader.read(choice, visit: reader.visit, on: machine, model: model, selected: { self.active })
        await phoneEventually("agent inventory") { !self.reader.busy && self.reader.servers?.count == 1 }
    }

    func startReview() throws {
        let choice = try #require(reader.choice)
        let server = try #require(reader.servers?.first)
        reader.reviewCopy(server, choice: choice, visit: reader.visit, revision: reader.revision,
                          on: machine, model: model, selected: { self.active })
    }

    func wait(_ count: Int) async {
        await phoneEventually("expected copy requests") { await self.inventory.requests.count == count }
    }

    func review(_ count: Int) async throws -> PhoneToolsInventoryRead.CopyReview {
        try startReview()
        await wait(count)
        try await inventory.answer()
        await phoneEventually("ready for confirmation") { !self.reader.busy && self.reader.copyReview != nil }
        return try #require(reader.copyReview)
    }

    func confirm(_ proposed: PhoneToolsInventoryRead.CopyReview) {
        reader.confirmCopy(proposed, on: machine, model: model, selected: { self.active })
    }

    func stop() async {
        reader.reset([])
        await model.stop()
        folder.remove()
    }
}

@MainActor @Test func a4645_copyRequiresCurrentReviewAndOneExplicitConfirmation() async throws {
    let scene = try await Scene4645()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    #expect(await scene.inventory.reads == 0)
    try await scene.read()
    #expect(await scene.inventory.requests.isEmpty)
    #expect(reader.shareable == Set(["docs"]))
    try scene.startReview()
    try scene.startReview()
    await scene.wait(1)
    #expect(reader.busy && reader.copyReview == nil && reader.confirmation == nil)
    try await scene.inventory.answer()
    await phoneEventually("first review") { !reader.busy }
    let first = try #require(reader.copyReview)
    #expect(first.question.contains("docs") && first.question.contains("Home Mac"))
    #expect(first.detail.contains("Studio") && first.detail.contains("Work") && first.detail.contains("docs.example.test"))
    #expect(first.detail.contains("original stays") && first.detail.contains("Sign in") && first.detail.contains("Agents in"))
    #expect(!first.detail.contains("private-details"))
    #expect(!String(reflecting: first).contains("docs") && !String(reflecting: first).contains(first.checked.revision))
    reader.cancelCopy(first)
    scene.confirm(first)
    let next = try await scene.review(2)
    scene.confirm(first)
    #expect(reader.copyReview == next && !reader.busy)
    #expect(!reader.prepare(next.target.server, choice: next.target.choice, visit: reader.visit, revision: reader.revision,
                            on: scene.machine, model: scene.model, selected: true))
    scene.confirm(next)
    scene.confirm(next)
    await scene.wait(3)
    let calls = await scene.inventory.requests
    try #require(calls.count == 3)
    #expect(calls[0] == calls[1] && calls[1].expectedRevision.isEmpty)
    var expected = calls[1]
    expected.expectedRevision = next.checked.revision
    #expect(calls[2] == expected && calls[2].account == "Work" && calls[2].agent == "claude")
    #expect(calls[2].organizationCreatedMs == 1 && calls[2].organizationID == next.target.choice.keys.organizationID)
    #expect(reader.copyReview == nil && reader.busy && reader.confirmation == nil && reader.servers?.first?.inBastion == false)
    try await scene.inventory.answer()
    await phoneEventually("creation receipt") { reader.confirmation == next.receipt && !reader.busy }
    #expect(reader.servers == nil && !next.receipt.lowercased().contains("connected"))
    #expect(await scene.inventory.reads == 1)
    #expect(await scene.inventory.requests.count == 3)
}

@MainActor @Test func a4645_retiredRowsSelectionsAndReplacedAccountsCannotSubmit() async throws {
    let scene = try await Scene4645()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    try await scene.read()
    let old = try await scene.review(1)
    try await scene.read()
    scene.confirm(old)
    reader.reviewCopy(old.target.server, choice: old.target.choice, visit: old.target.visit, revision: old.target.revision,
                      on: scene.machine, model: scene.model, selected: { true })
    #expect(reader.copyReview == nil && !reader.busy)
    let hidden = try await scene.review(2)
    scene.active = false
    scene.confirm(hidden)
    scene.active = true
    scene.confirm(hidden)
    #expect(reader.copyReview == nil && !reader.busy)
    try await scene.read()
    let removed = try await scene.review(3)
    var owner = try #require(scene.model.hosts.first?.work.organizations.first)
    let account = try #require(owner.accounts.first)
    owner.accounts = []
    try await scene.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("owner lost account") { scene.options.isEmpty }
    scene.confirm(removed)
    #expect(reader.copyReview == nil && !reader.busy)
    owner.accounts = [account]
    try await scene.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("restored account") { scene.options.count == 1 }
    reader.reset(scene.options)
    try await scene.read()
    let changed = try await scene.review(4)
    owner.accounts[0].accountID = BastionID.make()
    try await scene.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("same name and different account") { scene.options != reader.choices }
    scene.confirm(changed)
    #expect(reader.copyReview == nil && !reader.busy)
    #expect(await scene.inventory.requests.count == 4)
}

@MainActor @Test func a4645_oldHostOrAnAdditionalOwnerCannotOfferACopy() async throws {
    for supported in [false, true] {
        let scene = try await Scene4645(supported: supported)
        defer { Task { await scene.stop() } }
        if supported {
            var other = BNOrganization()
            other.organizationID = BastionID.make()
            other.name = "Personal"
            other.createdMs = 2
            try await scene.host.pushHostEvent(.with { $0.organizationUpserted = other })
            await phoneEventually("single agent with more than one owner") {
                scene.options.count == 1 && scene.options.first?.canReviewCopy == false
            }
            scene.reader.reset(scene.options)
        }
        try await scene.read()
        try scene.startReview()
        #expect(!scene.reader.busy && scene.reader.copyReview == nil && scene.reader.shareable.isEmpty)
        #expect(await scene.inventory.requests.isEmpty)
    }
}

@MainActor @Test func a4645_refusalMismatchAndLostReplyRequireAnExplicitCheck() async throws {
    let scene = try await Scene4645()
    defer { Task { await scene.stop() } }
    let reader = scene.reader
    try await scene.read()
    try scene.startReview()
    await scene.wait(1)
    try await scene.inventory.answer(.wrongHost)
    await phoneEventually("rejected review") { reader.problem != nil && !reader.busy }
    #expect(reader.copyReview == nil && reader.servers == nil)
    for (index, response) in [Inventory4645.Response.denied, .wrongRevision].enumerated() {
        try await scene.read()
        let proposed = try await scene.review(2 + 2 * index)
        scene.confirm(proposed)
        await scene.wait(3 + 2 * index)
        try await scene.inventory.answer(response)
        await phoneEventually("unverified copy") { !reader.busy && reader.problem != nil }
        #expect(reader.problem?.contains("Read again") == true && reader.problem?.contains("private-details") == false)
        #expect(reader.confirmation == nil && reader.servers == nil && reader.copyReview == nil)
    }
    try await scene.read()
    let interrupted = try await scene.review(6)
    scene.confirm(interrupted)
    await scene.wait(7)
    await scene.host.dropAll()
    await phoneEventually("reconnected to a new inventory source") {
        !reader.busy && !scene.options.isEmpty && scene.options.first?.link != interrupted.target.choice.link
    }
    scene.confirm(interrupted)
    #expect(reader.servers == nil && reader.confirmation == nil && reader.copyReview == nil)
    #expect(await scene.inventory.requests.count == 7)
    #expect(await scene.inventory.reads == 4)
}

#if os(macOS)
@MainActor @Observable private final class Phase4645 {
    var value = ScenePhase.active
}

private struct Mounted4645: View {
    let scene: Scene4645
    let phase: Phase4645

    var body: some View {
        PhoneToolsInventory(machine: scene.machine, model: scene.model, selected: { true })
            .frame(width: 284)
            .environment(\.scenePhase, phase.value)
    }
}

@MainActor @Test func a4645_backgroundRemovesTheOfferAndDropsALateReview() async throws {
    let scene = try await Scene4645()
    defer { Task { await scene.stop() } }
    let phase = Phase4645()
    let (window, root) = PhoneSnapshot.laidOutView(
        of: Mounted4645(scene: scene, phase: phase), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "tools.inventory." + suffix }
    }
    await phoneEventually("explicit read") { node("read") != nil }
    #expect(node("copy.docs") == nil)
    try #require(node("read")?.press() == true)
    await phoneEventually("switch and copy") { node("copy.docs") != nil && node("switch.docs") != nil }
    let button = try #require(node("copy.docs"))
    #expect(button.object.accessibilityLabel?()?.contains("docs") == true)
    #expect(await scene.inventory.requests.isEmpty)
    try #require(button.press())
    await scene.wait(1)
    phase.value = .background
    await phoneEventually("hidden inventory") { node("read") == nil && node("copy.docs") == nil }
    try await scene.inventory.answer()
    phase.value = .active
    await phoneEventually("new visit") { node("read") != nil }
    #expect(node("server.docs") == nil && node("copy.docs") == nil && node("confirmed") == nil)
    #expect(await scene.inventory.requests.count == 1)
    #expect(await scene.inventory.reads == 1)
}
#endif
