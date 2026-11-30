import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Card A1202: the section "What each agent loads" of the Settings window's
// Agents page (CONTRACTS-12.md 9.7). An `AppModel` on the dock joined to two
// hosts in memory that the test scripts, as A948's tests do: This Mac and
// Home Mac, each with two organizations (Personal has the Claude accounts a
// and b, Fitfight a), a workspace in each, the registry of the samples, and
// an inventory of Claude made from the answers the lead recorded with
// Claude Code 2.1.322 (`tests/fixtures/claude-inventory/`) and the nine
// synced plugins of host 14 (docs/TODO.md 76.2). The Settings window is
// drawn off the screen; nothing reaches a real host or a real browser.

private let a1202Shots = URL(fileURLWithPath: "/tmp/a1202-shots")
/// The token of every host here: it must show nowhere.
private let a1202Token = "a1202-secret-Hq7vN2xL"

/// What the scripted hosts answer that a test changes.
private struct A1202Script: Sendable {
    /// `sign_in` answers `paste` true (the redirect is Claude's own, 9.3).
    var paste = false
}

// MARK: - The inventory of Claude on host 14

private func a1202Server(
    _ name: String, _ status: String, sources: [String], plugins: [String] = [], transport: String, host: String = "", code: String = "",
    tools: UInt32 = 0, inBastion: Bool = false, copyable: Bool = true
) -> BNAgentServer {
    var server = BNAgentServer()
    server.name = name
    server.status = status
    server.sources = sources
    server.plugins = plugins
    server.transport = transport
    server.urlHost = host
    server.errorCode = code
    server.toolCount = tools
    server.inBastion = inBastion
    server.copyable = copyable
    return server
}

private func a1202Plugin(
    _ id: String, _ version: String, synced: Bool = false, skills: [String] = [], hooks: [String] = [], servers: [String] = [], agents: UInt32 = 0
) -> BNAgentPlugin {
    var plugin = BNAgentPlugin()
    plugin.id = id
    plugin.version = version
    plugin.enabled = true
    plugin.synced = synced
    plugin.scope = "user"
    plugin.skills = skills
    plugin.hooks = hooks
    plugin.servers = servers
    plugin.agents = agents
    return plugin
}

private let a1202Synced = "knowledge-work-plugins"
/// The folder of an organization's synced plugins, as Claude names it: `<organization>_<user>`, two UUIDs.
private let a1202SyncedFolder = "0d6f3b8e-5a41-4c2f-9e17-2b8c4a6d9f03_7c2e9a14-3b5d-4f68-a0c1-e4d7b2f8a965"

/// The plugin IDs of the nine synced plugins that ship a server.
private func a1202Kw(_ names: String...) -> [String] { names.map { "\($0)@\(a1202Synced)" } }

