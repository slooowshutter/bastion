import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Card A952: the Settings window's Approvals page. An `AppModel` on the dock
// (`dockHost()`) with its device tool started, joined to hosts in memory that
// the test scripts: the Local engine of this Mac (it runs what a card
// allows), and "Home Mac", "Work Mac" and "Lab Mac", whose agents may ask to
// run a command on this Mac (CONTRACTS-4.md 14.2 to 14.6). Home Mac and Work
// Mac each have one request waiting. The cards are kept off the screen
// (`presentDeviceCard`), and the Settings window is drawn off the screen.

private let a952Shots = URL(fileURLWithPath: "/tmp/a952-shots")

/// A host in memory: a welcome of protocol 2, an empty snapshot, the device tool (`register_device`, the
/// `device` stream with its pending requests), `run_device_command` and every other command answered `done`.
private actor A952Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String
    private let pending: [BNDeviceRunRequest]
    private(set) var commands: [BNCommand] = []
    /// The `device` stream of the newest connection.
    private var device: (link: Int, handle: UInt32)?

    /// Card A952b: one more request of this host's agents, on its `device` stream.
    func ask(_ request: BNDeviceRunRequest) {
        guard let device else { return }
        var message = BNHostMessage()
        message.deviceEvent.handle = device.handle
        message.deviceEvent.request = Self.handedOver(request)
        if let frame = try? FrameCodec.encode(message) { push(device.link, frame) }
    }

    /// A request as this host hands it over: its agent asked just now and waits 10 minutes. Card A952c: the
    /// bench makes its requests when it starts, and in the whole suite the main thread can take that long to
    /// get the hosts ready; a wait counted from then had passed at the click, and the app rightly answered
    /// "The request expired." (14.4 rule 10).
    private static func handedOver(_ request: BNDeviceRunRequest) -> BNDeviceRunRequest {
        var request = request
        request.expiresMs = UInt64((Date().timeIntervalSince1970 + 600) * 1000)
        return request
    }

    init(hostID: String, pending: [BNDeviceRunRequest] = []) {
        self.hostID = hostID
        self.pending = pending
    }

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
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            if subscribe.stream == "host" {
                reply.resumeReset.host.seq = 0
                reply.resumeReset.host.snapshot = BNHostSnapshot()
            } else if subscribe.stream == "device" {
                device = (link, subscribe.handle)
                reply.resumeReset.device.pending = pending.map(Self.handedOver)
            } else {
                return
            }
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .registerDevice(let register)?:
                var device = BNDeviceTool()
                device.name = register.name
                reply.commandResult.result = .device(device)
            case .runDeviceCommand?:
                var result = BNDeviceRunResult()
                result.exitCode = 0
                reply.commandResult.result = .deviceRunResult(result)
            default:
                reply.commandResult.result = .done(BNDone())
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A952Dialer: TransportDialer {
    let host: A952Host
    func dial() async throws -> any Transport { A952Transport(host: host, link: await host.accept()) }
}

private struct A952Transport: Transport {
    let host: A952Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A952Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "a952-token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A952QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a952Request(_ id: String, _ command: String) -> BNDeviceRunRequest {
    var request = BNDeviceRunRequest()
    request.requestID = id
    request.command = command
    request.cwd = NSHomeDirectory() + "/Code/standings-tie-break"
    request.timeoutS = 30
    request.agentName = "Claude Code"
    return request
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A952Kept<Value> {
    var values: [Value] = []
}

/// The app with This Mac, Home Mac (its device tool on, two commands always allowed), Work Mac (its device
/// tool on) and Lab Mac (its device tool off). Home Mac and Work Mac each ask to run one command.
@MainActor
private final class A952Bench {
    let app: AppModel
    let dock: DockAppHost
    let local = A952Host(hostID: "host-local")
    let home = A952Host(hostID: "host-home", pending: [a952Request("req-home", "npm test -- lib/scoring")])
    let work = A952Host(hostID: "host-work", pending: [a952Request("req-work", "swift test --filter Rank")])
    let lab = A952Host(hostID: "host-lab")
    let feed: ApprovalsFeed
    let shown = A952Kept<DeviceCardPanel>()
    let root = URL(fileURLWithPath: "/tmp/pw-a952-\(UUID().uuidString.prefix(8))")
    private let suite = "bastion.test.a952.\(UUID().uuidString)"

