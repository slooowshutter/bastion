import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A965: the Dashboard's Machines page. An `AppModel` on the
// dock (`dockHost()`), joined to hosts in memory that the test scripts, as
// A947's tests do: this Mac's Local engine, "Home Mac" (connected, with its
// workspaces and chats) and "Work Mac" (down until the test brings it up).
// The page reads them through A947's feed and the Dashboard's state; its
// window is never on the screen, and no sheet's tool runs.

private let a965Shots = URL(fileURLWithPath: "/tmp/a965-shots")
/// The token of every host: it must show nowhere.
private let a965Token = "a965-secret-Wz3pL8q"
private let a965ThisMac = MachinesThisMac(model: "MacBook Pro (16-inch, Nov 2024)", system: "macOS 26.1")
private let a965Room = DashboardMachinesRoom(memoryUsed: 13 * 1_073_741_824, memoryTotal: 24 * 1_073_741_824, diskFree: 193_000_000_000, diskTotal: 494_000_000_000)
private let a965Build = "0a0e1d32ab12"

private struct A965Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

/// A host in memory: a welcome of protocol 2 with its build and system, a snapshot with its workspaces and chats,
/// `done` for every command. While it is down, a dial fails.
private actor A965Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var down: Bool
    private let hostID: String
    private let os: String
    private let snapshot: BNHostSnapshot

    init(hostID: String, os: String, workspaces: [BNWorkspace], chats: [BNChat] = [], down: Bool = false) {
        self.hostID = hostID
        self.os = os
        self.down = down
        var project = BNProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.kind = .git
        var snapshot = BNHostSnapshot()
        snapshot.projects = [project]
        snapshot.workspaces = workspaces
        snapshot.chats = chats
        self.snapshot = snapshot
    }

    func accept() throws -> Int {
        guard !down else { throw A965Down() }
        newest += 1
        links[newest] = Link()
        return newest
    }

    func goDown() {
        down = true
        cut(newest)
    }

    func comeUp() { down = false }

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
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.build = hostID == "host-local" ? "dev" : a965Build
            reply.welcome.os = os
            reply.welcome.features = ["terminals", "workspaces", "move"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A965Dialer: TransportDialer {
    let host: A965Host
    func dial() async throws -> any Transport { A965Transport(host: host, link: try await host.accept()) }
}

private struct A965Transport: Transport {
    let host: A965Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A965Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a965Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A965QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a965Workspace(_ id: String, _ name: String, _ state: BNWorkspaceState = .ready) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.name = name
    workspace.branch = "marc/\(id)"
    workspace.state = state
    return workspace
}

private func a965Chat(_ id: String, _ workspace: String, _ title: String, _ state: BNSessionState) -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.agent = "claude"
    chat.title = title
    chat.model = "opus"
    chat.state = state
    if state == .requiresAction { chat.pendingApprovals = 1 }
    return chat
}

private func a965URL(_ address: String) -> URL? { URL(string: "ws://\(address):7433/v1/socket") }

