import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A967: the Dashboard's Tools page. An `AppModel` on the dock
// (`dockHost()`), joined to "Home Mac", a host in memory that the test
// scripts: two organizations, their chats of two agents, a registry of three
// agents, four MCP servers whose address, command and variables hide a
// secret, and a tool list for each chat. The page reads one list for each
// organization and agent, and nothing else; its window is never on the
// screen, and its links open what a recorded opener keeps.

private let a967Shots = URL(fileURLWithPath: "/tmp/a967-shots")
private let a967Token = "a967-token-Qx81"
/// Hidden in a server's address, its command, its path and its variables: it must show nowhere.
private let a967Secret = "a967-secret-Zr42"

private struct A967Down: Error, CustomStringConvertible {
    var description: String { "the host does not answer" }
}

private func a967Entry(
    _ key: String, _ name: String, _ origin: PWToolOrigin, _ state: PWToolState = .on, server: String = "", scope: PWToolScope = .default
) -> PWToolEntry {
    var entry = PWToolEntry()
    entry.key = key
    entry.name = name
    entry.origin = origin
    entry.state = state
    entry.server = server
    entry.scope = scope
    return entry
}

private func a967List(_ chatID: String, _ entries: [PWToolEntry]) -> PWChatTools {
    var tools = PWChatTools()
    tools.chatID = chatID
    tools.builtinKnown = true
    tools.tools = entries
    return tools
}

/// The list of each chat, as `list_chat_tools` answers it.
private let a967Lists: [String: PWChatTools] = [
    // Acme's newest chat of Claude Code.
    "c-new": a967List(
        "c-new",
        [
            a967Entry("builtin:claude:Bash", "Bash", .builtIn),
            a967Entry("builtin:claude:Read", "Read", .builtIn),
            a967Entry("builtin:claude:WebSearch", "WebSearch", .builtIn, .off, scope: .workspace),
            a967Entry("builtin:claude:mcp__github__create_issue", "mcp__github__create_issue", .agentMcp, server: "github"),
            a967Entry("hub:workspace_info", "mcp__pitwall__workspace_info", .engine),
            a967Entry("server:notion", "notion", .outside, server: "notion"),
            a967Entry("hub:notion__search", "mcp__pitwall__notion__search", .outside, .always, server: "notion", scope: .organization),
            a967Entry("hub:notion__create_page", "mcp__pitwall__notion__create_page", .outside, server: "notion"),
            a967Entry("server:archive", "archive", .outside, .off, server: "archive", scope: .organization),
        ]),
    // Acme's older chat of Claude Code: never read, a newer one says the same.
    "c-old": a967List("c-old", [a967Entry("builtin:claude:Edit", "Edit", .builtIn)]),
    // Acme's chat of Codex.
    "c-codex": a967List(
        "c-codex",
        [
            a967Entry("builtin:codex:shell", "shell", .builtIn),
            a967Entry("builtin:codex:apply_patch", "apply_patch", .builtIn),
            a967Entry("server:notion", "notion", .outside, server: "notion"),
        ]),
    // Personal's chat of Claude Code.
    "c-home": a967List(
        "c-home",
        [
            a967Entry("builtin:claude:Bash", "Bash", .builtIn),
            a967Entry("server:notion", "notion", .outside, .off, server: "notion", scope: .organization),
            a967Entry("server:files", "files", .outside, server: "files"),
            a967Entry("server:linear", "linear", .outside, server: "linear"),
        ]),
]

