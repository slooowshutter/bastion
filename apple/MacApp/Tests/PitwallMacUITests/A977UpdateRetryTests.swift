import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A977. On 20 Nov the 14 ran an older engine and refused the app with
// UPDATE_REQUIRED; once it was updated, the app stayed disconnected until it
// was restarted. Here hosts in memory refuse as the test scripts them, and
// the update retry waits on a clock that the test moves by hand: a refused
// host is tried again at each tick, "Connect again" connects at once, an
// unknown device is never tried again, and a host that leaves the app takes
// its timer with it. Nothing reaches a real host, and no token is read from
// the Keychain.

/// The token of every host here: it must show nowhere.
private let a977Token = "a977-secret-Rk2Vn7Qp"

/// What a host in memory answers to `hello`.
private enum A977Answer: Sendable {
    case welcome
    case reject(PWRejectCode)
}

/// A host in memory that answers each `hello` as the test says, and counts
/// the dials. After a `welcome`: an empty snapshot, `done` for each command.
private actor A977Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var answer: A977Answer
    private let hostID: String
    /// The connection attempts that reached the host.
    private(set) var dials = 0
    /// The `list_terminals` commands it answered (the app sends others of its own).
    private(set) var listed = 0
    /// The connections that are open now.
    var openLinks: Int { links.values.filter(\.open).count }

    init(hostID: String, answer: A977Answer) {
        self.hostID = hostID
        self.answer = answer
    }

    /// The host was updated (or paired again): its next `hello` gets this.
    func answer(_ answer: A977Answer) { self.answer = answer }

    func accept() -> Int {
        dials += 1
        links[dials] = Link()
        return dials
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            switch answer {
            case .welcome:
                reply.welcome.protocol = 2
                reply.welcome.hostID = hostID
                reply.welcome.build = "test"
                reply.welcome.os = "macos"
                reply.welcome.features = ["terminals", "workspaces"]
            case .reject(let code):
                // An older host: its range ends below this app's (CONTRACTS-7.md 2.2).
                reply.reject.code = code
                reply.reject.message = "refused by the test"
                reply.reject.protocolMin = 0
                reply.reject.protocolMax = 0
            }
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = PWHostSnapshot()
        case .command(let command):
            if case .listTerminals? = command.body { listed += 1 }
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A977Dialer: TransportDialer {
    let host: A977Host
    func dial() async throws -> any Transport { A977Transport(host: host, link: await host.accept()) }
}

private struct A977Transport: Transport {
    let host: A977Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// The token of every host, and how many times it was read. `pairAgain()`:
/// a new token, as a pairing gives.
private final class A977Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var current = a977Token

    var reads: Int { lock.withLock { count } }
    /// The token that a read gives now.
    var token: String { lock.withLock { current } }

    func pairAgain() { lock.withLock { current += "-paired-again" } }

    func token(forHost hostID: String) throws -> String? {
        lock.withLock {
            count += 1
            return current
        }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A977QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The clock of the update retry, moved by hand: each wait is pending until
/// `tick()`, and a cancelled wait throws at once.
@MainActor
private final class A977Clock {
    private var sleepers: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var made = 0
    /// The waits asked so far.
    private(set) var asked: [Duration] = []

    /// The timers that wait now.
    var pending: Int { sleepers.count }
    /// The waits that ended with no tick: their timer was cancelled.
    private(set) var cancelled = 0

    func sleep(_ duration: Duration) async throws {
        asked.append(duration)
        made += 1
        let id = made
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { sleepers[id] = $0 }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    /// The time of every pending wait is over.
    func tick() {
        let due = sleepers
        sleepers = [:]
        for sleeper in due.values { sleeper.resume() }
    }

    private func cancel(_ id: Int) {
        guard let sleeper = sleepers.removeValue(forKey: id) else { return }
        cancelled += 1
        sleeper.resume(throwing: CancellationError())
    }
}

/// An app on the dock whose hosts are `hosts` (by record ID), and whose
/// update retry waits on `clock`.
@MainActor
private final class A977Bench {
    let app: AppModel
    let clock = A977Clock()
    let tokens = A977Tokens()
    private let root = URL(fileURLWithPath: "/tmp/pw-a977-\(UUID().uuidString.prefix(8))")
    private let suite = "pitwall.test.a977.\(UUID().uuidString)"

    init(_ hosts: [String: A977Host]) throws {
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: tokens, defaults: try #require(UserDefaults(suiteName: suite)), dock: dockHost())
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A977QuietPoster() })
        app.appIsActive = { false }
        let clock = clock
        app.waitForUpdateRetry = { try await clock.sleep($0) }
        app.makeConnection = { record in
            Connection(
                dialer: A977Dialer(host: hosts[record.id] ?? A977Host(hostID: "", answer: .reject(.unknownDevice))),
                credentials: Credentials(deviceID: record.deviceID, token: a977Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.5, 1, 2]))
        }
    }

    func add(_ id: String, _ name: String) async throws {
        try await app.addHost(record(id, name))
    }

    func record(_ id: String, _ name: String) throws -> HostRecord {
        HostRecord(
            id: id, name: name, shortName: String(name.prefix(4)), colorHex: "#f59e0b",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.8:7433/v1/socket"))), deviceID: "device-a977")
    }

    func state(_ id: String) -> ConnectionState? {
        app.tabInputs().first { $0.chip.id == id }?.connection
    }

    /// The "+" menu's words for the host: the chip's reason.
    func reason(_ id: String) -> String? {
        app.tabInputs().first { $0.chip.id == id }.map(TerminalTabs.reason(for:))
    }

    /// "Connect again" of the host's menu.
    func connectAgainItem(_ id: String) throws -> (menu: NSMenu, index: Int) {
        let menu = try #require(app.fullHostChipMenu(forHost: id))
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.connectAgain })
        return (menu, index)
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
private func withA977(_ hosts: [String: A977Host], _ test: @MainActor (A977Bench) async throws -> Void) async throws {
    let bench = try A977Bench(hosts)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

@MainActor
@Test func a977_aHostThatNeedsAnUpdateConnectsOnItsOwnOnceUpdated() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) }
        try await waitUntil("the chip says which side to update", seconds: 30) { bench.reason("rec-work") == "Update Bastion on Work Mac." }
        // One timer, of `Limits.updateRetry`, and one dial so far.
        try await waitUntil("the timer waits", seconds: 30) { bench.clock.pending == 1 }
        #expect(bench.clock.asked == [.seconds(Limits.updateRetry)])
        #expect(await work.dials == 1)

        // Still not updated: the next try is one more dial, refused again, and one timer again.
        bench.clock.tick()
        try await waitUntil("the second try was refused", seconds: 60) {
            await work.dials == 2 && bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1
        }

        // The host is updated: the next try connects, with no click.
        await work.answer(.welcome)
        bench.clock.tick()
        try await waitUntil("Work Mac connected on its own", seconds: 60) { bench.state("rec-work") == .ready }
        #expect(await work.dials == 3, "each try is one connection attempt")
        #expect(bench.clock.pending == 0, "no timer for a connected host")
        #expect(bench.reason("rec-work") == "")
    }
}

