import AppKit
import Combine
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Card A948: the Settings window's Agents page, which takes the place of the
// agents sheet and the MCP servers sheet. An `AppModel` on the dock
// (`dockHost()`) joined to two hosts in memory that the test scripts, as
// A947's tests do: the Local engine of this Mac and "Home Mac", each with the
// registry of the samples (`AgentSamples`), the MCP servers and sub-agents
// of the fixture, and two organizations. The Settings window is drawn off the
// screen; no window comes on the screen, and nothing reaches a real host.

private let a948Shots = URL(fileURLWithPath: "/tmp/a948-shots")
/// The token of every host here: it must show nowhere.
private let a948Token = "a948-secret-Zr4mW8qT"
/// A secret typed into a server's form: it leaves only in `set_mcp_secret`.
private let a948Secret = "a948-typed-Kd2pX7"

private struct A948Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

/// What the scripted hosts answer.
private struct A948Script: Sendable {
    /// The answer of `check_agent` by agent ID: the samples, Claude Code newer.
    var statuses: [String: PWAgentStatus] = {
        var statuses = AgentSamples.statuses
        statuses["claude"]?.version = "2.1.330"
        return statuses
    }()
    /// The answer of a command, before any other. `nil`: the defaults.
    var first: (@Sendable (PWCommand) -> PWCommandResult.OneOf_Result?)?
}

private func a948Error(_ message: String) -> PWCommandResult.OneOf_Result {
    var error = PWError()
    error.code = .failedPrecondition
    error.message = message
    return .error(error)
}

private func a948Answer(_ command: PWCommand, _ script: A948Script) -> PWCommandResult.OneOf_Result {
    if let answer = script.first?(command) { return answer }
    switch command.body {
    case .checkAgent(let check)?:
        var status = script.statuses[check.agentID] ?? PWAgentStatus()
        status.agentID = check.agentID
        status.account = check.account
        return .agentStatus(status)
    case .upsertAgent(let upsert)?:
        return .agent(upsert.agent)
    case .openAgentLogin(let open)?:
        var terminal = PWTerminalInfo()
        terminal.terminalID = "term-\(open.agentID)"
        terminal.title = "\(open.agentID) login"
        return .terminal(terminal)
    case .upsertMcpServer(let upsert)?:
        return .mcpServer(upsert.server)
    case .reconnectMcpServer(let reconnect)?:
        var server = PWMcpServer()
        server.serverID = reconnect.serverID
        return .mcpServer(server)
    case .readSubagent(let read)?:
        var subagent = (try? Fixture.subAgents().first { $0.subagentID == read.subagentID }) ?? PWSubAgent()
        subagent.prompt = "Review the diff, most severe first."
        return .subagent(subagent)
    case .upsertSubagent(let upsert)?:
        return .subagent(upsert.subagent)
    default:
        return .done(PWDone())
    }
}

/// A host in memory: a welcome of protocol 2, a snapshot with the samples, the answers of `a948Answer`. It
/// keeps every command.
private actor A948Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String
    private let snapshot: PWHostSnapshot
    private let script: Shared<A948Script>
    private(set) var commands: [PWCommand] = []
    /// The commands that wait until the test lets them go (card A948b: a slow reply).
    private var held: [(link: Int, command: PWCommand)] = []
    private var holds: @Sendable (PWCommand) -> Bool = { _ in false }

    func hold(_ which: @escaping @Sendable (PWCommand) -> Bool) { holds = which }

    func release() {
        holds = { _ in false }
        for item in held {
            var reply = PWHostMessage()
            reply.commandResult.commandID = item.command.commandID
            reply.commandResult.result = a948Answer(item.command, script.value)
            if let frame = try? FrameCodec.encode(reply) { push(item.link, frame) }
        }
        held = []
    }

    init(hostID: String, snapshot: PWHostSnapshot, script: Shared<A948Script>) {
        self.hostID = hostID
        self.snapshot = snapshot
        self.script = script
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
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.build = "0a0e1d32ab12"
            reply.welcome.os = "macos"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            if holds(command) {
                held.append((link, command))
                return
            }
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = a948Answer(command, script.value)
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A948Dialer: TransportDialer {
    let host: A948Host
    func dial() async throws -> any Transport { A948Transport(host: host, link: await host.accept()) }
}

private struct A948Transport: Transport {
    let host: A948Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A948Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a948Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A948QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The snapshot of a host: two organizations, a project and a workspace in each, the registry, servers and
/// sub-agents of the samples.
private func a948Snapshot() throws -> PWHostSnapshot {
    var snapshot = PWHostSnapshot()
    for (id, name) in [("o1", "Personal"), ("o2", "Fitfight")] {
        var organization = PWOrganization()
        organization.organizationID = id
        organization.name = name
        snapshot.organizations.append(organization)
        var project = PWProject()
        project.projectID = "p-\(id)"
        project.organizationID = id
        project.name = name.lowercased()
        project.kind = .git
        snapshot.projects.append(project)
        var workspace = PWWorkspace()
        workspace.workspaceID = "w-\(id)"
        workspace.projectID = project.projectID
        workspace.name = "\(name.lowercased())-main"
        workspace.branch = "main"
        workspace.state = .ready
        snapshot.workspaces.append(workspace)
    }
    snapshot.agents = AgentSamples.agents
    snapshot.mcpServers = try Fixture.mcpServers()
    snapshot.subagents = try Fixture.subAgents()
    return snapshot
}

private func a948URL(_ address: String) -> URL? { URL(string: "ws://\(address):7433/v1/socket") }

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A948Kept<Value> {
    var values: [Value] = []
}

/// The app with This Mac and Home Mac; the window shows Home Mac.
@MainActor
private final class A948Bench {
    let app: AppModel
    let dock: DockAppHost
    let script = Shared(A948Script())
    let local: A948Host
    let home: A948Host
    let feed: AgentsFeed
    let opened = A948Kept<SettingsPageID>()
    private let suite = "pitwall.test.a948.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a948-\(UUID().uuidString.prefix(8))")

    init() async throws {
        let snapshot = try a948Snapshot()
        local = A948Host(hostID: "host-local", snapshot: snapshot, script: script)
        home = A948Host(hostID: "host-home", snapshot: snapshot, script: script)
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A948Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        feed = AgentsFeed.of(app)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A948QuietPoster() })
        app.appIsActive = { false }
        let opened = opened
        app.openSettings = { opened.values.append($0) }
        app.openScreenSharing = { _ in }
        app.openLoginPage = { _ in }
        let hosts = ["rec-local": local, "rec-home": home]
        app.makeConnection = { record in
            Connection(
                dialer: A948Dialer(host: hosts[record.id] ?? A948Host(hostID: "", snapshot: PWHostSnapshot(), script: Shared(A948Script()))),
                credentials: Credentials(deviceID: record.deviceID, token: a948Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2]))
        }
        for record in [
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def", endpoint: .webSocket(url: try #require(a948URL("100.64.0.7"))),
                deviceID: "device-mac"),
        ] {
            try await app.addHost(record)
        }
        let app = app
        try await waitUntil("both hosts are ready with their snapshot", seconds: 30) {
            app.machineFacts.count == 2 && app.machineFacts.allSatisfy { $0.connection == .ready && $0.workspaces != nil }
                && app.chat.agents(onHost: "rec-home").count == AgentSamples.agents.count
        }
        app.work.selectHost("rec-home")
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The commands that Home Mac got, of one kind.
    func sent<T>(_ pick: @escaping @Sendable (PWCommand.OneOf_Body) -> T?) async -> [T] {
        await home.commands.compactMap { $0.body.flatMap(pick) }
    }

    func count(_ pick: @escaping @Sendable (PWCommand.OneOf_Body) -> Bool) async -> Int {
        await home.commands.filter { $0.body.map(pick) ?? false }.count
    }

    /// The rows of "Installed" as the page shows them now.
    var entries: [AgentEntryShown] { AgentEntryShown.entries(feed.facts.installed) }

    func entry(_ id: String) -> AgentEntryShown? { entries.first { $0.id == id } }

    /// Opens the page at Home Mac and waits for the answer of each `check_agent`.
    func openAtHome() async throws {
        app.openAgentsSheet()
        let feed = feed
        try await waitUntil("the answer of each check_agent shows", seconds: 30) {
            feed.facts.installed.versions["claude"] == "2.1.330" && !AgentEntryShown.entries(feed.facts.installed).contains { $0.version == "Not checked yet" }
        }
    }
}

