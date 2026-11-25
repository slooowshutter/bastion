import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Card A1203: the section "Agents ask before they act" of the Settings
// window's Approvals page (CONTRACTS-12.md 9.6, 9.8). An `AppModel` on the
// dock (`dockHost()`) joined to hosts in memory that the test scripts, as
// A948's tests do: the Local engine of this Mac and "Home Mac", each with
// the registry of the samples (`AgentSamples`) and its own approval modes,
// and "Lab Mac", which does not answer. The Settings window is drawn off the
// screen; no window comes on the screen, and nothing reaches a real host.

private let a1203Shots = URL(fileURLWithPath: "/tmp/a1203-shots")

private struct A1203Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

/// What a host answers to the two commands.
private struct A1203Script: Sendable {
    /// The rows of the host's table: an entry with none is `AUTO`.
    var modes: [String: PWApprovalMode] = [:]
    /// The entries that `list_approval_modes` names, in order. Nil: every entry of the registry.
    var listed: [String]?
    /// The error of every `list_approval_modes`, of the next `set_approval_mode`.
    var listError: PWError?
    var setError: PWError?
}

private func a1203Error(_ code: PWErrorCode, _ message: String) -> PWError {
    var error = PWError()
    error.code = code
    error.message = message
    return error
}

/// A host in memory: a welcome of protocol 2, a snapshot with the registry of the samples, the approval modes of
/// its script, and every other command answered `done`. It keeps every command; the ones that `hold` names wait,
/// their answer made when they came, until `release`.
private actor A1203Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String
    /// The registry, which `addAgent` and `removeAgent` change as the engine does, with an event of the `host` stream.
    private var agents = AgentSamples.agents
    private var host: (link: Int, handle: UInt32)?
    private var hostSeq: UInt64 = 0
    private(set) var script: A1203Script
    private(set) var commands: [PWCommand] = []
    private var held: [(link: Int, frame: Data)] = []
    private var holds: @Sendable (PWCommand) -> Bool = { _ in false }

    init(hostID: String, script: A1203Script = A1203Script()) {
        self.hostID = hostID
        self.script = script
    }

    private func sendHost(_ event: PWHostEvent.OneOf_Event) {
        guard let host else { return }
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = host.handle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        if let frame = try? FrameCodec.encode(message) { push(host.link, frame) }
    }

    func addAgent(_ agent: PWAgent) {
        agents.append(agent)
        sendHost(.agentUpserted(agent))
    }

    func removeAgent(_ agentID: String) {
        agents.removeAll { $0.agentID == agentID }
        var removed = PWRemoved()
        removed.id = agentID
        sendHost(.agentRemoved(removed))
    }

    /// The connection drops; the app dials again.
    func cutNewest() { cut(newest) }

    func set(_ change: @Sendable (inout A1203Script) -> Void) { change(&script) }

    func hold(_ which: @escaping @Sendable (PWCommand) -> Bool) { holds = which }

    /// The answers held, in the order they came.
    func release() {
        holds = { _ in false }
        for item in held { push(item.link, item.frame) }
        held = []
    }

    var heldCount: Int { held.count }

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

    /// Every entry with its mode, as the engine lists them (9.6: no row is `AUTO`).
    private func list() -> PWApprovalModes {
        var answer = PWApprovalModes()
        answer.modes = (script.listed ?? agents.map(\.agentID)).map { id in
            var mode = PWAgentApprovalMode()
            mode.agent = id
            mode.mode = script.modes[id] ?? .auto
            return mode
        }
        return answer
    }

    private func answer(_ command: PWCommand) -> PWCommandResult.OneOf_Result {
        switch command.body {
        case .listApprovalModes?:
            if let error = script.listError { return .error(error) }
            return .approvalModes(list())
        case .setApprovalMode(let set)?:
            if let error = script.setError {
                script.setError = nil
                return .error(error)
            }
            guard agents.contains(where: { $0.agentID == set.agent }) else { return .error(a1203Error(.notFound, "no agent entry \(set.agent)")) }
            guard set.mode == .auto || set.mode == .ask else { return .error(a1203Error(.invalidArgument, "the mode is not set")) }
            script.modes[set.agent] = set.mode
            return .approvalModes(list())
        default:
            return .done(PWDone())
        }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            host = (link, subscribe.handle)
            hostSeq = 0
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot.agents = agents
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command)
            if holds(command) {
                if let frame = try? FrameCodec.encode(reply) { held.append((link, frame)) }
                return
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A1203Dialer: TransportDialer {
    let host: A1203Host?
    func dial() async throws -> any Transport {
        guard let host else { throw A1203Down() }
        return A1203Transport(host: host, link: await host.accept())
    }
}

private struct A1203Transport: Transport {
    let host: A1203Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A1203Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "a1203-token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A1203QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a1203IsList(_ command: PWCommand) -> Bool { if case .listApprovalModes? = command.body { true } else { false } }
private func a1203IsSet(_ command: PWCommand) -> Bool { if case .setApprovalMode? = command.body { true } else { false } }

/// The app with This Mac (Codex local asks), Home Mac (Codex asks) and Lab Mac (down); the window's machine is
/// Home Mac. The section shows once `open()` is called, as the page does when it comes on the screen.
@MainActor
private final class A1203Bench {
    let app: AppModel
    let dock: DockAppHost
    let local = A1203Host(hostID: "host-local", script: A1203Script(modes: ["codex-local": .ask]))
    let home: A1203Host
    let feed: ApprovalModesFeed
    private let suite = "pitwall.test.a1203.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a1203-\(UUID().uuidString.prefix(8))")

    init(home script: A1203Script = A1203Script(modes: ["codex": .ask])) async throws {
        home = A1203Host(hostID: "host-home", script: script)
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A1203Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        feed = ApprovalModesFeed.of(app)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A1203QuietPoster() })
        app.appIsActive = { false }
        let hosts = ["rec-local": local, "rec-home": home]
        app.makeConnection = { record in
            // Lab Mac does not answer; the app tries it again only after the test.
            Connection(
                dialer: A1203Dialer(host: hosts[record.id]),
                credentials: Credentials(deviceID: record.deviceID, token: "a1203-token", build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [hosts[record.id] == nil ? 600 : 0.2]))
        }
        let url = { (address: String) in URL(string: "ws://\(address):7433/v1/socket") }
        for record in [
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def", endpoint: .webSocket(url: try #require(url("100.64.0.7"))),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-lab", name: "Lab Mac", shortName: "Lab", colorHex: "#f2a65a", endpoint: .webSocket(url: try #require(url("100.64.0.9"))),
                deviceID: "device-mac"),
        ] {
            try await app.addHost(record)
        }
        let app = app
        try await waitUntil("This Mac and Home Mac are ready with their registry", seconds: 30) {
            let ready = app.machineFacts.filter { $0.connection == .ready }.map(\.id)
            return app.machineFacts.count == 3 && ready.sorted() == ["rec-home", "rec-local"]
                && app.chat.agents(onHost: "rec-home").count == AgentSamples.agents.count
                && app.chat.agents(onHost: "rec-local").count == AgentSamples.agents.count
        }
        app.work.selectHost("rec-home")
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The section comes on the screen, and the first answer of its host shows.
    func open() async throws {
        feed.appeared()
        try await shown()
    }

    func shown() async throws {
        let feed = feed
        try await waitUntil("the modes of \(feed.facts.hostName) show", seconds: 30) { feed.facts.status == .shown && !feed.facts.rows.isEmpty }
    }

    func row(_ agentID: String) -> ApprovalModesFacts.Row? { feed.facts.rows.first { $0.agentID == agentID } }

    /// What each row shows, as "<name> <Auto|Ask>".
    var shownModes: [String] { feed.facts.rows.map { "\($0.name) \(ApprovalModeChoice.label($0.mode))" } }

    /// The `set_approval_mode` that a host got.
    func sets(_ host: A1203Host) async -> [PWSetApprovalMode] {
        await host.commands.compactMap { command -> PWSetApprovalMode? in if case .setApprovalMode(let set)? = command.body { set } else { nil } }
    }

    func lists(_ host: A1203Host) async -> Int { await host.commands.filter(a1203IsList).count }

    /// A command on the host's connection, answered after every answer that the host sent before it: once it is
    /// back, the app has had those answers.
    func roundTrip(_ hostID: String) async throws {
        let connection = try #require(app.work.connection(hostID))
        _ = try await connection.run(.listChatStarts(PWListChatStarts()))
        for _ in 0..<10 { await Task.yield() }
    }
}

