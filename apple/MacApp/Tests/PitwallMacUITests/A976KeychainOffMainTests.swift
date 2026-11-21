import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A976. On 20 Nov the app read the Keychain on its main thread at its
// start, and a Keychain prompt froze it. Here a token store holds every read
// until the test opens it, as a prompt does until the owner answers: the main
// actor runs the test's work in that time, the status bar's machine item says
// "Waiting for Keychain access", and the start goes on once the read returns.
// No test here touches the Keychain: the stores are in memory.

/// The token of every host here: it must show nowhere.
private let a976Token = "a976-secret-Hq4Zt8Lw"

private struct A976Denied: Error, CustomStringConvertible {
    var description: String { "the Keychain answered with status -128" }
}

/// Tokens in memory. Each read waits until `open()`, which every test calls
/// (also in a `defer`). Card A976d: in the full suite a read can begin many
/// minutes after its test asked for it, so the hold has no short timeout;
/// 30 minutes is only a net. `denied`: each read throws, as when the owner
/// denies the prompt.
private final class A976GateTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchGroup()
    private var tokens: [String: String]
    private var waiting: [String] = []
    private var started: [String] = []
    private var onMain = false
    private var opened = false
    private let denied: Bool

    init(_ tokens: [String: String] = [:], denied: Bool = false) {
        self.tokens = tokens
        self.denied = denied
        gate.enter()
    }

    /// The hosts whose read waits now.
    var waits: [String] { lock.withLock { waiting } }
    /// The hosts whose read began, in that order, never cleared.
    var began: [String] { lock.withLock { started } }
    /// True when a call ran on the main thread.
    var calledOnMain: Bool { lock.withLock { onMain } }
    var count: Int { lock.withLock { tokens.count } }

    func open() {
        lock.withLock {
            guard !opened else { return }
            opened = true
            gate.leave()
        }
    }

    func token(forHost hostID: String) throws -> String? {
        lock.withLock {
            onMain = onMain || Thread.isMainThread
            waiting.append(hostID)
            started.append(hostID)
        }
        let result = gate.wait(timeout: .now() + 1800)
        return try lock.withLock {
            waiting.removeAll { $0 == hostID }
            guard result == .success else { throw CancellationError() }
            if denied { throw A976Denied() }
            return tokens[hostID]
        }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock {
            onMain = onMain || Thread.isMainThread
            tokens[hostID] = token
        }
    }
}

/// A host in memory: a `welcome`, an empty snapshot, `done` for each command.
private actor A976Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String

    init(hostID: String = "host-work") {
        self.hostID = hostID
    }

    /// The connections that are open now.
    var openLinks: Int { links.values.filter(\.open).count }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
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
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.build = "test"
            reply.welcome.os = "macos"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = PWHostSnapshot()
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A976Dialer: TransportDialer {
    let host: A976Host
    func dial() async throws -> any Transport { A976Transport(host: host, link: await host.accept()) }
}

private struct A976Transport: Transport {
    let host: A976Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

@MainActor
private final class A976QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// An app on the dock with `tokens`, its folders under `root`.
@MainActor
private func a976App(_ tokens: A976GateTokens, root: URL, engineBin: URL? = nil) throws -> (AppModel, DockAppHost) {
    let dock = dockHost()
    let bin = engineBin ?? root
    let app = AppModel(
        config: AppConfig(
            enginePath: bin.appendingPathComponent("pitwalld"), toolPath: bin.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: tokens, defaults: try #require(UserDefaults(suiteName: "pitwall.test.a976.\(UUID().uuidString)")), dock: dock)
    app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A976QuietPoster() })
    app.appIsActive = { false }
    app.chat.windowIsKey = { false }
    return (app, dock)
}

private func a976WorkMac() throws -> HostRecord {
    HostRecord(
        id: "rec-work", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.8:7433/v1/socket"))), deviceID: "device-a976")
}

/// The status bar's machine item, as the app's bar reads it now.
@MainActor
private func a976MachineItem(_ app: AppModel, _ dock: DockAppHost) -> StatusBarItem? {
    AppStatusWords.items(AppStatusReader(app: app, dock: dock).read(), actions: .none).first { $0.id == .host }
}

/// Main-actor work while a read waits: the window lays out and draws, and a
/// task of the main actor gets its turn.
@MainActor
private func a976MainActorWorks(_ dock: DockAppHost) async {
    let root = dock.rootView
    root.layoutSubtreeIfNeeded()
    if let picture = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
        root.cacheDisplay(in: root.bounds, to: picture)
    }
    let answer = await Task { @MainActor in 6 * 7 }.value
    #expect(answer == 42)
}

@MainActor
@Test func a976_aHostWhoseTokenReadWaitsLeavesTheAppFree() async throws {
    let root = URL(fileURLWithPath: "/tmp/pw-a976-\(UUID().uuidString.prefix(8))")
    let record = try a976WorkMac()
    let tokens = A976GateTokens([record.id: a976Token])
    let (app, dock) = try a976App(tokens, root: root)
    let host = A976Host()
    app.makeConnection = { record in
        Connection(
            dialer: A976Dialer(host: host), credentials: Credentials(deviceID: record.deviceID, token: a976Token, build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2, 0.5, 1, 2]))
    }
    defer { tokens.open() }

