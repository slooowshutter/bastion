import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A1702 (CONTRACTS-17.md 2.4, bug 3 of docs/BUGS.md): a machine whose
// engine answered "update required" says "Needs an update", with its reason
// line under its name, in Settings › Machines and in the status bar's
// Machines menu; it keeps that state while card A977 tries it again every
// minute; and its "…" has "Update…" first, which opens "Add a machine".
// Hosts in memory answer as the test says, the retry waits on a clock that
// the test moves, and a dial can be held to look at the retry in the middle.
// Nothing reaches a real host; no token is read from the Keychain.

private let a1702Token = "a1702-secret-Wm4Tq8Zc"
private let a1702Shots = URL(fileURLWithPath: "/tmp/a1702-shots")
private let a1702ThisMac = MachinesThisMac(model: "MacBook Pro (16-inch, Nov 2024)", system: "macOS 26.1")
private let a1702Build = "0a0e1d32ab12"

private struct A1702Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

/// What a host in memory answers to `hello`.
private enum A1702Answer: Sendable {
    case welcome
    /// `UPDATE_REQUIRED` with this range: (0, 0) is a host older than this app, a range above
    /// `Limits.protocolVersionMin` one newer.
    case updateRequired(min: UInt32, max: UInt32)
}

/// A host in memory: it answers each `hello` as the test says, and counts the dials. While it is down a dial
/// fails; while it holds, a dial waits for `release()`, and the connection stays `connecting`.
private actor A1702Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var answer: A1702Answer
    private var down = false
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private let hostID: String
    private let build: String
    private(set) var dials = 0

    init(hostID: String, build: String = a1702Build, answer: A1702Answer) {
        self.hostID = hostID
        self.build = build
        self.answer = answer
    }

    func answer(_ answer: A1702Answer) { self.answer = answer }
    func goDown() { down = true }
    func comeUp() { down = false }
    func hold() { holding = true }

    func release() {
        holding = false
        let waiting = held
        held = []
        for dial in waiting { dial.resume() }
    }

    /// The dials that wait for `release()`.
    var waiting: Int { held.count }

    func accept() async throws -> Int {
        if holding { await withCheckedContinuation { held.append($0) } }
        guard !down else { throw A1702Down() }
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
                reply.welcome.build = build
                reply.welcome.os = "macos"
                reply.welcome.features = ["terminals", "workspaces"]
            case .updateRequired(let min, let max):
                reply.reject.code = .updateRequired
                reply.reject.message = "refused by the test"
                reply.reject.protocolMin = min
                reply.reject.protocolMax = max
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
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A1702Dialer: TransportDialer {
    let host: A1702Host
    func dial() async throws -> any Transport { A1702Transport(host: host, link: try await host.accept()) }
}

private struct A1702Transport: Transport {
    let host: A1702Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A1702Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a1702Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A1702QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The clock of A977's retry, moved by hand: each wait is pending until `tick()`; a cancelled wait throws.
@MainActor
private final class A1702Clock {
    private var sleepers: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var made = 0

    var pending: Int { sleepers.count }

    func sleep(_ duration: Duration) async throws {
        made += 1
        let id = made
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { sleepers[id] = $0 }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    func tick() {
        let due = sleepers
        sleepers = [:]
        for sleeper in due.values { sleeper.resume() }
    }

    private func cancel(_ id: Int) {
        sleepers.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A1702Kept<Value> {
    var values: [Value] = []
}

/// The app on the dock with four hosts, in the host file's order: This Mac (the Local engine), Home Mac
/// (connected), Work Mac (older than this app: "Update Bastion on Work Mac.") and Lab Mac (newer than this app:
/// "Update Bastion on this Mac."). The page's feed watches the hosts as a page that shows them does.
@MainActor
private final class A1702Bench {
    let app: AppModel
    let dock: DockAppHost
    let clock = A1702Clock()
    let local = A1702Host(hostID: "host-local", build: "dev", answer: .welcome)
    let home = A1702Host(hostID: "host-home", answer: .welcome)
    let work = A1702Host(hostID: "host-work", answer: .updateRequired(min: 0, max: 0))
    let lab = A1702Host(hostID: "host-lab", answer: .updateRequired(min: 9, max: 9))
    let feed: MachinesFeed
    let reader: AppStatusReader
    private let suite = "pitwall.test.a1702.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a1702-\(UUID().uuidString.prefix(8))")

    init() async throws {
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A1702Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A1702QuietPoster() })
        app.appIsActive = { false }
        let clock = clock
        app.waitForUpdateRetry = { try await clock.sleep($0) }
        // The status bar's reader makes the feed of the app, as the app's status bar does at launch.
        reader = AppStatusReader(app: app, dock: dock)
        _ = reader.read()
        feed = MachinesFeed.of(app)
        feed.watch(true)
        let hosts = ["rec-local": local, "rec-home": home, "rec-work": work, "rec-lab": lab]
        app.makeConnection = { record in
            Connection(
                dialer: A1702Dialer(host: hosts[record.id] ?? A1702Host(hostID: "", answer: .welcome)),
                credentials: Credentials(deviceID: record.deviceID, token: a1702Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.2, 0.5, 1]))
        }
        for (id, name, endpoint) in [
            ("rec-local", "This Mac", HostRecord.Endpoint.local(socketPath: root.appendingPathComponent("s").path)),
            ("rec-home", "Home Mac", .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket")))),
            ("rec-work", "Work Mac", .webSocket(url: try #require(URL(string: "ws://100.64.0.8:7433/v1/socket")))),
            ("rec-lab", "Lab Mac", .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket")))),
        ] {
            try await app.addHost(
                HostRecord(id: id, name: name, shortName: String(name.prefix(4)), colorHex: "#5b8def", endpoint: endpoint, deviceID: "device-a1702"))
        }
        try await waitUntil("This Mac and Home Mac are ready, Work Mac and Lab Mac refused this app, each with its timer", seconds: 120) {
            self.connection("rec-local") == .ready && self.connection("rec-home") == .ready
                && self.connection("rec-work") == .rejected(.updateRequired) && self.connection("rec-lab") == .rejected(.updateRequired)
                && self.clock.pending == 2
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The state of the host's connection as the app has it.
    func connection(_ id: String) -> ConnectionState? {
        app.tabInputs().first { $0.chip.id == id }?.connection
    }

    /// The host's row of the Machines page, as the page words it now.
    func row(_ id: String) -> MachineEntry? {
        MachineEntry.lines(feed.facts, thisMac: a1702ThisMac).first { $0.id == id }
    }

    /// The host's row of the status bar's Machines menu, read now.
    func menuRow(_ id: String) -> AppStatusState.Machine? {
        reader.read().machines.first { $0.id == id }
    }
}

@MainActor
private func withA1702(_ test: @MainActor (A1702Bench) async throws -> Void) async throws {
    let bench = try await A1702Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

private func a1702Facts(
    _ connection: ConnectionState, reason: String = "", failed: Bool = false, isLocal: Bool = false
) -> AppModel.MachineFacts {
    AppModel.MachineFacts(
        id: "h", name: "Studio", isLocal: isLocal, connection: connection, reason: reason, failed: failed, build: "", os: "macos",
        workspaces: nil, canApprove: false)
}

@MainActor
private func a1702Titles(_ menu: NSMenu?) -> [String] {
    (menu?.items ?? []).map { $0.isSeparatorItem ? "—" : "\($0.title) \($0.isEnabled ? "on" : "off")" }
}

// MARK: - The words

@MainActor @Test func a1702_theRowOfAMachineThatNeedsAnUpdate() {
    let older = MachineEntry.olderHostLine("Studio")
    #expect(older == "Update Bastion on Studio.")
    #expect(MachineEntry.olderMacLine == "Update Bastion on this Mac.")

    // Refused with UPDATE_REQUIRED: "Needs an update", not "Not connected", with its line under the name.
    for line in [older, MachineEntry.olderMacLine] {
        let row = MachineEntry.line(a1702Facts(.rejected(.updateRequired), reason: line, failed: true), thisMac: a1702ThisMac)
        #expect(row.state == .needsUpdate(line))
        #expect(row.state.word == "Needs an update")
        #expect(row.state.reason == line, "the line under the name")
        #expect(row.state.sentence == "Needs an update. \(line)", "the tooltip and VoiceOver say both")
        #expect(row.state.tone == .error, "not connected, in the color of a machine that is not")
    }

    // Every other state is as before, with no line under the name.
    #expect(MachineEntry.state(a1702Facts(.rejected(.revoked), reason: "Refused by Studio: revoked")) == .notConnected("Refused by Studio: revoked"))
    #expect(MachineEntry.state(a1702Facts(.disconnected)) == .notConnected(""))
    #expect(MachineEntry.state(a1702Facts(.connecting)) == .connecting)
    #expect(MachineEntry.state(a1702Facts(.ready)) == .connected)
    #expect(MachineEntry.state(a1702Facts(.ready, isLocal: true)) == .runningHere)
    let others: [MachineEntry.State] = [.runningHere, .connected, .connecting, .notConnected("x")]
    #expect(others.allSatisfy { $0.reason == nil })
}

@MainActor @Test func a1702_theLineIsKeptWhileTheHostIsTriedAgainAndNoLonger() {
    let older = MachineEntry.olderHostLine("Work Mac")
    let newer = MachineEntry.olderMacLine
    let socket = "Could not connect to the server. (NSURLErrorDomain -1004)"
    func line(_ connection: ConnectionState, _ failure: String?, _ kept: String?) -> String? {
        MachineEntry.updateLine(name: "Work Mac", connection: connection, failure: failure, kept: kept)
    }

    // Refused: the line the app made of the reject, whichever side is older.
    #expect(line(.rejected(.updateRequired), older, nil) == older)
    #expect(line(.rejected(.updateRequired), newer, older) == newer)
    // Before the app made it, the failure is still the cause of an earlier try: the kept line, else the older host's.
    #expect(line(.rejected(.updateRequired), socket, newer) == newer)
    #expect(line(.rejected(.updateRequired), nil, newer) == newer)
    #expect(line(.rejected(.updateRequired), socket, nil) == older)
    #expect(line(.rejected(.updateRequired), nil, nil) == older)

    // A977's try: connecting and handshaking keep the line; with none kept, nothing is made up.
    for state in [ConnectionState.connecting, .handshaking] {
        #expect(line(state, nil, newer) == newer)
        #expect(line(state, socket, older) == older)
        #expect(line(state, socket, nil) == nil)
    }

    // Connected, down, or refused for another reason: no update any more.
    for state in [ConnectionState.ready, .disconnected, .rejected(.revoked), .rejected(.unknownDevice), .unverified, .keyMissing] {
        #expect(line(state, older, older) == nil, "\(state)")
    }

    // Read twice in one change, the answer is the same: the status bar and the feed may read in either order.
    for state in [ConnectionState.rejected(.updateRequired), .connecting, .handshaking, .ready, .disconnected] {
        for failure in [older, newer, socket, nil] {
            for kept in [older, newer, nil] {
                let once = line(state, failure, kept)
                #expect(line(state, failure, once) == once)
            }
        }
    }
}

@MainActor @Test func a1702_theStatusBarsMachinesMenuSaysItNeedsAnUpdate() throws {
    let older = MachineEntry.olderHostLine("Work Mac")
    var state = AppStatusState()
    state.machines = [
        AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true, state: .ready, workspaces: 1),
        AppStatusState.Machine(id: "work", name: "Work Mac", state: .needsUpdate(older)),
        AppStatusState.Machine(id: "lab", name: "Lab Mac", state: .needsUpdate(MachineEntry.olderMacLine)),
    ]
    state.hostID = "work"
    let dialed = A1702Kept<String>()
    var actions = AppStatusActions.none
    actions.connectAgain = { dialed.values.append($0) }
    let item = try #require(AppStatusWords.host(state, actions))
    let menu = try #require(item.menu)

    // The state, then the reason line, then what a click does.
    #expect(
        menu.rows.map(\.detail) == [
            "Running here, on this Mac\n1 workspace",
            "Needs an update\nUpdate Bastion on Work Mac.\nClick to connect again",
            "Needs an update\nUpdate Bastion on this Mac.\nClick to connect again",
        ])
    #expect(menu.rows.map(\.tone) == [.ok, .error, .error])
    // A click connects again at once, as it did for a machine not connected: the owner may have just updated it.
    menu.rows[1].run?()
    #expect(dialed.values == ["work"])

    // The machine item of the bar, when the workspace runs there.
    #expect(item.tone == .error)
    #expect(item.tooltip == "Runs on Work Mac. Needs an update. Update Bastion on Work Mac.")

    // With no way to connect again, the row only tells.
    let quiet = try #require(AppStatusWords.host(state, .none)?.menu)
    #expect(quiet.rows[1].detail == "Needs an update\nUpdate Bastion on Work Mac." && quiet.rows[1].run == nil)

    // The fixture's menu (`--fixture --machines-menu`) has its Mac mini that needs an update, last.
    let fixture = try #require(Fixture.machinesMenu)
    #expect(fixture.rows.last?.text == "Mac mini")
    #expect(fixture.rows.last?.detail == "Needs an update\nUpdate Bastion on Mac mini.\nClick to connect again")
}

// MARK: - On the app

@MainActor @Test func a1702_aRefusedHostNeedsAnUpdateOnThePageAndInTheMenu() async throws {
    try await withA1702 { bench in
        try await waitUntil("the page and the menu say which machine needs an update", seconds: 30) {
            bench.row("rec-work")?.state == .needsUpdate("Update Bastion on Work Mac.")
                && bench.row("rec-lab")?.state == .needsUpdate("Update Bastion on this Mac.")
                && bench.menuRow("rec-work")?.state == .needsUpdate("Update Bastion on Work Mac.")
                && bench.menuRow("rec-lab")?.state == .needsUpdate("Update Bastion on this Mac.")
        }
        #expect(bench.row("rec-work")?.state.word == "Needs an update")
        #expect(bench.row("rec-home")?.state == .connected && bench.row("rec-local")?.state == .runningHere)
        #expect(bench.menuRow("rec-home")?.state == .ready)

        // The window's search and the command bar find it by its state.
        let rows = MachinesPageRows.rows(of: bench.feed, thisMac: a1702ThisMac)
        #expect(rows.first { $0.id == MachinesPageRows.host("rec-work") }?.keywords.contains("Needs an update") == true)

        // The Dashboard's Machines page reads the same feed.
        let cards = DashboardMachine.make(facts: bench.feed.facts, hosts: [], state: DashboardState(), thisMac: a1702ThisMac)
        #expect(cards.first { $0.id == "rec-work" }?.state == .needsUpdate("Update Bastion on Work Mac."))
    }
}

@MainActor @Test func a1702_theRowKeepsItsStateWhileA977TriesAgainAndLeavesItWhenTheHostIsDownOrUpdated() async throws {
    try await withA1702 { bench in
        try await waitUntil("Work Mac needs an update", seconds: 30) { bench.row("rec-work")?.state == .needsUpdate("Update Bastion on Work Mac.") }

        // At every change of the app: what the app has, what the page's row says, what the menu's row says.
        let seen = A1702Kept<(ConnectionState?, MachineEntry.State?, AppStatusState.Machine.State?)>()
        let previous = bench.app.onChange
        bench.app.onChange = { [weak bench] in
            previous?()
            guard let bench else { return }
            seen.values.append((bench.connection("rec-work"), bench.row("rec-work")?.state, bench.menuRow("rec-work")?.state))
        }

        // A977's next try, held in the middle: the app is connecting, and both rows still say it needs an update.
        await bench.work.hold()
        bench.clock.tick()
        try await waitUntil("Work Mac's try dials", seconds: 60) {
            guard bench.connection("rec-work") == .connecting else { return false }
            return await bench.work.waiting == 1
        }
        #expect(bench.row("rec-work")?.state == .needsUpdate("Update Bastion on Work Mac."))
        #expect(bench.menuRow("rec-work")?.state == .needsUpdate("Update Bastion on Work Mac."))

        // Still not updated: refused again, with a new timer. Not one change said anything else.
        await bench.work.release()
        try await waitUntil("the try was refused again", seconds: 60) {
            guard bench.connection("rec-work") == .rejected(.updateRequired), bench.clock.pending == 2 else { return false }
            return await bench.work.dials == 2
        }
        #expect(seen.values.contains { $0.0 == .connecting }, "the try went through connecting")
        #expect(seen.values.allSatisfy { $0.1 == .needsUpdate("Update Bastion on Work Mac.") }, "the page's row never blinked")
        #expect(seen.values.allSatisfy { $0.2 == .needsUpdate("Update Bastion on Work Mac.") }, "the menu's row never blinked")

        // The host is down at the next try (the owner updates it): not connected, which is all the app knows now.
        await bench.work.goDown()
        bench.clock.tick()
        try await waitUntil("Work Mac does not answer", seconds: 60) {
            if case .notConnected? = bench.row("rec-work")?.state, case .offline? = bench.menuRow("rec-work")?.state { return true }
            return false
        }
        #expect(bench.feed.menu(forHost: "rec-work")?.items.first?.title == "Connect again", "no \"Update…\" for a machine that is down")

        // It comes back updated: connected, with no line and no "Update…".
        await bench.work.answer(.welcome)
        await bench.work.comeUp()
        try await waitUntil("Work Mac is connected", seconds: 60) {
            bench.row("rec-work")?.state == .connected && bench.menuRow("rec-work")?.state == .ready
        }
        #expect(bench.row("rec-work")?.state.reason == nil)
        #expect(!(bench.feed.menu(forHost: "rec-work")?.items ?? []).contains { $0.identifier?.rawValue == MachinesFeed.updateItem })
        bench.app.onChange = previous
    }
}

@MainActor @Test func a1702_updateComesFirstInTheMenuOfAMachineTooOldAndOpensAddAMachine() async throws {
    try await withA1702 { bench in
        // The lead: Lab Mac's line must be the final one (this Mac is to update), not a first failure under load.
        try await waitUntil("Work Mac and Lab Mac need an update", seconds: 30) {
            bench.row("rec-work")?.state.reason != nil && bench.row("rec-lab")?.state == .needsUpdate("Update Bastion on this Mac.")
        }

        // Work Mac is older than this Mac: "Update…" first, then the chip's own items.
        let menu = try #require(bench.feed.menu(forHost: "rec-work"))
        let chip = try #require(bench.app.fullHostChipMenu(forHost: "rec-work"))
        #expect(a1702Titles(menu) == ["Update… on"] + a1702Titles(chip))
        #expect(menu.items[0].identifier?.rawValue == MachinesFeed.updateItem)
        #expect(menu.items[0].toolTip == "Update Bastion on Work Mac.")
        #expect(menu.items[1].title == "Connect again" && menu.items[1].isEnabled)

        // Lab Mac is newer: this Mac is the one to update, and nothing on Lab Mac is. Home Mac is connected.
        #expect(bench.feed.menu(forHost: "rec-lab").map(a1702Titles) == a1702Titles(bench.app.fullHostChipMenu(forHost: "rec-lab")))
        #expect(bench.feed.menu(forHost: "rec-home").map(a1702Titles) == a1702Titles(bench.app.fullHostChipMenu(forHost: "rec-home")))

        // The "…" of the row: "Update…" opens "Add a machine", as "Add a machine…" does.
        bench.feed.present = { menu, _, rightAligned in
            #expect(rightAligned)
            menu.performActionForItem(at: 0)
            return true
        }
        #expect(!bench.app.addMachineSheetIsOpen)
        bench.feed.openMenu(forHost: "rec-work", under: nil)
        #expect(bench.app.addMachineSheetIsOpen)
        bench.app.closeAddMachine()
        #expect(!bench.app.addMachineSheetIsOpen)

        // No token in the rows, the menus or their tooltips.
        var said = MachineEntry.lines(bench.feed.facts, thisMac: a1702ThisMac).map { "\($0)" }
        said += (bench.reader.read().machines).map { "\($0)" }
        said += menu.items.flatMap { [$0.title, $0.toolTip ?? ""] }
        #expect(!said.contains { $0.contains(a1702Token) })
    }
}

// MARK: - Pictures

/// A Settings window at the Machines page that never comes on the screen, with this Mac's words fixed.
@MainActor
private final class A1702Window {
    let suite = "pitwall.test.a1702.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController

    init(theme: String, app: AppModel) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .machines ? SettingsPage.machinesPage(thisMac: a1702ThisMac) : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.app = app
        controller.model.page = .machines
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once it shows `red` dots of a machine not connected in the column of the states, also
    /// kept in /tmp/a1702-shots as `name`.
    func shot(_ name: String, red: Int) async throws -> Data {
        var png: Data?
        try await waitUntil("\(name) shows \(red) machines not connected", seconds: 30) {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            png = try? controller.picture()
            return png.map { a1702Dots(StatusBarLook.toneColor(.error), in: $0) == red } ?? false
        }
        let shot = try #require(png)
        try FileManager.default.createDirectory(at: a1702Shots, withIntermediateDirectories: true)
        try shot.write(to: a1702Shots.appendingPathComponent(name))
        return shot
    }
}

/// The dots of `color` in the column of the states of the Machines page: runs of rows that hold a pixel of it.
@MainActor
private func a1702Dots(_ color: NSColor, in png: Data) -> Int {
    guard let bitmap = NSBitmapImageRep(data: png), let target = color.usingColorSpace(bitmap.colorSpace) else { return -1 }
    let scale = CGFloat(bitmap.pixelsWide) / SettingsMetrics.width
    let right = SettingsMetrics.side + SettingsMetrics.pageWidth
    let top8 = CGFloat((1 << bitmap.bitsPerSample) - 1)
    var parts = [CGFloat](repeating: 0, count: target.numberOfComponents)
    target.getComponents(&parts)
    let wanted = parts.prefix(3).map { Int(($0 * top8).rounded()) }
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    let first = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
    var runs = 0
    var last: Int?
    for y in Int(SettingsMetrics.header * scale)..<min(bitmap.pixelsHigh, Int(480 * scale)) {
        var found = false
        for x in Int((right - 200) * scale)..<min(bitmap.pixelsWide, Int(right * scale)) {
            bitmap.getPixel(&raw, atX: x, y: y)
            if (0..<3).allSatisfy({ abs(raw[first + $0] - wanted[$0]) <= 4 }) {
                found = true
                break
            }
        }
        guard found else { continue }
        if last.map({ y - $0 > Int(4 * scale) }) ?? true { runs += 1 }
        last = y
    }
    return runs
}

@MainActor @Test func a1702_picturesOfThePage() async throws {
    try await withA1702 { bench in
        try await waitUntil("Work Mac and Lab Mac need an update", seconds: 30) {
            bench.row("rec-work")?.state.reason != nil && bench.row("rec-lab")?.state.reason != nil
        }
        for theme in ["graphite", "clay"] {
            let window = try A1702Window(theme: theme, app: bench.app)
            defer { window.finish() }
            let png = try await window.shot("a1702-machines-\(theme).png", red: 2)
            #expect(!png.isEmpty)
        }
    }
}