@MainActor
private func withA1203(home: A1203Script = A1203Script(modes: ["codex": .ask]), _ test: @MainActor (A1203Bench) async throws -> Void) async throws {
    let bench = try await A1203Bench(home: home)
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
private final class A1203Window {
    let suite = "pitwall.test.a1203.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, app: AppModel?, custom: ThemeCustom? = nil) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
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
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let png = try controller.picture()
        try FileManager.default.createDirectory(at: a1203Shots, withIntermediateDirectories: true)
        try png.write(to: a1203Shots.appendingPathComponent(name))
        return png
    }
}

/// Graphite made light by the owner on the Theme page: its six colors changed.
private let a1203Light = ThemeCustom(colors: [
    .window: RGB(red: 0xf3, green: 0xf2, blue: 0xef), .sheet: RGB(red: 0xfb, green: 0xfa, blue: 0xf8), .raised: RGB(red: 0xe6, green: 0xe4, blue: 0xdf),
    .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c), .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
])

// MARK: - The rows

@MainActor @Test func a1203_eachAgentOfTheHostChosenShowsTheModeItsHostAnswered() async throws {
    // Home Mac keeps a row for Codex alone, and lists one entry that its registry no longer holds; Gemini CLI is not
    // in its answer.
    var script = A1203Script(modes: ["codex": .ask, "old-agent": .ask])
    script.listed = ["claude", "codex", "opencode", "codex-local", "old-agent"]
    try await withA1203(home: script) { bench in
        try await bench.open()
        #expect(bench.feed.facts.hostID == "rec-home", "the window's machine")
        #expect(bench.feed.facts.hosts.map(\.name) == ["This Mac", "Home Mac", "Lab Mac"])
        // One row for each entry, in the registry's order and with its names; no row is Auto; an entry of the answer
        // alone goes last, by its ID.
        #expect(bench.shownModes == ["Claude Code Auto", "Codex Ask", "OpenCode Auto", "Codex local Auto", "Gemini CLI Auto", "old-agent Ask"])
        #expect(bench.feed.facts.rows.allSatisfy { $0.hostID == "rec-home" && !$0.isSending && $0.error == nil })
        #expect(Set(bench.feed.facts.rows.map(\.id)).count == bench.feed.facts.rows.count, "keyed by host and agent")
        #expect(bench.feed.facts.rows.first?.id == "rec-home/claude")
        let (homeLists, localLists) = (await bench.lists(bench.home), await bench.lists(bench.local))
        #expect(homeLists == 1 && localLists == 0, "only the machine shown is asked")

        // This Mac: its own modes, its own rows.
        bench.feed.chooseHost("rec-local")
        try await waitUntil("This Mac's modes", seconds: 30) { bench.row("codex-local")?.hostID == "rec-local" }
        #expect(bench.shownModes == ["Claude Code Auto", "Codex Auto", "OpenCode Auto", "Codex local Ask", "Gemini CLI Auto"])
        #expect(bench.feed.facts.rows.allSatisfy { $0.hostID == "rec-local" })
    }
}