/// Claude's inventory on Home Mac for account a in the home folder: the servers of `mcp_status` (the recording's
/// second answer, final), the plugins of `claude plugin list --json` with the parts of `claude plugin details`, and
/// the nine plugins that claude.ai synced, whose Google servers fail in Claude Code.
private func a1202Inventory(version: String = "2.1.322") -> BNAgentInventory {
    var inventory = BNAgentInventory()
    inventory.agent = "claude"
    inventory.account = "a"
    inventory.agentVersion = version
    // Sun 22 Nov 2026 14:02 UTC.
    inventory.readMs = 1_795_356_120_000
    inventory.servers = [
        a1202Server(
            "plugin:context7:context7", "needs_auth", sources: ["plugin"], plugins: ["context7@claude-plugins-official"], transport: "http",
            host: "mcp.context7.com"),
        a1202Server(
            "plugin:stripe:stripe", "needs_auth", sources: ["plugin"], plugins: ["stripe@claude-plugins-official"], transport: "http",
            host: "mcp.stripe.com"),
        a1202Server("pencil", "failed", sources: ["user"], transport: "stdio", code: "ENOENT"),
        a1202Server("notion", "connected", sources: ["user"], transport: "http", host: "mcp.notion.com", tools: 3, inBastion: true),
        a1202Server("gitnexus", "failed", sources: ["user"], transport: "stdio"),
        a1202Server("node_repl", "failed", sources: ["user"], transport: "stdio", code: "ENOENT"),
        a1202Server("blend", "connected", sources: ["user"], transport: "http", host: "127.0.0.1:53076", tools: 3),
        a1202Server("posthog", "connected", sources: ["user"], transport: "http", host: "mcp.posthog.com", tools: 1),
        a1202Server("notion-personal", "needs_auth", sources: ["user"], transport: "http", host: "mcp.notion.com"),
        a1202Server("notion-marc", "needs_auth", sources: ["user"], transport: "http", host: "mcp.notion.com"),
        a1202Server(
            "gmail", "failed", sources: ["plugin"], plugins: a1202Kw("sales", "marketing", "productivity", "customer-support", "product-management", "data"),
            transport: "http"),
        a1202Server(
            "google-calendar", "failed", sources: ["plugin"], plugins: a1202Kw("sales", "marketing", "productivity", "customer-support", "product-management"),
            transport: "http"),
        a1202Server("google-drive", "failed", sources: ["plugin"], plugins: a1202Kw("marketing", "productivity", "data", "product-management"), transport: "http"),
        a1202Server(
            "slack", "needs_auth", sources: ["plugin"], plugins: a1202Kw("sales", "marketing", "customer-support", "product-management"), transport: "http",
            host: "mcp.slack.com"),
        a1202Server("plugin:design:figma", "needs_auth", sources: ["plugin"], plugins: a1202Kw("design"), transport: "http", host: "mcp.figma.com"),
        a1202Server("plugin:sales:hubspot", "needs_auth", sources: ["plugin"], plugins: a1202Kw("sales"), transport: "http", host: "mcp.hubspot.com"),
        a1202Server("claude.ai Claude Docs", "connected", sources: ["claudeai"], transport: "claudeai-proxy", tools: 3, copyable: false),
        a1202Server("claude.ai Gmail", "connected", sources: ["claudeai"], transport: "claudeai-proxy", tools: 8, copyable: false),
        a1202Server("claude.ai Google Calendar", "needs_auth", sources: ["claudeai"], transport: "claudeai-proxy", copyable: false),
    ]
    let stripeSkills = [
        "connect-recommend", "connect-required-verification-information", "explain-error", "metronome", "stripe-apps", "stripe-best-practices",
        "stripe-directory", "stripe-docs", "stripe-pay", "stripe-projects", "test-cards", "upgrade-stripe",
    ]
    let own: [(id: String, version: String, skills: [String], hooks: [String], servers: [String], agents: UInt32)] = [
        ("caveman@caveman", "92f892f2b997", ["caveman", "caveman-commit", "caveman-review"], ["SessionStart", "UserPromptSubmit"], [], 0),
        ("code-review@claude-plugins-official", "1.0.1", ["code-review"], [], [], 0),
        ("codex@openai-codex", "1.0.2", ["codex-cli-runtime", "codex-result-handling", "rescue", "setup"], ["SessionStart", "SessionEnd", "Stop"], [], 1),
        ("context7@claude-plugins-official", "73c8cf3ea7e2", [], [], ["context7"], 0),
        ("feature-dev@claude-plugins-official", "1.0.1", ["feature-dev"], [], [], 3),
        ("frontend-design@claude-plugins-official", "1.1.1", ["frontend-design"], [], [], 0),
        ("ponytail@ponytail", "4.2.0", ["ponytail", "ponytail-audit", "ponytail-help", "ponytail-review"], ["SessionStart"], [], 0),
        ("security-guidance@claude-plugins-official", "2.0.21", [], ["PreToolUse"], [], 0),
        (
            "stripe@claude-plugins-official", "0.11.17", stripeSkills,
            ["SessionStart", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "UserPromptSubmit"], ["stripe"], 1
        ),
        ("swift-lsp@claude-plugins-official", "1.0.0", [], [], [], 0),
    ]
    let synced: [(name: String, skills: [String], servers: [String])] = [
        ("brand-voice", ["brand-voice-enforcement", "guideline-generation"], []),
        ("cowork-plugin-management", ["cowork-plugin-customizer", "create-cowork-plugin"], []),
        ("customer-support", ["escalation", "knowledge-management", "response-drafting", "ticket-triage"], ["gmail", "google-calendar", "slack"]),
        ("data", ["data-exploration", "data-visualization", "sql-queries", "statistical-analysis"], ["gmail", "google-drive"]),
        ("design", ["accessibility-review", "design-critique", "ux-writing"], ["figma"]),
        ("marketing", ["campaign-planning", "content-creation", "performance-analytics"], ["gmail", "google-calendar", "google-drive", "slack"]),
        (
            "product-management", ["feature-spec", "roadmap-management", "stakeholder-comms", "user-research-synthesis"],
            ["gmail", "google-calendar", "google-drive", "slack"]
        ),
        ("productivity", ["memory-management", "task-management"], ["gmail", "google-calendar", "google-drive"]),
        ("sales", ["account-research", "call-prep", "competitive-intelligence", "daily-briefing", "draft-outreach"], ["gmail", "google-calendar", "hubspot", "slack"]),
    ]
    inventory.plugins =
        own.map { a1202Plugin($0.id, $0.version, skills: $0.skills, hooks: $0.hooks, servers: $0.servers, agents: $0.agents) }
        + synced.map { a1202Plugin("\($0.name)@\(a1202Synced)", "1.3.0", synced: true, skills: $0.skills, servers: $0.servers) }
    func skill(_ name: String, _ source: String, _ folder: String) -> BNAgentSkill {
        var skill = BNAgentSkill()
        skill.name = name
        skill.source = source
        skill.folder = folder
        return skill
    }
    let user = ["agent-desktop", "codebase-design", "diagnosing-bugs", "domain-modeling", "grilling", "research", "tdd", "writing-for-agents"]
    inventory.skills = user.map { skill($0, "user", "~/.claude/skills/\($0)") }
    for plugin in own {
        let name = AgentLoadsShown.pluginName(plugin.id)
        let market = AgentLoadsShown.marketplace(plugin.id)
        inventory.skills += plugin.skills.map { skill($0, "plugin:\(plugin.id)", "~/.claude/plugins/cache/\(market)/\(name)/\(plugin.version)/skills/\($0)") }
    }
    for plugin in synced {
        inventory.skills += plugin.skills.map {
            skill($0, "plugin:\(plugin.name)@\(a1202Synced)", "~/.claude/plugins/synced/\(a1202SyncedFolder)/\(plugin.name)/skills/\($0)")
        }
    }
    func hook(_ event: String, _ source: String) -> BNAgentHook {
        var hook = BNAgentHook()
        hook.event = event
        hook.source = source
        return hook
    }
    inventory.hooks = [hook("Stop", "user"), hook("Notification", "user")]
    for plugin in own {
        inventory.hooks += plugin.hooks.map { hook($0, "plugin:\(plugin.id)") }
    }
    return inventory
}

/// Codex's inventory: its own config's servers, status `configured`, and the skills of `CODEX_HOME`.
private func a1202CodexInventory() -> BNAgentInventory {
    var inventory = BNAgentInventory()
    inventory.agent = "codex"
    inventory.agentVersion = "0.153.4"
    inventory.readMs = 1_795_356_120_000
    inventory.servers = [
        a1202Server("linear", "configured", sources: ["codex"], transport: "http", host: "mcp.linear.app", inBastion: true),
        a1202Server("playwright", "configured", sources: ["codex"], transport: "stdio"),
    ]
    var skill = BNAgentSkill()
    skill.name = "release-notes"
    skill.source = "user"
    skill.folder = "~/.codex/skills/release-notes"
    inventory.skills = [skill]
    return inventory
}

// MARK: - A host in memory

private func a1202Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result {
    switch command.body {
    case .checkAgent(let check)?:
        var status = AgentSamples.statuses[check.agentID] ?? BNAgentStatus()
        status.agentID = check.agentID
        status.account = check.account
        return .agentStatus(status)
    default:
        return .done(BNDone())
    }
}