    var hostsFile: URL { root.appendingPathComponent("hosts.json") }

    /// `homeAlways`: "Always" of Home Mac on from the start. `listed`: more entries of the list, as
    /// (host record, command, folder).
    init(homeAlways: Bool = false, listed: [(String, String, String)] = []) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = { (address: String) in URL(string: "ws://\(address):7433/v1/socket") }
        func record(_ id: String, _ name: String, _ short: String, _ address: String, enabled: Bool) throws -> HostRecord {
            var record = HostRecord(
                id: id, name: name, shortName: short, colorHex: "#5b8def", endpoint: .webSocket(url: try #require(url(address))), deviceID: "device-mac")
            record.deviceTool = DeviceToolSwitches(enabled: enabled, allowAlways: false)
            return record
        }
        var homeRecord = try record("rec-home", "Home Mac", "Home", "100.64.0.7", enabled: true)
        homeRecord.deviceTool?.allowAlways = homeAlways
        let records = [
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            homeRecord,
            try record("rec-work", "Work Mac", "Work", "100.64.0.8", enabled: true),
            try record("rec-lab", "Lab Mac", "Lab", "100.64.0.9", enabled: false),
        ]
        try HostRecordFile(url: root.appendingPathComponent("hosts.json")).save(records)
        // Two commands that "Always" allowed on Home Mac before.
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let before: [[String: Any]] = [
            ["host_record": "rec-home", "command": "pnpm lint --fix", "cwd": NSHomeDirectory() + "/Code/admin-charts", "added_ms": now - 86_400_000 * 9],
            ["host_record": "rec-home", "command": "git fetch origin develop", "cwd": NSHomeDirectory() + "/Code/f1-realtime", "added_ms": now - 86_400_000 * 2],
        ]
        let more: [[String: Any]] = listed.map { entry in ["host_record": entry.0, "command": entry.1, "cwd": entry.2, "added_ms": now] }
        let allow: [String: Any] = ["version": 1, "entries": before + more]
        try JSONSerialization.data(withJSONObject: allow).write(to: root.appendingPathComponent("device-allow.json"))

        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A952Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        feed = ApprovalsFeed.of(app)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A952QuietPoster() })
        app.appIsActive = { false }
        app.postDeviceNotice = { _ in }
        let shown = shown
        app.presentDeviceCard = { shown.values.append($0) }
        let hosts = ["rec-local": local, "rec-home": home, "rec-work": work, "rec-lab": lab]
        app.makeConnection = { record in
            Connection(
                dialer: A952Dialer(host: hosts[record.id] ?? A952Host(hostID: "")),
                credentials: Credentials(deviceID: record.deviceID, token: "a952-token", build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2]))
        }
        app.startDeviceRequests()
        for record in records { try await app.addHost(record) }
        let app = app
        let home = home
        try await waitUntil("the hosts are ready, and the requests of Home Mac and Work Mac were taken", seconds: 30) {
            let answered = await home.commands.contains { if case .answerDeviceRun? = $0.body { true } else { false } }
            let homeTaken = app.deviceCards(ofHost: "rec-home").count == 1 || answered
            return app.machineFacts.count == 4 && app.machineFacts.allSatisfy { $0.connection == .ready } && homeTaken
                && app.deviceCards(ofHost: "rec-work").count == 1
        }
        // As the page does when it shows: the feed reads the lists.
        feed.appeared()
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    func host(_ id: String) -> AppModel.AlwaysAllowFacts? { feed.hosts?.first { $0.hostID == id } }

    /// The panel that shows the card of a request now: the last one presented for it.
    func panel(_ requestID: String) -> DeviceCardPanel? { shown.values.last { $0.card.request.requestID == requestID } }

    func count(_ host: A952Host, _ pick: @escaping @Sendable (BNCommand.OneOf_Body) -> Bool) async -> Int {
        await host.commands.filter { $0.body.map(pick) ?? false }.count
    }
}