@MainActor @Test func a1203_theLineUnderTheRowsIsTheContracts() {
    #expect(
        ApprovalsPageRows.modesNote
            == "Auto: the agent runs commands, edits and tools without asking. Ask: Bastion shows a card before each one.")
    #expect(ApprovalsPageRows.modesHeading == "Agents ask before they act")
    #expect(ApprovalModeChoice.choices.map(\.label) == ["Auto", "Ask"])
    #expect(ApprovalModeChoice.mode("ask") == .ask && ApprovalModeChoice.mode("auto") == .auto)
    #expect(ApprovalModeChoice.value(.unspecified) == "auto", "the engine's default")
}

// MARK: - A change

@MainActor @Test func a1203_aChangeGoesToTheRowsHostShowsSavingThenTheHostsAnswer() async throws {
    try await withA1203 { bench in
        try await bench.open()
        await bench.home.hold(a1203IsSet)
        bench.feed.setMode(.ask, agentID: "claude", hostID: "rec-home")
        // Sending: the row shows the new mode and waits; the control is off until the answer.
        #expect(bench.row("claude")?.mode == .ask && bench.row("claude")?.isSending == true)
        try await waitUntil("Home Mac holds the change", seconds: 30) { await bench.home.heldCount == 1 }
        let sent = await bench.sets(bench.home)
        #expect(sent.map(\.agent) == ["claude"] && sent.map(\.mode) == [.ask])
        #expect(await bench.sets(bench.local).isEmpty, "never another machine")
        // A second click while it waits sends nothing.
        bench.feed.setMode(.auto, agentID: "claude", hostID: "rec-home")
        #expect(await bench.sets(bench.home).count == 1)
        // The same mode again sends nothing either.
        bench.feed.setMode(.ask, agentID: "codex", hostID: "rec-home")
        #expect(await bench.sets(bench.home).count == 1)

        await bench.home.release()
        try await waitUntil("the answer of Home Mac", seconds: 30) { bench.row("claude")?.isSending == false }
        #expect(bench.row("claude")?.mode == .ask && bench.row("claude")?.error == nil)
        #expect(await bench.home.script.modes["claude"] == .ask, "the host keeps it")

        // Back to Auto.
        bench.feed.setMode(.auto, agentID: "claude", hostID: "rec-home")
        try await waitUntil("Claude Code back on Auto", seconds: 30) { bench.row("claude")?.isSending == false }
        #expect(bench.row("claude")?.mode == .auto)
        #expect(await bench.sets(bench.home).map(\.mode) == [.ask, .auto])
    }
}

