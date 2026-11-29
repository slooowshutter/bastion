import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Card A947: the Settings window's Machines page. An `AppModel` on the dock
// (`dockHost()`), joined to hosts in memory that the test scripts, as A926's
// tests do: the Local engine of this Mac, "Home Mac" (connected) and "Work
// Mac" (down until the test brings it up). The Settings window is drawn off
// the screen; nothing is sent to a real host, and no sheet's tool runs.

private let a947Shots = URL(fileURLWithPath: "/tmp/a947-shots")
/// The token of every host here: it must show nowhere.
private let a947Token = "a947-secret-Q7f2xK9v"
/// This Mac, as the page reads it, the same on every Mac that runs the test.
private let a947ThisMac = MachinesThisMac(model: "MacBook Pro (16-inch, Nov 2024)", system: "macOS 26.1")
private let a947Build = "0a0e1d32ab12"

private struct A947Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

/// A host in memory: a welcome of protocol 2 with its build and system, a
/// snapshot with its workspaces, `done` for every command. While it is down,
/// a dial fails.
private actor A947Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var down: Bool
    private let hostID: String
    private let build: String
    private let os: String
    private let snapshot: BNHostSnapshot

    init(hostID: String, build: String, os: String, workspaces: [BNWorkspace], down: Bool = false) {
        self.hostID = hostID
        self.build = build
        self.os = os
        self.down = down
        var project = BNProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.kind = .git
        var snapshot = BNHostSnapshot()
        snapshot.projects = [project]
        snapshot.workspaces = workspaces
        self.snapshot = snapshot
    }

    func accept() throws -> Int {
        guard !down else { throw A947Down() }
        newest += 1
        links[newest] = Link()
        return newest
    }

    /// The connection ends, and every dial fails until `comeUp`.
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
            reply.welcome.build = build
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

private struct A947Dialer: TransportDialer {
    let host: A947Host
    func dial() async throws -> any Transport { A947Transport(host: host, link: try await host.accept()) }
}

private struct A947Transport: Transport {
    let host: A947Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A947Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a947Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A947QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a947Workspace(_ id: String, _ state: BNWorkspaceState) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.name = id
    workspace.branch = "marc/\(id)"
    workspace.state = state
    return workspace
}

private func a947URL(_ address: String) -> URL? { URL(string: "ws://\(address):7433/v1/socket") }

