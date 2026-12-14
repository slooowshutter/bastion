import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

/// The regular test host supplies a real keyed connection and terminal frames.
/// Hold just the open reply so the list can change on either side of it.
private actor Opens12 {
    let info = BNTerminalInfo.with {
        $0.terminalID = BastionID.make()
        $0.state = .running
        $0.createdMs = 1
        $0.epoch = 1
    }
    var opened: [BNOpenTerminal] = []
    var resized: [BNResizeTerminal] = []
    var pending: (String, PhoneTestWire)?

    func handle(_ command: BNCommand, on wire: PhoneTestWire) async throws -> Bool {
        var message = BNHostMessage()
        message.commandResult.commandID = command.commandID
        switch command.body {
        case .readMachineHealth?:
            message.commandResult.machineHealth = MachineHealthSample.health(.healthy)
        case .openTerminal(let open)?:
            opened.append(open)
            pending = (command.commandID, wire)
            return true
        case .resizeTerminal(let resize)?:
            resized.append(resize)
            message.commandResult.terminal = info
        case .closeTerminal?:
            Issue.record("Leaving Machines closed the shell")
            return true
        default: return false
        }
        await wire.push(try FrameCodec.encode(message))
        return true
    }

    func answer() async throws {
        let (id, wire) = try #require(pending)
        pending = nil
        var message = BNHostMessage()
        message.commandResult.commandID = id
        message.commandResult.terminal = info
        await wire.push(try FrameCodec.encode(message))
    }
}

private struct MachineDialer12: TransportDialer {
    let host: PhoneTestHost
    let opens: Opens12
    let supported: Bool
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), opens: opens, supported: supported)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let opens: Opens12
        let supported: Bool

        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, try await opens.handle(command, on: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? {
            guard let frame = try await inner.receive() else { return nil }
            if supported, case .message(var message) = try FrameCodec.decodeFromHost(frame), case .welcome? = message.body {
                message.welcome.features = ["terminals"]
                return try FrameCodec.encode(message)
            }
            return frame
        }
        func close() async { await inner.close() }
    }
}

@MainActor private struct MachineTest12 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let opens: Opens12
    let model: PhoneModel
    let mac: PhoneMachineRow
    let health: PhoneMachineHealth
    let target: PhoneMachineHealth.LoadTarget
    let owner = PhoneMachineTerminalOwner()

    static func start(supported: Bool = true) async throws -> Self {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let opens = Opens12()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        await host.set(snapshot: phoneSnapshot())
        let dialer = MachineDialer12(host: host, opens: opens, supported: supported)
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("paired Mac") {
            model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
        }
        let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
        let mac = try #require(rows.first)
        let health = PhoneMachineHealth.live(model)
        health.readAll(rows)
        await phoneEventually("current health") { health.loadTarget(mac) != nil }
        let target = try #require(health.loadTarget(mac))
        let test = Self(folder: folder, host: host, opens: opens, model: model, mac: mac, health: health, target: target)
        test.owner.setActive(true)
        return test
    }

    func open() -> PhoneMachineTerminal? {
        owner.open(mac, in: model, health: health, target: target, ticket: owner.ticket)
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    func list() async throws {
        let info = opens.info
        try await host.pushHostEvent(.with { $0.terminalUpserted = info })
        await phoneEventually("terminal on the selected Mac") { model.hosts.first?.host.terminals.first?.id == info.terminalID }
    }

    func requested() async {
        await phoneEventually("one explicit empty open") { await opens.opened == [BNOpenTerminal()] }
    }
}