@MainActor @Test func a1203_aRefusalShowsOnItsRowAndTheRowShowsTheHostsModeAgain() async throws {
    try await withA1203 { bench in
        try await bench.open()
        await bench.home.set { $0.setError = a1203Error(.failedPrecondition, "the entry gemini is being removed") }
        bench.feed.setMode(.ask, agentID: "gemini", hostID: "rec-home")
        try await waitUntil("the refusal of Home Mac", seconds: 30) { bench.row("gemini")?.isSending == false }
        #expect(bench.row("gemini")?.mode == .auto, "the host's mode, not the one refused")
        #expect(bench.row("gemini")?.error == "Home Mac did not change it: the entry gemini is being removed")
        #expect(bench.feed.facts.rows.filter { $0.error != nil }.map(\.agentID) == ["gemini"], "on its row only")

        // The next change that the host takes clears it.
        bench.feed.setMode(.ask, agentID: "gemini", hostID: "rec-home")
        try await waitUntil("Gemini CLI asks", seconds: 30) { bench.row("gemini")?.isSending == false }
        #expect(bench.row("gemini")?.mode == .ask && bench.row("gemini")?.error == nil)
    }
}

@MainActor @Test func a1203_anEngineOlderThanTheCommandsSaysToUpdateIt() async throws {
    var script = A1203Script()
    script.listError = a1203Error(.invalidArgument, "the command has no body")
    try await withA1203(home: script) { bench in
        bench.feed.appeared()
        try await waitUntil("the refusal of Home Mac", seconds: 30) { if case .failed = bench.feed.facts.status { true } else { false } }
        #expect(bench.feed.facts.status == .failed("Home Mac does not know this setting yet: update Bastion on Home Mac."))
        #expect(bench.feed.facts.rows.isEmpty)
        // Another refusal is said in the host's words.
        #expect(
            ApprovalModesFailure(code: .internal, message: "the store is busy").text(hostName: "Home Mac", reading: true)
                == "The modes of Home Mac were not read: the store is busy")
    }
}

@MainActor @Test func a1203_aMachineThatIsNotConnectedIsNotAsked() async throws {
    try await withA1203 { bench in
        try await bench.open()
        bench.feed.chooseHost("rec-lab")
        #expect(bench.feed.facts.hostID == "rec-lab" && bench.feed.facts.status == .notConnected && bench.feed.facts.rows.isEmpty)
        bench.feed.setMode(.ask, agentID: "claude", hostID: "rec-lab")
        try await bench.roundTrip("rec-home")
        let (home, local) = (await bench.sets(bench.home), await bench.sets(bench.local))
        #expect(home.isEmpty && local.isEmpty)
    }
}

// MARK: - Read again