    let adding = Task { try await app.addHost(record) }
    try await waitUntil("the read of Work Mac's token began", seconds: 30) { tokens.began.contains(record.id) }
    #expect(tokens.waits == [record.id], "the read waits")

    // The read waits on the token queue; the main actor runs this test.
    await a976MainActorWorks(dock)
    #expect(!tokens.calledOnMain, "a token read ran on the main thread")
    #expect(app.tabInputs().isEmpty, "the connection waits for its token")
    #expect(app.keychainWaits.map(\.id) == [record.id])
    let waiting = try #require(a976MachineItem(app, dock), "the machine item shows while the read waits")
    #expect(waiting.text == "Work Mac" && waiting.tone == .busy)
    #expect(waiting.tooltip == "Runs on Work Mac. Waiting for Keychain access")
    #expect(waiting.menu?.rows.map(\.detail) == ["Waiting for Keychain access"])

    // The owner answers: the start goes on and the host connects.
    tokens.open()
    try await adding.value
    try await waitUntil("Work Mac is ready", seconds: 60) { app.tabInputs().first { $0.chip.id == record.id }?.connection == .ready }
    #expect(app.keychainWaits.isEmpty)
    #expect(a976MachineItem(app, dock)?.tooltip == "Runs on Work Mac")
    // A forward carries the token that the connection read: no second read on the main thread.
    #expect(app.review.forwardTarget(record.id, "w1", 3000)?.token == a976Token)
    #expect(app.forwardProblem(record.id) == nil)
    #expect(!tokens.calledOnMain)
    await app.stop()
}

@MainActor
@Test func a976_aDeniedReadSaysPairAgainAndTheAppGoesOn() async throws {
    let root = URL(fileURLWithPath: "/tmp/pw-a976-\(UUID().uuidString.prefix(8))")
    let record = try a976WorkMac()
    let tokens = A976GateTokens([record.id: a976Token], denied: true)
    let (app, _) = try a976App(tokens, root: root)
    var dialed = false
    app.makeConnection = { record in
        dialed = true
        return Connection(dialer: A976Dialer(host: A976Host()), credentials: Credentials(deviceID: record.deviceID, token: "", build: "test"))
    }
    tokens.open()

    // The owner denied the prompt: the notice of a host with no token, no throw, no connection.
    try await app.addHost(record)
    #expect(app.lastNotice == "Work Mac has no token on this Mac. Pair it again.")
    #expect(!dialed && app.tabInputs().isEmpty && app.keychainWaits.isEmpty)
    #expect(!tokens.calledOnMain)
    await app.stop()
}

