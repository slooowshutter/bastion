import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func machines28(_ model: PhoneModel) -> [PhoneMachineRow] {
    PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
}

// The keyed test host supplies real stream resets. Only the machine commands use scripted answers.
private actor MachineCommands28 {
    let terminal = BNTerminalInfo.with {
        $0.terminalID = BastionID.make()
        $0.state = .running
        $0.createdMs = 1
        $0.epoch = 1
    }
    let server = BNMcpServer.with {
        $0.serverID = BastionID.make()
        $0.name = "docs"
        $0.enabled = true
        $0.transport = .http
        $0.state = .failed
    }
    var health: [BNKeepAwake?] = []
    var retries: [String] = []
    var opens = 0

    func answer(_ command: BNCommand) -> BNHostMessage? {
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        switch command.body {
        case .readMachineHealth?, .setKeepAwake?:
            let setting: BNKeepAwake?
            if case .setKeepAwake(let request)? = command.body { setting = request.keepAwake } else { setting = nil }
            health.append(setting)
            var sample = MachineHealthSample.health(.healthy)
            sample.keepAwake = setting ?? .off
            sample.awakeHeld = setting != nil
            reply.commandResult.machineHealth = sample
        case .openTerminal?:
            opens += 1
            reply.commandResult.terminal = terminal
        case .reconnectMcpServer(let request)?:
            retries.append(request.serverID)
            reply.commandResult.mcpServer = server
            reply.commandResult.mcpServer.state = .connecting
        default: return nil
        }
        return reply
    }
}

private struct MachineDialer28: TransportDialer {
    let host: PhoneTestHost
    let commands: MachineCommands28
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), commands: commands)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let commands: MachineCommands28

        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, let answer = await commands.answer(command) {
                await inner.wire.push(try FrameCodec.encode(answer))
            } else {
                try await inner.send(frame)
            }
        }

        func receive() async throws -> Data? {
            guard let frame = try await inner.receive() else { return nil }
            if case .message(var message) = try FrameCodec.decodeFromHost(frame), case .welcome? = message.body {
                message.welcome.features = ["terminals"]
                return try FrameCodec.encode(message)
            }
            return frame
        }

        func close() async { await inner.close() }
    }
}