@MainActor @Test func a1203_anAgentAddedOrRemovedOnTheHostIsListedAgain() async throws {
    try await withA1203 { bench in
        try await bench.open()
        var aider = PWAgent()
        aider.agentID = "aider"
        aider.kind = .acp
        aider.name = "Aider"
        aider.command = ["aider", "--acp"]
        await bench.home.addAgent(aider)
        // The host lists its entries again: the new one has no row, so Auto.
        try await waitUntil("Home Mac is asked again", seconds: 30) { await bench.lists(bench.home) == 2 }
        try await bench.roundTrip("rec-home")
        #expect(bench.row("aider")?.name == "Aider" && bench.row("aider")?.mode == .auto)
        await bench.home.removeAgent("gemini")
        try await waitUntil("Home Mac is asked again", seconds: 30) { await bench.lists(bench.home) == 3 }
        try await bench.roundTrip("rec-home")
        #expect(bench.shownModes == ["Claude Code Auto", "Codex Ask", "OpenCode Auto", "Codex local Auto", "Aider Auto"])
    }
}

@MainActor @Test func a1203_theHostIsReadAgainWhenItsConnectionComesBack() async throws {
    try await withA1203 { bench in
        try await bench.open()
        let app = bench.app
        // Codex is set to Auto on Home Mac by another of the owner's Macs while this one is away.
        await bench.home.set { $0.modes["codex"] = .auto }
        #expect(bench.row("codex")?.mode == .ask)
        await bench.home.cutNewest()
        try await waitUntil("Home Mac is back, and read again", seconds: 30) {
            app.machineFacts.first { $0.id == "rec-home" }?.connection == .ready && bench.row("codex")?.mode == .auto
        }
        #expect(await bench.lists(bench.home) == 2)
        #expect(bench.feed.facts.isReady && bench.feed.facts.readError == nil)
    }
}

// MARK: - The rules of each machine (A948b)

@MainActor @Test func a1203_aReplyForAnotherMachineIsDropped() async throws {
    try await withA1203 { bench in
        try await bench.open()
        // Home Mac's change waits; the owner turns to This Mac.
        await bench.home.hold(a1203IsSet)
        bench.feed.setMode(.ask, agentID: "claude", hostID: "rec-home")
        try await waitUntil("Home Mac holds the change", seconds: 30) { await bench.home.heldCount == 1 }
        bench.feed.chooseHost("rec-local")
        try await waitUntil("This Mac's modes", seconds: 30) { bench.row("claude")?.hostID == "rec-local" }
        let thisMac = bench.feed.facts.rows

        // Home Mac answers now: nothing of This Mac's rows changes.
        await bench.home.release()
        try await bench.roundTrip("rec-home")
        #expect(bench.feed.facts.rows == thisMac)
        #expect(bench.row("claude")?.mode == .auto && bench.row("claude")?.isSending == false)

        // Back on Home Mac, the section reads it again: the change it took shows.
        bench.feed.chooseHost("rec-home")
        try await waitUntil("Home Mac's modes", seconds: 30) { bench.row("claude")?.hostID == "rec-home" }
        #expect(bench.row("claude")?.mode == .ask)
    }
}

@MainActor @Test func a1203_aSlowListOfAnotherMachineIsDropped() async throws {
    try await withA1203 { bench in
        try await bench.open()
        // This Mac's list waits; the owner turns to This Mac, then back to Home Mac before it comes.
        await bench.local.hold(a1203IsList)
        bench.feed.chooseHost("rec-local")
        try await waitUntil("This Mac holds the list", seconds: 30) { await bench.local.heldCount == 1 }
        #expect(bench.feed.facts.status == .reading)
        bench.feed.chooseHost("rec-home")
        try await bench.shown()
        let home = bench.shownModes
        await bench.local.release()
        try await bench.roundTrip("rec-local")
        #expect(bench.shownModes == home && bench.feed.facts.hostID == "rec-home", "Home Mac's rows stay Home Mac's")
        #expect(bench.feed.facts.rows.allSatisfy { $0.hostID == "rec-home" })
    }
}

