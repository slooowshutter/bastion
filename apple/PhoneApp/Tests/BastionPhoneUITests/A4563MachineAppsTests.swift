import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private actor Apps4563 {
    enum Response { case full, empty, invalid, refused, hold }
    private var answer = Response.full
    private var pending: (PhoneTestWire, Data)?
    private(set) var reads = 0
    private(set) var healthReads = 0
    private(set) var other = 0

    func respond(_ value: Response) { answer = value }

    func release() async throws {
        let (wire, frame) = try #require(pending)
        pending = nil
        await wire.push(frame)
    }

    func handle(_ command: BNCommand, wire: PhoneTestWire) async throws -> Bool {
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        switch command.body {
        case .readMachineHealth?:
            healthReads += 1
            reply.commandResult.machineHealth = MachineHealthSample.health(.healthy)
        case .readTailnet?:
            reads += 1
            var report = BNTailnet()
            report.host = "home"
            switch answer {
            case .refused:
                reply.commandResult.error.code = .failedPrecondition
                reply.commandResult.error.message = "private diagnostic"
            case .empty:
                reply.commandResult.tailnet = report
            case .full, .hold, .invalid:
                report.devices = [
                    .with {
                        $0.name = "laptop"
                        $0.os = "macOS"
                        $0.address = "100.78.12.34"
                        $0.online = true
                        $0.apps = ["Office Mac"]
                    },
                    .with {
                        $0.name = "mobile"
                        $0.os = "iOS"
                        $0.address = "100.78.12.35"
                        $0.online = true
                        $0.apps = [answer == .invalid ? "Office Mac" : "My iPhone"]
                    }
                ]
                reply.commandResult.tailnet = report
                if answer == .hold {
                    pending = (wire, try FrameCodec.encode(reply))
                    return true
                }
            }
        default:
            other += 1
            return false
        }
        await wire.push(try FrameCodec.encode(reply))
        return true
    }
}

private struct Dialer4563: TransportDialer {
    let host: PhoneTestHost
    let apps: Apps4563
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), apps: apps)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let apps: Apps4563

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, try await apps.handle(command, wire: inner.wire) { return }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private func withApps4563(
    _ body: @MainActor (Apps4563, PhoneMachineApps, PhoneModel, PhoneMachineRow, PhoneMachineHealth) async throws -> Void
) async throws {
    let folder = try PhoneTempFolder().make()
    let dialer = Dialer4563(host: PhoneTestHost(), apps: Apps4563())
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: dialer.host, keys: keys)
    try folder.records.save([record])
    await dialer.host.set(snapshot: phoneSnapshot())
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Current Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    let store = PhoneMachineHealth.live(model)
    store.readAll(rows)
    await phoneEventually("Fresh health") { store.loadTarget(mac) != nil }
    let target = try #require(store.loadTarget(mac))
    let panel = PhoneMachineApps(mac, store: store, target: target, presented: { true })
    let apps = try #require(panel)
    defer { apps.close() }
    try await body(dialer.apps, apps, model, mac, store)
}

@MainActor @Test func a4563_onlyTheExplicitCheckReadsAppsAndOnlyValidatedNamesReachTheSheet() async throws {
    try await withApps4563 { host, apps, _, _, store in
        let now = Date()
        store.clock = { now }
        let before = await host.other
        #if os(macOS)
        let panel = PhoneMachineAppsPanel(apps: apps).environment(\.scenePhase, .active).frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: panel, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        @MainActor func node(_ name: String) -> A3012Node? {
            root.layoutSubtreeIfNeeded()
            return a3012Nodes(root).first { $0.id == "machines.apps." + name }
        }
        let button = try #require(node("check"))
        #expect(button.object.accessibilityLabel?()?.contains("Home Mac") == true)
        #expect(await host.reads == 0)
        #expect(button.press())
        #else
        apps.check()
        #endif
        await phoneEventually("Names from both apps") { apps.status == .checked(["Office Mac", "My iPhone"], now) }
        #if os(macOS)
        await phoneEventually("Scoped and dated list") { node("checked") != nil && node("name.1") != nil }
        #endif
        await host.respond(.empty)
        apps.check()
        apps.check()
        #expect(apps.status == .checking)
        await phoneEventually("No apps reported") { apps.status == .checked([], now) }
        #if os(macOS)
        await phoneEventually("Explicit empty state") { node("empty") != nil && node("name.0") == nil }
        #endif
        for response in [Apps4563.Response.refused, .invalid] {
            await host.respond(response)
            apps.check()
            await phoneEventually("Unavailable does not imply no apps") { apps.status == .unavailable }
        }
        #if os(macOS)
        await phoneEventually("Safe retry") { node("problem") != nil && node("empty") == nil }
        #endif
        #expect(await host.reads == 4)
        #expect(await host.healthReads == 1)
        #expect(await host.other == before)
    }
}

@MainActor @Test func a4563_inFlightReplyBelongsToOnePresentationAndOneHealthReading() async throws {
    try await withApps4563 { host, apps, model, mac, store in
        let target = try #require(store.loadTarget(mac))
        var wrong = mac
        wrong.address = "another"
        #expect(PhoneMachineApps(wrong, store: store, target: target, presented: { true }) == nil)
        let hiddenPanel = PhoneMachineApps(mac, store: store, target: target, presented: { false })
        let hidden = try #require(hiddenPanel)
        hidden.check()
        #expect(hidden.status == nil)
        await host.respond(.hold)
        apps.check()
        await phoneEventually("One held check") { await host.reads == 1 }
        apps.close()
        try await host.release()
        apps.check()
        #expect(!apps.current && apps.status == nil)

        let newPanel = PhoneMachineApps(mac, store: store, target: target, presented: { true })
        let again = try #require(newPanel)
        again.check()
        await phoneEventually("Fresh visit") { await host.reads == 2 }
        store.read(mac.id)
        try await host.release()
        await phoneEventually("Replaced health") { store.loadTarget(mac) != nil && store.loadTarget(mac) != target }
        #expect(!again.current && again.status == nil)
        again.check()
        let fresh = try #require(store.loadTarget(mac))
        let lastPanel = PhoneMachineApps(mac, store: store, target: fresh, presented: { true })
        let last = try #require(lastPanel)
        await host.respond(.full)
        last.check()
        await phoneEventually("Recovered") { if case .checked = last.status { return true }; return false }
        model.modelListsConnection[mac.id, default: 0] += 1
        #expect(!last.current && last.status == nil)
        last.check()
        #expect(await host.reads == 3)
    }
}
