import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A949. What the tests of the Account page share (`a949_`, and the tests
// of the organization's sheet that moved to the page, `a15_`, `a16_`, `a35_`):
// a `WorkController` on hosts that the test gives, joined to a host in memory
// (`A927Host`) that the test scripts, and the Settings window at Account,
// never on the screen.

/// The pictures of these tests, for the review.
let a949Shots = URL(fileURLWithPath: "/tmp/a949-shots")

func a949Account(_ id: String, _ agent: String, _ name: String) -> BNAgentAccount {
    var account = BNAgentAccount()
    account.accountID = id
    account.agent = agent
    account.name = name
    return account
}

/// "Work" as the sheet's tests had it: a GitHub login, a git identity, three accounts.
func a949Work(_ id: String = "o1", _ name: String = "Work") -> BNOrganization {
    var organization = makeOrganization(id, name, login: "l1")
    organization.gitName = "Ana Lima"
    organization.gitEmail = "ana@example.com"
    organization.accounts = [a949Account("a1", "claude", "Claude a"), a949Account("a2", "claude", "Claude b"), a949Account("a3", "codex", "Codex")]
    return organization
}

/// A `WorkController` on hosts that the test gives, as the Account page reads it. The page's actions are kept (as
/// the sheet's `onAction` kept them) and go on to the controller.
@MainActor
final class A949Rig {
    var hosts: [WorkHost] {
        didSet { work.render() }
    }
    let work = WorkController(shell: DockWorkShell())
    /// The pages that the controller asked the Settings window for.
    var opened: [SettingsPageID] = []
    var connected: Set<String>
    /// Every action of the page, in order.
    var actions: [OrganizationSettingsAction] = []
    var shares: [String: Int] = [:]
    var tools: ToolsDrawerModel?
    /// What the page said it shows of the tools, in order (nil: none).
    var toolsShown: [OrganizationRef?] = []
    var toolsSet: [String] = []
    var agentsOpened: [OrganizationRef] = []
    var broughtForward = 0
    var terminals: [String] = []
    private var connection: Connection?

    var source: AccountSource {
        var source = AccountSource(
            work: work, isConnected: { [weak self] in self?.connected.contains($0) ?? false },
            send: { [weak self] action in
                self?.actions.append(action)
                self?.work.send(action)
            })
        source.fiveHour = { [weak self] in self?.shares[$0] }
        source.tools = { [weak self] _ in self?.tools }
        source.showTools = { [weak self] in self?.toolsShown.append($0) }
        source.setTool = { [weak self] key, state, ref in self?.toolsSet.append("\(ref.organizationID) \(key) \(state)") }
        source.openAgents = { [weak self] in self?.agentsOpened.append($0) }
        return source
    }
    var content: AccountPageContent { AccountPageContent(source) }

    init(hosts: [WorkHost], selecting workspace: (id: String, hostID: String)? = nil) {
        self.hosts = hosts
        connected = Set(hosts.map(\.chip.id))
        work.hosts = { [weak self] in self?.hosts ?? [] }
        // As the app: a change of the selection draws the window again (and the pages that read the work).
        work.changed = { [weak work] in work?.render() }
        work.openSettings = { [weak self] in self?.opened.append($0) }
        work.bringForward = { [weak self] in self?.broughtForward += 1 }
        work.showTerminal = { [weak self] in self?.terminals.append($0) }
        if let workspace { work.show(workspaceID: workspace.id, onHost: workspace.hostID) }
    }

    /// One machine, "Home Mac", with `organizations`, the logins "personal" (logged in as ana-lima) and "work" (not
    /// logged in), and a project and a workspace in the first organization.
    convenience init(organizations: [BNOrganization] = [a949Work()], selecting: Bool = false) {
        var home = WorkState()
        home.organizations = organizations
        home.gitLogins = [makeLogin("l1", "personal", account: "ana-lima"), makeLogin("l2", "work")]
        if let first = organizations.first {
            home.projects = [a927Project("p1", "fitfight", organization: first.organizationID)]
            home.workspaces = [a927Workspace("w1", project: "p1", name: "standings-tie-break")]
        }
        self.init(
            hosts: [WorkHost(chip: HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185"), work: home)],
            selecting: selecting ? ("w1", "home") : nil)
    }

    /// Two machines: Home Mac with Personal and Fitfight (a workspace of Fitfight's selected), the MacBook Air with
    /// its own Personal.
    static func two() -> A949Rig {
        var personal = a949Work("o1", "Personal")
        personal.accounts = [a949Account("a1", "claude", "Claude a")]
        var fitfight = a949Work("o2", "Fitfight")
        fitfight.gitName = "Ana at Fitfight"
        fitfight.accountChange = "manual"
        var home = WorkState()
        home.organizations = [personal, fitfight]
        home.gitLogins = [makeLogin("l1", "personal", account: "ana-lima"), makeLogin("l2", "work")]
        home.projects = [a927Project("p-fitfight", "fitfight", organization: "o2"), a927Project("p-bastion", "bastion", organization: "o1")]
        home.workspaces = [a927Workspace("w-tie", project: "p-fitfight", name: "standings-tie-break"), a927Workspace("w-f1", project: "p-bastion", name: "f1")]
        var air = WorkState()
        air.organizations = [a949Work("o3", "Personal")]
        return A949Rig(
            hosts: [
                WorkHost(chip: HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185"), work: home),
                WorkHost(chip: HostChip(id: "air", name: "MacBook Air", shortName: "Air", colorHex: "#7AA2F7"), work: air),
            ], selecting: ("w-tie", "home"))
    }

    /// Joins the controller to a host in memory, for every machine: `update_organization` gets its organization
    /// back, `create_git_login` a login with its terminal. `stop` ends it.
    func connect() async throws -> A927Host {
        let host = A927Host()
        await host.set(answer: A949Rig.answer)
        let connection = Connection(
            dialer: A949Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        let ready = A927Flag()
        let reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready.on = true }
            }
        }
        await connection.start()
        try await waitUntil("the connection is ready", seconds: 30) { ready.on }
        reader.cancel()
        self.connection = connection
        work.connection = { _ in connection }
        return host
    }

    /// What the host in memory answers by default.
    nonisolated static let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        switch command.body {
        case .updateOrganization(let update)?:
            return .organization(update.organization)
        case .createGitLogin(let create)?:
            var login = BNGitLogin()
            login.gitLoginID = "l-\(create.name)"
            login.name = create.name
            login.state = .loggedOut
            login.terminalID = "term-\(create.name)"
            return .gitLogin(login)
        default:
            return nil
        }
    }

    func stop() async {
        await connection?.stop()
    }

    /// One more command on the link, and its answer: what the page sent before it is with the host by then, and
    /// the answers that the host gave before it are taken in (no clock).
    func drain() async throws {
        let connection = try #require(connection)
        await Task.yield()
        var probe = BNCheckGitLogin()
        probe.gitLoginID = "a949-probe"
        _ = try await connection.run(.checkGitLogin(probe))
        await Task.yield()
    }

    /// What the host's event after a save tells: the organization as the update left it.
    func apply(_ update: BNUpdateOrganization, on hostID: String = "home") {
        for index in hosts.indices where hosts[index].chip.id == hostID {
            for at in hosts[index].work.organizations.indices where hosts[index].work.organizations[at].organizationID == update.organization.organizationID {
                hosts[index].work.organizations[at] = update.organization
            }
        }
    }

    /// The `update_organization` commands that the host got, in order.
    static func updates(_ host: A927Host) async -> [BNUpdateOrganization] {
        await host.commands.compactMap { if case .updateOrganization(let update)? = $0.body { update } else { nil } }
    }
}

private struct A949Dialer: TransportDialer {
    let host: A927Host

    func dial() async throws -> any Transport {
        A949Transport(host: host, link: await host.accept())
    }
}

private struct A949Transport: Transport {
    let host: A927Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// The Settings window at Account, never on the screen: the page on `source`, or on `app` when `source` is nil.
@MainActor
final class A949Window {
    let suite = "a949-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(source: AccountSource?, theme: String = "graphite", app: AppModel? = nil, page: SettingsPageID = .account) throws {
        _ = NSApplication.shared
        keepTheMainLoop()
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { $0.map { $0.id == .account ? SettingsPage.accountPage(source: source) : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.app = app
        controller.model.page = page
        layout()
    }

    var root: NSView {
        get throws { try #require(controller.window?.contentView) }
    }

    /// Lets SwiftUI take in the model's changes, and lays the window out.
    func layout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    func finish() {
        controller.window?.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG in `/tmp/a949-shots/`, scrolled so that the view `at` is at the top when given.
    @discardableResult
    func shot(_ name: String, at id: String? = nil) throws -> Data {
        layout()
        if let id, let view = find(try root, id), let scroll = view.enclosingScrollView, let document = scroll.documentView {
            let frame = view.convert(view.bounds, to: document)
            let most = max(0, document.bounds.height - scroll.contentView.bounds.height)
            let top = document.isFlipped ? frame.minY : document.bounds.height - frame.maxY
            let y = min(most, max(0, top - 24))
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? y : most - y))
            scroll.reflectScrolledClipView(scroll.contentView)
            layout()
        }
        try FileManager.default.createDirectory(at: a949Shots, withIntermediateDirectories: true)
        let png = try controller.picture()
        try png.write(to: a949Shots.appendingPathComponent(name))
        return png
    }
}

/// The text field of a row, as the page draws it.
@MainActor
func a949Field(_ root: NSView, _ id: String) throws -> NSTextField {
    try #require(find(root, id) as? NSTextField, "\(id) has a text field")
}

/// The menu that a click on a menu of the page opens, ready before the click.
@MainActor
func a949Menu(_ root: NSView, _ id: String) throws -> NSMenu {
    try #require(find(root, id) as? ProjectsMenuAnchor, "\(id) has a menu").popUpMenu
}

/// Chooses the item of a menu of the page whose title starts with `title`, as a click does.
@MainActor
@discardableResult
func a949Choose(_ root: NSView, _ id: String, _ title: String) throws -> Bool {
    let menu = try a949Menu(root, id)
    guard let index = menu.items.firstIndex(where: { ($0.attributedTitle?.string ?? $0.title).hasPrefix(title) }) else { return false }
    menu.performActionForItem(at: index)
    return true
}

/// The titles of a menu's items, each with its note after a tab.
@MainActor
func a949Titles(_ root: NSView, _ id: String) throws -> [String] {
    try a949Menu(root, id).items.map { $0.attributedTitle?.string ?? $0.title }
}

/// The title of a menu's item that is ticked.
@MainActor
func a949Ticked(_ root: NSView, _ id: String) throws -> String? {
    try a949Menu(root, id).items.first { $0.state == .on }.map { $0.attributedTitle?.string ?? $0.title }
}

/// Types into a row's field and ends the edit, as Return does: the text changes and the field sends its action. The
/// keyboard never goes to the field (A957: a field with the keyboard can bring a panel of the system on the screen).
@MainActor
func a949Enter(_ window: A949Window, _ id: String, _ text: String) throws {
    let field = try a949Field(window.root, id)
    try a949Typing(window, id, text)
    if let action = field.action { NSApp.sendAction(action, to: field.target, from: field) }
}

/// Types into a row's field and leaves the edit under way: the text changes, nothing ends it.
@MainActor
func a949Typing(_ window: A949Window, _ id: String, _ text: String) throws {
    let field = try a949Field(window.root, id)
    #expect(field.isEnabled, "\(id) takes text")
    field.stringValue = text
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
}

// MARK: - The app on a host in memory

/// The token of the host here: it must show nowhere.
let a949Token = "a949-secret-Hq7vN3sP"

/// A host in memory that sends a snapshot: Personal and Fitfight, each with a project and a workspace, a chat in
/// Fitfight's, the GitHub logins, the agents, servers and sub-agents of the samples. `update_organization` gets its
/// organization back, `list_chat_tools` the fixture's tools, the usage an empty week; anything else `done`. It keeps
/// every command.
actor A949AppHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let snapshot: BNHostSnapshot
    private(set) var commands: [BNCommand] = []

    init(snapshot: BNHostSnapshot) {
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

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-home"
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
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .updateOrganization(let update)?:
                reply.commandResult.result = .organization(update.organization)
            case .listChatTools(let list)?:
                var tools = (try? Fixture.chatTools()) ?? BNChatTools()
                tools.chatID = list.chatID
                reply.commandResult.result = .chatTools(tools)
            case .usageQuery?:
                // No usage yet: the Usage page draws its empty week, as a new host's.
                reply.commandResult.result = .usageReport(BNUsageReport())
            case .limitHistory?:
                reply.commandResult.result = .limitSamples(BNLimitSamples())
            default:
                reply.commandResult.result = .done(BNDone())
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A949AppDialer: TransportDialer {
    let host: A949AppHost
    func dial() async throws -> any Transport { A949AppTransport(host: host, link: await host.accept()) }
}

private struct A949AppTransport: Transport {
    let host: A949AppHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A949Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { a949Token }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A949QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// What a closure of the main actor keeps.
@MainActor
final class A949Kept<Value> {
    var values: [Value] = []
}

/// The app with one machine, "Home Mac", on `A949AppHost`. No window comes on the screen: the openers of the
/// Settings window and of the app's window are kept.
@MainActor
final class A949AppBench {
    let app: AppModel
    let host: A949AppHost
    let opened = A949Kept<SettingsPageID>()
    let brought = A949Kept<Bool>()
    private let suite = "bastion.test.a949.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a949-\(UUID().uuidString.prefix(8))")

    static func snapshot() throws -> BNHostSnapshot {
        var snapshot = BNHostSnapshot()
        for (id, name) in [("o1", "Personal"), ("o2", "Fitfight")] {
            var organization = a949Work(id, name)
            organization.gitName = id == "o2" ? "Ana Lima" : ""
            organization.gitLoginID = id == "o2" ? "l1" : ""
            organization.createdMs = 1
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
        var chat = BNChat()
        chat.chatID = "c-o2"
        chat.workspaceID = "w-o2"
        chat.title = "Standings tie-break"
        chat.agent = "claude"
        snapshot.chats = [chat]
        snapshot.gitLogins = [makeLogin("l1", "personal", account: "ana-lima"), makeLogin("l2", "work")]
        snapshot.agents = AgentSamples.agents
        snapshot.mcpServers = try Fixture.mcpServers()
        snapshot.subagents = try Fixture.subAgents()
        return snapshot
    }

    init() async throws {
        host = A949AppHost(snapshot: try Self.snapshot())
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A949Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dockHost())
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A949QuietPoster() })
        app.appIsActive = { false }
        let opened = opened
        let brought = brought
        app.openSettings = { opened.values.append($0) }
        app.work.openSettings = { opened.values.append($0) }
        app.bringAppForward = { _ in brought.values.append(true) }
        app.openScreenSharing = { _ in }
        app.openLoginPage = { _ in }
        let host = host
        app.makeConnection = { record in
            Connection(
                dialer: A949AppDialer(host: host), credentials: Credentials(deviceID: record.deviceID, token: a949Token, build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0.2]))
        }
        try await app.addHost(
            HostRecord(
                id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def",
                endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac"))
        let app = app
        try await waitUntil("the host is ready with its snapshot", seconds: 30) {
            app.moveHosts.entries.contains { $0.record.id == "rec-home" && $0.connected } && app.work.hosts().first?.work.organizations.count == 2
        }
        app.work.selectHost("rec-home")
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The commands that the host got, of one kind.
    func sent<T>(_ pick: @escaping @Sendable (BNCommand.OneOf_Body) -> T?) async -> [T] {
        await host.commands.compactMap { $0.body.flatMap(pick) }
    }
}

@MainActor
func withA949App(_ test: @MainActor (A949AppBench) async throws -> Void) async throws {
    let bench = try await A949AppBench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}