@MainActor
private func withA948(_ test: @MainActor (A948Bench) async throws -> Void) async throws {
    let bench = try await A948Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// A Settings window at Agents that never comes on the screen, on a style model with defaults of its own.
@MainActor
private final class A948Window {
    let suite = "pitwall.test.a948.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, app: AppModel?) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true)
        controller.model.app = app
        controller.model.page = .agents
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Lets SwiftUI take in the model's changes, and lays the window out.
    func layout() throws {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    /// The window as a PNG once SwiftUI took in the changes, also kept in `/tmp/a948-shots/` as `name`.
    @discardableResult
    func shot(_ name: String, size: NSSize? = nil) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let png = try controller.picture(size: size)
        try FileManager.default.createDirectory(at: a948Shots, withIntermediateDirectories: true)
        try png.write(to: a948Shots.appendingPathComponent(name))
        return png
    }
}

// MARK: - Installed

@MainActor @Test func a948_installedShowsEachAgentItsVersionOrNotInstalledAndItsLoginState() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let entries = bench.entries
        #expect(entries.map(\.name) == ["Claude Code", "Codex", "OpenCode", "Codex local", "Gemini CLI"])
        #expect(entries.map(\.version) == ["2.1.330", "0.153.4", "1.19.2", "0.153.4", "Not installed"])
        #expect(entries.map(\.note) == [
            "Claude Code · built in", "Codex · built in · tested · not logged in", "ACP (OpenCode) · built in · not tested with Bastion", "Codex · tested", "ACP",
        ])
        #expect(entries.map(\.noteIsProblem) == [false, true, true, false, true])
        #expect(entries.map(\.isMissing) == [false, false, false, false, true])
        // The command: a field for an entry the owner added, text for a built-in one.
        #expect(entries.map(\.commandIsEditable) == [false, false, false, true, true])
        #expect(entries.map(\.command) == ["claude", "codex", "opencode acp", "codex", "gemini --experimental-acp"])
        // The buttons of 18.1 under a blocked status, as the sheet had them.
        #expect(bench.entry("codex")?.buttons.map(\.title) == ["Log in…"])
        #expect(bench.entry("gemini")?.buttons.map(\.title) == ["Open a terminal on Home Mac", "Check again"])
        #expect(bench.entry("claude")?.buttons.isEmpty == true)
        // Built in: no edit and no remove; used by no chat: removed with one pick.
        #expect(entries.map(\.canEdit) == [false, false, false, true, true])
        #expect(bench.entry("gemini")?.canRemove == true && bench.entry("gemini")?.removeTitle == "Remove")
    }
}

@MainActor @Test func a948_aCommandTypedInItsRowSendsWhatTheFormSentAndItsErrorShowsOnItsRow() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        // A new command: `upsert_agent` with the entry as it is, the command changed.
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "gemini", command: "gemini   --acp"))
        try await waitUntil("upsert_agent", seconds: 30) { await bench.count { if case .upsertAgent = $0 { true } else { false } } == 1 }
        let sent = try #require(await bench.sent { if case .upsertAgent(let upsert) = $0 { upsert.agent } else { nil } }.first)
        #expect(sent.agentID == "gemini" && sent.name == "Gemini CLI" && sent.kind == .acp && sent.command == ["gemini", "--acp"])
        #expect(sent.env.map(\.name) == ["GEMINI_MODEL"])
        #expect(bench.entry("gemini")?.error == nil)

        // A path is refused before anything is sent, with the form's words, on its row.
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "gemini", command: "/opt/bin/gemini --acp"))
        #expect(bench.entry("gemini")?.error == "The command starts with the name of a program, not a path: the host finds the program.")
        // The same command as now: nothing is sent, and the row says nothing.
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "gemini", command: "gemini --experimental-acp"))
        #expect(bench.entry("gemini")?.error == nil)
        // A built-in entry is never edited.
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "claude", command: "claude-next"))

        // The host refuses: its words on the row.
        bench.script.change { script in
            script.first = { command in
                guard case .upsertAgent? = command.body else { return nil }
                return a948Error("The command is not allowed on this host.")
            }
        }
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "codex-local", command: "codex --profile local"))
        let feed = bench.feed
        try await waitUntil("the refusal shows on its row", seconds: 30) {
            AgentEntryShown.entries(feed.facts.installed).first { $0.id == "codex-local" }?.error == "The command is not allowed on this host."
        }
        #expect(await bench.count { if case .upsertAgent = $0 { true } else { false } } == 2, "one for gemini, one for codex-local")
    }
}