/// A host in memory: a welcome of protocol 2, a snapshot, Claude's inventory that its actions change. It keeps
/// every command, and holds the ones a test asks it to (a slow reply).
private actor A1202Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String
    private let snapshot: BNHostSnapshot
    private let script: Shared<A1202Script>
    private var claude: BNAgentInventory
    /// The server of each sign-in flow.
    private var flows: [String: String] = [:]
    private(set) var commands: [BNCommand] = []
    private var held: [(link: Int, command: BNCommand)] = []
    private var holds: @Sendable (BNCommand) -> Bool = { _ in false }

    init(hostID: String, snapshot: BNHostSnapshot, script: Shared<A1202Script>, version: String) {
        self.hostID = hostID
        self.snapshot = snapshot
        self.script = script
        claude = a1202Inventory(version: version)
    }

    func hold(_ which: @escaping @Sendable (BNCommand) -> Bool) { holds = which }

    /// Answers the first `count` held commands (all with nil), in their order.
    func release(_ count: Int? = nil) {
        let now = Array(held.prefix(count ?? held.count))
        held.removeFirst(now.count)
        if held.isEmpty { holds = { _ in false } }
        for item in now {
            var reply = BNHostMessage()
            reply.commandResult.commandID = item.command.commandID
            reply.commandResult.result = answer(item.command)
            if let frame = try? FrameCodec.encode(reply) { push(item.link, frame) }
        }
    }

    var heldCount: Int { held.count }

    private func change(_ name: String, _ edit: (inout BNAgentServer) -> Void) {
        guard let at = claude.servers.firstIndex(where: { $0.name == name }) else { return }
        edit(&claude.servers[at])
    }

    private func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result {
        switch command.body {
        case .listAgentInventory(let list)?:
            var inventory = list.agent == "codex" ? a1202CodexInventory() : claude
            inventory.account = list.account
            inventory.workspaceID = list.workspaceID
            return .agentInventory(inventory)
        case .agentInventoryAction(let action)?:
            switch action.action {
            case .serverOff(let name)?:
                change(name) {
                    $0.off = true
                    $0.status = "off"
                }
            case .serverOn(let name)?:
                change(name) {
                    $0.off = false
                    $0.status = "pending"
                }
            case .reconnect(let name)?:
                change(name) {
                    $0.status = "connected"
                    $0.errorCode = ""
                }
            case .pluginOff(let id)?:
                if let at = claude.plugins.firstIndex(where: { $0.id == id }) { claude.plugins[at].enabled = false }
            case .pluginOn(let id)?:
                if let at = claude.plugins.firstIndex(where: { $0.id == id }) { claude.plugins[at].enabled = true }
            case .signIn(let name)?:
                let flow = "flow-\(flows.count + 1)"
                flows[flow] = name
                var signIn = BNAgentSignIn()
                signIn.flowID = flow
                signIn.paste = script.value.paste
                // With `paste`, the redirect is Claude's own address, which nothing on the Mac listens to.
                let redirect = signIn.paste ? "http://localhost:54210/callback" : "http://127.0.0.1:\(action.redirectPort)/callback"
                let encoded = redirect.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                signIn.authorizeURL = "https://mcp.context7.com/authorize?response_type=code&client_id=claude-code&redirect_uri=\(encoded)&state=st-1"
                signIn.expiresMs = 1_795_356_720_000
                return .agentSignIn(signIn)
            case .giveToEveryAgent(let name)?:
                if claude.servers.first(where: { $0.name == name })?.inBastion == true {
                    var error = BNError()
                    error.code = .alreadyExists
                    error.message = "A server named \(name) is in Bastion's list already."
                    return .error(error)
                }
                var server = BNMcpServer()
                server.serverID = "given-\(name)"
                server.name = name
                return .mcpServer(server)
            default:
                break
            }
            var inventory = claude
            inventory.account = action.account
            inventory.workspaceID = action.workspaceID
            return .agentInventory(inventory)
        case .finishAgentSignIn(let finish)?:
            guard let name = flows[finish.flowID], finish.callbackURL.contains("code=") else {
                var error = BNError()
                error.code = .invalidArgument
                error.message = "The address has no code of a sign-in."
                return .error(error)
            }
            change(name) { $0.status = "connected" }
            return .agentInventory(claude)
        default:
            return a1202Answer(command)
        }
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
            reply.commandResult.result = answer(command)
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A1202Dialer: TransportDialer {
    let host: A1202Host
    func dial() async throws -> any Transport { A1202Transport(host: host, link: await host.accept()) }
}

private struct A1202Transport: Transport {
    let host: A1202Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A1202Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a1202Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A1202QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a1202Account(_ agent: String, _ name: String) -> BNAgentAccount {
    var account = BNAgentAccount()
    account.accountID = "acc-\(agent)-\(name)"
    account.agent = agent
    account.name = name
    return account
}

/// Two organizations: Personal with the Claude accounts a and b and Codex's a, Fitfight with Claude's a; a project
/// and a workspace in each; the registry, servers and sub-agents of the samples.
private func a1202Snapshot() throws -> BNHostSnapshot {
    var snapshot = BNHostSnapshot()
    let accounts = ["o1": [a1202Account("claude", "a"), a1202Account("claude", "b"), a1202Account("codex", "a")], "o2": [a1202Account("claude", "a")]]
    for (id, name) in [("o1", "Personal"), ("o2", "Fitfight")] {
        var organization = BNOrganization()
        organization.organizationID = id
        organization.name = name
        organization.accounts = accounts[id] ?? []
        snapshot.organizations.append(organization)
        var project = BNProject()
        project.projectID = "p-\(id)"
        project.organizationID = id
        project.name = name.lowercased()
        project.kind = .git
        snapshot.projects.append(project)
        var workspace = BNWorkspace()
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

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A1202Kept<Value> {
    var values: [Value] = []
}

/// The app with This Mac and Home Mac; the window shows Home Mac.
@MainActor
private final class A1202Bench {
    let app: AppModel
    let dock: DockAppHost
    let script = Shared(A1202Script())
    let local: A1202Host
    let home: A1202Host
    let feed: AgentsFeed
    /// The pages the app opened in the browser.
    let opened = A1202Kept<URL>()
    private let suite = "bastion.test.a1202.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a1202-\(UUID().uuidString.prefix(8))")

    var loads: AgentLoadsState { feed.loads }

    init() async throws {
        let snapshot = try a1202Snapshot()
        local = A1202Host(hostID: "host-local", snapshot: snapshot, script: script, version: "2.1.330")
        home = A1202Host(hostID: "host-home", snapshot: snapshot, script: script, version: "2.1.322")
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A1202Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        feed = AgentsFeed.of(app)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A1202QuietPoster() })
        app.appIsActive = { false }
        app.openSettings = { _ in }
        app.openScreenSharing = { _ in }
        let opened = opened
        app.openLoginPage = { opened.values.append($0) }
        let hosts = ["rec-local": local, "rec-home": home]
        app.makeConnection = { record in
            Connection(
                dialer: A1202Dialer(
                    host: hosts[record.id] ?? A1202Host(hostID: "", snapshot: BNHostSnapshot(), script: Shared(A1202Script()), version: "")),
                credentials: Credentials(deviceID: record.deviceID, token: a1202Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2]))
        }
        for record in [
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def",
                endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac"),
        ] {
            try await app.addHost(record)
        }
        let app = app
        try await waitUntil("both hosts are ready with their snapshot", seconds: 30) {
            app.machineFacts.count == 2 && app.machineFacts.allSatisfy { $0.connection == .ready && $0.workspaces != nil }
                && app.chat.agents(onHost: "rec-home").count == AgentSamples.agents.count
                && app.work.hosts().allSatisfy { $0.work.organizations.count == 2 }
        }
        app.work.selectHost("rec-home")
    }

    func stop() async {
        loads.cancelSignIn()
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The commands of one kind that a host got.
    func sent<T>(_ host: A1202Host? = nil, _ pick: @escaping @Sendable (BNCommand.OneOf_Body) -> T?) async -> [T] {
        await (host ?? home).commands.compactMap { $0.body.flatMap(pick) }
    }

    func lists(_ host: A1202Host? = nil) async -> [BNListAgentInventory] {
        await sent(host) { if case .listAgentInventory(let list) = $0 { list } else { nil } }
    }

    func actions(_ host: A1202Host? = nil) async -> [BNAgentInventoryAction] {
        await sent(host) { if case .agentInventoryAction(let action) = $0 { action } else { nil } }
    }

    func finishes() async -> [BNFinishAgentSignIn] {
        await sent { if case .finishAgentSignIn(let finish) = $0 { finish } else { nil } }
    }

    /// Opens the page at Home Mac, shows the section, and waits for Claude's inventory.
    func openAtHome() async throws {
        app.openAgentsSheet()
        loads.appeared()
        let loads = loads
        try await waitUntil("Claude's inventory shows", seconds: 30) { loads.inventory != nil && !loads.reading }
    }

    /// What the section shows of the inventory now.
    var shown: AgentLoadsShown? {
        loads.inventory.map { AgentLoadsShown.of($0, agentName: "Claude Code", folderName: "") }
    }

    func server(_ name: String) -> AgentLoadsShown.Server? {
        shown?.servers.flatMap(\.servers).first { $0.id == name }
    }

    /// Proves that nothing more came from or went to Home Mac, with no clock (A948c): one more command on the same
    /// link, and its answer. A reply that the host let go before it has been taken in by the app by then.
    func drain(_ hostID: String = "rec-home") async throws {
        let connection = try #require(app.work.connection(hostID))
        await Task.yield()
        var probe = BNCheckGitLogin()
        probe.gitLoginID = "a1202-probe"
        _ = try await connection.run(.checkGitLogin(probe))
        await Task.yield()
    }
}

@MainActor
private func withA1202(_ test: @MainActor (A1202Bench) async throws -> Void) async throws {
    let bench = try await A1202Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// Graphite made light by the owner on the Theme page (every theme of the app is dark): its six colors changed, as
/// A1203's pictures do.
private let a1202Light = ThemeCustom(colors: [
    .window: RGB(red: 0xf3, green: 0xf2, blue: 0xef), .sheet: RGB(red: 0xfb, green: 0xfa, blue: 0xf8), .raised: RGB(red: 0xe6, green: 0xe4, blue: 0xdf),
    .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c), .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
])

/// The two looks of every picture: its name in the file, the theme, and the owner's colors.
private let a1202Looks: [(name: String, theme: String, custom: ThemeCustom?)] = [("graphite", "graphite", nil), ("light", "graphite", a1202Light)]

/// A Settings window at Agents that never comes on the screen, on a style model with defaults of its own.
@MainActor
private final class A1202Window {
    let suite = "bastion.test.a1202.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController

    init(theme: String, app: AppModel?, custom: ThemeCustom? = nil) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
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
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    /// The section from its top down to the page's end, in a window just tall enough for it, kept in
    /// `/tmp/a1202-shots/` as `name`.
    @discardableResult
    func shot(_ name: String, feed: AgentsFeed) throws -> Data {
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        // Taller than the page, so that all of it is laid out.
        window.setContentSize(NSSize(width: SettingsMetrics.width, height: 9000))
        try layout()
        let anchor = try #require(feed.serversAnchor.view)
        let scroll = try #require(anchor.enclosingScrollView)
        let document = try #require(scroll.documentView)
        let frame = anchor.convert(anchor.bounds, to: document)
        let top = document.isFlipped ? frame.minY : document.bounds.height - frame.maxY
        let chrome = content.bounds.height - scroll.contentView.bounds.height
        let size = NSSize(width: SettingsMetrics.width, height: (chrome + document.bounds.height - top).rounded(.up))
        window.setContentSize(size)
        try layout()
        // The section's top at the window's: what is above it shows nowhere, not even cut.
        let most = max(0, document.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: document.isFlipped ? min(top, most) : most - min(top, most)))
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let png = try controller.picture(size: size)
        try FileManager.default.createDirectory(at: a1202Shots, withIntermediateDirectories: true)
        try png.write(to: a1202Shots.appendingPathComponent(name))
        return png
    }
}