@MainActor
private func withA952(
    homeAlways: Bool = false, listed: [(String, String, String)] = [], _ test: @MainActor (A952Bench) async throws -> Void
) async throws {
    let bench = try await A952Bench(homeAlways: homeAlways, listed: listed)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// A Settings window at Approvals that never comes on the screen, on a style model with defaults of its own.
@MainActor
private final class A952Window {
    let suite = "bastion.test.a952.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, app: AppModel?) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true)
        controller.model.app = app
        controller.model.page = .approvals
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try FileManager.default.createDirectory(at: a952Shots, withIntermediateDirectories: true)
        try png.write(to: a952Shots.appendingPathComponent(name))
        return png
    }
}

// MARK: - "Always allow"

@MainActor @Test func a952_eachSwitchChangesTheCardsOfItsHostAtOnceAndNotAnothers() async throws {
    try await withA952 { bench in
        // The hosts of the device tool, the Local engine left out; off at first, as the contract says.
        #expect(bench.feed.hosts?.map(\.name) == ["Home Mac", "Work Mac", "Lab Mac"])
        #expect(bench.feed.hosts?.map(\.allowAlways) == [false, false, false])
        #expect(bench.feed.hosts?.map(\.enabled) == [true, true, false])
        #expect(bench.app.deviceCards(ofHost: "rec-home").first?.offersAlways == false)
        #expect(bench.panel("req-home")?.card.offersAlways == false)

        // On for Home Mac: its card offers "Always" at once; Work Mac's does not.
        bench.feed.setAllowAlways(true, ofHost: "rec-home")
        #expect(bench.host("rec-home")?.allowAlways == true && bench.host("rec-work")?.allowAlways == false)
        #expect(bench.app.deviceCards(ofHost: "rec-home").first?.offersAlways == true)
        #expect(bench.panel("req-home")?.card.offersAlways == true, "the card shows again with its button")
        #expect(bench.app.deviceCards(ofHost: "rec-work").first?.offersAlways == false)
        #expect(bench.panel("req-work")?.card.offersAlways == false)
        // The host file keeps it, as the host's menu does.
        let saved = try HostRecordFile(url: bench.hostsFile).load().first { $0.id == "rec-home" }
        #expect(saved?.deviceTool == DeviceToolSwitches(enabled: true, allowAlways: true))
        // The same switch as the host's menu.
        let menu = try #require(bench.app.fullHostChipMenu(forHost: "rec-home"))
        #expect(menu.items.first { $0.identifier?.rawValue == HostChipMenuID.allowAlways }?.state == .on)

        // Off again: the button goes, and nothing can send "Always" for Home Mac.
        bench.feed.setAllowAlways(false, ofHost: "rec-home")
        #expect(bench.panel("req-home")?.card.offersAlways == false)
        let panel = try #require(bench.panel("req-home"))
        panel.onDecision?(.always)
        #expect(bench.app.deviceCards(ofHost: "rec-home").count == 1, "the card stays: Always is not an answer now")
        #expect(bench.host("rec-home")?.entries.count == 2, "nothing was added to the list")

        // On: "Always" adds the command to the list of Home Mac, runs it on this Mac, and answers ALWAYS.
        bench.feed.setAllowAlways(true, ofHost: "rec-home")
        // Card A952c: the card shows again, so its "Always" waits `DEVICE_CARD_ARM` before a click counts
        // (14.4 rule 8). The click is a real one, on the armed button.
        let shownAgain = try #require(bench.panel("req-home")?.contentView)
        #expect(isShown(shownAgain, DeviceCardID.always) && !isOn(shownAgain, DeviceCardID.always), "not armed at once")
        try await waitUntil("Home Mac's card, shown again, with its Always armed", seconds: 30) {
            bench.panel("req-home")?.contentView.map { isOn($0, DeviceCardID.always) } == true
        }
        #expect(press(try #require(bench.panel("req-home")?.contentView), DeviceCardID.always))
        #expect(bench.host("rec-home")?.entries.map(\.command) == ["pnpm lint --fix", "git fetch origin develop", "npm test -- lib/scoring"])
        try await waitUntil("the answer of Home Mac", seconds: 30) { await bench.count(bench.home) { if case .answerDeviceRun = $0 { true } else { false } } == 1 }
        let answer = await bench.home.commands.compactMap { command -> BNAnswerDeviceRun? in if case .answerDeviceRun(let answer)? = command.body { answer } else { nil } }.first
        #expect(answer?.requestID == "req-home" && answer?.decision == .always)
        // The only answer, and the only run: the "Always" pressed while it was off sent nothing.
        #expect(await bench.count(bench.home) { if case .answerDeviceRun = $0 { true } else { false } } == 1)
        #expect(await bench.count(bench.local) { if case .runDeviceCommand = $0 { true } else { false } } == 1)
        #expect(await bench.count(bench.work) { if case .answerDeviceRun = $0 { true } else { false } } == 0, "Work Mac's card waits")

        // Card A952b: Lab Mac's agents do not run commands on this Mac: its switch stays off, and the page says why.
        bench.feed.setAllowAlways(true, ofHost: "rec-lab")
        #expect(bench.host("rec-lab")?.allowAlways == false && bench.host("rec-lab")?.enabled == false)
        #expect(bench.feed.error == "Agents on Lab Mac do not run commands on this Mac: turn that on in the menu of Lab Mac first.")
    }
}