@MainActor @Test func a948_logInInstallAndCheckAgainDoWhatTheSheetsButtonsDid() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let checks = await bench.count { if case .checkAgent = $0 { true } else { false } }
        // "Check again": one more `check_agent`.
        bench.feed.send(AgentsSheetAction.line(agentID: "gemini", .checkAgain))
        try await waitUntil("check_agent again", seconds: 30) { await bench.count { if case .checkAgent = $0 { true } else { false } } == checks + 1 }
        // "Open a terminal on Home Mac": `open_agent_login` of the agent, and its terminal; the page runs nothing itself.
        bench.feed.send(AgentsSheetAction.line(agentID: "gemini", .openTerminal))
        try await waitUntil("the terminal of gemini", seconds: 30) { bench.app.chat.isAgentTerminal("term-gemini") }
        #expect(bench.app.chat.loginLine(ofTerminal: "term-gemini") == nil, "a terminal to install has no line")
        // "Log in…": `open_agent_login` with the line of 18.5 above the terminal.
        bench.feed.send(AgentsSheetAction.line(agentID: "codex", .logIn))
        try await waitUntil("the login terminal of codex", seconds: 30) { bench.app.chat.isAgentTerminal("term-codex") }
        #expect(bench.app.chat.loginLine(ofTerminal: "term-codex") != nil)
        let logins = await bench.sent { if case .openAgentLogin(let open) = $0 { open.agentID } else { nil } }
        #expect(logins == ["gemini", "codex"])

        // A refusal of `open_agent_login` shows on the row of the agent.
        bench.script.change { script in
            script.first = { command in
                guard case .openAgentLogin? = command.body else { return nil }
                return a948Error("No terminal can open now.")
            }
        }
        bench.feed.send(AgentsSheetAction.line(agentID: "codex", .logIn))
        let feed = bench.feed
        try await waitUntil("the refusal shows on the row of codex", seconds: 30) {
            AgentEntryShown.entries(feed.facts.installed).first { $0.id == "codex" }?.error == "No terminal can open now."
        }
    }
}

@MainActor @Test func a948_anAgentIsAddedEditedAndRemovedWithTheSheetsCommands() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // Add: the form, then `upsert_agent`, then the rows again.
        feed.send(AgentsSheetAction.add)
        let new = try #require(feed.facts.installed.form)
        #expect(new.isNew)
        let adding = AgentFormState(model: new) { feed.send($0) }
        #expect(adding.title == "Add an agent" && adding.kindChoices?.map(\.label) == ["ACP", "Codex"])
        adding.change { $0.name = "Amp" }
        adding.change { $0.command = "amp --acp" }
        #expect(feed.facts.installed.form?.draft.command == "amp --acp", "each change is the form's draft")
        #expect(adding.canSave && adding.problem.isEmpty)
        adding.save()
        try await waitUntil("upsert_agent", seconds: 30) { await bench.count { if case .upsertAgent = $0 { true } else { false } } == 1 }
        let added = try #require(await bench.sent { if case .upsertAgent(let upsert) = $0 { upsert.agent } else { nil } }.first)
        #expect(added.agentID == "amp" && added.kind == .acp && added.name == "Amp" && added.command == ["amp", "--acp"])
        try await waitUntil("the form closes", seconds: 30) { feed.facts.installed.form == nil }

        // Edit: the entry as it is, then its new name.
        feed.send(AgentsSheetAction.edit(agentID: "gemini"))
        let editing = AgentFormState(model: try #require(feed.facts.installed.form)) { feed.send($0) }
        #expect(editing.title == "Edit Gemini CLI" && editing.kindChoices == nil && editing.kindText == "ACP")
        #expect(editing.draft.command == "gemini --experimental-acp")
        editing.change { $0.name = "Gemini" }
        editing.save()
        try await waitUntil("upsert_agent", seconds: 30) { await bench.count { if case .upsertAgent = $0 { true } else { false } } == 2 }
        let edited = try #require(await bench.sent { if case .upsertAgent(let upsert) = $0 { upsert.agent } else { nil } }.last)
        #expect(edited.agentID == "gemini" && edited.name == "Gemini" && edited.env.map(\.name) == ["GEMINI_MODEL"])
        try await waitUntil("the form closes", seconds: 30) { feed.facts.installed.form == nil }

        // Remove: `remove_agent`; a refusal of the host shows on its row, and goes at the next try.
        bench.script.change { script in
            script.first = { command in
                guard case .removeAgent? = command.body else { return nil }
                return a948Error("A chat names this agent.")
            }
        }
        feed.send(AgentsSheetAction.remove(agentID: "gemini"))
        try await waitUntil("the reason shows", seconds: 30) { AgentEntryShown.entries(feed.facts.installed).first { $0.id == "gemini" }?.error == "A chat names this agent." }
        bench.script.change { $0.first = nil }
        feed.send(AgentsSheetAction.remove(agentID: "gemini"))
        try await waitUntil("the reason goes", seconds: 30) { AgentEntryShown.entries(feed.facts.installed).first { $0.id == "gemini" }?.error == nil }
        #expect(await bench.sent { if case .removeAgent(let remove) = $0 { remove.agentID } else { nil } } == ["gemini", "gemini"])

        // "Log in…" of an entry with a model provider: the line of 17.3 above its terminal, and the form closes.
        feed.send(AgentsSheetAction.edit(agentID: "codex-local"))
        let provider = AgentFormState(model: try #require(feed.facts.installed.form)) { feed.send($0) }
        #expect(provider.showsProvider && provider.showsLogIn)
        provider.logIn()
        try await waitUntil("the login terminal", seconds: 30) { bench.app.chat.isAgentTerminal("term-codex-local") }
        #expect(
            bench.app.chat.loginLine(ofTerminal: "term-codex-local")
                == "Set up the provider local in the config of Codex, and its key as Codex asks for it. Then press Retry.")
        try await waitUntil("the form closes", seconds: 30) { feed.facts.installed.form == nil }
    }
}

// MARK: - Sub-agents and MCP servers