private func a967Servers() -> [PWMcpServer] {
    var notion = PWMcpServer()
    notion.serverID = "s-notion"
    notion.name = "notion"
    notion.transport = .http
    notion.url = "https://mcp.notion.com/mcp?key=\(a967Secret)"
    notion.auth = .oauth
    notion.state = .ready
    notion.toolCount = 4
    var archive = PWMcpServer()
    archive.serverID = "s-archive"
    archive.name = "archive"
    archive.transport = .stdio
    archive.command = ["/Users/marc/bin/npx", "-y", "@acme/archive-mcp", "--token=\(a967Secret)"]
    archive.envNames = ["ARCHIVE_TOKEN"]
    archive.secretsSet = ["ARCHIVE_TOKEN"]
    archive.state = .off
    var files = PWMcpServer()
    files.serverID = "s-files"
    files.name = "files"
    files.transport = .stdio
    files.command = ["node", "/Users/marc/\(a967Secret)/server.js"]
    files.state = .failed
    files.error = "The server stopped as it started."
    var linear = PWMcpServer()
    linear.serverID = "s-linear"
    linear.name = "linear"
    linear.transport = .http
    linear.url = "https://marc:\(a967Secret)@mcp.linear.app/sse"
    linear.auth = .header
    linear.headerName = "Authorization"
    linear.state = .needsLogin
    return [archive, files, linear, notion]
}