@MainActor @Test func a952_aCommandOfTheListIsRemovedAndAsksAgain() async throws {
    try await withA952 { bench in
        let entries = try #require(bench.host("rec-home")?.entries)
        #expect(entries.map(\.command) == ["pnpm lint --fix", "git fetch origin develop"])
        #expect(bench.host("rec-work")?.entries.isEmpty == true)
        bench.feed.remove(try #require(entries.first))
        #expect(bench.feed.removed == "It asks again before pnpm lint --fix." && bench.feed.error == nil)
        #expect(bench.host("rec-home")?.entries.map(\.command) == ["git fetch origin develop"])
        // The file of this Mac no longer holds it.
        let list = try DeviceAllowList(file: bench.root.appendingPathComponent("device-allow.json"))
        #expect(!list.contains(hostRecord: "rec-home", command: "pnpm lint --fix", cwd: NSHomeDirectory() + "/Code/admin-charts"))
        #expect(list.entries(hostRecord: "rec-home").count == 1)
    }
}

// MARK: - The page

@MainActor @Test func a952_thePageIsInTheSidebarAndTheSearchFindsAlwaysAllow() async throws {
    try await withA952 { bench in
        let window = try A952Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        #expect(SettingsPage.approvals.isBuilt)
        #expect(window.model.sidebar.joined().map(\.id).contains(.approvals))
        #expect(window.model.current.id == .approvals)
        let rows = window.model.pageRows.filter { $0.page.id == .approvals }
        #expect(rows.allSatisfy { $0.page.category == "Approvals" })
        // A list shows for a host whose "Always" is on or that has commands: Home Mac's.
        #expect(rows.map(\.row.label) == [
            "Always allow from Home Mac", "Always allow from Work Mac", "Always allow from Lab Mac",
            "Always allowed from Home Mac (they run on this Mac)", "Ask before they run",
        ])
        window.model.query = "always allow"
        let found = window.model.results?.first { $0.page.id == .approvals }?.rows.map(\.label) ?? []
        #expect(found.contains("Always allow from Home Mac"))
        try window.shot("a952-search-always-graphite.png")
        // A row left out is not found: there is none of it.
        window.model.query = "crash reports"
        #expect(window.model.results?.contains { $0.page.id == .approvals } != true)
    }
}

@MainActor @Test func a952_eachRowLeftOutIsNamedInThePagesHeader() throws {
    let source = try String(
        contentsOf: repoRoot.appendingPathComponent("apple/MacApp/Sources/BastionMacUI/Settings/Pages/ApprovalsPage.swift"), encoding: .utf8)
    let header = source.components(separatedBy: "extension SettingsPage").first ?? ""
    let leftOut = header.components(separatedBy: "// Left out:").last ?? ""
    #expect(header.contains("// Left out:"))
    #expect(leftOut.contains("\"On This Mac\""))
    #expect(leftOut.contains("\"Send crash reports\""))
}