@MainActor @Test func a948_aSubAgentIsAddedEditedAndRemovedThroughItsSection() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        let model = try #require(feed.facts.subAgents)
        #expect(model.organizationID == "o1", "the organization of the selected workspace, else the first")
        // The page's own state: what its controls drive.
        let state = feed.subAgents
        #expect(state.entries.map(\.name) == ["quick", "reviewer", "docs"])
        #expect(state.entries.map(\.aside) == ["Claude, haiku", "Claude, the chat's model", "OpenCode, deepseek/deepseek-chat"])

        // Add: a new form, then `upsert_subagent` with what was typed.
        state.add()
        try await waitUntil("the form of a new sub-agent", seconds: 30) { state.form?.isNew == true }
        #expect(state.title == "Add a sub-agent" && !state.canSave)
        state.change {
            $0.name = "tester"
            $0.description = "Writes the smallest test that fails."
            $0.prompt = "Write one failing test."
            $0.model = "sonnet"
        }
        #expect(state.canSave)
        state.save()
        try await waitUntil("upsert_subagent", seconds: 30) { await bench.count { if case .upsertSubagent = $0 { true } else { false } } == 1 }
        let added = try #require(await bench.sent { if case .upsertSubagent(let upsert) = $0 { upsert.subagent } else { nil } }.first)
        #expect(added.name == "tester" && added.organizationID == "o1" && added.family == "claude" && added.model == "sonnet" && added.tools.isEmpty)
        try await waitUntil("the form closes", seconds: 30) { state.form == nil }

        // Edit: `read_subagent` gives the prompt; a new description is saved with it.
        let reviewer = try #require(state.entries.first { $0.name == "reviewer" })
        state.open(reviewer.id)
        try await waitUntil("the prompt arrives", seconds: 30) { state.form?.promptLoaded == true }
        #expect(state.form?.prompt == "Review the diff, most severe first." && state.showsRemove)
        state.change { $0.description = "Reviews a diff." }
        state.save()
        try await waitUntil("upsert_subagent", seconds: 30) { await bench.count { if case .upsertSubagent = $0 { true } else { false } } == 2 }
        let edited = try #require(await bench.sent { if case .upsertSubagent(let upsert) = $0 { upsert.subagent } else { nil } }.last)
        #expect(edited.subagentID == reviewer.id && edited.description_p == "Reviews a diff." && edited.prompt == "Review the diff, most severe first.")
        try await waitUntil("the form closes", seconds: 30) { state.form == nil }

        // Remove, from its form.
        state.open(reviewer.id)
        try await waitUntil("its form", seconds: 30) { state.form?.promptLoaded == true }
        state.remove()
        try await waitUntil("remove_subagent", seconds: 30) { await bench.count { if case .removeSubagent = $0 { true } else { false } } == 1 }
        #expect(await bench.sent { if case .removeSubagent(let remove) = $0 { remove.subagentID } else { nil } } == [reviewer.id])

        // Another organization: its own list.
        feed.chooseOrganization("o2")
        try await waitUntil("the sub-agents of Fitfight", seconds: 30) { state.model.organizationID == "o2" }
        #expect(state.entries.map(\.name) == ["planner"])
    }
}

@MainActor @Test func a948_anMcpServerIsAddedEditedRemovedAndReconnectedThroughItsSection() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // The page's own state: what its controls drive.
        let state = feed.servers
        #expect(state.rows.map(\.name) == ["archive", "files", "linear", "notion", "search"])

        // Add: on in one organization, off in the other (6.1), then the list again.
        state.add()
        try await waitUntil("a new form", seconds: 30) { state.form?.isNew == true }
        #expect(state.showsOnIn && state.form?.onIn == "o1")
        state.change {
            $0.name = "web"
            $0.commandLine = "npx -y web-mcp"
        }
        #expect(state.canSave)
        state.save()
        try await waitUntil("the server and its state", seconds: 30) {
            let upserts = await bench.count { if case .upsertMcpServer = $0 { true } else { false } }
            let states = await bench.count { if case .setToolState = $0 { true } else { false } }
            return upserts == 1 && states == 1
        }
        let upsert = try #require(await bench.sent { if case .upsertMcpServer(let upsert) = $0 { upsert.server } else { nil } }.first)
        #expect(upsert.name == "web" && upsert.command == ["npx", "-y", "web-mcp"])
        let off = try #require(await bench.sent { if case .setToolState(let set) = $0 { set } else { nil } }.first)
        #expect(off.organizationID == "o2" && off.key == "server:web" && off.state == .off)
        try await waitUntil("the form closes", seconds: 30) { state.form == nil }

        // Edit: the secret shows "Set"; "Replace", a value, "Save": the value leaves in `set_mcp_secret` only.
        let files = try #require(state.rows.first { $0.name == "files" })
        state.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { state.form?.serverID == files.serverID }
        #expect(state.isSet("env:FILES_TOKEN") && !state.showsOnIn)
        state.replace("env:FILES_TOKEN")
        #expect(!state.isSet("env:FILES_TOKEN"))
        state.typeSecret("env:FILES_TOKEN", a948Secret)
        state.save()
        #expect(state.form?.typedSecrets.isEmpty == true, "no copy keeps the value")
        try await waitUntil("set_mcp_secret", seconds: 30) { await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 1 }
        let secret = try #require(await bench.sent { if case .setMcpSecret(let set) = $0 { set } else { nil } }.first)
        #expect(secret.serverID == files.serverID && secret.slot == "env:FILES_TOKEN" && secret.value == a948Secret)
        #expect(!String(describing: feed.facts).contains(a948Secret))
        try await waitUntil("the form closes", seconds: 30) { state.form == nil }

        // Remove asks first; "Keep" sends nothing; the second "Remove" sends `remove_mcp_server`.
        state.askRemove(files.serverID)
        #expect(state.confirming == files.serverID && McpServersState.confirmText("files") == "Remove files? Its tools, their settings and its secrets go.")
        state.keep()
        state.confirmRemove(files.serverID)
        #expect(await bench.count { if case .removeMcpServer = $0 { true } else { false } } == 0)
        state.askRemove(files.serverID)
        state.confirmRemove(files.serverID)
        try await waitUntil("remove_mcp_server", seconds: 30) { await bench.count { if case .removeMcpServer = $0 { true } else { false } } == 1 }

        // Reconnect.
        state.reconnect(files.serverID)
        try await waitUntil("reconnect_mcp_server", seconds: 30) { await bench.count { if case .reconnectMcpServer = $0 { true } else { false } } == 1 }

        // A refusal shows under the list.
        bench.script.change { script in
            script.first = { command in
                guard case .reconnectMcpServer? = command.body else { return nil }
                return a948Error("The server is off.")
            }
        }
        state.reconnect(files.serverID)
        try await waitUntil("the refusal", seconds: 30) { state.model.error == "The server was not connected again: The server is off." }
    }
}