/// The app with its three hosts, in the host file's order Home Mac, This Mac, Work Mac. Home Mac holds "Alpha" (a
/// chat at work), "Beta" (a chat that asks), "Gamma" (no chat) and one that moved away; This Mac "Local" (an idle
/// chat); Work Mac is down. Its Dashboard is open on Machines, read through A947's feed.
@MainActor
private final class A965Bench {
    let app: AppModel
    let dock: DockAppHost
    let local = A965Host(
        hostID: "host-local", os: "macos", workspaces: [a965Workspace("l1", "Local")], chats: [a965Chat("c-local", "l1", "Local", .idle)])
    let home = A965Host(
        hostID: "host-home", os: "macos",
        workspaces: [a965Workspace("h1", "Alpha"), a965Workspace("h2", "Beta"), a965Workspace("h3", "Gamma"), a965Workspace("h4", "Gone", .moved)],
        chats: [a965Chat("c-alpha", "h1", "Fix the login", .running), a965Chat("c-beta", "h2", "Rename the badge", .requiresAction)])
    let work = A965Host(hostID: "host-work", os: "linux", workspaces: [a965Workspace("w1", "Remote")], down: true)
    let feed: MachinesFeed
    let source: DashboardMachinesSource
    let dashboard: DashboardController
    private let suite = "bastion.test.a965.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a965-\(UUID().uuidString.prefix(8))")

    init() async throws {
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A965Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        feed = MachinesFeed.of(app)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A965QuietPoster() })
        app.appIsActive = { false }
        let hosts = ["rec-local": local, "rec-home": home, "rec-work": work]
        app.makeConnection = { record in
            Connection(
                dialer: A965Dialer(host: hosts[record.id] ?? A965Host(hostID: "", os: "", workspaces: [], down: true)),
                credentials: Credentials(deviceID: record.deviceID, token: a965Token, build: "test"),
                // Card A974: a backoff of the app's shape (`Limits.reconnectDelays`, here short), never a dial every 0.2 s: a
                // host that stays down would draw the app ten times a second, and under the whole suite's load that slowed
                // every connection's wait past 30 s.
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2, 0.5, 1, 2]))
        }
        for record in [
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def", endpoint: .webSocket(url: try #require(a965URL("100.64.0.7"))),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-work", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b", endpoint: .webSocket(url: try #require(a965URL("100.64.0.8"))),
                deviceID: "device-mac"),
        ] {
            try await app.addHost(record)
        }
        dashboard = try #require(dock.controller.dashboard)
        source = .app(app, thisMac: a965ThisMac, room: { a965Room })
        DashboardMachinesSource.register(source, for: dashboard.model)
        // The page in front, in its tab: it watches the hosts as it shows them.
        dock.controller.openDashboard(page: .machines, alone: true)
        let feed = feed
        let model = dashboard.model
        try await waitUntil("the page shows This Mac and Home Mac with their chats, and Work Mac failed", seconds: 120) {
            model.refresh()
            let facts = Dictionary(feed.facts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return feed.isWatched && facts["rec-local"]?.workspaces != nil && facts["rec-home"]?.workspaces != nil && facts["rec-home"]?.canApprove == true
                && facts["rec-work"]?.failed == true && model.state.all.count == 3
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The Macs as the page draws them now.
    var machines: [DashboardMachine] {
        dashboard.model.refresh()
        return DashboardMachine.make(facts: source.facts(), hosts: source.hosts(), state: dashboard.model.state, thisMac: a965ThisMac)
    }

    func machine(_ id: String) -> DashboardMachine? { machines.first { $0.id == id } }

    /// The tab laid out, with what SwiftUI took in so far.
    func settle() {
        dashboard.view.layoutSubtreeIfNeeded()
    }

    /// The tab as a PNG in `/tmp/a965-shots/test-<name>.png`, taken again until `ready` holds of it.
    @discardableResult
    func shot(_ name: String, until ready: @escaping @MainActor () -> Bool = { true }) async throws -> Data {
        var png: Data?
        try await waitUntil("\(name) shows what the test counts", seconds: 30) {
            self.settle()
            png = try? Snapshotter.png(of: self.dashboard.view, size: self.dashboard.view.bounds.size)
            return png != nil && ready()
        }
        let shot = try #require(png)
        try FileManager.default.createDirectory(at: a965Shots, withIntermediateDirectories: true)
        try shot.write(to: a965Shots.appendingPathComponent("test-\(name).png"))
        return shot
    }

    /// The "…" of a host's card, as the page draws it.
    func moreButton(_ hostID: String) throws -> NSButton {
        settle()
        return try #require(find(dashboard.view, DashboardMachinesID.menu(hostID)) as? NSButton, "the \"…\" of \(hostID)")
    }
}

@MainActor
private func withA965(_ test: @MainActor (A965Bench) async throws -> Void) async throws {
    let bench = try await A965Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A965Kept<Value> {
    var values: [Value] = []
}

@MainActor
private func a965Titles(_ menu: NSMenu?) -> [String] {
    (menu?.items ?? []).flatMap { item in
        [item.isSeparatorItem ? "—" : "\(item.title) \(item.isEnabled ? "on" : "off")"] + a965Titles(item.submenu)
    }
}

@MainActor
private func a965Pick(_ menu: NSMenu?, _ title: String) -> Bool {
    for (index, item) in (menu?.items ?? []).enumerated() {
        if item.title == title, item.isEnabled {
            menu?.performActionForItem(at: index)
            return true
        }
        if let submenu = item.submenu, a965Pick(submenu, title) { return true }
    }
    return false
}

// MARK: - What the page says

@MainActor @Test func a965_eachMacItsStateItsWorkspacesAndItsAgents() async throws {
    try await withA965 { bench in
        #expect(DashboardPage.machines.isBuilt)
        let machines = bench.machines
        // This Mac first, then the chip menu's order.
        #expect(machines.map(\.id) == ["rec-local", "rec-home", "rec-work"])
        #expect(machines.map(\.name) == ["This Mac", "Home Mac", "Work Mac"])
        #expect(machines.map(\.state.word) == ["Running here", "Connected", "Not connected"])
        #expect(machines.map(\.link) == ["This computer", "Tailscale", "Tailscale"])
        #expect(machines.map(\.kind) == ["MacBook Pro", nil, nil])
        #expect(machines.map(\.system) == ["macOS 26.1", "macOS", nil])
        #expect(machines.map(\.engine) == ["dev", a965Build, nil])

        // Home Mac: its workspaces in the list's order, the one that moved away left out; each with its chat's state.
        let home = try #require(bench.machine("rec-home"))
        #expect(home.workspaces?.map(\.name) == ["Alpha", "Beta", "Gamma"])
        #expect(home.workspaces?.map(\.status) == [.running, .needsYou, nil])
        #expect(home.alive.map(\.id) == ["c-alpha", "c-beta"])
        #expect(DashboardMachinesWords.atWork(home) == "1 agent at work")
        #expect(DashboardMachinesWords.workspaces(home) == "3 workspaces, 1 needs you")
        // This Mac: its idle chat is no agent at work.
        let local = try #require(bench.machine("rec-local"))
        #expect(DashboardMachinesWords.atWork(local) == "No agent at work" && DashboardMachinesWords.workspaces(local) == "1 workspace")
        // Work Mac never connected: nothing is known of its workspaces, and nothing is made up.
        let work = try #require(bench.machine("rec-work"))
        #expect(work.workspaces == nil && work.alive.isEmpty)
        #expect(DashboardMachinesWords.workspaces(work) == "Workspaces not known until it connects")
        #expect(work.state.sentence.hasPrefix("Not connected") || work.state.sentence.contains("Work Mac"))

        // Drawn: a card for each, with its "…"; Home Mac in depth, where agents are at work.
        #expect(DashboardMachinesActions.firstShown(machines)?.id == "rec-home")
        for id in ["rec-local", "rec-home", "rec-work"] { _ = try bench.moreButton(id) }
        let png = try await bench.shot("machines")
        #expect(inkShare(of: png, background: bench.dashboard.model.look.tokens.work.color()) > 0.02)
    }
}

@MainActor @Test func a965_aMacThatDropsChangesItsCardWhileThePageShows() async throws {
    try await withA965 { bench in
        try await bench.shot("live-1-start")
        await bench.home.goDown()
        try await waitUntil("Home Mac's card says it is not connected", seconds: 120) { bench.machine("rec-home")?.state.word == "Not connected" }
        try await bench.shot("live-2-home-dropped") { bench.machine("rec-home")?.state.tone == .error }
        // Its workspaces and agents stay as the app last had them: the page invents no other state.
        #expect(bench.machine("rec-home")?.workspaces?.map(\.name) == ["Alpha", "Beta", "Gamma"])

        // Work Mac comes up: its card says what its welcome and snapshot told.
        await bench.home.comeUp()
        await bench.work.comeUp()
        try await waitUntil("Home Mac and Work Mac are connected, Work Mac with its workspace", seconds: 120) {
            bench.machine("rec-home")?.state == .connected && bench.machine("rec-work")?.state == .connected
                && bench.machine("rec-work")?.workspaces?.map(\.name) == ["Remote"]
        }
        #expect(bench.machine("rec-work")?.system == "Linux")
        try await bench.shot("live-3-all-connected")
    }
}

// MARK: - The actions

@MainActor @Test func a965_theMenuOfACardIsItsHostsChipMenuAndDoesWhatItDoes() async throws {
    try await withA965 { bench in
        let kept = A965Kept<NSMenu>()
        bench.feed.present = { menu, _, rightAligned in
            #expect(rightAligned, "under the \"…\", at its right edge")
            kept.values.append(menu)
            return false
        }
        // Each card's "…", pressed: the chip menu of its own host.
        for id in ["rec-local", "rec-home", "rec-work"] {
            bench.settle()
            #expect(press(bench.dashboard.view, DashboardMachinesID.menu(id)))
            #expect(a965Titles(kept.values.last) == a965Titles(try #require(bench.app.fullHostChipMenu(forHost: id))), "the menu of \(id)")
        }
        // Home Mac's "Add a phone…" opens Home Mac's pairing sheet, as its chip's does; Work Mac's is off.
        #expect(a965Titles(kept.values[2]).contains("Add a phone… off"))
        #expect(a965Pick(kept.values[1], "Add a phone…"))
        #expect(bench.app.pairing.sheetHostID == "rec-home")

        // Bound to the host it was drawn for: Home Mac drops and comes back, its "…" still opens Home Mac's menu.
        await bench.home.goDown()
        try await waitUntil("Home Mac dropped", seconds: 120) { bench.machine("rec-home")?.state.tone == .error }
        bench.settle()
        #expect(press(bench.dashboard.view, DashboardMachinesID.menu("rec-home")))
        #expect(a965Titles(kept.values.last) == a965Titles(try #require(bench.app.fullHostChipMenu(forHost: "rec-home"))))
        #expect(a965Titles(kept.values.last).contains("Add a phone… off"))
    }
}

@MainActor @Test func a965_addAPhoneAndAddAMachineAreTheApps() async throws {
    try await withA965 { bench in
        // "Add a machine…": part 8's dialog over the app's window, as the chip menu's item opens it.
        let add = try #require(bench.source.addMachine)
        add()
        #expect(bench.app.addMachineSheetIsOpen)
        bench.app.closeAddMachine()
        // "Add a phone": the one host that can take a phone, at once.
        bench.feed.present = { _, _, _ in
            Issue.record("no menu for one host")
            return false
        }
        #expect(bench.source.canAddPhone())
        bench.source.addPhone(nil)
        #expect(bench.app.pairing.sheetHostID == "rec-home")
    }
}

@MainActor @Test func a965_aClickOnAWorkspaceOpensItAsTheListDoes() async throws {
    try await withA965 { bench in
        let home = try #require(bench.machine("rec-home"))
        let model = bench.dashboard.model
        // A workspace with a chat: its chat in front, its workspace selected.
        let beta = try #require(home.workspaces?.first { $0.name == "Beta" })
        DashboardMachinesActions.open(beta, on: home, model: model, source: bench.source)
        #expect(bench.app.work.selected?.workspace.workspaceID == "h2" && bench.app.work.selected?.hostID == "rec-home")
        #expect(bench.app.chat.shown?.chatID == "c-beta")
        // A workspace with no chat yet: selected, as a click in the list selects it.
        let gamma = try #require(home.workspaces?.first { $0.name == "Gamma" })
        DashboardMachinesActions.open(gamma, on: home, model: model, source: bench.source)
        #expect(bench.app.work.selected?.workspace.workspaceID == "h3")
        // A workspace drawn for another host does nothing to this one: bound to the host it was drawn for.
        let local = try #require(bench.machine("rec-local"))
        DashboardMachinesActions.open(gamma, on: local, model: model, source: bench.source)
        #expect(bench.app.work.selected?.workspace.workspaceID == "h3" && bench.app.work.selected?.hostID == "rec-home")
    }
}

// MARK: - Only what is known, and no token

@MainActor @Test func a965_noTokenInAViewALogOrATestName() async throws {
    try await withA965 { bench in
        bench.settle()
        var said: [String] = bench.machines.map { "\($0)" }
        said += bench.machines.flatMap { [DashboardMachinesWords.atWork($0), DashboardMachinesWords.workspaces($0), DashboardMachinesWords.description($0)] }
        said += ["rec-local", "rec-home", "rec-work"].flatMap { id in (bench.feed.menu(forHost: id)?.items ?? []).map(\.title) }
        said += [bench.app.lastNotice ?? "", Test.current?.name ?? ""]
        // What the page shows to VoiceOver: each card and its "…".
        @MainActor func labels(_ view: NSView) -> [String] {
            [view.accessibilityLabel() ?? "", view.toolTip ?? ""] + view.subviews.flatMap(labels)
        }
        said += labels(bench.dashboard.view)
        #expect(said.contains { $0.contains("Home Mac") })
        #expect(!said.contains { $0.contains(a965Token) })
    }
}

@MainActor @Test func a965_onlyWhatTheAppKnowsIsShownAndTheRestIsNamed() throws {
    func facts(_ id: String, local: Bool = false, connection: ConnectionState = .ready, build: String = "", os: String = "", workspaces: Int? = nil)
        -> AppModel.MachineFacts
    {
        AppModel.MachineFacts(
            id: id, name: id, isLocal: local, connection: connection, reason: "", failed: false, build: build, os: os, workspaces: workspaces,
            canApprove: false)
    }
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p1"
    project.name = "fitfight"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a965Workspace("a", "A"), a965Workspace("b", "B", .archived)]
    let hosts = [WorkHost(chip: HostChip(id: "h", name: "h", shortName: "h", colorHex: "#fff"), work: work)]
    let machines = DashboardMachine.make(
        facts: [facts("h", build: "x\ny", os: "plan9", workspaces: 1), facts("me", local: true, workspaces: 0)], hosts: hosts, state: DashboardState(),
        thisMac: MachinesThisMac(model: nil, system: "macOS 26.1"))
    // This Mac first; a system the contract does not name is not shown; a build is text.
    #expect(machines.map(\.id) == ["me", "h"])
    #expect(machines[1].system == nil && machines[1].engine == "x\\ny")
    #expect(machines[1].workspaces?.map(\.name) == ["A"], "an archived workspace is not on the page")
    #expect(DashboardMachinesWords.description(machines[1]) == "Its system is not known yet")
    #expect(DashboardMachinesWords.workspaces(machines[0]) == "No workspace yet")
    // The most pressing state of a workspace's agents.
    #expect(DashboardMachine.pressing([.idle, .running, .needsYou]) == .needsYou)
    #expect(DashboardMachine.pressing([.done, .failed]) == .failed)
    #expect(DashboardMachine.pressing([]) == nil)
    // This Mac's room in the Mac's own units; the page names what it does not show.
    #expect(a965Room.memoryText == "13 of 24 GB" && a965Room.diskText == "193 GB free")
    #expect(DashboardMachinesWords.leftOut.contains("round trip") && DashboardMachinesWords.leftOut.contains("processor"))
    // This Mac's own reading, when the system answers: never more than it has.
    if let room = DashboardMachinesRoom.read() {
        #expect(room.memoryUsed <= room.memoryTotal && room.diskFree <= room.diskTotal)
    }
}

// MARK: - Pictures

/// The page of the bench's app in a Dashboard of its own, in `theme`, in a window never on the screen: the dock's
/// theme (`Theme.style`, which other tests read) is left alone.
@MainActor
private func a965Picture(_ bench: A965Bench, theme: String, size: NSSize) async throws -> Data {
    let suite = "bastion.test.a965.picture.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    style.select(theme)
    let dashboard = DashboardController(style: style, defaults: MemoryDefaults())
    let app = bench.app
    dashboard.model.read = { DashboardController.read(work: app.work, chat: app.chat) }
    DashboardMachinesSource.register(.app(app, thisMac: a965ThisMac, room: { a965Room }), for: dashboard.model)
    dashboard.model.page = .machines
    dashboard.model.refresh()
    let window = host(dashboard.view, size: size)
    defer { window.close() }
    var png: Data?
    try await waitUntil("the page of \(theme) is drawn", seconds: 30) {
        dashboard.view.layoutSubtreeIfNeeded()
        png = try? Snapshotter.png(of: dashboard.view, size: size)
        return png.map { inkShare(of: $0, background: dashboard.model.look.tokens.work.color()) > 0.02 } ?? false
    }
    let shot = try #require(png)
    try FileManager.default.createDirectory(at: a965Shots, withIntermediateDirectories: true)
    try shot.write(to: a965Shots.appendingPathComponent("test-machines-\(theme)-\(Int(size.width)).png"))
    return shot
}

@MainActor @Test func a965_thePageInThreeThemes() async throws {
    try await withA965 { bench in
        for theme in ["graphite", "cursor", "clay"] {
            for width in [1472.0, 860.0] {
                _ = try await a965Picture(bench, theme: theme, size: NSSize(width: width, height: 900))
            }
        }
    }
}
