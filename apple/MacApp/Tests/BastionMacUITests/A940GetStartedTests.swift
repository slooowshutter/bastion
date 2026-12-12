import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A940: the onboarding's tab "Get started" in the dock. Most
// run the tab on a scripted host (`A940Script`: the Macs, their work, the
// answers of `check_agent` and of the commands, and what the tab asked the
// app to do), in the app's own dock window (`dockHost()`). One runs the app
// on its own Local engine in a temp folder, as the tests `a917_` do. No
// window comes on the screen, and every test keeps its defaults in a suite
// of its own.

/// The host and the app as the tab sees them, scripted.
@MainActor
private final class A940Script {
    static let local = "rec-local"
    var machines = [GetStartedFacts.Machine(id: A940Script.local, name: "This Mac", isLocal: true, isReady: true)]
    var loaded = true
    var work: [String: WorkState] = [A940Script.local: WorkState()]
    /// The answer of `check_agent` by agent. Missing: found, logged in.
    var statuses: [String: BNAgentStatus] = [:]
    /// The answer of a command. Missing: an error.
    var answers: [String: Result<BNCommandResult.OneOf_Result, GetStartedFailure>] = [:]
    var agentTerminals: Set<String> = []

    /// What the tab asked, in order.
    var checks: [String] = []
    var commands: [String] = []
    var logIns: [String] = []
    var copies: [String] = []
    var shownTerminals: [String] = []
    var addMachines = 0
    var addProjects: [String] = []

    var source: GetStartedSource {
        var source = GetStartedSource()
        source.machines = { [unowned self] in self.machines }
        source.loaded = { [unowned self] in self.loaded }
        source.work = { [unowned self] in self.work[$0] }
        source.checkAgent = { [unowned self] hostID, agentID, account in
            self.checks.append("\(hostID)/\(agentID)/\(account)")
            var status = self.statuses[agentID] ?? {
                var found = BNAgentStatus()
                found.found = true
                found.version = "1.0"
                found.login = .loggedIn
                return found
            }()
            status.agentID = agentID
            return status
        }
        source.run = { [unowned self] _, command in
            let name: String =
                switch command {
                case .createGitLogin: "create_git_login"
                case .checkGitLogin: "check_git_login"
                default: "other"
                }
            self.commands.append(name)
            return self.answers[name] ?? .failure(GetStartedFailure(code: .unspecified, message: "not scripted"))
        }
        source.agentTerminals = { [unowned self] in self.agentTerminals }
        source.addMachine = { [unowned self] in self.addMachines += 1 }
        source.logIn = { [unowned self] hostID, agentID, account in
            self.logIns.append("\(hostID)/\(agentID)/\(account)")
            return nil
        }
        source.showTerminal = { [unowned self] in self.shownTerminals.append($0) }
        source.addProject = { [unowned self] hostID, clone in self.addProjects.append("\(hostID)/\(clone ? "clone" : "open")") }
        source.copy = { [unowned self] in self.copies.append($0) }
        return source
    }
}

/// A suite of defaults for one test, empty.
private func a940Defaults() throws -> (UserDefaults, String) {
    let suite = "bastion.test.a940.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, suite)
}

/// Waits until `condition` holds; fails after `seconds` and 200 looks.
@MainActor
private func a940Until(_ what: String, seconds: Int = 5, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: seconds, every: .milliseconds(10), condition)
}

private func a940Workspace(_ id: String) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.state = .ready
    return workspace
}

private func a940Project(_ name: String) -> BNProject {
    var project = BNProject()
    project.projectID = "p-\(name)"
    project.name = name
    project.folderName = name
    project.originURL = "https://github.com/owner/\(name).git"
    return project
}

private func a940Login(_ state: BNGitLoginState, account: String = "", terminal: String = "") -> BNGitLogin {
    var login = BNGitLogin()
    login.gitLoginID = "l1"
    login.name = "GitHub"
    login.state = state
    login.account = account
    login.terminalID = terminal
    return login
}

/// The tab of a scripted app in a dock window.
@MainActor
private final class A940Bench {
    let script = A940Script()
    let dock = dockHost()
    let controller: GetStartedController
    let suite: String

    init(defaults: UserDefaults? = nil, suite: String? = nil, before: (A940Script) -> Void = { _ in }) throws {
        let made = try a940Defaults()
        self.suite = suite ?? made.1
        controller = GetStartedController(defaults: defaults ?? made.0)
        before(script)
        controller.dock = dock
        controller.source = script.source
        dock.rootView.layoutSubtreeIfNeeded()
    }

    var view: DockView { dock.dockView }
    var group: DockGroup? { view.model.group(holding: GetStartedController.panelID) }
    var model: GetStartedModel { controller.model }

