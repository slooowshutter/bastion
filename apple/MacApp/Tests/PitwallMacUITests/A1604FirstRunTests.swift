import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A1604 (CONTRACTS-16.md 4.3): Get started's GitHub login
// becomes the organization's login when it has none, a git project with no
// workspace shows the row "New workspace", and the Setup tab of a new
// workspace opens by itself when the engine's "Setup" terminal appears,
// once for each workspace. Get started runs on a scripted source, as the
// tests `a940_` do; the Setup tab on an app joined to a host in memory, as
// the tests `a940b_` do. No window comes on the screen.

// MARK: Get started's login

/// What the tab reads and asks for, scripted: one Mac, its work, and the answers to the commands.
@MainActor
private final class A1604Script {
    static let mac = "rec-local"
    var work = WorkState()
    /// The answer to `create_git_login`.
    var made = PWGitLogin()
    /// Every command the tab sent, in order.
    var commands: [PWCommand.OneOf_Body] = []

    var source: GetStartedSource {
        var source = GetStartedSource()
        source.machines = { [GetStartedFacts.Machine(id: A1604Script.mac, name: "This Mac", isLocal: true, isReady: true)] }
        source.loaded = { true }
        source.work = { [unowned self] in $0 == A1604Script.mac ? self.work : nil }
        source.checkAgent = { _, agentID, _ in
            var status = PWAgentStatus()
            status.agentID = agentID
            status.found = true
            status.login = .loggedIn
            return status
        }
        source.run = { [unowned self] _, command in
            self.commands.append(command)
            switch command {
            case .createGitLogin: return .success(.gitLogin(self.made))
            case .updateOrganization(let update): return .success(.organization(update.organization))
            default: return .success(.done(PWDone()))
            }
        }
        return source
    }

    /// The organizations that the tab sent with `update_organization`.
    var updates: [PWOrganization] {
        commands.compactMap { command -> PWOrganization? in
            guard case .updateOrganization(let update) = command else { return nil }
            return update.organization
        }
    }

    var madeLogin: Bool { commands.contains { if case .createGitLogin = $0 { true } else { false } } }
}

private func a1604Organization(login: String) -> PWOrganization {
    var organization = PWOrganization()
    organization.organizationID = "org-1"
    organization.name = "Personal"
    organization.gitLoginID = login
    organization.gitName = "Marc"
    organization.createdMs = 1
    var account = PWAgentAccount()
    account.accountID = "acc-1"
    account.agent = "claude"
    account.name = "a"
    organization.accounts = [account]
    return organization
}

private func a1604Login(_ id: String, _ state: PWGitLoginState, terminal: String = "") -> PWGitLogin {
    var login = PWGitLogin()
    login.gitLoginID = id
    login.name = "GitHub"
    login.state = state
    login.terminalID = terminal
    if state == .loggedIn { login.account = "octo" }
    return login
}