/// What a browser does with the sign-in page: it follows the redirect to the app's catcher.
private func a1202FollowRedirect(of page: URL, code: String, state: String) {
    guard let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems,
        let redirect = items.first(where: { $0.name == "redirect_uri" })?.value,
        let url = URL(string: "\(redirect)?code=\(code)&state=\(state)")
    else { return }
    URLSession.shared.dataTask(with: url).resume()
}

// MARK: - Grouping and order

@MainActor @Test func a1202_serversAreGroupedBySourceInTheOrderOfTheContract() throws {
    let shown = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "")
    // Bastion's own list comes first in the page (its group is the page's list); then the agent's settings, each
    // plugin (the agent's own first, then the synced ones), the servers that several plugins ship, claude.ai.
    #expect(shown.servers.map(\.title) == [
        "Your Claude Code settings", "context7", "stripe", "design", "sales", "Shared by several plugins", "claude.ai connectors",
    ])
    #expect(shown.servers.map(\.note) == [
        "", "claude-plugins-official", "claude-plugins-official", AgentLoadsShown.syncedNote, AgentLoadsShown.syncedNote, AgentLoadsShown.syncedNote, "",
    ])
    let settings = try #require(shown.servers.first)
    #expect(settings.servers.map(\.name) == [
        "blend", "gitnexus", "node_repl", "notion", "notion-marc", "notion-personal", "pencil", "posthog",
    ])
    // Claude's prefixes go: a plugin's server shows its own name, a connector its name on claude.ai.
    #expect(shown.servers[1].servers.map(\.name) == ["context7"] && shown.servers[1].servers.map(\.id) == ["plugin:context7:context7"])
    #expect(shown.servers.last?.servers.map(\.name) == ["Claude Docs", "Gmail", "Google Calendar"])
    #expect(shown.serverCount == 19)
}