@MainActor @Test func a952_picturesOfThePageInThreeThemes() async throws {
    try await withA952 { bench in
        bench.feed.setAllowAlways(true, ofHost: "rec-home")
        for theme in ["graphite", "cursor", "clay"] {
            let window = try A952Window(theme: theme, app: bench.app)
            defer { window.finish() }
            try window.shot("a952-approvals-\(theme).png")
        }
        // After a "Remove": the web's words under the list.
        bench.feed.remove(try #require(bench.host("rec-home")?.entries.first))
        let window = try A952Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a952-approvals-removed-graphite.png")
    }
}

// MARK: - Card A952b: what A952's check found

private let a952Folder = NSHomeDirectory() + "/Code/standings-tie-break"

/// The answers that a host got, in order.
private func a952Answers(_ host: A952Host) async -> [BNAnswerDeviceRun] {
    await host.commands.compactMap { command -> BNAnswerDeviceRun? in if case .answerDeviceRun(let answer)? = command.body { answer } else { nil } }
}

@MainActor @Test func a952b_aListedCommandRunsWithNoCardWhileAlwaysIsOn() async throws {
    try await withA952(homeAlways: true, listed: [("rec-home", "npm test -- lib/scoring", a952Folder)]) { bench in
        // Home Mac's request is on its list, and "Always" is on: it runs on this Mac with no card.
        try await waitUntil("the answer of Home Mac", seconds: 30) { await a952Answers(bench.home).count == 1 }
        #expect(await a952Answers(bench.home).map(\.decision) == [.allowedByList])
        #expect(bench.app.deviceCards(ofHost: "rec-home").isEmpty && bench.panel("req-home") == nil)
        #expect(await bench.count(bench.local) { if case .runDeviceCommand = $0 { true } else { false } } == 1)
        #expect(bench.host("rec-home")?.allowAlways == true, "the page shows the saved value")
    }
}

@MainActor @Test func a952b_aListedCommandAsksWhileAlwaysIsOff() async throws {
    try await withA952(listed: [("rec-home", "npm test -- lib/scoring", a952Folder)]) { bench in
        // The same request on the list, "Always" off: its card shows.
        #expect(bench.app.deviceCards(ofHost: "rec-home").count == 1)
        // Deny, then its answer: the only one, and nothing ran.
        try #require(bench.panel("req-home")).onDecision?(.deny)
        try await waitUntil("the answer of Home Mac", seconds: 30) { await a952Answers(bench.home).count == 1 }
        #expect(await a952Answers(bench.home).map(\.decision) == [.deny])
        #expect(await bench.count(bench.local) { if case .runDeviceCommand = $0 { true } else { false } } == 0)
    }
}

@MainActor @Test func a952b_alwaysPressedOnACardAfterTheSwitchWentOffAddsNothing() async throws {
    try await withA952 { bench in
        // The card shows while "Always" is on, with its button; then the switch goes off.
        bench.feed.setAllowAlways(true, ofHost: "rec-home")
        let shownWhileOn = try #require(bench.panel("req-home"))
        #expect(shownWhileOn.card.offersAlways)
        bench.feed.setAllowAlways(false, ofHost: "rec-home")
        // Its "Always" is pressed now: nothing is added, nothing runs, the card stays.
        shownWhileOn.onDecision?(.always)
        #expect(bench.app.deviceCards(ofHost: "rec-home").count == 1)
        #expect(bench.host("rec-home")?.entries.map(\.command) == ["pnpm lint --fix", "git fetch origin develop"])
        // Deny, then its answer: the only one, and nothing ran.
        try #require(bench.panel("req-home")).onDecision?(.deny)
        try await waitUntil("the answer of Home Mac", seconds: 30) { await a952Answers(bench.home).count == 1 }
        #expect(await a952Answers(bench.home).map(\.decision) == [.deny])
        #expect(await bench.count(bench.local) { if case .runDeviceCommand = $0 { true } else { false } } == 0)
    }
}

@MainActor @Test func a952b_removeMakesItAskAgainAndAnotherMachinesSameEntryStays() async throws {
    let folder = NSHomeDirectory() + "/Code/f1-realtime"
    try await withA952(homeAlways: true, listed: [("rec-work", "git fetch origin develop", folder)]) { bench in
        // Home Mac asks for a command of its list: it runs with no card.
        var first = a952Request("req-fetch-1", "git fetch origin develop")
        first.cwd = folder
        await bench.home.ask(first)
        try await waitUntil("the answer of the first fetch", seconds: 30) { await a952Answers(bench.home).contains { $0.requestID == "req-fetch-1" } }
        #expect(await a952Answers(bench.home).first { $0.requestID == "req-fetch-1" }?.decision == .allowedByList)

        // "Remove": the next time, it asks.
        let entry = try #require(bench.host("rec-home")?.entries.first { $0.command == "git fetch origin develop" })
        bench.feed.remove(entry)
        #expect(bench.feed.removed == "It asks again before git fetch origin develop.")
        var second = a952Request("req-fetch-2", "git fetch origin develop")
        second.cwd = folder
        await bench.home.ask(second)
        try await waitUntil("the card of the second fetch", seconds: 30) { bench.app.deviceCards(ofHost: "rec-home").contains { $0.request.requestID == "req-fetch-2" } }
        // Work Mac's entry, the same command in the same folder, stays.
        let list = try DeviceAllowList(file: bench.root.appendingPathComponent("device-allow.json"))
        #expect(list.contains(hostRecord: "rec-work", command: "git fetch origin develop", cwd: folder))
        #expect(!list.contains(hostRecord: "rec-home", command: "git fetch origin develop", cwd: folder))
        #expect(bench.host("rec-work")?.entries.map(\.command) == ["git fetch origin develop"])
    }
}

@MainActor @Test func a952b_alwaysTurnsOffAtAnyTimeAndAFailedSaveShows() async throws {
    try await withA952(homeAlways: true) { bench in
        // The device tool of Home Mac goes off from its menu: "Always" stays on, and the page shows it on.
        let menu = try #require(bench.app.fullHostChipMenu(forHost: "rec-home"))
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.deviceTool }))
        bench.feed.refresh()
        #expect(bench.host("rec-home")?.enabled == false && bench.host("rec-home")?.allowAlways == true)
        // It can be turned off then; not on again until the device tool is on.
        bench.feed.setAllowAlways(false, ofHost: "rec-home")
        #expect(bench.host("rec-home")?.allowAlways == false && bench.feed.error == nil)
        #expect(try HostRecordFile(url: bench.hostsFile).load().first { $0.id == "rec-home" }?.deviceTool == DeviceToolSwitches(enabled: false, allowAlways: false))
        bench.feed.setAllowAlways(true, ofHost: "rec-home")
        #expect(bench.host("rec-home")?.allowAlways == false && bench.feed.error != nil)

        // The host file cannot be written: the switch holds in this run, and the page says it was not saved.
        try FileManager.default.removeItem(at: bench.hostsFile)
        bench.feed.setAllowAlways(true, ofHost: "rec-work")
        #expect(bench.host("rec-work")?.allowAlways == true)
        #expect(bench.feed.error == "Work Mac is not in the host file: its device tool settings were not saved.")
    }
}