// MARK: - The openers, the search

@MainActor @Test func a948_everyOpenerOpensSettingsAtAgentsWithItsHostAndTheSearchFindsClaudeCodeProgram() async throws {
    try await withA948 { bench in
        // The app's menu, "Agents…": the window's host.
        bench.app.openAgentsSheet()
        #expect(bench.opened.values == [.agents])
        #expect(bench.app.chat.part5.agentsHost == "rec-home" && bench.feed.facts.hostID == "rec-home")
        #expect(!bench.app.chat.hasSheet && bench.dock.shownSheet == nil, "no sheet over the window")

        // "MCP servers…" of This Mac's menu: This Mac.
        let menu = try #require(bench.app.fullHostChipMenu(forHost: "rec-local"))
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.mcpServers })
        menu.performActionForItem(at: index)
        #expect(bench.opened.values == [.agents, .agents])
        #expect(bench.app.chat.part5.agentsHost == "rec-local" && bench.feed.facts.hostID == "rec-local")
        #expect(bench.dock.shownSheet == nil)

        // The page's picker: Home Mac again; its forms close.
        bench.feed.chooseHost("rec-home")
        #expect(bench.feed.facts.hostID == "rec-home" && bench.feed.facts.hosts.map(\.name) == ["This Mac", "Home Mac"])

        // The search finds "Claude Code program", and the command bar gets it as "Agents: Claude Code program".
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let rows = window.model.pageRows.filter { $0.page.id == .agents }
        #expect(rows.allSatisfy { $0.page.category == "Agents" })
        #expect(rows.map(\.row.label).contains("Claude Code program"))
        window.model.query = "claude code program"
        #expect(window.model.results?.first { $0.page.id == .agents }?.rows.map(\.id) == [AgentsPageRows.agent("claude")])
        try window.shot("a948-search-claude-graphite.png")
        window.model.query = "linear"
        #expect(window.model.results?.first { $0.page.id == .agents }?.rows.map(\.label) == ["linear"])
    }
}

// MARK: - No token

@MainActor @Test func a948_noTokenInTheRowsTheFormsOrTheLog() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        var said = [String(describing: bench.feed.facts), String(describing: bench.entries)]
        said += window.model.pageRows.map { "\($0.row.label) \($0.row.description ?? "") \($0.row.keywords)" }
        said.append(bench.app.lastNotice ?? "")
        #expect(!said.contains { $0.contains(a948Token) })
    }
}

// MARK: - Pictures

@MainActor @Test func a948_picturesOfThePageInThreeThemes() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        for theme in ["graphite", "cursor", "clay"] {
            let window = try A948Window(theme: theme, app: bench.app)
            defer { window.finish() }
            try window.shot("a948-agents-\(theme).png")
            try window.shot("a948-agents-all-\(theme).png", size: NSSize(width: SettingsMetrics.width, height: 1900))
        }
        // The forms, open in the page.
        bench.feed.send(AgentsSheetAction.edit(agentID: "codex-local"))
        bench.feed.send(McpServersAction.edit(serverID: try #require(bench.feed.facts.servers.rows.first { $0.name == "search" }).serverID))
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a948-forms-graphite.png", size: NSSize(width: SettingsMetrics.width, height: 2400))
        // A refusal on a row, a new entry's form with its first problem, a new server's form.
        bench.feed.send(AgentsSheetAction.setCommand(hostID: "rec-home", agentID: "gemini", command: "/opt/bin/gemini"))
        bench.feed.send(AgentEditAction.cancel)
        bench.feed.send(McpServersAction.cancel)
        bench.feed.send(AgentsSheetAction.add)
        bench.feed.send(McpServersAction.add)
        #expect(bench.entry("gemini")?.error != nil && bench.feed.facts.installed.form?.isNew == true && bench.feed.facts.servers.form?.isNew == true)
        let problems = try A948Window(theme: "clay", app: bench.app)
        defer { problems.finish() }
        try problems.shot("a948-new-forms-clay.png", size: NSSize(width: SettingsMetrics.width, height: 2600))
        // With no app: the page alone.
        let alone = try A948Window(theme: "graphite", app: nil)
        defer { alone.finish() }
        try alone.shot("a948-agents-no-app-graphite.png")
    }
}

// MARK: - Card A948b: what A948's check found

/// Card A948c. Proves that nothing more came from or went to a host, with no clock: one more command on the same
/// link (`check_git_login`, which no test here sends), and its answer. What the app sent before it is with the host
/// by then, and a reply that the host let go before it has been taken in by the app.
@MainActor
private func a948cDrain(_ bench: A948Bench, _ hostID: String = "rec-home") async throws {
    let connection = try #require(bench.app.work.connection(hostID))
    // The app's tasks of now run first: they send before the probe does.
    await Task.yield()
    var probe = PWCheckGitLogin()
    probe.gitLoginID = "a948c-probe"
    _ = try await connection.run(.checkGitLogin(probe))
    await Task.yield()
}

@MainActor @Test func a948b_aCommandTypedOnOneMachineIsNeverSentToAnother() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        let upserts = { (host: A948Host) in await host.commands.compactMap { command -> PWAgent? in if case .upsertAgent(let upsert)? = command.body { upsert.agent } else { nil } } }
        // Both machines hold the same registry: the same agent on each, one field on each.
        #expect(bench.app.chat.agents(onHost: "rec-local").map(\.agentID) == bench.app.chat.agents(onHost: "rec-home").map(\.agentID))

        // The picker: what was typed in a row of Home Mac is saved on Home Mac first.
        feed.typeCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.chooseHost("rec-local")
        #expect(feed.facts.hostID == "rec-local")
        try await waitUntil("upsert_agent on Home Mac", seconds: 30) { await upserts(bench.home).count == 1 }
        #expect(await upserts(bench.home).first?.command == ["gemini", "--acp"])
        // The field loses the keyboard afterwards: nothing is sent again.
        feed.commitCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")

        // An opener: typed in a row of This Mac, then "MCP servers…" of Home Mac shows Home Mac. The text is
        // dropped with nothing sent, also when its field loses the keyboard then.
        feed.typeCommand("gemini --other", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-local")
        bench.app.openServersSheet(onHost: "rec-home")
        #expect(feed.facts.hostID == "rec-home" && feed.typedCommands.isEmpty)
        feed.commitCommand("gemini --other", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-local")
        // Even sent by hand, a row of a machine that the page left is refused.
        bench.app.chat.send(AgentsSheetAction.setCommand(hostID: "rec-local", agentID: "gemini", command: "gemini --other"))
        try await a948cDrain(bench)
        try await a948cDrain(bench, "rec-local")
        #expect(await upserts(bench.local).isEmpty, "nothing on This Mac")
        #expect(await upserts(bench.home).count == 1, "nothing more on Home Mac")
    }
}