@MainActor @Test func a1202_eachStatusReadsAtAGlance() throws {
    let shown = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "")
    func server(_ id: String) -> AgentLoadsShown.Server? { shown.servers.flatMap(\.servers).first { $0.id == id } }
    #expect(server("notion")?.statusText == "Connected" && server("notion")?.dot == .ok)
    #expect(server("notion")?.notes == ["3 tools", "Also in Bastion"])
    #expect(server("notion-marc")?.statusText == "Needs sign-in" && server("notion-marc")?.dot == .warn)
    #expect(server("pencil")?.statusText == "Failed · ENOENT" && server("pencil")?.dot == .del)
    #expect(server("gitnexus")?.statusText == "Failed")
    #expect(server("blend")?.detail == "http · 127.0.0.1:53076" && server("pencil")?.detail == "stdio")
    #expect(server("claude.ai Gmail")?.detail == "claude.ai" && server("claude.ai Gmail")?.notes == ["8 tools"])
    // Off in Bastion, pending, Codex's own config.
    var inventory = a1202Inventory()
    inventory.servers[2].off = true
    inventory.servers[4].status = "pending"
    let changed = AgentLoadsShown.of(inventory, agentName: "Claude Code", folderName: "").servers.flatMap(\.servers)
    #expect(changed.first { $0.id == "pencil" }?.statusText == "Off" && changed.first { $0.id == "pencil" }?.isOff == true)
    #expect(changed.first { $0.id == "gitnexus" }?.statusText == "Pending")
    let codex = AgentLoadsShown.of(a1202CodexInventory(), agentName: "Codex", folderName: "")
    #expect(codex.servers.map(\.title) == ["Your Codex settings"] && codex.servers[0].servers.map(\.statusText) == ["Configured", "Configured"])
    #expect(codex.plugins.isEmpty && codex.hooks.isEmpty && codex.skills.map(\.title) == ["Your Codex settings"])
}

@MainActor @Test func a1202_aServerFromSixPluginsIsOneRow() throws {
    let shown = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "")
    let rows = shown.servers.flatMap(\.servers)
    #expect(rows.filter { $0.name == "gmail" }.count == 1, "one row, not one under each plugin")
    let gmail = try #require(rows.first { $0.name == "gmail" })
    #expect(gmail.notes == ["from 6 plugins"])
    #expect(gmail.pluginNames == ["sales", "marketing", "productivity", "customer-support", "product-management", "data"])
    let shared = try #require(shown.servers.first { $0.kind == .shared })
    #expect(shared.servers.map(\.name) == ["gmail", "google-calendar", "google-drive", "slack"])
    #expect(shown.servers.first { $0.kind == .plugin("sales@\(a1202Synced)") }?.servers.map(\.name) == ["hubspot"])
    // A name the agent gives twice is one row too, with the plugins of both.
    var inventory = a1202Inventory()
    inventory.servers.append(a1202Server("slack", "needs_auth", sources: ["plugin"], plugins: a1202Kw("productivity"), transport: "http", host: "mcp.slack.com"))
    let twice = AgentLoadsShown.of(inventory, agentName: "Claude Code", folderName: "").servers.flatMap(\.servers).filter { $0.name == "slack" }
    #expect(twice.count == 1 && twice.first?.plugins.count == 5)
}

@MainActor @Test func a1202_pluginsSkillsAndHooksAreGroupedBySource() throws {
    let shown = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "")
    // The agent's own plugins first, then the nine synced ones, each by name.
    #expect(shown.plugins.prefix(3).map(\.name) == ["caveman", "code-review", "codex"])
    #expect(shown.plugins.filter(\.synced).map(\.name) == [
        "brand-voice", "cowork-plugin-management", "customer-support", "data", "design", "marketing", "product-management", "productivity", "sales",
    ])
    #expect(shown.plugins.filter(\.synced).allSatisfy { $0.note == "Synced from your claude.ai organization" })
    let stripe = try #require(shown.plugins.first { $0.name == "stripe" })
    #expect(stripe.version == "0.11.17" && stripe.note == "claude-plugins-official")
    #expect(stripe.countsText == "12 skills · 5 hooks · 1 MCP server · 1 agent")
    #expect(shown.plugins.first { $0.name == "swift-lsp" }?.countsText == "")
    #expect(shown.syncedOn.count == 9)
    // Skills: the agent's settings, then each plugin in the plugins' order; each with its folder.
    #expect(shown.skills.first?.title == "Your Claude Code settings" && shown.skills.first?.items.count == 8)
    #expect(shown.skills.first?.items.first?.folder == "~/.claude/skills/agent-desktop")
    // The folder that holds them all is shown once for the source.
    #expect(shown.skills.first?.folder == "~/.claude/skills")
    #expect(shown.skills.first { $0.title == "stripe" }?.folder == "~/.claude/plugins/cache/claude-plugins-official/stripe/0.11.17/skills")
    // A marketplace that repeats the plugin's name is not said twice.
    #expect(shown.plugins.first { $0.name == "caveman" }?.note == "")
    #expect(shown.skills.map(\.title).prefix(4) == ["Your Claude Code settings", "caveman", "code-review", "codex"])
    #expect(shown.skills.last?.title == "sales" && shown.skills.last?.note == AgentLoadsShown.syncedNote)
    // Hooks: by source, each event once in its order.
    #expect(shown.hooks.map(\.title) == ["Your Claude Code settings", "caveman", "codex", "ponytail", "security-guidance", "stripe"])
    #expect(shown.hooks.last?.items.map(\.name) == ["SessionStart", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "UserPromptSubmit"])
}

@MainActor @Test func a1202_actionsShowOnlyWhereTheyMakeSense() throws {
    let shown = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "")
    func server(_ id: String) throws -> AgentLoadsShown.Server { try #require(shown.servers.flatMap(\.servers).first { $0.id == id }) }
    #expect(try server("notion-marc").canSignIn && !server("notion-marc").canReconnect)
    #expect(try server("pencil").canReconnect && !server("pencil").canSignIn)
    #expect(try !server("posthog").canSignIn && !server("posthog").canReconnect && server("posthog").canGive)
    // In Bastion already, or not copyable: no "Give to every agent". A connector signs in on claude.ai.
    #expect(try !server("notion").canGive && !server("claude.ai Gmail").canGive)
    #expect(try !server("claude.ai Google Calendar").canSignIn)
    // The bulk action of a group: its servers that need sign-in or failed.
    let settings = try #require(shown.servers.first)
    #expect(settings.broken == ["gitnexus", "node_repl", "notion-marc", "notion-personal", "pencil"])
    #expect(settings.turnOffBrokenTitle == "Turn off the 5 that need sign-in or failed")
    // One alone is turned off from its own row: the group says nothing more.
    #expect(shown.servers.first { $0.title == "design" }?.broken == ["plugin:design:figma"])
    #expect(shown.servers.first { $0.title == "design" }?.turnOffBrokenTitle == nil)
    #expect(shown.servers.first { $0.kind == .claudeAI }?.broken == ["claude.ai Google Calendar"])
    #expect(shown.servers.first { $0.kind == .shared }?.turnOffBrokenTitle == "Turn off the 4 that need sign-in or failed")
}