@MainActor
@Test func a977_connectAgainConnectsAtOnceAndIsOffWhileConnected() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 }

        // The machine's menu: "Connect again" first, and on.
        let refused = try bench.connectAgainItem("rec-work")
        #expect(refused.index == 0 && refused.menu.items[0].title == "Connect again" && refused.menu.items[0].isEnabled)
        #expect(refused.menu.items[1].isSeparatorItem)

        // The owner updated the 14 and picks it: a new try at once, in place of the timer.
        await work.answer(.welcome)
        refused.menu.performActionForItem(at: refused.index)
        try await waitUntil("Work Mac connected at once, and its timer ended", seconds: 60) { bench.state("rec-work") == .ready && bench.clock.pending == 0 }
        #expect(bench.clock.asked.count == 1, "the timer was not needed")
        #expect(await work.dials == 2)

        // Connected: the item is there, and off; a pick changes nothing.
        let ready = try bench.connectAgainItem("rec-work")
        #expect(!ready.menu.items[ready.index].isEnabled)
        bench.app.connectAgain("rec-work")
        try await waitUntil("Work Mac is still ready, on its one connection", seconds: 60) {
            guard bench.state("rec-work") == .ready else { return false }
            return await work.openLinks == 1
        }
        #expect(await work.dials == 2)
        #expect(!AppModel.canConnectAgain(.connecting) && !AppModel.canConnectAgain(.handshaking) && !AppModel.canConnectAgain(.ready))
        #expect(AppModel.canConnectAgain(.disconnected) && AppModel.canConnectAgain(.rejected(.revoked)))
    }
}

@MainActor
@Test func a977_anUnknownDeviceIsNotTriedAgain() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.unknownDevice))
    let lab = A977Host(hostID: "host-lab", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work, "rec-lab": lab]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await bench.add("rec-lab", "Lab Mac")
        try await waitUntil("both hosts refused this app", seconds: 60) {
            bench.state("rec-work") == .rejected(.unknownDevice) && bench.state("rec-lab") == .rejected(.updateRequired) && bench.clock.pending == 1
        }
        // One timer only: Lab Mac's. Work Mac waits for the owner to pair it again.
        #expect(bench.clock.asked.count == 1)

        // Two ticks: Lab Mac is tried twice more, Work Mac never.
        for tries in [2, 3] {
            bench.clock.tick()
            try await waitUntil("Lab Mac's try \(tries) was refused", seconds: 60) {
                await lab.dials == tries && bench.state("rec-lab") == .rejected(.updateRequired) && bench.clock.pending == 1
            }
        }
        #expect(await work.dials == 1, "an unknown device is not tried again")
        #expect(bench.state("rec-work") == .rejected(.unknownDevice))
        // The host's device list was fixed, and the owner tries it by hand: the token is read again, as at
        // launch. The same token: the same connection starts again.
        let reads = bench.tokens.reads
        let before = try #require(bench.app.work.connection("rec-work"))
        await work.answer(.welcome)
        let item = try bench.connectAgainItem("rec-work")
        #expect(item.menu.items[item.index].isEnabled)
        item.menu.performActionForItem(at: item.index)
        try await waitUntil("Work Mac connected", seconds: 60) {
            guard bench.state("rec-work") == .ready else { return false }
            return await work.openLinks == 1
        }
        #expect(bench.tokens.reads == reads + 1)
        #expect(await work.dials == 2)
        #expect(bench.app.work.connection("rec-work") === before)
        #expect(bench.app.tabInputs().filter { $0.chip.id == "rec-work" }.count == 1)
    }
}