/// The tab on `script`, with defaults of its own. It needs no dock: it never opens by itself here.
@MainActor
private func a1604Tab(_ script: A1604Script) throws -> (GetStartedController, String) {
    let suite = "pitwall.test.a1604.\(UUID().uuidString)"
    let controller = GetStartedController(defaults: try #require(UserDefaults(suiteName: suite)))
    controller.opensAtFirstStart = false
    controller.source = script.source
    return (controller, suite)
}

/// "Log in" of the GitHub step: the host makes the login `l9`, whose terminal is open.
@MainActor
private func a1604LogIn(_ controller: GetStartedController, _ script: A1604Script) async throws {
    script.made = a1604Login("l9", .loggedOut, terminal: "term-gh")
    controller.send(.logIn(.gh))
    try await waitUntil("the login was made", seconds: 5, every: .milliseconds(10)) { script.madeLogin }
    // The host lists it, logged out until `gh auth login` ends in its terminal.
    script.work.gitLogins.append(a1604Login("l9", .loggedOut, terminal: "term-gh"))
    controller.refresh()
}

/// Lets the tasks of the tab run, so a command that should not go has had its chance.
@MainActor
private func a1604Settle() async throws {
    for _ in 0..<20 {
        await Task.yield()
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite(.serialized)
struct A1604FirstRunTests {
    @Test func a1604_getStartedLogInBecomesTheLoginOfAnOrganizationWithNone() async throws {
        let script = A1604Script()
        script.work.organizations = [a1604Organization(login: "")]
        let (controller, suite) = try a1604Tab(script)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await a1604LogIn(controller, script)
        try await a1604Settle()
        #expect(script.updates.isEmpty, "not while the login does not work: a login that never works is never given")

        // The owner logs in in the terminal: the login works, and the organization gets it.
        script.work.gitLogins = [a1604Login("l9", .loggedIn, terminal: "term-gh")]
        controller.refresh()
        try await waitUntil("the organization got the login", seconds: 5, every: .milliseconds(10)) { !script.updates.isEmpty }
        var expected = a1604Organization(login: "")
        expected.gitLoginID = "l9"
        #expect(script.updates == [expected], "the organization as the host has it, with only its login changed")

        // The host published it: nothing is sent again.
        script.work.organizations = [expected]
        controller.refresh()
        controller.refresh()
        try await a1604Settle()
        #expect(script.updates.count == 1)
    }

    @Test func a1604_anOrganizationWithALoginKeepsIt_andOneWhoseLoginIsGoneGetsTheNewOne() async throws {
        // Its own login works on this Mac: it keeps it.
        let keeps = A1604Script()
        keeps.work.organizations = [a1604Organization(login: "l1")]
        keeps.work.gitLogins = [a1604Login("l1", .loggedIn)]
        let (kept, keptSuite) = try a1604Tab(keeps)
        defer { UserDefaults.standard.removePersistentDomain(forName: keptSuite) }
        try await a1604LogIn(kept, keeps)
        keeps.work.gitLogins = [a1604Login("l1", .loggedIn), a1604Login("l9", .loggedIn, terminal: "term-gh")]
        kept.refresh()
        try await a1604Settle()
        #expect(keeps.updates.isEmpty, "an organization with a login keeps its own")

        // Its login was removed from this Mac: it has none, and gets the new one.
        let gone = A1604Script()
        gone.work.organizations = [a1604Organization(login: "l-removed")]
        let (taken, takenSuite) = try a1604Tab(gone)
        defer { UserDefaults.standard.removePersistentDomain(forName: takenSuite) }
        try await a1604LogIn(taken, gone)
        gone.work.gitLogins = [a1604Login("l9", .loggedIn, terminal: "term-gh")]
        taken.refresh()
        try await waitUntil("the organization got the login", seconds: 5, every: .milliseconds(10)) { !gone.updates.isEmpty }
        #expect(gone.updates.map(\.gitLoginID) == ["l9"])
    }

    // MARK: A project with no workspace

    @Test func a1604_aGitProjectWithNoWorkspaceShowsTheRowNewWorkspace_alwaysVisible() throws {
        let sections = [
            OrganizationSection(
                id: "o1", name: "Personal",
                projects: [
                    ProjectSection(id: "p-empty", name: "landing-page", isGit: true, rows: []),
                    ProjectSection(
                        id: "p-ide", name: "ide", isGit: true,
                        rows: [WorkspaceRow(id: "w1", name: "caracas", branch: "caracas", status: .ready, detail: "", portBase: 41000)]),
                    ProjectSection(id: "p-notes", name: "notes", isGit: false, rows: []),
                ])
        ]
        let view = WorkspaceListView(sections: sections, selectedWorkspaceID: "w1")
        let size = NSSize(width: 300, height: 360)
        _ = host(view, size: size)
        var actions: [WorkspaceListAction] = []
        view.onAction = { actions.append($0) }

        let row = try #require(find(view, WorkID.firstWorkspace("p-empty")) as? NSButton, "the row under the empty project")
        #expect(!row.isHidden && row.alphaValue == 1, "always visible, with no pointer over it")
        #expect(labels(row) == ["New workspace"])
        #expect(row.accessibilityLabel() == "New workspace in landing-page")
        let heading = try #require(find(view, WorkID.project("p-empty")))
        #expect(topFrame(row, in: view).minY > topFrame(heading, in: view).maxY, "under the heading of its project")
        #expect(topFrame(row, in: view).height == Theme.List.rowHeight)
        // The heading keeps its "+", which shows under the pointer.
        let plus = try #require(find(view, WorkID.newWorkspace("p-empty")))
        #expect(plus.alphaValue == 0)

        // A project with a workspace, and a plain folder (which can get no other workspace), have no such row.
        #expect(find(view, WorkID.firstWorkspace("p-ide")) == nil && find(view, WorkID.firstWorkspace("p-notes")) == nil)

        // The row does what the heading's "+" does.
        #expect(press(view, WorkID.firstWorkspace("p-empty")))
        #expect(press(view, WorkID.newWorkspace("p-empty")))
        #expect(actions == [.newWorkspace(projectID: "p-empty"), .newWorkspace(projectID: "p-empty")])

        let png = try Snapshotter.png(of: view, size: size)
        try png.write(to: shotsDir.appendingPathComponent("a1604-empty-project.png"))

        // Folded, the project hides the row with its workspaces.
        #expect(press(view, WorkID.project("p-empty")))
        view.layoutSubtreeIfNeeded()
        #expect(find(view, WorkID.firstWorkspace("p-empty")) == nil)
    }

    @Test func a1604_theFixtureShowsTheEmptyProject() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer { Theme.style = Theme.defaultStyle }
        window.showEmptyProjectSample()
        window.root.layoutSubtreeIfNeeded()
        let row = try #require(find(window.root, WorkID.firstWorkspace(A1604Sample.emptyProject.projectID)))
        #expect(labels(row) == ["New workspace"])
        window.close()
    }

    // MARK: The Setup tab

    @Test func a1604_theSetupTabOpensWhenTheSetupTerminalOfANewWorkspaceAppears_onceForEachWorkspace() async throws {
        let host = A1604Host()
        let suite = "pitwall.test.a1604.setup.\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/tmp/pw-a1604-\(UUID().uuidString.prefix(8))")
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A1604Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dockHost())
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A1604QuietPoster() })
        app.appIsActive = { false }
        app.dialer = { _ in A1604Dialer(host: host) }
        let record = HostRecord(
            id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
            deviceID: "device-mac")
        do {
            try await app.addHost(record)
            try await a35Until("the host sent its state") { app.work.hosts().first?.work.workspaces.count == 2 }

            // A workspace that is being made, where the owner has a terminal open already.
            app.work.send(WorkspaceListAction.select(workspaceID: "w-new"))
            try await a35Until("its terminal is selected") { app.selectedTerminalID == "t-other" }
            // The engine opens "Setup" at the end of the step WORKTREE: it comes in front by itself.
            await host.sendHost(.terminalUpserted(a1604Terminal("t-setup", workspace: "w-new", name: "Setup", created: 5)))
            try await a35Until("the Setup tab opened by itself") { app.selectedTerminalID == "t-setup" }

            // Once: the owner goes back to his terminal, and the next changes of Setup leave it there.
            app.select("t-other")
            var renamed = a1604Terminal("t-setup", workspace: "w-new", name: "Setup", created: 5)
            renamed.title = "npm install"
            await host.sendHost(.terminalUpserted(renamed))
            await host.sendHost(.workspaceUpserted(a1604Workspace("w-new", state: .ready, created: 3)))
            try await a35Until("the workspace is ready") { app.work.hosts().first?.work.workspaces.first(where: { $0.workspaceID == "w-new" })?.state == .ready }
            #expect(app.selectedTerminalID == "t-other", "the Setup tab opens one time for each workspace")

            // A workspace that the app did not see being made keeps the tab the owner had: its Setup stays behind.
            app.work.send(WorkspaceListAction.select(workspaceID: "w-old"))
            try await a35Until("the old workspace is shown") { app.selectedTerminalID?.hasSuffix("-old") == true }
            #expect(app.selectedTerminalID == "t-zsh-old")

            // A second new workspace gets its own Setup tab.
            await host.sendHost(.workspaceUpserted(a1604Workspace("w-next", state: .creating, created: 9)))
            try await a35Until("the next workspace is listed") { app.work.hosts().first?.work.workspaces.count == 3 }
            app.work.send(WorkspaceListAction.select(workspaceID: "w-next"))
            await host.sendHost(.terminalUpserted(a1604Terminal("t-zsh-next", workspace: "w-next", name: "", created: 10)))
            try await a35Until("its first terminal is selected") { app.selectedTerminalID == "t-zsh-next" }
            await host.sendHost(.terminalUpserted(a1604Terminal("t-setup-next", workspace: "w-next", name: "Setup", created: 11)))
            try await a35Until("its Setup tab opened by itself") { app.selectedTerminalID == "t-setup-next" }
        } catch {
            await app.stop()
            throw error
        }
        await app.stop()
    }
}