@MainActor @Test func a1202_aLongFolderLosesWholeFoldersInItsMiddleAndAConnectorSaysWhereItSignsIn() throws {
    // Longest first; a cut never falls inside a folder's name, and the home and Claude's folder stay.
    let stripe = AgentLoadsShown.ItemGroup.folderForms("~/.claude/plugins/cache/claude-plugins-official/stripe/0.11.17/skills")
    #expect(stripe.first == "~/.claude/plugins/cache/claude-plugins-official/stripe/0.11.17/skills" && stripe.last == "~/.claude/…/skills")
    #expect(stripe.contains("~/.claude/plugins/cache/…/stripe/0.11.17/skills") && !stripe.contains { $0.contains("…/…") })
    #expect(zip(stripe, stripe.dropFirst()).allSatisfy { $0.count >= $1.count }, "the longest first")
    #expect(stripe.dropFirst().allSatisfy { $0.hasPrefix("~/.claude/…/") || $0.hasPrefix("~/.claude/plugins/") } && stripe.allSatisfy { $0.hasSuffix("/skills") })
    // An organization's synced folder: its two UUIDs go first, the plugin's name stays.
    let synced = AgentLoadsShown.ItemGroup.folderForms("~/.claude/plugins/synced/\(a1202SyncedFolder)/data/skills")
    #expect(synced.first { $0.count <= 40 } == "~/.claude/plugins/synced/…/data/skills")
    #expect(AgentLoadsShown.ItemGroup.folderForms("~/.claude/skills") == ["~/.claude/skills"])
    #expect(AgentLoadsShown.ItemGroup.folderForms("<workspace>/.claude/skills/x") == ["<workspace>/.claude/skills/x", "<workspace>/.claude/…/x"])
    // A connector has no "Sign in" of its own: its status says where.
    let rows = AgentLoadsShown.of(a1202Inventory(), agentName: "Claude Code", folderName: "").servers.flatMap(\.servers)
    #expect(rows.first { $0.id == "claude.ai Google Calendar" }?.statusText == "Needs sign-in on claude.ai")
    #expect(rows.first { $0.id == "notion-marc" }?.statusText == "Needs sign-in")
}

// MARK: - The keys of the pickers

@MainActor @Test func a1202_thePickersReadWithTheirKeysAndAnActionGoesWithTheKeysItWasShownFor() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        let first = try #require(await bench.lists().first)
        // Claude, its first account (a, of Personal first), the home folder; not a refresh.
        #expect(first.agent == "claude" && first.account == "a" && first.organizationID == "o1" && first.workspaceID == "" && !first.refresh)
        #expect(loads.choices?.accounts(of: "claude") == ["a", "b"])
        #expect(loads.choices?.workspaces(with: "a", of: "claude").map(\.name) == ["fitfight-main", "personal-main"])

        // A workspace of Fitfight: its organization goes with it.
        loads.chooseWorkspace("w-o2")
        try await waitUntil("the read of fitfight-main", seconds: 30) { await bench.lists().count == 2 && loads.inventory != nil }
        let second = try #require(await bench.lists().last)
        #expect(second.workspaceID == "w-o2" && second.organizationID == "o2" && second.account == "a")
        // Account b is Personal's only: the folder of Fitfight goes, back to all projects of Personal.
        let shownBefore = try #require(loads.keys)
        loads.chooseAccount("b")
        #expect(loads.keys?.inventory == AgentInventoryKeys(agent: "claude", account: "b", organizationID: "o1", workspaceID: ""))
        #expect(loads.choices?.workspaces(with: "b", of: "claude").map(\.name) == ["personal-main"])
        try await waitUntil("the read of account b", seconds: 30) { loads.inventory?.account == "b" }

        // An action of a row drawn for the keys before is refused: nothing is sent.
        loads.perform(.serverOff("pencil"), shown: shownBefore)
        loads.beginSignIn(server: "notion-marc", urlHost: "mcp.notion.com", shown: shownBefore)
        try await bench.drain()
        #expect(await bench.actions().isEmpty && loads.signIn == nil && loads.busy.isEmpty)

        // An action of the keys shown goes with them, and its answer is the row's new state.
        let keys = try #require(loads.keys)
        loads.perform(.serverOff("pencil"), shown: keys)
        #expect(loads.busy["server:pencil"] == "Turning off…")
        try await waitUntil("pencil is off", seconds: 30) { bench.server("pencil")?.isOff == true && loads.busy.isEmpty }
        let off = try #require(await bench.actions().first)
        #expect(off.agent == "claude" && off.account == "b" && off.organizationID == "o1" && off.workspaceID == "" && off.serverOff == "pencil")
        // Turned on again; then a plugin.
        loads.perform(.serverOn("pencil"), shown: keys)
        try await waitUntil("pencil is on", seconds: 30) { bench.server("pencil")?.isOff == false && loads.busy.isEmpty }
        loads.perform(.pluginOff("caveman@caveman"), shown: keys)
        try await waitUntil("caveman is off", seconds: 30) { loads.inventory?.plugins.first { $0.id == "caveman@caveman" }?.enabled == false }
        #expect(await bench.actions().map(\.action) == [.serverOff("pencil"), .serverOn("pencil"), .pluginOff("caveman@caveman")])

        // Codex: its own entry and account; "Refresh" reads again with `refresh`.
        loads.chooseAgent("codex")
        try await waitUntil("Codex's inventory", seconds: 30) { loads.inventory?.agent == "codex" }
        loads.refresh()
        try await waitUntil("the refresh", seconds: 30) { await bench.lists().last?.refresh == true && !loads.reading }
        let codex = try #require(await bench.lists().last)
        #expect(codex.agent == "codex" && codex.account == "a" && codex.organizationID == "o1")
    }
}

@MainActor @Test func a1202_aStaleReplyIsDroppedForOtherKeysAndForAnotherMachine() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        await bench.home.hold { if case .listAgentInventory? = $0.body { true } else { false } }
        bench.app.openAgentsSheet()
        loads.appeared()
        try await waitUntil("the first read is held", seconds: 30) { await bench.home.heldCount == 1 }
        #expect(loads.reading)
        // The account changes while the read of account a is on its way.
        loads.chooseAccount("b")
        try await waitUntil("the read of b is held", seconds: 30) { await bench.home.heldCount == 2 }
        await bench.home.release(1)
        try await bench.drain()
        #expect(loads.inventory == nil && loads.reading, "the reply for account a is dropped")
        await bench.home.release()
        try await waitUntil("account b shows", seconds: 30) { loads.inventory != nil }
        #expect(loads.inventory?.account == "b" && !loads.reading)

        // Another machine while a read and an action of Home Mac are on their way: neither lands on This Mac.
        await bench.home.hold {
            switch $0.body {
            case .listAgentInventory?, .agentInventoryAction?: true
            default: false
            }
        }
        loads.refresh()
        let keys = try #require(loads.keys)
        loads.perform(.serverOff("pencil"), shown: keys)
        try await waitUntil("both are held", seconds: 30) { await bench.home.heldCount >= 2 }
        bench.feed.chooseHost("rec-local")
        try await waitUntil("This Mac's inventory", seconds: 30) { loads.keys?.hostID == "rec-local" && loads.inventory != nil }
        #expect(loads.inventory?.agentVersion == "2.1.330" && loads.busy.isEmpty)
        await bench.home.release()
        try await bench.drain()
        try await bench.drain("rec-local")
        #expect(loads.inventory?.agentVersion == "2.1.330", "Home Mac's late replies are dropped")
        #expect(loads.keys?.hostID == "rec-local" && bench.server("pencil")?.isOff == false && loads.busy.isEmpty && loads.rowErrors.isEmpty)
    }
}