@MainActor @Test func a1203_aRowOfAMachineThatIsNoLongerShownSendsNothing() async throws {
    try await withA1203 { bench in
        try await bench.open()
        let homeRow = try #require(bench.row("claude"))
        bench.feed.chooseHost("rec-local")
        try await waitUntil("This Mac's modes", seconds: 30) { bench.row("claude")?.hostID == "rec-local" }
        // The control of the row drawn for Home Mac acts now: neither machine gets anything.
        bench.feed.setMode(.ask, agentID: homeRow.agentID, hostID: homeRow.hostID)
        try await bench.roundTrip("rec-home")
        try await bench.roundTrip("rec-local")
        let (home, local) = (await bench.sets(bench.home), await bench.sets(bench.local))
        #expect(home.isEmpty && local.isEmpty)
        #expect(bench.row("claude")?.mode == .auto && bench.row("claude")?.isSending == false)
    }
}

@MainActor @Test func a1203_anOlderListDoesNotUndoANewerChange() async throws {
    try await withA1203 { bench in
        try await bench.open()
        // A list made before the change (Claude Code on Auto) waits; the change is answered first.
        await bench.home.hold(a1203IsList)
        bench.feed.appeared()
        try await waitUntil("Home Mac holds the list", seconds: 30) { await bench.home.heldCount == 1 }
        await bench.home.hold { _ in false }
        bench.feed.setMode(.ask, agentID: "claude", hostID: "rec-home")
        try await waitUntil("the change is answered", seconds: 30) { bench.row("claude")?.isSending == false }
        await bench.home.release()
        try await bench.roundTrip("rec-home")
        #expect(bench.row("claude")?.mode == .ask, "the newer answer stays")
        #expect(bench.feed.facts.status == .shown && bench.feed.facts.readError == nil)
        bench.feed.disappeared()
    }
}

// MARK: - The page

@MainActor @Test func a1203_theSearchAndTheCommandBarFindEachAgent() async throws {
    try await withA1203 { bench in
        try await bench.open()
        let window = try A1203Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let rows = window.model.pageRows.filter { $0.page.id == .approvals }.map(\.row)
        let modes = rows.filter { $0.id.hasPrefix("approvals.mode.") }
        #expect(modes.map(\.label) == AgentSamples.agents.map { "Auto or Ask for \($0.name)" })
        #expect(modes.map(\.id).first == ApprovalsPageRows.mode("rec-home", "claude"))
        #expect(modes.first { $0.label == "Auto or Ask for Codex" }?.description == "Ask on Home Mac")
        #expect(Array(rows.prefix(modes.count)) == modes, "first, as on the page")
        window.model.query = "codex ask"
        let found = window.model.results?.first { $0.page.id == .approvals }?.rows.map(\.label) ?? []
        #expect(found == ["Auto or Ask for Codex", "Auto or Ask for Codex local"])
        try window.shot("a1203-search-codex-graphite.png")
    }
}

@MainActor @Test func a1203_picturesOfTheSection() async throws {
    try await withA1203 { bench in
        try await bench.open()
        for (theme, custom, name) in [("graphite", nil, "graphite"), ("cursor", nil, "cursor"), ("graphite", a1203Light, "light")] {
            let window = try A1203Window(theme: theme, app: bench.app, custom: custom)
            defer { window.finish() }
            try window.shot("a1203-approvals-\(name).png")
        }
        // Saving, and a refusal.
        await bench.home.hold(a1203IsSet)
        bench.feed.setMode(.ask, agentID: "claude", hostID: "rec-home")
        try await waitUntil("Home Mac holds the change", seconds: 30) { await bench.home.heldCount == 1 }
        await bench.home.hold { _ in false }
        // The refusal on a row with a control: Gemini CLI, a plain ACP agent, shows none (A1206).
        await bench.home.set { $0.setError = a1203Error(.failedPrecondition, "the entry opencode is being removed") }
        bench.feed.setMode(.ask, agentID: "opencode", hostID: "rec-home")
        try await waitUntil("the refusal of OpenCode", seconds: 30) { bench.row("opencode")?.error != nil }
        for (theme, custom, name) in [("graphite", nil, "graphite"), ("graphite", a1203Light, "light")] {
            let window = try A1203Window(theme: theme, app: bench.app, custom: custom)
            defer { window.finish() }
            try window.shot("a1203-approvals-saving-\(name).png")
        }
        await bench.home.release()
        // The machine that is not connected, and an engine that does not know the commands.
        bench.feed.chooseHost("rec-lab")
        let window = try A1203Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a1203-approvals-not-connected-graphite.png")
    }
}