    /// The buttons of the tab with this identifier.
    func button(_ id: String) -> GSButton? {
        controller.view.layoutSubtreeIfNeeded()
        return find(controller.view, id) as? GSButton
    }

    func remove() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

@MainActor
@Suite(.serialized)
struct A940GetStartedTests {
    // MARK: The tab at the first start, and Help

    @Test func a940_firstStartWithNoWorkspaceShowsTheTabInFront() throws {
        let bench = try A940Bench()
        defer { bench.remove() }
        #expect(bench.controller.decided)
        #expect(bench.dock.isGetStartedOpen)
        let group = try #require(bench.group, "the tab is in a group of the dock")
        #expect(group.active == GetStartedController.panelID, "the tab is in front")
        #expect(bench.view.model.maximized == group.id, "at the first start its group fills the window, as the web draws it")
        #expect(bench.view.panel(GetStartedController.panelID)?.title == "Get started")
        #expect(bench.controller.view.model.progress.current == .welcome)
    }

    @Test func a940_aWorkspaceAtTheFirstStartLeavesTheTabClosed_andHelpBringsItBack() throws {
        let bench = try A940Bench { script in
            script.work[A940Script.local]?.workspaces = [a940Workspace("w1")]
        }
        defer { bench.remove() }
        #expect(bench.controller.decided)
        #expect(!bench.dock.isGetStartedOpen, "a Mac with a workspace has no first start")
        #expect(bench.group == nil)

        bench.controller.show()
        #expect(bench.dock.isGetStartedOpen, "Help → Get Started opens it")
        #expect(bench.group?.active == GetStartedController.panelID, "in front")
        #expect(bench.view.model.maximized == nil, "from Help it joins the window as it is")
    }

    @Test func a940_noDecisionBeforeThisMacSentItsState() throws {
        let bench = try A940Bench { script in script.loaded = false }
        defer { bench.remove() }
        #expect(!bench.controller.decided && !bench.dock.isGetStartedOpen, "the workspaces are not known yet")
        bench.script.loaded = true
        bench.controller.refresh()
        #expect(bench.controller.decided && bench.dock.isGetStartedOpen)
    }

    @Test func a940_aClosedTabStaysClosedAtTheNextStart_andHelpBringsItBack() throws {
        let (defaults, suite) = try a940Defaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let first = try A940Bench(defaults: defaults, suite: suite)
        #expect(first.dock.isGetStartedOpen)
        // The person closes the tab with its close button.
        first.view.change { $0.close(GetStartedController.panelID) }
        #expect(!first.dock.isGetStartedOpen)
        #expect(first.view.panel(GetStartedController.panelID) == nil, "the \"+\" does not list it: Help brings it back")
        #expect(first.view.model.maximized == nil, "the other tabs come back")
        #expect(defaults.bool(forKey: GetStartedController.doneKey))

        let next = try A940Bench(defaults: defaults, suite: suite)
        #expect(next.controller.decided && !next.dock.isGetStartedOpen, "the next start does not open it again")
        next.controller.show()
        #expect(next.dock.isGetStartedOpen && next.group?.active == GetStartedController.panelID)
    }

    // MARK: Each step ticks from the real state

    @Test func a940_whereAgentsRunTicksWhenTheChosenMacIsReady() throws {
        let bench = try A940Bench { script in script.machines[0].isReady = false }
        defer { bench.remove() }
        #expect(!bench.model.isDone(.machine))
        bench.controller.send(.next)
        #expect(bench.model.progress.current == .machine && !bench.model.canContinue, "Continue is off while This Mac starts")
        #expect(bench.button(GetStartedID.next)?.isOff == true)

        bench.script.machines[0].isReady = true
        bench.controller.refresh()
        #expect(bench.model.isDone(.machine), "This Mac ticks once its engine is ready")
        #expect(bench.model.summary(.machine) == "This Mac")
        #expect(bench.button(GetStartedID.next)?.isOff == false)
        bench.controller.send(.next)
        #expect(bench.model.progress.current == .tools)
    }

    @Test func a940_addAMachineOpensPartEight_andTheNewMachineIsChosen() throws {
        let bench = try A940Bench()
        defer { bench.remove() }
        bench.controller.send(.next)
        bench.controller.send(.addMachine)
        #expect(bench.script.addMachines == 1, "\"Add a machine…\" opens part 8's dialog")
        bench.script.machines.append(GetStartedFacts.Machine(id: "rec-box", name: "build-box", isLocal: false, isReady: false))
        bench.script.work["rec-box"] = WorkState()
        bench.controller.refresh()
        #expect(bench.model.chosen?.id == "rec-box", "the machine that was added is the chosen one")
        #expect(!bench.model.isDone(.machine), "until it is ready")
        bench.script.machines[1].isReady = true
        bench.controller.refresh()
        #expect(bench.model.isDone(.machine) && bench.model.summary(.machine) == "build-box")
        bench.controller.send(.choose(machineID: A940Script.local))
        #expect(bench.model.chosen?.id == A940Script.local)
    }