@MainActor
@Test func a976_theLocalEngineStartsOnceItsTokenReadReturns() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    for name in ["pitwalld", "pitwall"] {
        let path = bin.appendingPathComponent(name).path
        try #require(FileManager.default.isExecutableFile(atPath: path), "\(path) is missing. Run `cargo build` in engine/ first")
    }
    // A short root: the path of a Unix socket is at most 103 bytes. Not the
    // standard root, so the engine is a child process of this test.
    let root = URL(fileURLWithPath: "/private/tmp/pw-a976-\(UUID().uuidString.prefix(8).lowercased())")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("state"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    setenv("SHELL", "/bin/sh", 1)
    let tokens = A976GateTokens()
    let (app, dock) = try a976App(tokens, root: root, engineBin: bin)
    defer { tokens.open() }

    // The start that froze the app on 20 Nov: `LocalEngine.startEngine` reads the token of This Mac.
    let starting = Task { try await app.start() }
    try await waitUntil("the Local engine's token read began", seconds: 60) { tokens.began.count == 1 }
    #expect(tokens.waits.count == 1, "the read waits")
    await a976MainActorWorks(dock)
    #expect(!tokens.calledOnMain, "a token read ran on the main thread")
    #expect(app.tabInputs().isEmpty, "This Mac waits for its token")
    try await waitUntil("the machine item says so", seconds: 30) { a976MachineItem(app, dock)?.tooltip == "Runs on This Mac. Waiting for Keychain access" }
    let waiting = try #require(a976MachineItem(app, dock))
    #expect(waiting.text == "This Mac" && waiting.tone == .busy)
    #expect(waiting.menu?.rows.map(\.detail) == ["Waiting for Keychain access"])

    // The owner answers: the engine makes its token, starts, and This Mac connects.
    tokens.open()
    do {
        try await starting.value
        try await waitUntil("This Mac is ready", seconds: 60) { app.tabInputs().first?.connection == .ready }
        #expect(app.keychainWaits.isEmpty)
        #expect(tokens.count == 1, "the token that `pitwall token new` made is in the store")
        #expect(a976MachineItem(app, dock)?.tooltip == "Running here, on this Mac")
        #expect(!tokens.calledOnMain)
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}

// Card A976b. The reads of the launch may wait for a Keychain prompt as long
// as the owner leaves it open. A host added in that time keeps its place, and
// a host connected twice (added, then read from the host file by the start)
// shows once, with one live connection.
@MainActor
@Test func a976_aHostAddedWhileTheLaunchReadWaitsShowsOnceWithOneConnection() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    for name in ["pitwalld", "pitwall"] {
        let path = bin.appendingPathComponent(name).path
        try #require(FileManager.default.isExecutableFile(atPath: path), "\(path) is missing. Run `cargo build` in engine/ first")
    }
    let root = URL(fileURLWithPath: "/private/tmp/pw-a976b-\(UUID().uuidString.prefix(8).lowercased())")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("state"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    setenv("SHELL", "/bin/sh", 1)
    let work = try a976WorkMac()
    let lab = HostRecord(
        id: "rec-lab", name: "Lab Mac", shortName: "Lab", colorHex: "#c084fc",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: "device-a976")
    // The host file of the launch holds Work Mac; Lab Mac comes while the launch waits.
    try HostRecordFile(url: root.appendingPathComponent("hosts.json")).save([work])
    let tokens = A976GateTokens([work.id: a976Token, lab.id: a976Token])
    let (app, _) = try a976App(tokens, root: root, engineBin: bin)
    defer { tokens.open() }
    let hosts = [work.id: A976Host(hostID: "host-work"), lab.id: A976Host(hostID: "host-lab")]
    let local = A976Host(hostID: "host-local")
    app.makeConnection = { record in
        Connection(
            dialer: A976Dialer(host: hosts[record.id] ?? local), credentials: Credentials(deviceID: record.deviceID, token: a976Token, build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2, 0.5, 1, 2]))
    }

    let starting = Task { try await app.start() }
    try await waitUntil("the Local engine's token read began", seconds: 60) { tokens.began.count == 1 }
    #expect(tokens.waits.count == 1, "the read waits")
    // While it waits, Work Mac (also in the host file) and Lab Mac are added.
    let addingWork = Task { try await app.addHost(work) }
    let addingLab = Task { try await app.addHost(lab) }
    try await waitUntil("their reads began too", seconds: 60) { tokens.began.contains(work.id) && tokens.began.contains(lab.id) }
    #expect(tokens.waits.count == 3, "the three reads wait")

    tokens.open()
    do {
        try await addingWork.value
        try await addingLab.value
        try await starting.value
        try await waitUntil("the three machines are ready", seconds: 60) {
            let inputs = app.tabInputs()
            return inputs.count == 3 && inputs.allSatisfy { $0.connection == .ready }
        }
        let ids = app.tabInputs().map(\.chip.id)
        #expect(ids.count == Set(ids).count, "each machine once: \(ids)")
        #expect(ids.dropFirst() == [work.id, lab.id], "the host file's order, then the host added during the wait: \(ids)")
        #expect(app.tabInputs().first?.isLocal == true)
        #expect(await hosts[work.id]?.openLinks == 1, "one live connection to Work Mac")
        #expect(await hosts[lab.id]?.openLinks == 1)
        #expect(await local.openLinks == 1)
        #expect(app.host.model.hosts.map(\.id) == ids)
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}