@MainActor @Test func a3712_replyBeforeListingOnlyAttachesOnceAndKeepsInputAndFitLocal() async throws {
    let test = try await MachineTest12.start()
    defer { Task { await test.stop() } }
    var active: PhoneMachineTerminal?
    #if os(macOS)
    let button = PhoneMachineTerminalButton(mac: test.mac, model: test.model, health: test.health) { mac, target in
        active = test.owner.open(mac, in: test.model, health: test.health, target: target, ticket: test.owner.ticket)
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: button, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let control = try #require(a3012Nodes(root).first { $0.id == "machines.terminal.\(test.mac.recordID)" })
    #expect(control.object.accessibilityLabel?()?.contains(test.mac.machine.name) == true)
    #expect(await test.opens.opened.isEmpty)
    try #require(control.press())
    #else
    active = test.open()
    #endif
    let session = try #require(active)
    #expect(test.open() == nil)
    await test.requested()
    try await test.opens.answer()
    await phoneEventually("waiting for metadata") { session.status.contains("list") }
    #expect(session.terminal == nil && test.model.terminal == nil)
    #expect(await test.host.subscribes == ["host"])
    try await test.list()
    await phoneEventually("only this machine terminal ready") { session.terminal?.catchingUp == false }
    let shown = session.screen(back: {})
    let live = try #require(shown)
    let terminalID = live.values.terminalID
    #expect(live.values.workspace == nil && live.values.tabs.map(\.id) == [terminalID])
    #expect(test.model.terminal == nil && test.model.chat == nil)
    #expect(await test.host.subscribes == ["host", "term:\(terminalID)"])
    #if os(macOS)
    let view = PhoneMachineTerminalScreen(session: session, back: {})
    let image = try PhoneSnapshot.png(drawing: view, dynamicTypeSize: .large)
    Attachment.record(image, named: "a3712-terminal.png")
    #endif
    #expect(await test.opens.resized.isEmpty)
    #expect(await test.host.inputs.isEmpty)
    _ = TerminalScreen.type("x", ctrlLit: false, values: live.values, actions: live.actions)
    TerminalScreen.fit(width: 350, height: 440, actions: live.actions)
    await phoneEventually("one typed key") { await test.host.inputs == [Data("x".utf8)] }
    await phoneEventually("one explicit fit") { await test.opens.resized.map(\.terminalID) == [terminalID] }
    test.model.watchTerminal("another", on: test.mac.recordID)
    #expect(session.terminal == nil && session.problem != nil)
    live.actions.input(Data("y".utf8))
    live.actions.fit(80, 20)
    await phoneEventually("the replacement watch is independent") { test.model.terminal?.catchingUp == false }
    #expect(await test.host.inputs == [Data("x".utf8)])
    #expect(await test.opens.resized.count == 1)
    #expect(test.open() == nil && test.model.terminal?.terminalID == "another")
}

@MainActor @Test func a3712_listBeforeReplyAndDisconnectNeverReplayTheShellOrItsWatch() async throws {
    let test = try await MachineTest12.start()
    defer { Task { await test.stop() } }
    let session = try #require(test.open())
    await test.requested()
    try await test.list()
    #expect(session.terminal == nil)
    try await test.opens.answer()
    await phoneEventually("terminal after confirmation") { session.terminal != nil }
    let shown = session.screen(back: {})
    let old = try #require(shown)
    await test.host.dropAll()
    await phoneEventually("disconnect retires the visit") { session.problem != nil && session.terminal == nil }
    await phoneEventually("new connection") { await test.host.subscribes.filter { $0 == "host" }.count > 1 }
    old.actions.input(Data("z".utf8))
    old.actions.fit(80, 20)
    #expect(test.open() == nil)
    #expect(await test.opens.opened.count == 1)
    #expect(await test.host.subscribes.filter { $0.hasPrefix("term:") }.count == 1)
    #expect(await test.host.inputs.isEmpty)
    #expect(await test.opens.resized.isEmpty)
}

@MainActor @Test func a3712_removalBeforeReplyIsFinalAndCancellationCannotBringBackTheView() async throws {
    for cancel in [false, true] {
        let test = try await MachineTest12.start()
        defer { Task { await test.stop() } }
        let session = try #require(test.open())
        await test.requested()
        try await test.list()
        if cancel { session.end() }
        let id = test.opens.info.terminalID
        try await test.host.pushHostEvent(.with { $0.terminalRemoved.terminalID = id })
        try await test.opens.answer()
        await phoneEventually("retired") { session.problem != nil && test.model.hosts.first?.host.terminals.isEmpty == true }
        #expect(session.terminal == nil && test.model.terminal == nil)
        #expect(await test.host.subscribes == ["host"])
    }
}

@MainActor @Test func a3712_unsupportedStaleAndExistingWatchesDoNotIssueAnOpen() async throws {
    for supported in [false, true] {
        let test = try await MachineTest12.start(supported: supported)
        defer { Task { await test.stop() } }
        var stale = test.mac
        stale.address = "changed"
        #expect(test.owner.open(stale, in: test.model, health: test.health, target: test.target, ticket: test.owner.ticket) == nil)
        if supported {
            test.model.watchTerminal("existing", on: test.mac.recordID)
            #expect(test.open() == nil)
            test.model.unwatchTerminal()
            test.model.modelListsConnection[test.mac.recordID, default: 0] += 1
        }
        #expect(test.open() == nil)
        #expect(await test.opens.opened.isEmpty)
    }
}

@MainActor @Test func a3712_disappearingBeforeSendAndStaleControlsLeaveNoBackgroundWatch() async throws {
    let test = try await MachineTest12.start()
    defer { Task { await test.stop() } }
    let old = test.owner.ticket
    let abandoned = try #require(test.open())
    test.owner.setActive(false)
    test.owner.back(from: abandoned)
    test.owner.setActive(true)
    #expect(test.owner.open(test.mac, in: test.model, health: test.health, target: test.target, ticket: old) == nil)
    #expect(await test.opens.opened.isEmpty)
    let session = try #require(test.open())
    await test.requested()
    try await test.list()
    try await test.opens.answer()
    await phoneEventually("confirmed terminal and stream") { session.terminal != nil }
    let shown = session.screen(back: {})
    let live = try #require(shown)
    test.owner.back(from: abandoned)
    #expect(session.current)
    test.owner.setActive(false)
    #expect(session.terminal == nil && session.problem != nil)
    live.actions.input(Data("z".utf8))
    live.actions.fit(80, 20)
    await phoneEventually("only the host stream remains") { await test.host.activeStreams() == ["host"] }
    #expect(await test.opens.opened.count == 1)
    #expect(await test.opens.resized.isEmpty)
    #expect(await test.host.inputs.isEmpty)
    #expect(test.model.hosts.first?.host.terminals.first?.id == live.values.terminalID)
}


#if os(macOS)
@MainActor @Observable private final class MachineVisit12 {
    var phase = ScenePhase.active
}

private struct MountedMachines12: View {
    let test: MachineTest12
    let visit: MachineVisit12

    var body: some View {
        var actions = WorkspacesActions.none
        actions.machineHealth = test.health
        return MachinesSheet(machines: [test.mac], actions: actions, terminalModel: test.model, terminalVisible: { true })
            .environment(\.scenePhase, visit.phase)
    }
}

@MainActor @Test func a3712_mountedMachinesKeepsOneOwnerUntilBackgroundThenShowsOnlyTheExplanation() async throws {
    let test = try await MachineTest12.start()
    defer { Task { await test.stop() } }
    let visit = MachineVisit12()
    let sheet = MountedMachines12(test: test, visit: visit)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }

    let button = "machines.terminal.\(test.mac.recordID)"
    await phoneEventually("mounted sheet with a live health check") {
        test.health.loadTarget(test.mac) != nil && node(button)?.object.isAccessibilityEnabled?() == true
    }
    #expect(await test.opens.opened.isEmpty)
    let control = try #require(node(button))
    try #require(control.press())
    await test.requested()
    let session = try #require(test.model.machineTerminal)
    await phoneEventually("waiting sheet remains owned by Machines") { node("machines.terminal.stop") != nil }
    try await test.list()
    try await test.opens.answer()
    await phoneEventually("mounted home terminal with keyboard and manual Fit") {
        session.terminal != nil && node("terminal.fit") != nil
    }
    #expect(await test.opens.resized.isEmpty)
    #expect(await test.host.inputs.isEmpty)
    #expect(test.model.terminal == nil)
    visit.phase = .background
    await phoneEventually("background detaches without closing the terminal") {
        root.layoutSubtreeIfNeeded()
        let streams = await test.host.activeStreams()
        return test.model.machineTerminal == nil && session.problem != nil && streams == ["host"]
    }
    visit.phase = .active
    await phoneEventually("foreground never reattaches or opens a second shell") {
        node("machines.terminal.back") != nil && node("terminal.fit") == nil
    }
    let back = try #require(node("machines.terminal.back"))
    try #require(back.press())
    await phoneEventually("back at machine detail") { node(button) != nil }
    #expect(await test.opens.opened.count == 1)
    #expect(await test.host.subscribes.filter { $0.hasPrefix("term:") }.count == 1)
    #expect(test.model.hosts.first?.host.terminals.count == 1)
}
#endif