@MainActor @Test func a948b_editOpensWithACommandTypedInItsRowAndAnErrorGoesWhenItsTextIsPutBack() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // "Edit…" saves the text of the row first, and its form opens with it.
        feed.typeCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.send(AgentsSheetAction.edit(agentID: "gemini"))
        #expect(feed.facts.installed.form?.draft.command == "gemini --acp")
        try await waitUntil("upsert_agent", seconds: 30) { await bench.count { if case .upsertAgent = $0 { true } else { false } } == 1 }
        feed.send(AgentEditAction.cancel)

        // A path: refused on the row. The text put back as it was: the error goes, and nothing is sent.
        feed.typeCommand("/opt/bin/gemini", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.commitCommand("/opt/bin/gemini", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        #expect(bench.entry("gemini")?.error == "The command starts with the name of a program, not a path: the host finds the program.")
        feed.typeCommand("gemini --experimental-acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.commitCommand("gemini --experimental-acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        #expect(bench.entry("gemini")?.error == nil)
        try await a948cDrain(bench)
        #expect(await bench.count { if case .upsertAgent = $0 { true } else { false } } == 1)
    }
}

@MainActor @Test func a948b_aSecretWhoseFieldWentIsNeverSent() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let state = bench.feed.servers
        // STDIO: a secret typed for FILES_TOKEN, then the name changed: the secret goes with its field.
        let files = try #require(state.rows.first { $0.name == "files" })
        state.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { state.form?.serverID == files.serverID }
        state.replace("env:FILES_TOKEN")
        state.typeSecret("env:FILES_TOKEN", a948Secret)
        #expect(state.form?.typedSecrets.keys.sorted() == ["env:FILES_TOKEN"])
        state.typeEnvNames("OTHER_TOKEN")
        #expect(state.secretSlots.map(\.slot) == ["env:OTHER_TOKEN"] && state.form?.typedSecrets.isEmpty == true)
        state.save()
        try await waitUntil("the server is saved", seconds: 30) { state.form == nil }
        try await a948cDrain(bench)
        #expect(await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 0)

        // HTTP: a header's secret typed, then the login is no header: it goes too.
        let search = try #require(state.rows.first { $0.name == "search" })
        state.edit(search.serverID)
        try await waitUntil("the form of search", seconds: 30) { state.form?.serverID == search.serverID }
        state.replace("header")
        state.typeSecret("header", a948Secret)
        state.change { $0.auth = .none }
        #expect(state.secretSlots.isEmpty && state.form?.typedSecrets.isEmpty == true)
        state.save()
        try await waitUntil("the server is saved", seconds: 30) { state.form == nil }
        try await a948cDrain(bench)
        #expect(await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 0)
    }
}

@MainActor @Test func a948b_closingTheSettingsWindowClosesTheFormsAndDropsTypedSecrets() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a948b-before-close-graphite.png")
        // A server's form with a typed secret, an agent's form, a sub-agent's form.
        let files = try #require(feed.servers.rows.first { $0.name == "files" })
        feed.servers.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { feed.servers.form?.serverID == files.serverID }
        feed.servers.replace("env:FILES_TOKEN")
        feed.servers.typeSecret("env:FILES_TOKEN", a948Secret)
        feed.send(AgentsSheetAction.edit(agentID: "codex-local"))
        feed.subAgents.add()
        try await waitUntil("the three forms are open", seconds: 30) {
            feed.facts.installed.form != nil && feed.subAgents.form != nil && feed.servers.form?.typedSecrets.isEmpty == false
        }

        // The window closes: every form closes, no typed secret stays, nothing is sent.
        try #require(window.controller.window).close()
        #expect(feed.servers.form == nil && feed.facts.servers.form == nil)
        #expect(feed.facts.installed.form == nil && feed.subAgents.form == nil && feed.facts.subAgents?.form == nil)
        #expect(!String(describing: feed.servers.form).contains(a948Secret) && !String(describing: feed.facts).contains(a948Secret))
        try await a948cDrain(bench)
        #expect(await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 0)

        // Opened again: the page with no form.
        let again = try A948Window(theme: "graphite", app: bench.app)
        defer { again.finish() }
        try again.shot("a948b-reopened-graphite.png")
        #expect(feed.servers.form == nil && feed.facts.installed.form == nil && feed.subAgents.form == nil)
    }
}

@MainActor @Test func a948b_aSlowReplyNeverLandsOnAnotherOrganizationsOrMachinesPage() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // `read_subagent` of Personal waits; the page shows Fitfight's sub-agents; then the reply comes.
        await bench.home.hold { if case .readSubagent? = $0.body { true } else { false } }
        let reviewer = try #require(feed.subAgents.entries.first { $0.name == "reviewer" })
        feed.subAgents.open(reviewer.id)
        try await waitUntil("read_subagent", seconds: 30) { await bench.count { if case .readSubagent = $0 { true } else { false } } == 1 }
        feed.chooseOrganization("o2")
        try await waitUntil("the sub-agents of Fitfight", seconds: 30) { feed.subAgents.model.organizationID == "o2" }
        await bench.home.release()
        try await a948cDrain(bench)
        #expect(feed.subAgents.form == nil, "the reply of Personal is dropped")
        #expect(feed.subAgents.entries.map(\.name) == ["planner"])

        // A server's save on Home Mac waits; the page shows This Mac, whose add form opens; then the refusal comes.
        await bench.home.hold { if case .upsertMcpServer? = $0.body { true } else { false } }
        bench.script.change { script in
            script.first = { command in
                guard case .upsertMcpServer? = command.body else { return nil }
                return a948Error("The server is refused.")
            }
        }
        feed.servers.add()
        try await waitUntil("a new form on Home Mac", seconds: 30) { feed.servers.form?.isNew == true }
        feed.servers.change {
            $0.name = "web"
            $0.commandLine = "npx -y web-mcp"
        }
        feed.servers.save()
        try await waitUntil("upsert_mcp_server", seconds: 30) { await bench.count { if case .upsertMcpServer = $0 { true } else { false } } == 1 }
        feed.chooseHost("rec-local")
        feed.servers.add()
        try await waitUntil("a new form on This Mac", seconds: 30) { feed.facts.hostID == "rec-local" && feed.servers.form?.isNew == true }
        await bench.home.release()
        try await a948cDrain(bench)
        #expect(feed.servers.form?.isNew == true && feed.facts.servers.form != nil, "This Mac's form stays")
        #expect(feed.facts.servers.error.isEmpty, "Home Mac's refusal does not show on This Mac")
    }
}