@MainActor @Test func a952b_restoreTheDefaultsTurnsEveryAlwaysOff() async throws {
    try await withA952(homeAlways: true) { bench in
        bench.feed.setAllowAlways(true, ofHost: "rec-work")
        let window = try A952Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        #expect(window.model.hasChanges, "an “Always” that is on is a change")
        window.model.restoreDefaults()
        #expect(bench.feed.hosts?.map(\.allowAlways) == [false, false, false])
        let saved = try HostRecordFile(url: bench.hostsFile).load()
        #expect(saved.compactMap(\.deviceTool).allSatisfy { !$0.allowAlways })
        #expect(!bench.feed.isChanged)
    }
}

@MainActor @Test func a952b_theListShowsTheWholeCommandAndItsFolderAsTheCardDoes() async throws {
    let long = "npm run e2e -- --project chromium --grep \"tie break\" --reporter=line " + String(repeating: "--retries 2 ", count: 20) + "\u{202E}tail"
    try await withA952(homeAlways: true, listed: [("rec-home", long, ""), ("rec-home", "make\nall", "/tmp/a\u{0007}b")]) { bench in
        #expect(ApprovalsPageRows.folder("") == "Home folder")
        #expect(ApprovalsPageRows.folder("/tmp/a\u{0007}b") == "/tmp/a\\u{0007}b")
        #expect(DeviceRequests.escaped(long).hasSuffix("\\u{202E}tail"), "the end of the command is shown, its controls written out")
        let window = try A952Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a952b-whole-commands-graphite.png")
    }
}