/// The app with its three hosts, in the host file's order Home Mac, This Mac, Work Mac. This Mac holds three
/// workspaces and an archived one; Home Mac two, one that moves away and one that moved away; Work Mac one.
@MainActor
private final class A947Bench {
    let app: AppModel
    let dock: DockAppHost
    let local = A947Host(
        hostID: "host-local", build: "dev", os: "macos",
        workspaces: [a947Workspace("l1", .ready), a947Workspace("l2", .ready), a947Workspace("l3", .creating), a947Workspace("l4", .archived)])
    let home = A947Host(
        hostID: "host-home", build: a947Build, os: "macos",
        workspaces: [a947Workspace("h1", .ready), a947Workspace("h2", .ready), a947Workspace("h3", .moving), a947Workspace("h4", .moved)])
    let work = A947Host(hostID: "host-work", build: a947Build, os: "linux", workspaces: [a947Workspace("w1", .ready)], down: true)
    let lab = A947Host(hostID: "host-lab", build: a947Build, os: "macos", workspaces: [])
    let feed: MachinesFeed
    private let suite = "bastion.test.a947.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a947-\(UUID().uuidString.prefix(8))")

    init() async throws {
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A947Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        // The page's feed follows the app from now on, as it does from the page's first showing. Card A951b: it reads
        // the hosts only while a page shows them; the bench watches them as such a page does.
        feed = MachinesFeed.of(app)
        feed.watch(true)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A947QuietPoster() })
        app.appIsActive = { false }
        let hosts = ["rec-local": local, "rec-home": home, "rec-work": work, "rec-lab": lab]
        app.makeConnection = { record in
            Connection(
                dialer: A947Dialer(host: hosts[record.id] ?? A947Host(hostID: "", build: "", os: "", workspaces: [], down: true)),
                credentials: Credentials(deviceID: record.deviceID, token: a947Token, build: "test"),
                // Card A974: a backoff of the app's shape (`Limits.reconnectDelays`, here short), never a dial every 0.2 s: a
                // host that stays down would draw the app ten times a second, and under the whole suite's load that slowed
                // every connection's wait past 30 s.
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2, 0.5, 1, 2]))
        }
        for record in [
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def", endpoint: .webSocket(url: try #require(a947URL("100.64.0.7"))),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-work", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b", endpoint: .webSocket(url: try #require(a947URL("100.64.0.8"))),
                deviceID: "device-mac"),
        ] {
            try await app.addHost(record)
        }
        let feed = feed
        try await waitUntil("This Mac and Home Mac are ready with their snapshot, and Work Mac failed", seconds: 120) {
            let facts = Dictionary(feed.facts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return facts["rec-local"]?.workspaces != nil && facts["rec-home"]?.workspaces != nil && facts["rec-home"]?.canApprove == true
                && facts["rec-work"]?.failed == true
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The row of a host, as the page words it now.
    func entry(_ id: String) -> MachineEntry? {
        MachineEntry.lines(feed.facts, thisMac: a947ThisMac).first { $0.id == id }
    }

    /// Lab Mac, one more host, added while the app runs.
    func addLab() async throws {
        try await app.addHost(
            HostRecord(
                id: "rec-lab", name: "Lab Mac", shortName: "Lab", colorHex: "#c084fc", endpoint: .webSocket(url: try #require(a947URL("100.64.0.9"))),
                deviceID: "device-mac"))
    }
}

@MainActor
private func withA947(_ test: @MainActor (A947Bench) async throws -> Void) async throws {
    let bench = try await A947Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// The pages of the window, with this Mac's words fixed.
@MainActor
private func a947Groups() -> [[SettingsPage]] {
    SettingsPage.groups.map { group in group.map { $0.id == .machines ? SettingsPage.machinesPage(thisMac: a947ThisMac) : $0 } }
}

/// A Settings window at the Machines page that never comes on the screen, on a style model with defaults of its own.
@MainActor
private final class A947Window {
    let suite = "bastion.test.a947.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, app: AppModel?) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true, groups: a947Groups())
        controller.model.app = app
        controller.model.page = .machines
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG, also kept in `/tmp/a947-shots/` as `name`. With `ready`, taken again until it holds of
    /// the picture (SwiftUI takes a change in on a later turn of the main thread), as a wait does: no fixed wait
    /// before a count (card A951b). Without, a picture for the eye only, nothing counted on it, after the main
    /// thread is free a moment.
    @discardableResult
    func shot(_ name: String, size: NSSize? = nil, until ready: ((Data) -> Bool)? = nil) async throws -> Data {
        var png: Data?
        if let ready {
            try await waitUntil("\(name) shows what the test counts", seconds: 30) {
                png = picture(size: size)
                return png.map(ready) ?? false
            }
        } else {
            try await Task.sleep(for: .milliseconds(50))
            png = picture(size: size)
        }
        let shot = try #require(png)
        try FileManager.default.createDirectory(at: a947Shots, withIntermediateDirectories: true)
        try shot.write(to: a947Shots.appendingPathComponent(name))
        return shot
    }

    /// The window as a PNG now, laid out; nil: none was made.
    private func picture(size: NSSize?) -> Data? {
        settle()
        return try? controller.picture(size: size)
    }

    /// The window's views laid out, with what SwiftUI took in so far.
    func settle() {
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }
}

/// The rows of the picture (in points, from the top) that hold a pixel of `color` between `left` and `right`, in
/// runs: one run for each dot of that color. The color is first put in the picture's color space, as
/// `Snapshotter.color(in:at:)` reads a pixel.
private func a947Runs(of color: RGB, in png: Data, left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat) throws -> [CGFloat] {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let scale = CGFloat(bitmap.pixelsWide) / SettingsMetrics.width
    let target = try #require(color.color().usingColorSpace(bitmap.colorSpace))
    let top8 = CGFloat((1 << bitmap.bitsPerSample) - 1)
    var parts = [CGFloat](repeating: 0, count: target.numberOfComponents)
    target.getComponents(&parts)
    let wanted = parts.prefix(3).map { Int(($0 * top8).rounded()) }
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    let first = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
    var hits: [CGFloat] = []
    for y in stride(from: Int(top * scale), to: min(bitmap.pixelsHigh, Int(bottom * scale)), by: 1) {
        var found = false
        for x in stride(from: Int(left * scale), to: min(bitmap.pixelsWide, Int(right * scale)), by: 1) {
            bitmap.getPixel(&raw, atX: x, y: y)
            if (0..<3).allSatisfy({ abs(raw[first + $0] - wanted[$0]) <= 4 }) {
                found = true
                break
            }
        }
        if found { hits.append(CGFloat(y) / scale) }
    }
    var runs: [CGFloat] = []
    var last: CGFloat?
    for y in hits {
        if last.map({ y - $0 > 4 }) ?? true { runs.append(y) }
        last = y
    }
    return runs
}

private let a947Green = RGB(red: 0x7b, green: 0xc5, blue: 0x8f)
private let a947Red = RGB(red: 0xe5, green: 0x85, blue: 0x7b)

/// The dots of one color in the column of the states.
private func a947Dots(_ color: RGB, _ png: Data) throws -> Int {
    let right = SettingsMetrics.side + SettingsMetrics.pageWidth
    return try a947Runs(of: color, in: png, left: right - 200, right: right, top: SettingsMetrics.header, bottom: 420).count
}

/// A picture with `green` dots in green and `red` in red in the column of the states (any red when nil): what
/// `shot(_:until:)` waits for.
private func a947Shows(green: Int, red: Int?) -> (Data) -> Bool {
    { png in (try? a947Dots(a947Green, png)) == green && (red == nil || (try? a947Dots(a947Red, png)) == red) }
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A947Kept<Value> {
    var values: [Value] = []
}

@MainActor
private func a947Titles(_ menu: NSMenu?) -> [String] {
    (menu?.items ?? []).flatMap { item in
        [item.isSeparatorItem ? "—" : "\(item.title) \(item.isEnabled ? "on" : "off")\(item.state == .on ? " checked" : "")"] + a947Titles(item.submenu)
    }
}

/// Picks the item with this title, in the menu or a submenu, as a click does.
@MainActor
private func a947Pick(_ menu: NSMenu?, _ title: String) -> Bool {
    for (index, item) in (menu?.items ?? []).enumerated() {
        if item.title == title, item.isEnabled {
            menu?.performActionForItem(at: index)
            return true
        }
        if let submenu = item.submenu, a947Pick(submenu, title) { return true }
    }
    return false
}

// MARK: - The words

@MainActor @Test func a947_theWordsOfARowSayOnlyWhatTheAppKnows() {
    func facts(
        isLocal: Bool = false, connection: ConnectionState = .ready, reason: String = "", failed: Bool = false, build: String = "",
        os: String = "", workspaces: Int? = nil
    ) -> AppModel.MachineFacts {
        AppModel.MachineFacts(
            id: "h", name: "Studio", isLocal: isLocal, connection: connection, reason: reason, failed: failed, build: build, os: os,
            workspaces: workspaces, canApprove: false)
    }
    func line(_ facts: AppModel.MachineFacts, _ thisMac: MachinesThisMac = a947ThisMac) -> MachineEntry { MachineEntry.line(facts, thisMac: thisMac) }

    // This Mac: its model and system; another host: what its welcome and snapshot said, and nothing else.
    #expect(line(facts(isLocal: true, build: "dev", workspaces: 3)).detail == "macOS 26.1, Engine dev, 3 workspaces")
    #expect(line(facts(isLocal: true)).kind == "MacBook Pro")
    #expect(line(facts(build: a947Build, os: "linux", workspaces: 1)).detail == "Linux, over Tailscale, Engine 0a0e1d32ab12, 1 workspace")
    #expect(line(facts(os: "macos", workspaces: 0)).detail == "macOS, over Tailscale, no workspaces")
    #expect(line(facts(os: "plan9")).detail == "over Tailscale", "a system the contract does not name is left out")
    #expect(line(facts(os: "macos")).kind == nil, "the model of another Mac is not known")
    #expect(line(facts(build: "a\nb\u{202E}")).detail == "over Tailscale, Engine a\\nb\\u{202E}", "a build is text, never a line break")

    // The glyph: a laptop, a desktop, or the machine glyph with no model.
    #expect(MachinesThisMac(model: "MacBook Air (M2, 2022)", system: "").glyph == .laptop)
    #expect(MachinesThisMac(model: "Mac Studio (2023)", system: "").kind == "Mac Studio")
    #expect(MachinesThisMac(model: "Mac Studio (2023)", system: "").glyph == .desktop)
    #expect(MachinesThisMac(model: nil, system: "").glyph == .machine)
    #expect(line(facts(isLocal: true), MachinesThisMac(model: nil, system: "macOS 26.1")).kind == nil)
    #expect(line(facts()).glyph == .machine)
    #expect(MachinesThisMac.systemName(OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)) == "macOS 26.1")
    #expect(MachinesThisMac.systemName(OperatingSystemVersion(majorVersion: 15, minorVersion: 6, patchVersion: 1)) == "macOS 15.6.1")

    // The state, in the status bar's words and colors; once a try failed, the next tries stay "Not connected".
    #expect(line(facts(isLocal: true)).state == .runningHere)
    #expect(line(facts()).state == .connected)
    #expect(line(facts(connection: .connecting)).state == .connecting)
    #expect(line(facts(connection: .connecting)).state.tone == .busy)
    #expect(line(facts(connection: .connecting, reason: "Not connected: refused", failed: true)).state == .notConnected("Not connected: refused"))
    #expect(line(facts(connection: .disconnected)).state.sentence == "Not connected")
    let update = line(facts(connection: .rejected(.updateRequired), reason: "Update Bastion on Studio."))
    // Part 17 (CONTRACTS-17.md 2.4 rule 1): "Needs an update", with its reason.
    #expect(update.state.word == "Needs an update" && update.state.sentence == "Needs an update. Update Bastion on Studio." && update.state.tone == .error)
    #expect(MachineEntry.State.runningHere.tone == .ok && MachineEntry.State.runningHere.word == "Running here")
}

// MARK: - The rows on the app

@MainActor @Test func a947_eachHostHasItsRowThisMacFirstThenTheChipsOrder() async throws {
    try await withA947 { bench in
        // The chip menu's order is the host file's; the page puts this Mac first.
        #expect(bench.app.tabInputs().map(\.chip.id) == ["rec-home", "rec-local", "rec-work"])
        let lines = MachineEntry.lines(bench.feed.facts, thisMac: a947ThisMac)
        #expect(lines.map(\.id) == ["rec-local", "rec-home", "rec-work"])
        #expect(lines.map(\.name) == ["This Mac", "Home Mac", "Work Mac"])
        #expect(lines.map(\.kind) == ["MacBook Pro", nil, nil])
        #expect(lines.map(\.glyph) == [.laptop, .machine, .machine])
        // The archived workspace and the one that moved away are not counted; the one that moves still is.
        #expect(lines.map(\.detail) == ["macOS 26.1, Engine dev, 3 workspaces", "macOS, over Tailscale, Engine 0a0e1d32ab12, 3 workspaces", "over Tailscale"])
        #expect(lines.map(\.state.word) == ["Running here", "Connected", "Not connected"])
        #expect(lines.map(\.state.tone) == [.ok, .ok, .error])
        let work = try #require(lines.last)
        #expect(work.state.sentence.hasPrefix("Not connected"), "the tooltip says why")

        // The window's search and the command bar get each row as "Machines: …".
        let window = try A947Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let rows = window.model.pageRows.filter { $0.page.id == .machines }
        #expect(rows.allSatisfy { $0.page.category == "Machines" })
        #expect(rows.map(\.row.label) == ["This Mac", "Home Mac", "Work Mac", "Add a phone", "Add a machine…"])
        #expect(rows.map(\.row.id) == lines.map { MachinesPageRows.host($0.id) } + [MachinesPageRows.addPhone, MachinesPageRows.addMachine])
        #expect(rows[1].row.description == "macOS, over Tailscale, Engine 0a0e1d32ab12, 3 workspaces")
        try await window.shot("a947-rows-graphite.png")
    }
}

@MainActor @Test func a947_aHostThatConnectsDropsOrIsAddedChangesThePageWhileItShows() async throws {
    try await withA947 { bench in
        let window = try A947Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let first = try await window.shot("a947-live-1-start.png", until: a947Shows(green: 2, red: 1))
        #expect(try a947Dots(a947Green, first) == 2, "This Mac and Home Mac")
        #expect(try a947Dots(a947Red, first) == 1, "Work Mac")

        // Home Mac drops: its row says so, with its dot in red.
        await bench.home.goDown()
        try await waitUntil("Home Mac's row says it is not connected", seconds: 120) { bench.entry("rec-home")?.state.word == "Not connected" }
        let dropped = try await window.shot("a947-live-2-home-dropped.png", until: a947Shows(green: 1, red: 2))
        #expect(try a947Dots(a947Green, dropped) == 1)
        #expect(try a947Dots(a947Red, dropped) == 2)

        // No other host can take a phone now: "Add a phone" opens this Mac's sheet, which says where to add one.
        #expect(bench.feed.phoneHosts.isEmpty && bench.feed.canAddPhone)
        bench.feed.addPhone(under: nil)
        #expect(bench.app.pairing.sheetHostID == "rec-local")

        // Both come back: Work Mac's row now says what its welcome and its snapshot told.
        await bench.home.comeUp()
        await bench.work.comeUp()
        try await waitUntil("Home Mac and Work Mac are connected", seconds: 120) {
            bench.entry("rec-home")?.state == .connected && bench.entry("rec-work")?.state == .connected && bench.entry("rec-work")?.detail.hasSuffix("workspace") == true
        }
        #expect(bench.entry("rec-work")?.detail == "Linux, over Tailscale, Engine 0a0e1d32ab12, 1 workspace")
        let back = try await window.shot("a947-live-3-all-connected.png", until: a947Shows(green: 3, red: 0))
        #expect(try a947Dots(a947Green, back) == 3)
        #expect(try a947Dots(a947Red, back) == 0)

        // A host added while the page shows gets its row, after the others.
        try await bench.addLab()
        try await waitUntil("Lab Mac has its row, connected", seconds: 120) { bench.entry("rec-lab")?.state == .connected }
        #expect(MachineEntry.lines(bench.feed.facts, thisMac: a947ThisMac).map(\.name) == ["This Mac", "Home Mac", "Work Mac", "Lab Mac"])
        let added = try await window.shot("a947-live-4-lab-added.png", until: a947Shows(green: 4, red: nil))
        #expect(try a947Dots(a947Green, added) == 4)
    }
}

/// Card A951b. The feed reads the hosts at each change of the app only while a page shows them; the search and the
/// command bar read them at their ask.
@MainActor @Test func a947_theFeedReadsTheHostsOnlyWhileAPageShowsThem() async throws {
    try await withA947 { bench in
        // The bench's watch goes: no page shows the hosts, and a change of the app is not read.
        bench.feed.watch(false)
        #expect(!bench.feed.isWatched)
        try await bench.addLab()
        try await waitUntil("the app has Lab Mac, connected", seconds: 120) {
            bench.app.machineFacts.contains { $0.id == "rec-lab" && MachineEntry.state($0) == .connected }
        }
        #expect(!bench.feed.facts.contains { $0.id == "rec-lab" })
        #expect(MachinesPageRows.rows(of: bench.feed, thisMac: a947ThisMac).map(\.id).contains(MachinesPageRows.host("rec-lab")))

        // The page comes: it reads them at once and follows them while it shows, in a window never on the screen.
        let window = try A947Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try await waitUntil("the page watches the hosts", seconds: 30) {
            window.settle()
            return bench.feed.isWatched
        }
        #expect(bench.feed.facts.contains { $0.id == "rec-lab" })
        let shown = try await window.shot("a947-watch-lab.png", until: a947Shows(green: 3, red: 1))
        #expect(try a947Dots(a947Green, shown) == 3, "This Mac, Home Mac and Lab Mac")

        // Another page in front: the hosts are read no more.
        window.model.page = .appearance
        try await waitUntil("the page watches the hosts no more", seconds: 30) {
            window.settle()
            return !bench.feed.isWatched
        }
        await bench.home.goDown()
        try await waitUntil("the app has Home Mac down", seconds: 120) {
            bench.app.machineFacts.contains { $0.id == "rec-home" && MachineEntry.state($0) != .connected }
        }
        #expect(bench.feed.facts.first { $0.id == "rec-home" }.map(MachineEntry.state) == .connected)
    }
}

// MARK: - The actions

@MainActor @Test func a947_aRowsMenuIsTheChipsMenuForItsHostAndItsItemsDoWhatTheChipsDo() async throws {
    try await withA947 { bench in
        let kept = A947Kept<(menu: NSMenu, rightAligned: Bool)>()
        bench.feed.present = { menu, _, rightAligned in
            kept.values.append((menu, rightAligned))
            return false
        }
        // The same items, on and off as the chip's, for each host.
        for id in ["rec-local", "rec-home", "rec-work"] {
            bench.feed.openMenu(forHost: id, under: nil)
            let chip = try #require(bench.app.fullHostChipMenu(forHost: id))
            #expect(a947Titles(kept.values.last?.menu) == a947Titles(chip), "the menu of \(id)")
            #expect(kept.values.last?.rightAligned == true, "under the \"…\", at its right edge")
        }
        let shown = kept.values
        #expect(shown.count == 3)
        #expect(a947Titles(shown[0].menu).contains("Add a machine… on"))
        #expect(!a947Titles(shown[0].menu).contains { $0.hasPrefix(ScreenSharing.title) }, "this Mac is the screen")

        // Home Mac's Screen Sharing opens its address, as the chip's does.
        let opened = A947Kept<URL>()
        bench.app.openScreenSharing = { opened.values.append($0) }
        #expect(a947Pick(shown[1].menu, ScreenSharing.title))
        #expect(opened.values.map(\.absoluteString) == ["vnc://100.64.0.7"])
        // Work Mac is not connected: its "Add a phone…" is off, as on its chip.
        #expect(a947Titles(shown[2].menu).contains("Add a phone… off"))
        // Home Mac's "Add a phone…" opens the pairing sheet of Home Mac.
        #expect(a947Pick(shown[1].menu, "Add a phone…"))
        #expect(bench.app.pairing.sheetHostID == "rec-home")
        #expect(bench.app.host.shownSheet != nil)
    }
}

@MainActor @Test func a947_addAPhoneAndAddAMachineOpenTheirSheets() async throws {
    try await withA947 { bench in
        // "Add a machine…": part 8's dialog over the app's window.
        bench.feed.addMachine()
        #expect(bench.app.addMachineSheetIsOpen)
        bench.app.closeAddMachine()
        #expect(!bench.app.addMachineSheetIsOpen)

        // Two hosts can take a phone: a menu of them, and a pick opens that host's sheet.
        await bench.work.comeUp()
        try await waitUntil("Work Mac can take a phone", seconds: 120) { bench.feed.phoneHosts.count == 2 }
        let shown = A947Kept<NSMenu>()
        bench.feed.present = { menu, _, rightAligned in
            #expect(!rightAligned, "under the button, from its left edge")
            shown.values.append(menu)
            return false
        }
        bench.feed.addPhone(under: nil)
        #expect(a947Titles(shown.values.last) == ["Add a phone to Home Mac on", "Add a phone to Work Mac on"])
        #expect(bench.app.pairing.sheetHostID == nil, "no sheet before a pick")
        #expect(a947Pick(shown.values.last, "Add a phone to Work Mac"))
        #expect(bench.app.pairing.sheetHostID == "rec-work")
    }
}

@MainActor @Test func a947_oneHostThatCanTakeAPhoneOpensItsSheetAtOnce() async throws {
    try await withA947 { bench in
        bench.feed.present = { _, _, _ in
            Issue.record("no menu for one host")
            return false
        }
        #expect(bench.feed.phoneHosts.map(\.id) == ["rec-home"])
        bench.feed.addPhone(under: nil)
        #expect(bench.app.pairing.sheetHostID == "rec-home")
    }
}

// MARK: - The status bar, the search and the sidebar

@MainActor @Test func a947_theStatusBarsMachinesItemOpensThePageAndTheSearchFindsAHostByItsName() async throws {
    try await withA947 { bench in
        let window = try A947Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let model = window.model

        // Built: in the sidebar after Agents' place, and the page in front when asked, as `open(page:)` asks.
        #expect(SettingsPage.machines.isBuilt)
        #expect(model.sidebar.joined().map(\.id).contains(.machines))
        #expect(model.current.id == .machines)

        // The status bar's machine item: its menu ends with "Open Machines settings" now that the page is built.
        let reader = AppStatusReader(app: bench.app, dock: bench.dock)
        let actions = reader.actions(style: window.style)
        #expect(actions.openMachines != nil)
        var state = reader.read()
        state.hostID = "rec-home"
        let item = try #require(AppStatusWords.host(state, actions))
        #expect(item.menu?.footer?.text == "Open Machines settings")

        // The search finds a host by its name, and the buttons by their words.
        model.query = "home mac"
        #expect(model.results?.first { $0.page.id == .machines }?.rows.map(\.id) == [MachinesPageRows.host("rec-home")])
        try await window.shot("a947-search-home-graphite.png")
        model.query = "linux"
        #expect(model.results?.first { $0.page.id == .machines }?.rows.map(\.id) == [MachinesPageRows.addMachine])
        model.query = "iphone"
        #expect(model.results?.first { $0.page.id == .machines }?.rows.map(\.id) == [MachinesPageRows.addPhone])
        model.query = "not connected"
        #expect(model.results?.first { $0.page.id == .machines }?.rows.map(\.id) == [MachinesPageRows.host("rec-work")])
        try await window.shot("a947-search-not-connected-graphite.png")
    }
}

// MARK: - No token

@MainActor @Test func a947_noTokenOfAHostInTheRowsTheMenusOrTheLog() async throws {
    try await withA947 { bench in
        let window = try A947Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        var said: [String] = [String(describing: bench.feed.facts), String(describing: bench.app.machineFacts)]
        said += MachineEntry.lines(bench.feed.facts, thisMac: a947ThisMac).map { "\($0)" }
        said += window.model.pageRows.map { "\($0.row.label) \($0.row.description ?? "") \($0.row.keywords)" }
        for id in ["rec-local", "rec-home", "rec-work"] {
            let menu = bench.feed.menu(forHost: id)
            said += (menu?.items ?? []).flatMap { [$0.title, $0.toolTip ?? ""] + ($0.submenu?.items.map(\.title) ?? []) }
        }
        said.append(bench.app.lastNotice ?? "")
        #expect(!said.isEmpty)
        #expect(!said.contains { $0.contains(a947Token) })
    }
}

// MARK: - Pictures

@MainActor @Test func a947_picturesOfThePageInThreeThemes() async throws {
    try await withA947 { bench in
        for theme in ["graphite", "cursor", "clay"] {
            let window = try A947Window(theme: theme, app: bench.app)
            defer { window.finish() }
            let png = try await window.shot("a947-machines-\(theme).png", until: a947Shows(green: 2, red: 1))
            let tokens = window.style.tokens
            // This Mac and Home Mac in green, Work Mac in red.
            #expect(try a947Dots(a947Green, png) == 2, "\(theme)")
            #expect(try a947Dots(a947Red, png) == 1, "\(theme)")
            // The glyph's square, on `press` over the sheet, at the left of the first row.
            let square = RGB.mix(tokens.text, tokens.sheet, tokens.pressAlpha)
            let left = SettingsMetrics.side + SettingsMetrics.pageInset
            let top = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.pageTitleFont * SettingsMetrics.bodyLeading + SettingsMetrics.titleBottom
            let rowTop = top + SettingsMetrics.rowPadding
            #expect(try a947Runs(of: square, in: png, left: left + 2, right: left + 6, top: rowTop, bottom: rowTop + 60).count >= 1, "\(theme)")
        }
        // The page with no app (a picture of the window alone): its title, "No machine yet." and the buttons, off.
        let alone = try A947Window(theme: "graphite", app: nil)
        defer { alone.finish() }
        try await alone.shot("a947-machines-no-app-graphite.png")
    }
}

@MainActor @Test func a947_theGlyphsDrawInsideLucidesGrid() throws {
    let glyphs: [MachineGlyph] = [.desktop, .laptop, .machine, .more]
    for glyph in glyphs {
        let bounds = glyph.path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        #expect(bounds.width > 0 && bounds.height > 0, "\(glyph)")
        #expect(bounds.minX >= 1 && bounds.minY >= 1 && bounds.maxX <= 23 && bounds.maxY <= 23, "\(glyph): \(bounds)")
    }
    // Each glyph, large, in its square as a row shows it: for the eye.
    let size: CGFloat = 96
    let tokens = StyleTokens.of("graphite")
    let strip = HStack(spacing: size / 2) {
        ForEach(Array(glyphs.enumerated()), id: \.offset) { _, glyph in
            glyph.view(size: size, color: Color(tokens.soft))
                .frame(width: size * MachinesMetrics.glyphBox / MachinesMetrics.glyph, height: size * MachinesMetrics.glyphBox / MachinesMetrics.glyph)
                .background(
                    RoundedRectangle(cornerRadius: size * MachinesMetrics.glyphBoxRadius / MachinesMetrics.glyph).fill(tokens.pressShade))
        }
    }
    .padding(size / 2)
    .background(Color(tokens.sheet))
    let view = NSHostingView(rootView: strip)
    let width = CGFloat(glyphs.count) * (size * MachinesMetrics.glyphBox / MachinesMetrics.glyph + size / 2) + size / 2
    let height = size * MachinesMetrics.glyphBox / MachinesMetrics.glyph + size
    view.frame = NSRect(x: 0, y: 0, width: width, height: height)
    try FileManager.default.createDirectory(at: a947Shots, withIntermediateDirectories: true)
    try Snapshotter.png(of: view, size: NSSize(width: width, height: height)).write(to: a947Shots.appendingPathComponent("a947-glyphs.png"))
}