@MainActor @Test func a948b_mcpServersOfAHostsMenuScrollsToTheServers() async throws {
    try await withA948 { bench in
        let feed = bench.feed
        let before = feed.serversFocus
        let menu = try #require(bench.app.fullHostChipMenu(forHost: "rec-home"))
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.mcpServers }))
        #expect(feed.serversFocus == before + 1 && feed.facts.hostID == "rec-home")
        // The page scrolls once, when it shows.
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.shot("a948b-mcp-servers-from-menu-first-graphite.png")
        // The page's scroll view moves down to the servers.
        let page = try a948cPageScroll(window)
        try await waitUntil("the page scrolls to the servers", seconds: 30) { page.contentView.bounds.origin.y > 0 }
        try window.shot("a948b-mcp-servers-from-menu-graphite.png")
        #expect(!feed.takeServersFocus(), "the page scrolled for it")
    }
}

// MARK: - Card A948c: what A948b's check found

/// The scroll view of the page that the window shows.
@MainActor
private func a948cPageScroll(_ window: A948Window) throws -> NSScrollView {
    func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
    let content = try #require(window.controller.window?.contentView)
    return try #require(scrolls(content).first)
}

/// The `upsert_agent` commands that a host got.
private func a948cUpserts(_ host: A948Host) async -> Int {
    await host.commands.filter { if case .upsertAgent? = $0.body { true } else { false } }.count
}

@MainActor @Test func a948c_aKeyOfARowDrawnForTheMachineBeforeIsDroppedAlsoWithNoRedraw() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // The machine changes, and in the same update (no redraw between them) a key of a row drawn for Home Mac
        // comes: it is not kept for This Mac.
        feed.chooseHost("rec-local")
        feed.typeCommand("gemini --late", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        #expect(feed.facts.hostID == "rec-local" && feed.typedCommands.isEmpty)
        // The next change of the picker has nothing to save, on either machine.
        feed.chooseHost("rec-home")
        try await a948cDrain(bench)
        try await a948cDrain(bench, "rec-local")
        let (home, local) = (await a948cUpserts(bench.home), await a948cUpserts(bench.local))
        #expect(home == 0 && local == 0)
    }
}

@MainActor @Test func a948c_aSecretTypedThenThePageLeftGoesWhenTheWindowCloses() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.layout()
        let files = try #require(feed.servers.rows.first { $0.name == "files" })
        feed.servers.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { feed.servers.form?.serverID == files.serverID }
        feed.servers.replace("env:FILES_TOKEN")
        feed.servers.typeSecret("env:FILES_TOKEN", a948Secret)
        // The owner goes to another page, then closes the window.
        window.model.page = .appearance
        try window.layout()
        try #require(window.controller.window).close()
        #expect(feed.servers.form == nil && feed.facts.servers.form == nil)
        #expect(!String(describing: feed.servers.form).contains(a948Secret) && !String(describing: feed.facts).contains(a948Secret))

        // Opened again: no form, so no Save can send the secret.
        let again = try A948Window(theme: "graphite", app: bench.app)
        defer { again.finish() }
        try again.layout()
        feed.servers.save()
        try await a948cDrain(bench)
        #expect(feed.servers.form == nil)
        #expect(await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 0)
        #expect(await bench.count { if case .upsertMcpServer = $0 { true } else { false } } == 0)
    }
}

@MainActor @Test func a948c_aCommandTypedThenThePageLeftIsSavedThenAndNeverLater() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.layout()
        feed.typeCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        // The page leaves: its field saves what it held, as when the keyboard leaves it.
        window.model.page = .appearance
        try window.layout()
        try await waitUntil("upsert_agent on Home Mac", seconds: 30) { await a948cUpserts(bench.home) == 1 }
        #expect(feed.typedCommands.isEmpty)
        // Back, then a change of the picker: nothing is sent again, on either machine.
        window.model.page = .agents
        try window.layout()
        feed.chooseHost("rec-local")
        try await a948cDrain(bench)
        try await a948cDrain(bench, "rec-local")
        let (home, local) = (await a948cUpserts(bench.home), await a948cUpserts(bench.local))
        #expect(home == 1 && local == 0)
    }
}

@MainActor @Test func a948c_mcpServersScrollsAPageAlreadyOpenAndAPageThatFitsDoesNotJumpLater() async throws {
    try await withA948 { bench in
        let feed = bench.feed
        try await bench.openAtHome()
        let window = try A948Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.layout()
        let page = try a948cPageScroll(window)
        #expect(page.contentView.bounds.origin.y == 0)
        let menu = { () throws -> NSMenu in try #require(bench.app.fullHostChipMenu(forHost: "rec-home")) }
        let item = { (menu: NSMenu) throws -> Int in try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.mcpServers }) }

        // The page is open already: "MCP servers…" scrolls it.
        let first = try menu()
        first.performActionForItem(at: try item(first))
        try await waitUntil("the open page scrolls to the servers", seconds: 30) { page.contentView.bounds.origin.y > 0 }

        // A window tall enough for the whole page: the ask is done with nothing to move.
        page.contentView.scroll(to: .zero)
        page.reflectScrolledClipView(page.contentView)
        let nsWindow = try #require(window.controller.window)
        let usual = nsWindow.frame.size
        nsWindow.setContentSize(NSSize(width: usual.width, height: 5000))
        try window.layout()
        let tall = try a948cPageScroll(window)
        try #require((tall.documentView?.bounds.height ?? .infinity) <= tall.contentView.bounds.height, "the page fits")
        let second = try menu()
        second.performActionForItem(at: try item(second))
        try await waitUntil("the ask is done", seconds: 30) { !feed.isScrollPending }
        #expect(tall.contentView.bounds.origin.y == 0)

        // A later visit, in a window of the usual size: the page does not jump.
        nsWindow.setContentSize(usual)
        window.model.page = .appearance
        try window.layout()
        window.model.page = .agents
        try window.layout()
        #expect(!feed.isScrollPending && feed.serversAnchor.ready == nil)
        #expect(try a948cPageScroll(window).contentView.bounds.origin.y == 0)
    }
}