/// "Home Mac" in memory: a welcome of protocol 2, its snapshot, the list of a chat for `list_chat_tools`, `done` for
/// any other command. It keeps every command it gets, by its kind.
private actor A967Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private(set) var commands: [String] = []
    private let snapshot: PWHostSnapshot

    init() {
        var acme = PWOrganization()
        acme.organizationID = "o-acme"
        acme.name = "Acme"
        var personal = PWOrganization()
        personal.organizationID = "o-home"
        personal.name = "Personal"
        func project(_ id: String, _ name: String, _ organization: String) -> PWProject {
            var project = PWProject()
            project.projectID = id
            project.name = name
            project.kind = .git
            project.organizationID = organization
            return project
        }
        func workspace(_ id: String, _ name: String, _ project: String) -> PWWorkspace {
            var workspace = PWWorkspace()
            workspace.workspaceID = id
            workspace.projectID = project
            workspace.name = name
            workspace.branch = "marc/\(id)"
            workspace.state = .ready
            return workspace
        }
        func chat(_ id: String, _ workspace: String, _ agent: String, _ activeMs: UInt64) -> PWChat {
            var chat = PWChat()
            chat.chatID = id
            chat.workspaceID = workspace
            chat.agent = agent
            chat.title = id
            chat.state = .idle
            chat.activeMs = activeMs
            return chat
        }
        func agent(_ id: String, _ name: String, _ kind: PWAgentKind) -> PWAgent {
            var agent = PWAgent()
            agent.agentID = id
            agent.name = name
            agent.kind = kind
            agent.builtIn = true
            return agent
        }
        var snapshot = PWHostSnapshot()
        snapshot.organizations = [acme, personal]
        snapshot.projects = [project("p-acme", "fitfight", "o-acme"), project("p-home", "notes", "o-home")]
        snapshot.workspaces = [workspace("w1", "Alpha", "p-acme"), workspace("w2", "Beta", "p-acme"), workspace("w3", "Diary", "p-home")]
        snapshot.chats = [
            chat("c-old", "w1", "claude", 100), chat("c-codex", "w1", "codex", 200), chat("c-new", "w2", "claude", 300),
            chat("c-home", "w3", "claude", 50),
        ]
        snapshot.agents = [agent("claude", "Claude Code", .claude), agent("codex", "Codex", .codex), agent("gemini", "Gemini CLI", .acp)]
        snapshot.mcpServers = a967Servers()
        self.snapshot = snapshot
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

    func forget() { commands = [] }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-home"
            reply.welcome.build = "a967"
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
            reply.commandResult.commandID = command.commandID
            if case .listChatTools(let list)? = command.body {
                commands.append("list_chat_tools \(list.chatID)")
                reply.commandResult.result = .chatTools(a967Lists[list.chatID] ?? a967List(list.chatID, []))
            } else {
                commands.append(command.body.map { "\($0)".components(separatedBy: "(").first ?? "" } ?? "")
                reply.commandResult.result = .done(PWDone())
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A967Dialer: TransportDialer {
    let host: A967Host
    func dial() async throws -> any Transport { A967Transport(host: host, link: await host.accept()) }
}

private struct A967Transport: Transport {
    let host: A967Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A967Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a967Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A967QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A967Kept<Value> {
    var values: [Value] = []
}

/// The app joined to Home Mac, its Dashboard open on Tools with the app's source, and the opener of Settings pages
/// recorded.
@MainActor
private final class A967Bench {
    let app: AppModel
    let dock: DockAppHost
    let home = A967Host()
    let source: DashboardToolsSource
    let dashboard: DashboardController
    let opened = A967Kept<SettingsPageID>()
    private let suite = "pitwall.test.a967.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a967-\(UUID().uuidString.prefix(8))")

    init() async throws {
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A967Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A967QuietPoster() })
        app.appIsActive = { false }
        let home = home
        app.makeConnection = { record in
            Connection(
                dialer: A967Dialer(host: home), credentials: Credentials(deviceID: record.deviceID, token: a967Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2]))
        }
        try await app.addHost(
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def",
                endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac"))
        let opened = opened
        app.work.openSettings = { opened.values.append($0) }
        dashboard = try #require(dock.controller.dashboard)
        source = .app(app)
        DashboardToolsSource.register(source, for: dashboard.model)
        let app = app
        try await waitUntil("Home Mac's snapshot is in", seconds: 30) {
            app.work.hosts().first { $0.chip.id == "rec-home" }?.work.chats.count == 4
        }
        // The page in front, in its tab: a visit reads the lists.
        dock.controller.openDashboard(page: .tools, alone: true)
        let source = source
        let dashboard = dashboard
        try await waitUntil("the page read Home Mac's lists", seconds: 30) {
            dashboard.view.layoutSubtreeIfNeeded()
            return source.lists["rec-home"]?.count == 3
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    var host: WorkHost? { source.hosts().first { $0.chip.id == "rec-home" } }
    var lists: [DashboardToolsList] { source.lists["rec-home"] ?? [] }

    var agents: [DashboardToolsAgent] {
        guard let host else { return [] }
        return DashboardToolsAgent.make(host, statuses: source.statuses("rec-home"), lists: lists, calls: source.calls())
    }

    var servers: [DashboardToolsServer] { DashboardToolsServer.make(servers: source.servers("rec-home"), lists: lists) }

    func settle() {
        dashboard.view.layoutSubtreeIfNeeded()
    }

    /// The tab as a PNG in `/tmp/a967-shots/test-<name>.png`.
    @discardableResult
    func shot(_ name: String) async throws -> Data {
        var png: Data?
        let view = dashboard.view
        let look = dashboard.model.look
        try await waitUntil("\(name) is drawn", seconds: 30) {
            view.layoutSubtreeIfNeeded()
            png = try? Snapshotter.png(of: view, size: view.bounds.size)
            return png.map { inkShare(of: $0, background: look.tokens.work.color()) > 0.02 } ?? false
        }
        let shot = try #require(png)
        try FileManager.default.createDirectory(at: a967Shots, withIntermediateDirectories: true)
        try shot.write(to: a967Shots.appendingPathComponent("test-\(name).png"))
        return shot
    }
}

@MainActor
private func withA967(_ test: @MainActor (A967Bench) async throws -> Void) async throws {
    let bench = try await A967Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

// MARK: - The tools of each agent

@MainActor @Test func a967_eachAgentsToolsFromOneChatOfEachOrganizationAndNothingElseSent() async throws {
    try await withA967 { bench in
        #expect(DashboardPage.tools.isBuilt)
        // One list for each organization and agent: the newest chat of each, never the older one; and no other
        // command of tools (the page changes no state).
        let sent = await bench.home.commands
        #expect(sent.filter { $0.hasPrefix("list_chat_tools") }.sorted() == ["list_chat_tools c-codex", "list_chat_tools c-home", "list_chat_tools c-new"])
        #expect(!sent.contains { $0.lowercased().contains("tool") && !$0.hasPrefix("list_chat_tools") }, "\(sent)")
        #expect(bench.lists.map { "\($0.organizationID) \($0.agentID)" } == ["o-acme claude", "o-acme codex", "o-home claude"])

        // The registry's order; each agent with the built-in tools its chats' lists name, off ones kept and marked.
        let agents = bench.agents
        #expect(agents.map(\.name) == ["Claude Code", "Codex", "Gemini CLI"])
        let claude = try #require(agents.first)
        #expect(claude.builtins?.map(\.name) == ["Bash", "Read", "WebSearch"])
        #expect(claude.builtins?.first { $0.name == "WebSearch" }?.state == .off)
        #expect(claude.ownServers == ["github"], "its own MCP server, from its own config")
        #expect(agents[1].builtins?.map(\.name) == ["shell", "apply_patch"])
        // Gemini CLI has no chat: what it may use is not known, and not made up.
        #expect(agents[2].builtins == nil && agents[2].ownServers.isEmpty && agents[2].calls == 0)
        // No `check_agent` answer yet: no version is shown.
        #expect(agents.allSatisfy { $0.status == nil })
        #expect(DashboardToolsWords.status(nil).word == "Not checked yet")
        var found = PWAgentStatus()
        found.found = true
        found.version = "2.1.322"
        found.login = .loggedOut
        #expect(DashboardToolsWords.status(found).word == "Installed, 2.1.322, not logged in")
        found.found = false
        #expect(DashboardToolsWords.status(found).word == "Not installed")
        try await bench.shot("agents")
    }
}

// MARK: - The servers, origin only

@MainActor @Test func a967_theServersOfEachOrganizationByNameThenByOriginOnceTheAppHoldsThem() async throws {
    try await withA967 { bench in
        // Before the app holds Home Mac's servers: only the names the lists give; no state, no count, no origin.
        let named = bench.servers
        #expect(named.map(\.name) == ["archive", "files", "linear", "notion"])
        #expect(named.allSatisfy { $0.origin == nil && $0.state == nil && $0.tools == nil && $0.error.isEmpty })
        #expect(DashboardToolsWords.state(nil).word == "Not known here")

        // Each organization as its list says: Acme has notion on with one tool that runs without asking, and
        // archive off; Personal has notion off, files and linear on; a server a list does not name is said so.
        let lists = bench.lists
        #expect(DashboardToolsServer.cell("notion", organizationID: "o-acme", lists: lists) == .on(always: 1))
        #expect(DashboardToolsServer.cell("archive", organizationID: "o-acme", lists: lists) == .off)
        #expect(DashboardToolsServer.cell("notion", organizationID: "o-home", lists: lists) == .off)
        #expect(DashboardToolsServer.cell("files", organizationID: "o-home", lists: lists) == .on(always: 0))
        #expect(DashboardToolsServer.cell("files", organizationID: "o-acme", lists: lists) == .notListed)

        // The chat in front on Home Mac, its Tools drawer read: the app holds the servers of its host.
        bench.app.work.show(workspaceID: "w2", onHost: "rec-home")
        bench.app.chat.show("c-new", inWorkspace: "w2")
        bench.app.review.toolsOpened()
        try await waitUntil("the app holds Home Mac's servers", seconds: 30) { bench.source.servers("rec-home") != nil }
        let held = bench.servers
        #expect(held.map(\.name) == ["archive", "files", "linear", "notion"])
        // Where each runs, never more: an address's host, a command's program and its package.
        #expect(held.map(\.origin) == ["Local command, npx @acme/archive-mcp", "Local command, node", "Remote address, mcp.linear.app", "Remote address, mcp.notion.com"])
        #expect(held.map(\.state) == [.off, .failed, .needsLogin, .ready])
        // A count only for a server that answered; the host's words of a failure.
        #expect(held.map(\.tools) == [nil, nil, nil, 4])
        #expect(held[1].error == "The server stopped as it started.")
        // A server of another host is not this host's.
        #expect(bench.source.servers("rec-work") == nil)

        bench.source.part = .servers
        try await bench.shot("servers")
    }
}

@MainActor @Test func a967_noSecretOfAServerAndNoTokenShowAnywhere() async throws {
    try await withA967 { bench in
        bench.app.work.show(workspaceID: "w2", onHost: "rec-home")
        bench.app.chat.show("c-new", inWorkspace: "w2")
        bench.app.review.toolsOpened()
        try await waitUntil("the app holds Home Mac's servers", seconds: 30) { bench.source.servers("rec-home") != nil }
        bench.source.part = .servers
        bench.settle()
        var said = bench.servers.map { "\($0)" } + bench.agents.map { "\($0)" }
        said += bench.servers.map { DashboardToolsWords.state($0.state).word }
        said += [DashboardToolsWords.noSecret, DashboardToolsWords.leftOut, bench.app.lastNotice ?? "", Test.current?.name ?? ""]
        @MainActor func labels(_ view: NSView) -> [String] {
            [view.accessibilityLabel() ?? "", view.toolTip ?? "", (view as? NSButton)?.title ?? ""] + view.subviews.flatMap(labels)
        }
        said += labels(bench.dashboard.view)
        #expect(said.contains { $0.contains("mcp.notion.com") })
        #expect(!said.contains { $0.contains(a967Secret) || $0.contains(a967Token) || $0.contains("ARCHIVE_TOKEN") || $0.contains("Authorization") })
        // An address with a user and a password, a query, a path: its host alone. A command's path: its program.
        var server = PWMcpServer()
        server.transport = .http
        server.url = "https://u:\(a967Secret)@example.com:8443/a/\(a967Secret)?k=\(a967Secret)#\(a967Secret)"
        #expect(DashboardToolsServer.origin(server) == "Remote address, example.com")
        server.url = "not an address \(a967Secret)"
        #expect(DashboardToolsServer.origin(server) == nil)
        server.transport = .stdio
        server.command = ["/opt/\(a967Secret)/uvx", "--from", "./\(a967Secret)", "KEY=\(a967Secret)", "~/\(a967Secret)", "mcp-server-git"]
        #expect(DashboardToolsServer.origin(server) == "Local command, uvx mcp-server-git")
    }
}

// MARK: - The links

@MainActor @Test func a967_eachLinkOpensItsSettingsPageOrItsHostsServers() async throws {
    try await withA967 { bench in
        // Agents: the page of agents.
        bench.settle()
        #expect(press(bench.dashboard.view, DashboardToolsWords.settings(.agents)))
        #expect(bench.opened.values == [.agents])
        // What is always allowed: the page of approvals.
        #expect(press(bench.dashboard.view, DashboardToolsWords.settings(.approvals)))
        #expect(bench.opened.values == [.agents, .approvals])
        // The servers part: Home Mac's servers sheet, as its chip menu's "MCP servers…" opens it; no Settings page.
        bench.source.part = .servers
        let view = bench.dashboard.view
        try await waitUntil("the servers part shows its link", seconds: 30) {
            view.layoutSubtreeIfNeeded()
            return find(view, DashboardToolsWords.servers("rec-home")) != nil
        }
        #expect(bench.app.pairing.otherSheetIsOpen() == false)
        #expect(press(view, DashboardToolsWords.servers("rec-home")))
        #expect(bench.opened.values == [.agents, .approvals])
        #expect(bench.app.pairing.otherSheetIsOpen(), "the servers sheet over the window")
        // Reading again changes nothing on the host: the page only reads.
        await bench.home.forget()
        bench.source.read(host: "rec-home")
        let home = bench.home
        try await waitUntil("the lists were read again", seconds: 30) { await home.commands.filter { $0.hasPrefix("list_chat_tools") }.count == 3 }
        #expect(await home.commands.allSatisfy { $0.hasPrefix("list_chat_tools") })
    }
}

// MARK: - Only what is known

@MainActor @Test func a967_theCallsOfTheChatInFrontAndNothingMadeUp() throws {
    func item(_ name: String, _ title: String) -> PWItem {
        var item = PWItem()
        item.kind = .toolCall
        item.name = name
        item.title = title
        return item
    }
    let calls = [
        DashboardToolsCall(chatID: "a", agentID: "claude", item: item("Bash", "Run the tests"), atMs: 10),
        DashboardToolsCall(chatID: "a", agentID: "claude", item: item("Bash", "Read the log"), atMs: 30),
        DashboardToolsCall(chatID: "a", agentID: "claude", item: item("Read", "Read"), atMs: 20),
    ]
    let uses = DashboardToolsUse.make(calls)
    // The most used first, each with the title of its last call.
    #expect(uses.map(\.name) == ["Bash", "Read"])
    #expect(uses.map(\.calls) == [2, 1])
    #expect(uses.map(\.last) == ["Read the log", "Read"])
    #expect(DashboardToolsUse.make([]).isEmpty)

    // The chats to read: the newest of each organization and agent, the organizations' order, at most 12.
    var work = WorkState()
    var organization = PWOrganization()
    organization.organizationID = "o"
    work.organizations = [organization]
    var project = PWProject()
    project.projectID = "p"
    project.organizationID = "o"
    work.projects = [project]
    var workspace = PWWorkspace()
    workspace.workspaceID = "w"
    workspace.projectID = "p"
    work.workspaces = [workspace]
    work.chats = (0..<20).map { index in
        var chat = PWChat()
        chat.chatID = "c\(index)"
        chat.workspaceID = index == 19 ? "gone" : "w"
        chat.agent = "agent\(index % 15)"
        chat.activeMs = UInt64(index)
        return chat
    }
    let wanted = DashboardToolsSource.chatsToRead(work)
    #expect(wanted.count == 12)
    #expect(wanted.first?.chatID == "c15", "agent0's newest chat")
    #expect(!wanted.contains { $0.chatID == "c19" }, "a chat of no known workspace is not read")
    // The page names what it leaves out.
    #expect(DashboardToolsWords.leftOut.contains("command-line"))
    #expect(DashboardToolsWords.callsNote.contains("chat in front"))
}

// MARK: - Pictures

/// The fixture's page in a Dashboard of its own, in `theme`, on `part`, in a window never on the screen: the dock's
/// theme (`Theme.style`, which other tests read) is left alone.
@MainActor
private func a967Picture(theme: String, part: DashboardToolsPart, size: NSSize) async throws {
    keepTheMainLoop()
    let suite = "pitwall.test.a967.picture.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    style.select(theme)
    let fixture = try Fixture.dockWindow(style: style)
    let work = try #require(fixture.work)
    let chat = try #require(fixture.chat)
    let dashboard = DashboardController(style: style, defaults: MemoryDefaults())
    dashboard.model.read = { DashboardController.read(work: work, chat: chat) }
    let source = DashboardToolsSource.sample(work: work, chat: chat)
    source.part = part
    DashboardToolsSource.register(source, for: dashboard.model)
    dashboard.model.page = .tools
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
    try FileManager.default.createDirectory(at: a967Shots, withIntermediateDirectories: true)
    try shot.write(to: a967Shots.appendingPathComponent("test-\(part.rawValue)-\(theme)-\(Int(size.width)).png"))
}

@MainActor @Test func a967_thePageInThreeThemes() async throws {
    for theme in ["graphite", "cursor", "clay"] {
        for part in DashboardToolsPart.allCases {
            for width in [1472.0, 860.0] {
                try await a967Picture(theme: theme, part: part, size: NSSize(width: width, height: 860))
            }
        }
    }
}