@MainActor
@Test func a977_connectAgainAfterANewPairingTakesTheNewToken() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.unknownDevice))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this Mac", seconds: 60) { bench.state("rec-work") == .rejected(.unknownDevice) }
        let before = try #require(bench.app.work.connection("rec-work"))

        // The owner paired this Mac again: a new token. "Connect again" connects with it, on a new connection.
        bench.tokens.pairAgain()
        await work.answer(.welcome)
        let item = try bench.connectAgainItem("rec-work")
        item.menu.performActionForItem(at: item.index)
        try await waitUntil("Work Mac connected", seconds: 60) {
            guard bench.state("rec-work") == .ready else { return false }
            return await work.openLinks == 1
        }
        #expect(bench.app.work.connection("rec-work") !== before)
        #expect(bench.app.tabInputs().filter { $0.chip.id == "rec-work" }.count == 1)
        // A forward to the host carries the new token too.
        #expect(bench.tokens.token != a977Token)
        #expect(bench.app.review.forwardTarget("rec-work", "w1", 3000)?.token == bench.tokens.token)
    }
}

@MainActor
@Test func a977_connectAgainThenTheMachineAddedAgainLeavesOneConnection() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 }

        // "Connect again", and the same machine added again before it ran: the old connection ends, the new one stays.
        await work.answer(.welcome)
        bench.app.connectAgain("rec-work")
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac is ready on one connection", seconds: 60) {
            guard bench.state("rec-work") == .ready else { return false }
            return await work.openLinks == 1
        }
        #expect(bench.app.tabInputs().filter { $0.chip.id == "rec-work" }.count == 1)
        #expect(bench.clock.pending == 0)
    }
}

@MainActor
@Test func a977_aCommandSentWhileRefusedIsDeliveredAfterConnectAgain() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 }

        // A command (a chat prompt goes the same way) sent while the host refuses: it waits in the connection.
        let connection = try #require(bench.app.work.connection("rec-work"))
        let before = await connection.waitingCommands
        let sent = Task { try await connection.run(.listTerminals(PWListTerminals())) }
        try await waitUntil("the command waits in the connection", seconds: 30) { await connection.waitingCommands == before + 1 }
        #expect(await work.listed == 0)

        // The host is updated, and the owner picks "Connect again": the command is delivered, not failed.
        await work.answer(.welcome)
        let item = try bench.connectAgainItem("rec-work")
        item.menu.performActionForItem(at: item.index)
        let result = try await sent.value
        #expect(result.result == .done(PWDone()))
        #expect(await work.listed == 1)
        try await waitUntil("Work Mac is ready", seconds: 60) { bench.state("rec-work") == .ready }
    }
}

@MainActor
@Test func a977_aHostConnectedAgainReplacesTheOldOneAndItsTimer() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    try await withA977(["rec-work": work]) { bench in
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 }

        // The same host is connected again (a machine added again, a second connect): the old one ends with its timer.
        try await bench.add("rec-work", "Work Mac")
        try await waitUntil("the new connection was refused, with a timer of its own", seconds: 60) {
            await work.dials == 2 && bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 && bench.clock.cancelled == 1
        }
        #expect(bench.clock.asked.count == 2)
        #expect(bench.app.tabInputs().filter { $0.chip.id == "rec-work" }.count == 1)

        // One tick: one try, of the new connection only.
        await work.answer(.welcome)
        bench.clock.tick()
        try await waitUntil("Work Mac connected", seconds: 60) { bench.state("rec-work") == .ready }
        #expect(await work.dials == 3)
        #expect(await work.openLinks == 1)
    }
}

@MainActor
@Test func a977_aHostThatLeavesTheAppTakesItsTimer() async throws {
    let work = A977Host(hostID: "host-work", answer: .reject(.updateRequired))
    let bench = try A977Bench(["rec-work": work])
    try await bench.add("rec-work", "Work Mac")
    try await waitUntil("Work Mac refused this app", seconds: 60) { bench.state("rec-work") == .rejected(.updateRequired) && bench.clock.pending == 1 }

    // The host leaves the app: its timer ends, and its try never comes.
    await bench.stop()
    try await waitUntil("the timer was cancelled", seconds: 30) { bench.clock.pending == 0 }
    bench.clock.tick()
    #expect(await work.dials == 1)
    #expect(bench.app.tabInputs().isEmpty)
}