@MainActor @Test func a948c_aSlowSaveClosesItsOwnFormNeverANewerOne() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        await bench.home.hold { if case .upsertMcpServer? = $0.body { true } else { false } }
        feed.servers.add()
        try await waitUntil("a new form", seconds: 30) { feed.servers.form?.isNew == true }
        feed.servers.change {
            $0.name = "web"
            $0.commandLine = "npx -y web-mcp"
        }
        feed.servers.save()
        try await waitUntil("upsert_mcp_server", seconds: 30) { await bench.count { if case .upsertMcpServer = $0 { true } else { false } } == 1 }
        // The owner closes that form and opens another; then the first one's save comes back.
        feed.servers.cancel()
        feed.servers.add()
        try await waitUntil("a newer form", seconds: 30) { feed.servers.form?.isNew == true && feed.servers.form?.name.isEmpty == true }
        await bench.home.release()
        try await a948cDrain(bench)
        #expect(feed.servers.form?.isNew == true && feed.facts.servers.form != nil, "the newer form stays open")
    }
}

@MainActor @Test func a948c_editOpensWithARefusedRowCommandAndNeverReplacesAnOpenForm() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let feed = bench.feed
        // Refused by its checks: "Edit…" opens with what the row shows.
        feed.typeCommand("/opt/bin/gemini", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.commitCommand("/opt/bin/gemini", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        #expect(bench.entry("gemini")?.error != nil)
        feed.send(AgentsSheetAction.edit(agentID: "gemini"))
        #expect(feed.facts.installed.form?.draft.command == "/opt/bin/gemini")
        feed.send(AgentEditAction.cancel)

        // Refused by the host: the same.
        bench.script.change { script in
            script.first = { command in
                guard case .upsertAgent? = command.body else { return nil }
                return a948Error("The agent is refused.")
            }
        }
        feed.typeCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        feed.commitCommand("gemini --acp", original: "gemini --experimental-acp", agentID: "gemini", hostID: "rec-home")
        try await waitUntil("the host's refusal on the row", seconds: 30) { bench.entry("gemini")?.error == "The agent is refused." }
        feed.send(AgentsSheetAction.edit(agentID: "gemini"))
        #expect(feed.facts.installed.form?.draft.command == "gemini --acp")

        // While that form is open, "Edit…" of another entry and "Add an agent" change nothing.
        feed.send(AgentsSheetAction.edit(agentID: "codex-local"))
        feed.send(AgentsSheetAction.add)
        #expect(feed.facts.installed.form?.draft.agentID == "gemini")
        feed.send(AgentEditAction.cancel)

        // A server's form, and a sub-agent's: the same.
        let files = try #require(feed.servers.rows.first { $0.name == "files" })
        let search = try #require(feed.servers.rows.first { $0.name == "search" })
        feed.servers.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { feed.servers.form?.serverID == files.serverID }
        feed.servers.edit(search.serverID)
        feed.servers.add()
        #expect(feed.servers.form?.serverID == files.serverID)
        feed.subAgents.add()
        try await waitUntil("a new sub-agent's form", seconds: 30) { feed.subAgents.form?.isNew == true }
        let reviewer = try #require(feed.subAgents.entries.first { $0.name == "reviewer" })
        feed.subAgents.open(reviewer.id)
        try await a948cDrain(bench)
        #expect(feed.subAgents.form?.isNew == true)
        #expect(await bench.count { if case .readSubagent = $0 { true } else { false } } == 0)
    }
}

@MainActor @Test func a948c_aRowCommandIsForgottenOnceTheRegistryShowsIt() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let chat = bench.app.chat
        let registry = try #require(chat.agents(onHost: "rec-home").first { $0.agentID == "gemini" }).command.joined(separator: "  ")
        chat.part5.sentCommands["rec-home", default: [:]]["gemini"] = registry
        chat.part5.sentCommands["rec-home", default: [:]]["codex-local"] = "codex --not-yet"
        _ = chat.agentsSection(onHost: "rec-home")
        #expect(chat.part5.sentCommands["rec-home"] == ["codex-local": "codex --not-yet"])
    }
}

// From the check of "chats" (CONTRACTS-4.md section 5, `seen_target`): a secret names where the page showed it
// going, the server's program for an "env:" slot and its URL for a header; a server that changed on another device
// is refused, and the page shows the host's words, never the secret.
@MainActor @Test func dyn_aSecretNamesWhereThePageShowedItGoing() async throws {
    try await withA948 { bench in
        try await bench.openAtHome()
        let state = bench.feed.servers
        let files = try #require(state.rows.first { $0.name == "files" })
        state.edit(files.serverID)
        try await waitUntil("the form of files", seconds: 30) { state.form?.serverID == files.serverID }
        state.replace("env:FILES_TOKEN")
        state.typeSecret("env:FILES_TOKEN", a948Secret)
        state.save()
        try await waitUntil("set_mcp_secret", seconds: 30) { await bench.count { if case .setMcpSecret = $0 { true } else { false } } == 1 }
        let secret = try #require(await bench.sent { if case .setMcpSecret(let set) = $0 { set } else { nil } }.first)
        #expect(secret.seenTarget == "npx", "the program the form showed")
        try await waitUntil("the form closes", seconds: 30) { state.form == nil }

        // Another device changed the server meanwhile: the host refuses, and says so on the page.
        let refusal = "This server changed on another device. Check where it points, then enter the secret again."
        bench.script.change {
            $0.first = { command in
                if case .setMcpSecret? = command.body { return a948Error(refusal) }
                return nil
            }
        }
        state.edit(files.serverID)
        try await waitUntil("the form of files again", seconds: 30) { state.form?.serverID == files.serverID }
        state.replace("env:FILES_TOKEN")
        state.typeSecret("env:FILES_TOKEN", a948Secret)
        state.save()
        try await waitUntil("the refusal shows", seconds: 30) { state.model.error.contains(refusal) }
        #expect(!state.model.error.contains(a948Secret) && !String(describing: bench.feed.facts).contains(a948Secret))
    }
}