// MARK: A host in memory for the Setup tab

private func a1604Workspace(_ id: String, state: PWWorkspaceState, created: UInt64) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.name = id
    workspace.branch = id
    workspace.state = state
    workspace.step = state == .creating ? .copy : .unspecified
    workspace.createdMs = created
    return workspace
}

private func a1604Terminal(_ id: String, workspace: String, name: String, created: UInt64) -> PWTerminalInfo {
    var terminal = PWTerminalInfo()
    terminal.terminalID = id
    terminal.title = "zsh"
    terminal.workspaceID = workspace
    terminal.name = name
    terminal.state = .running
    terminal.epoch = 1
    terminal.cols = 80
    terminal.rows = 24
    terminal.createdMs = created
    return terminal
}

/// A host in memory: one organization and git project; the workspace `w-new` being made with a terminal of the
/// owner, and `w-old`, ready, with its Setup terminal and a later one. It answers every command with `done`, and
/// sends the events of the `host` stream that the test gives.
private actor A1604Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    private let snapshot: PWHostSnapshot

    init() {
        var organization = PWOrganization()
        organization.organizationID = "org-1"
        organization.name = "Personal"
        organization.createdMs = 1
        var project = PWProject()
        project.projectID = "p1"
        project.name = "landing-page"
        project.folderName = "landing-page"
        project.organizationID = "org-1"
        project.kind = .git
        var snapshot = PWHostSnapshot()
        snapshot.organizations = [organization]
        snapshot.projects = [project]
        snapshot.workspaces = [a1604Workspace("w-old", state: .ready, created: 1), a1604Workspace("w-new", state: .creating, created: 3)]
        snapshot.terminals = [
            a1604Terminal("t-setup-old", workspace: "w-old", name: "Setup", created: 1),
            a1604Terminal("t-zsh-old", workspace: "w-old", name: "", created: 2),
            a1604Terminal("t-other", workspace: "w-new", name: "", created: 4),
        ]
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

    /// An event of the `host` stream, with the next number.
    func sendHost(_ event: PWHostEvent.OneOf_Event) {
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        if let frame = try? FrameCodec.encode(message) { push(newest, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-local"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            hostHandle = subscribe.handle
            hostSeq = 0
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A1604Dialer: TransportDialer {
    let host: A1604Host
    func dial() async throws -> any Transport { A1604Transport(host: host, link: await host.accept()) }
}

private struct A1604Transport: Transport {
    let host: A1604Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A1604Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// Posts no notification.
private final class A1604QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}