    @Test func bug_aMachineAddedAfterACancelledAddDialogIsNotChosen() throws {
        let bench = try A940Bench()
        defer { bench.remove() }
        bench.controller.send(.next)
        bench.controller.send(.addMachine)
        // The dialog closes with no machine; the next action of the tab is the end of that dialog.
        bench.controller.send(.next)
        bench.script.machines.append(GetStartedFacts.Machine(id: "rec-box", name: "build-box", isLocal: false, isReady: true))
        bench.controller.refresh()
        #expect(bench.model.chosen?.id == A940Script.local, "a Mac added from Settings is not the one the tab chooses")
    }

    @Test func a940_agentToolsTickFromTheirChecks() async throws {
        let bench = try A940Bench { script in
            var out = BNAgentStatus()
            out.found = true
            out.version = "0.58.0"
            out.login = .loggedOut
            script.statuses["codex"] = out
            var unknown = BNAgentStatus()
            unknown.found = true
            unknown.version = "2.1.322"
            unknown.login = .unknown
            script.statuses["claude"] = unknown
        }
        defer { bench.remove() }
        try await a940Until("both agents were checked") { bench.model.facts.tools[.codex] != .checking && bench.model.facts.tools[.claude] != .checking }
        #expect(bench.script.checks.sorted() == ["rec-local/claude/a", "rec-local/codex/a"], "check_agent for each agent, with the account of a new chat")
        #expect(bench.model.facts.tools[.claude] == .ready(detail: "Found on This Mac"))
        #expect(bench.model.facts.tools[.codex] == .signedOut)
        #expect(bench.model.facts.toolVersions[.codex] == "0.58.0")
        #expect(bench.model.facts.tools[.gh] == .signedOut, "no GitHub login yet")
        #expect(!bench.model.isDone(.tools), "GitHub is needed")

        bench.script.work[A940Script.local]?.gitLogins = [a940Login(.loggedIn, account: "octo")]
        bench.controller.refresh()
        #expect(bench.model.facts.tools[.gh] == .ready(detail: "Logged in, octo"))
        #expect(bench.model.isDone(.tools), "GitHub and one agent are enough")
        #expect(bench.model.summary(.tools) == "2 of 3 ready")
    }

    @Test func a940_firstProjectTicksWhenAProjectIsAdded_andTheTourLineComes() throws {
        let bench = try A940Bench()
        defer { bench.remove() }
        for _ in 0..<3 { bench.controller.send(.skip) }
        #expect(bench.model.progress.current == .project)
        bench.controller.send(.openFolder)
        bench.controller.send(.clone)
        #expect(bench.script.addProjects == ["rec-local/open", "rec-local/clone"], "the app's own sheet, on Open a folder or on Clone")
        #expect(!bench.model.isDone(.project))

        bench.script.work[A940Script.local]?.projects = [a940Project("fitfight")]
        bench.controller.refresh()
        #expect(bench.model.isDone(.project) && bench.model.summary(.project) == "fitfight")
        #expect(bench.model.isFinished, "the last step passed: the tour's line")
        #expect(bench.model.facts.projects.first?.origin == "github.com/owner/fitfight")
        let start = try #require(bench.button(GetStartedID.tourStart))
        #expect(start.isOff && start.toolTip == "Comes with the tour", "the tour is not built here")
    }

    @Test func a940_skipForNowMovesOnUnticked() throws {
        let bench = try A940Bench { script in
            script.machines[0].isReady = false
        }
        defer { bench.remove() }
        bench.controller.send(.next)
        #expect(bench.model.isDone(.welcome) && bench.model.doneCount == 1)
        let skip = try #require(bench.button(GetStartedID.skip))
        skip.press()
        #expect(bench.model.progress.current == .tools)
        #expect(!bench.model.isDone(.machine) && bench.model.progress.skipped == [.machine])
        #expect(bench.model.summary(.machine) == "Skipped")
        bench.controller.send(.open(.machine))
        #expect(bench.model.progress.current == .machine, "a skipped step opens again from its row")
    }

    // MARK: Logins, installs