// MARK: - Bulk actions and give

@MainActor @Test func a1202_bulkActionsTurnOffThoseThatNeedSignInOrFailedAndEverySyncedPlugin() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        let keys = try #require(loads.keys)
        let settings = try #require(bench.shown?.servers.first)
        loads.perform(settings.broken.map { .serverOff($0) }, shown: keys)
        #expect(settings.broken.allSatisfy { loads.busy["server:\($0)"] == "Turning off…" })
        try await waitUntil("the five are off", seconds: 30) { loads.busy.isEmpty && settings.broken.allSatisfy { bench.server($0)?.isOff == true } }
        #expect(await bench.actions().map(\.serverOff) == ["gitnexus", "node_repl", "notion-marc", "notion-personal", "pencil"])
        #expect(await bench.actions().allSatisfy { $0.agent == "claude" && $0.account == "a" && $0.organizationID == "o1" })
        #expect(bench.shown?.servers.first?.turnOffBrokenTitle == nil, "nothing left to turn off there")
        #expect(bench.server("posthog")?.isOff == false, "a server that works stays on")

        let synced = try #require(bench.shown?.syncedOn)
        loads.perform(synced.map { .pluginOff($0) }, shown: keys)
        try await waitUntil("every synced plugin is off", seconds: 30) { loads.busy.isEmpty && bench.shown?.syncedOn.isEmpty == true }
        #expect(await bench.actions().compactMap { if case .pluginOff(let id)? = $0.action { id } else { nil } } == synced)
        #expect(bench.shown?.plugins.filter { !$0.synced }.allSatisfy(\.enabled) == true, "the agent's own plugins stay on")
    }
}

@MainActor @Test func a1202_giveToEveryAgentSendsTheServerAndItsRowSaysAlsoInBastion() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        #expect(bench.server("posthog")?.canGive == true)
        loads.perform(.giveToEveryAgent("posthog"), shown: try #require(loads.keys))
        try await waitUntil("posthog is in Bastion", seconds: 30) { bench.server("posthog")?.inBastion == true && loads.busy.isEmpty }
        #expect(await bench.actions().map(\.giveToEveryAgent) == ["posthog"])
        #expect(bench.server("posthog")?.notes == ["1 tool", "Also in Bastion"] && bench.server("posthog")?.canGive == false)
    }
}

@MainActor @Test func a1202_aRefusedActionShowsWhyOnItsRow() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        // The host refuses (9.3: a name already in Bastion's list): the row says why, and nothing else changes.
        loads.perform(.giveToEveryAgent("notion"), shown: try #require(loads.keys))
        try await waitUntil("the row's error", seconds: 30) { loads.rowErrors["server:notion"] != nil }
        #expect(loads.rowErrors["server:notion"] == "A server named notion is in Bastion's list already." && loads.busy.isEmpty)
        #expect(bench.server("notion")?.state == .connected)
        // The next action of the row clears it.
        loads.perform(.serverOff("notion"), shown: try #require(loads.keys))
        #expect(loads.rowErrors["server:notion"] == nil)
    }
}

// MARK: - Sign in

@MainActor @Test func a1202_signInOpensThePageAndTheCatcherFinishesIt() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        let keys = try #require(loads.keys)
        loads.beginSignIn(server: "plugin:context7:context7", urlHost: "mcp.context7.com", shown: keys)
        #expect(loads.signIn?.server == "plugin:context7:context7")
        try await waitUntil("the page opens", seconds: 30) { bench.opened.values.count == 1 }
        let begin = try #require(await bench.actions().first)
        #expect(begin.signIn == "plugin:context7:context7" && begin.redirectPort != 0 && begin.account == "a" && begin.organizationID == "o1")
        let page = try #require(bench.opened.values.first)
        #expect(page.host == "mcp.context7.com" && page.absoluteString.contains("127.0.0.1%3A\(begin.redirectPort)"))
        #expect(loads.signIn?.paste == false)

        // The browser comes back to the catcher: the app finishes the flow with the address it was sent to.
        a1202FollowRedirect(of: page, code: "code-7Yp", state: "st-1")
        try await waitUntil("the sign-in ends", seconds: 60) { loads.signIn == nil && bench.server("plugin:context7:context7")?.state == .connected }
        let finish = try #require(await bench.finishes().first)
        #expect(finish.flowID == "flow-1" && finish.callbackURL == "http://127.0.0.1:\(begin.redirectPort)/callback?code=code-7Yp&state=st-1")
        #expect(loads.rowErrors.isEmpty)
    }
}

@MainActor @Test func a1202_signInAsksForTheAddressWhenTheFlowSaysSoOrTheCatcherCannotListen() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        try await bench.openAtHome()
        let keys = try #require(loads.keys)
        // The flow says so: the page opens, then the section asks for the address of the page that did not load.
        bench.script.change { $0.paste = true }
        loads.beginSignIn(server: "plugin:stripe:stripe", urlHost: "mcp.stripe.com", shown: keys)
        try await waitUntil("the field shows", seconds: 30) { loads.signIn?.paste == true && bench.opened.values.count == 1 }
        // Something that is not an address is refused here, with nothing sent.
        loads.typePasted("the page did not load")
        loads.finishPasted()
        #expect(loads.rowErrors["server:plugin:stripe:stripe"] == AgentLoadsState.pasteHint && loads.signIn?.paste == true)
        let address = "http://localhost:54210/callback?code=pasted-Qm3&state=st-1"
        loads.typePasted(address)
        loads.finishPasted()
        #expect(loads.pasted.isEmpty, "the code leaves the field at once")
        try await waitUntil("the sign-in ends", seconds: 30) { loads.signIn == nil && bench.server("plugin:stripe:stripe")?.state == .connected }
        #expect(await bench.finishes().map(\.callbackURL) == [address])

        // The catcher cannot listen: port 0, and the address is asked for though the flow did not say so.
        bench.script.change { $0.paste = false }
        loads.startCatcher = { throw OAuthCatcherError.listen("no port") }
        loads.beginSignIn(server: "notion-marc", urlHost: "mcp.notion.com", shown: keys)
        try await waitUntil("the field shows again", seconds: 30) { loads.signIn?.paste == true && loads.signIn?.server == "notion-marc" }
        #expect(await bench.actions().last?.redirectPort == 0 && bench.opened.values.count == 2)
        loads.cancelSignIn()
        #expect(loads.signIn == nil)
    }
}