@MainActor @Test func a3728_replacementAndReconnectRetireOldControlsAndKeepFreshCommandsUsable() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let id = record.id
    try folder.records.save([record])
    let commands = MachineCommands28()
    let server = commands.server
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.mcpServers = [server]
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in MachineDialer28(host: host, commands: commands) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    func ready(_ revision: Int) async {
        await phoneEventually("current Mac \(revision)") {
            model.modelListsConnection[id] == revision && model.hosts.first?.state == .ready
                && model.hosts.first?.catchingUp == false && model.hosts.first?.machineTerminalAvailable == true
        }
    }
    let health = PhoneMachineHealth.live(model)
    let retry = PhoneHubRetry(model)
    let owner = PhoneMachineTerminalOwner()
    owner.setActive(true)
    defer { owner.setActive(false) }
    await ready(1)
    let mac = try #require(machines28(model).first)
    func read() async throws -> PhoneMachineHealth.LoadTarget {
        health.readAll([mac])
        await phoneEventually("fresh health") { health.loadTarget(mac) != nil }
        return try #require(health.loadTarget(mac))
    }
    func retryTarget() throws -> PhoneHubRetry.Target {
        let shown = try #require(model.hosts.first?.toolServers?[server.serverID])
        return try #require(retry.target(mac, shown))
    }
    let first = try await read()
    let firstEntry = health.entry(id)
    let firstServer = try retryTarget()
    let original = try #require(model.connection(ofRecord: id))
    #expect(first.link.commandGeneration == 1)
    model.add(record)
    #expect(model.hosts.first?.commandGeneration == 0)
    await ready(2)
    let replacement = try #require(model.connection(ofRecord: id))
    #expect(replacement !== original)
    #expect(health.loadTarget(mac) == nil)
    retry.retry(firstServer, on: mac)
    #expect(retry.sending == nil)
    health.setKeepAwake(.always, recordID: id, from: firstEntry)
    #expect(!health.entry(id).busy)
    #expect(owner.open(mac, in: model, health: health, target: first, ticket: owner.ticket) == nil)
    let fresh = try await read()
    #expect(fresh.link.source.generation == 2)
    #expect(fresh.link.commandGeneration == 1)
    let target = try retryTarget()
    retry.retry(target, on: mac)
    await phoneEventually("current server accepted retry") { retry.waiting == target }
    health.setKeepAwake(.whileWorkRuns, recordID: id, from: health.entry(id))
    await phoneEventually("new Mac confirmed Keep awake") { health.entry(id).keepAwake == .whileWorkRuns }
    let updated = try #require(health.loadTarget(mac))
    let entry = health.entry(id)
    let session = try #require(owner.open(mac, in: model, health: health, target: updated, ticket: owner.ticket))
    await phoneEventually("new Mac received open") { await commands.opens == 1 }
    let terminal = commands.terminal
    try await host.pushHostEvent(.with { $0.terminalUpserted = terminal })
    await phoneEventually("terminal attached to the new Mac") { session.terminal?.catchingUp == false }
    await host.dropAll()
    await ready(3)
    #expect(model.connection(ofRecord: id) === replacement)
    #expect(!session.current)
    #expect(health.loadTarget(mac) == nil)
    health.setKeepAwake(.off, recordID: id, from: entry)
    #expect(!health.entry(id).busy)
    let resumed = try await read()
    #expect(resumed.link.source.generation == 3)
    #expect(resumed.link.commandGeneration == 2)
    #expect(await commands.health == [nil, nil, .whileWorkRuns, nil])
    #expect(await commands.opens == 1)
    #expect(await commands.retries == [server.serverID])
    #expect(await host.subscribes.filter { $0.hasPrefix("term:") } == ["term:\(terminal.terminalID)"])
    #expect(await host.inputs.isEmpty)
    var invalid = try #require(model.hosts.first)
    invalid.record.deviceID = ""
    #expect(PhoneMachineLink(id, hosts: [invalid], connection: replacement, generation: 3) == nil)
    #expect(PhoneMachineLink(id, hosts: [], connection: replacement, generation: 3) == nil)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3728_backgroundActionAndSceneUseIndependentCommandsForReportsAndBothChecks() async throws {
    let folder = try PhoneTempFolder().make()
    let history = FixtureMachineLoad(factsEnabled: true)
    let home = FixtureWorld(machineLoad: history)
    let work = FixtureWorld()
    let id = FixtureHost.record.id
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    defer { Task { await model.stop(); folder.remove() } }
    model.loadRecords()
    #expect(!model.connectForAction("missing"))
    for ready in 1...2 {
        try #require(model.connectForAction(id))
        #expect(model.hosts.first?.commandGeneration == 0)
        await phoneEventually("action connection \(ready)") {
            model.modelListsConnection[id] == ready && model.hosts.first?.catchingUp == false
        }
        #expect(model.hosts.first?.commandGeneration == 1)
        if ready == 1 { await model.stop() }
    }
    let checks = PhoneToolsComparisonChecks()
    func selection() -> [PhoneToolsComparisonChecks.Target] {
        checks.selection(PhoneToolsComparisonChecks.options(machines28(model), model: model))
    }
    model.start()
    await phoneEventually("scene replaces the notification connection") { selection().count == 2 }
    let old = selection()
    let previous = try #require(old.first { $0.mac.id == id })
    #expect(previous.link.source.generation == 3)
    #expect(previous.link.commandGeneration == 1)
    model.add(FixtureHost.record)
    await phoneEventually("both Macs are current") { selection().count == 2 && selection() != old }
    let rows = machines28(model)
    let current = selection()
    checks.check(old, machines: rows, model: model)
    #expect(!checks.busy)
    #expect(await home.agentChecks.isEmpty)
    #expect(await work.agentChecks.isEmpty)
    checks.check(current, machines: rows, model: model)
    await phoneEventually("checked both current registries") { !checks.busy }
    #expect(checks.notice == nil)
    #expect(checks.results(for: current).count == 2)
    #expect(await home.agentChecks.count == 2)
    #expect(await work.agentChecks.count == 2)

    let mac = try #require(rows.first { $0.recordID == id })
    let health = PhoneMachineHealth.live(model)
    health.readAll([mac])
    await phoneEventually("replacement health") { health.loadTarget(mac) != nil }
    let target = try #require(health.loadTarget(mac))
    #expect(target.link.source.generation == 4)
    #expect(target.link.commandGeneration == 1)
    if case .facts(let facts) = try await health.report(mac, target: target, details: true) {
        #expect(facts.engine == "1.2.3")
    } else { Issue.record("Expected this Mac's facts") }
    if case .history(let series) = try await health.report(mac, target: target, details: false) {
        #expect(series.window(.hour)?.total.last?.processes == 400)
    } else { Issue.record("Expected this Mac's history") }
    #expect(await history.factReads == 1)
    #expect(await history.reads == 1)
}
#endif