    @Test func a940_logInGoesThroughTheAppAndTheAgentIsAskedAgainWhenItsTerminalCloses() async throws {
        let bench = try A940Bench { script in
            var out = BNAgentStatus()
            out.found = true
            out.login = .loggedOut
            script.statuses["codex"] = out
        }
        defer { bench.remove() }
        try await a940Until("codex was checked") { bench.model.facts.tools[.codex] == .signedOut }
        bench.controller.send(.next)
        bench.controller.send(.next)
        #expect(bench.model.progress.current == .tools)
        let logIn = try #require(bench.button(GetStartedID.logIn(.codex)))
        logIn.press()
        try await a940Until("the app was asked for the login") { !bench.script.logIns.isEmpty }
        #expect(bench.script.logIns == ["rec-local/codex/a"], "the app's login of the agent menu, for the account that was checked")
        #expect(bench.model.facts.tools[.codex] == .inTerminal)

        // The login terminal opens, the owner logs in, the terminal closes.
        bench.script.agentTerminals = ["term-codex"]
        bench.controller.refresh()
        bench.script.statuses["codex"] = nil
        bench.script.agentTerminals = []
        let checksBefore = bench.script.checks.count
        bench.controller.refresh()
        try await a940Until("codex was asked again") { bench.script.checks.count > checksBefore && bench.model.facts.tools[.codex]?.isReady == true }
        #expect(bench.model.facts.tools[.codex] == .ready(detail: "Logged in"))
    }

    @Test func a940_gitHubLogsInWithAGitHubLoginOfTheHost() async throws {
        let bench = try A940Bench { script in
            var login = BNGitLogin()
            login.gitLoginID = "l9"
            login.name = "GitHub"
            login.terminalID = "term-gh"
            script.answers["create_git_login"] = .success(.gitLogin(login))
        }
        defer { bench.remove() }
        bench.controller.send(.logIn(.gh))
        try await a940Until("the login was made") { bench.script.shownTerminals == ["term-gh"] }
        #expect(bench.script.commands == ["create_git_login"], "the host opens the terminal \"GitHub login\" for `gh auth login`")
        bench.script.work[A940Script.local]?.gitLogins = [{
            var login = a940Login(.loggedOut, terminal: "term-gh")
            login.gitLoginID = "l9"
            return login
        }()]
        bench.controller.refresh()
        #expect(bench.model.facts.tools[.gh] == .inTerminal)
    }

    @Test func a940_aMissingToolShowsItsCommandToCopy_andNothingRunsIt() async throws {
        let bench = try A940Bench { script in
            var missing = BNAgentStatus()
            missing.found = false
            script.statuses["codex"] = missing
            script.work[A940Script.local]?.gitLogins = [a940Login(.loggedOut)]
            script.answers["check_git_login"] = .failure(GetStartedFailure(code: .notFound, message: "the program gh is not in the PATH of the engine"))
        }
        defer { bench.remove() }
        try await a940Until("codex and gh were looked for") {
            bench.model.facts.tools[.codex] != .checking && bench.model.facts.tools[.gh] == .missing(install: "brew install gh")
        }
        #expect(bench.model.facts.tools[.codex] == .missing(install: AgentInstall.commands["codex"] ?? ""))
        bench.controller.send(.next)
        bench.controller.send(.next)
        bench.controller.view.layoutSubtreeIfNeeded()
        let boxes = findAll(bench.controller.view, prefix: GetStartedID.tool(.codex)).flatMap { row in row.subviews.compactMap { $0 as? DialogCommandBox } }
        let box = try #require(boxes.first, "the command to install codex, with Copy")
        try #require(box.copyButton).onPress?()
        #expect(bench.script.copies == [AgentInstall.commands["codex"] ?? ""], "Copy puts it on the pasteboard")
        let titles = findAll(bench.controller.view, prefix: "getStarted.").compactMap { ($0 as? GSButton)?.title }
        #expect(!titles.contains("Install"), "no button installs: the app never runs an install command")
        #expect(bench.script.logIns.isEmpty && !bench.script.commands.contains("create_git_login"), "nothing ran on the host")
        #expect(bench.script.commands == ["check_git_login"])
    }

    // MARK: In the app

    @Test func a940_inTheAppAddAMachineOpensTheDialogOfA926() throws {
        let (defaults, suite) = try a940Defaults()
        let root = URL(fileURLWithPath: "/tmp/pw-a940-\(UUID().uuidString.prefix(8))")
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let dock = dockHost()
        let app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A940Tokens(), defaults: defaults, dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A940QuietPoster() })
        app.showGetStarted()
        #expect(dock.isGetStartedOpen, "Help → Get Started in the app")
        app.getStarted.send(.addMachine)
        #expect(app.addMachineSheetIsOpen)
        #expect((dock.shownSheet as? SheetOverlay)?.content is AddMachineSheet, "part 8's dialog of card A926")
        app.closeAddMachine()
    }
}

/// A token store in memory: no test touches the Keychain.
private final class A940Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Posts no notification.
private final class A940QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}