@MainActor @Test func a1202_nothingPastedSurvivesAPickerChangeOrTheWindowsClose() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        bench.script.change { $0.paste = true }
        try await bench.openAtHome()
        let secret = "http://localhost:54210/callback?code=a1202-never-sent&state=st-1"
        @MainActor func ask() async throws {
            loads.beginSignIn(server: "notion-marc", urlHost: "mcp.notion.com", shown: try #require(loads.keys))
            try await waitUntil("the field shows", seconds: 30) { loads.signIn?.paste == true }
            loads.typePasted(secret)
            #expect(loads.pasted == secret)
        }
        // A change of the pickers.
        try await ask()
        loads.chooseWorkspace("w-o1")
        #expect(loads.pasted.isEmpty && loads.signIn == nil)
        try await waitUntil("the new folder is read", seconds: 30) { loads.inventory != nil }
        // The Settings window closes.
        try await ask()
        let window = try A1202Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        try window.layout()
        #expect(loads.pasted == secret, "drawn, the window keeps it until it closes")
        try #require(window.controller.window).close()
        #expect(loads.pasted.isEmpty && loads.signIn == nil)
        // Another machine.
        try await ask()
        bench.feed.chooseHost("rec-local")
        #expect(loads.pasted.isEmpty && loads.signIn == nil)
        try await bench.drain()
        #expect(await bench.finishes().isEmpty, "nothing pasted was sent")
        #expect(!String(describing: loads.signIn as Any).contains("a1202-never-sent"))
    }
}

@MainActor @Test func a1202_theCallbackAddressAndTheServersAddressAreWrittenRight() throws {
    let redirect = OAuthRedirect(code: "a b&c", state: "st/1", error: "")
    #expect(AgentLoadsState.callbackURL(port: 51234, redirect) == "http://127.0.0.1:51234/callback?code=a%20b%26c&state=st%2F1")
    let refused = OAuthRedirect(code: "", state: "s", error: "access_denied")
    #expect(AgentLoadsState.callbackURL(port: 1, refused) == "http://127.0.0.1:1/callback?code=&state=s&error=access_denied")
    // A page on a loopback host opens only for a server on one.
    #expect(AgentLoadsState.serverURL("127.0.0.1:53076").absoluteString == "http://127.0.0.1:53076/")
    #expect(AgentLoadsState.serverURL("[::1]:8080").scheme == "http" && AgentLoadsState.serverURL("localhost").scheme == "http")
    #expect(AgentLoadsState.serverURL("mcp.notion.com").absoluteString == "https://mcp.notion.com/")
    let local = try #require(URL(string: "http://127.0.0.1:9/authorize"))
    #expect(!OAuthCatcher.mayOpen(local, serverURL: AgentLoadsState.serverURL("mcp.notion.com")))
    #expect(OAuthCatcher.mayOpen(local, serverURL: AgentLoadsState.serverURL("127.0.0.1:53076")))
}

// MARK: - The page

@MainActor @Test func a1202_theSearchFindsTheSectionAndNoTokenShows() async throws {
    try await withA1202 { bench in
        try await bench.openAtHome()
        let window = try A1202Window(theme: "graphite", app: bench.app)
        defer { window.finish() }
        let rows = window.controller.model.pageRows.map(\.row)
        #expect(rows.contains { $0.id == AgentsPageRows.loads && $0.label == "What each agent loads" })
        var said = [String(describing: bench.shown as Any), String(describing: bench.loads.keys as Any)]
        said += rows.map { "\($0.label) \($0.description ?? "") \($0.keywords)" }
        #expect(!said.contains { $0.contains(a1202Token) })
    }
}

@MainActor @Test func a1202_picturesOfTheSection() async throws {
    try await withA1202 { bench in
        let loads = bench.loads
        /// The section, from its top to the page's end, in each look.
        @MainActor func shots(_ name: String) throws {
            for look in a1202Looks {
                let window = try A1202Window(theme: look.theme, app: bench.app, custom: look.custom)
                defer { window.finish() }
                try window.shot("a1202-\(name)-\(look.name).png", feed: bench.feed)
            }
        }
        // While Claude is read. A window shows the page, so the section reads.
        await bench.home.hold { if case .listAgentInventory? = $0.body { true } else { false } }
        bench.app.openAgentsSheet()
        let page = try A1202Window(theme: "graphite", app: bench.app)
        defer { page.finish() }
        try page.layout()
        try await waitUntil("the read is held", seconds: 30) { await bench.home.heldCount == 1 }
        try shots("reading")
        await bench.home.release()
        try await waitUntil("Claude's inventory shows", seconds: 30) { loads.inventory != nil }

        // The servers by source, the plugins (stripe's parts open), the skills and the hooks.
        loads.toggleParts("stripe@claude-plugins-official")
        try shots("loaded")
        loads.toggleParts("stripe@claude-plugins-official")

        // A sign-in in progress: the browser has the page, the catcher waits for its redirect.
        let keys = try #require(loads.keys)
        loads.beginSignIn(server: "notion-marc", urlHost: "mcp.notion.com", shown: keys)
        try await waitUntil("the page opens", seconds: 30) { bench.opened.values.count == 1 && loads.signIn?.flowID.isEmpty == false }
        try shots("sign-in")
        loads.cancelSignIn()

        // A sign-in whose redirect nothing on the Mac takes: the field for the address, filled in.
        bench.script.change { $0.paste = true }
        loads.beginSignIn(server: "plugin:stripe:stripe", urlHost: "mcp.stripe.com", shown: keys)
        try await waitUntil("the field shows", seconds: 30) { loads.signIn?.paste == true }
        loads.typePasted("http://localhost:54210/callback?code=ac_8Hq2vNfT41xLmZ0p&state=st-1")
        try shots("paste")
        loads.cancelSignIn()

        // Codex: servers of its own config, its skills; no plugins and no hooks.
        loads.chooseAgent("codex")
        try await waitUntil("Codex's inventory", seconds: 30) { loads.inventory?.agent == "codex" }
        let codex = try A1202Window(theme: "graphite", app: bench.app)
        defer { codex.finish() }
        try codex.shot("a1202-codex-graphite.png", feed: bench.feed)
    }
}
