import AppKit
import OSLog
import BastionKit

// Card A940. The tab "Get started" on the app's real things: the Macs of
// the host file and their engines, `check_agent` for Claude Code and Codex,
// the GitHub logins of the host for `gh`, and the app's own flows to add a
// machine, to log in and to add a project. The app gives what it knows and
// what it does as a `GetStartedSource`; a test gives a scripted one.

private let getStartedLogger = Logger(subsystem: "bastion", category: "get-started")

/// Why a command was refused, as the host said it.
public struct GetStartedFailure: Error, Equatable, Sendable {
    public var code: BNErrorCode
    public var message: String

    public init(code: BNErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

/// What the tab reads of the app and asks it to do.
@MainActor
public struct GetStartedSource {
    /// The Macs of the host file, This Mac first.
    public var machines: @MainActor () -> [GetStartedFacts.Machine] = { [] }
    /// Every Mac sent its first state, so its workspaces are known.
    public var loaded: @MainActor () -> Bool = { false }
    /// What a Mac has: its projects, workspaces, GitHub logins and agents.
    public var work: @MainActor (String) -> WorkState? = { _ in nil }
    /// `check_agent` on a Mac, for an agent and an account.
    public var checkAgent: @MainActor (_ hostID: String, _ agentID: String, _ account: String) async throws -> BNAgentStatus = { _, _, _ in
        throw GetStartedFailure(code: .unspecified, message: "no host")
    }
    /// One command on a Mac.
    public var run: @MainActor (_ hostID: String, _ command: BNCommand.OneOf_Body) async -> Result<BNCommandResult.OneOf_Result, GetStartedFailure> = { _, _ in
        .failure(GetStartedFailure(code: .unspecified, message: "no host"))
    }
    /// The terminals of `open_agent_login` that are open now.
    public var agentTerminals: @MainActor () -> Set<String> = { [] }
    /// Part 8's "Add a machine…" (card A926's dialog).
    public var addMachine: @MainActor () -> Void = {}
    /// The agent's login for `account`, the account that the step checked: `open_agent_login`, and its
    /// terminal shows with its line, as the agent menu does it. `nil` once it is open, else why not.
    public var logIn: @MainActor (_ hostID: String, _ agentID: String, _ account: String) async -> GetStartedFailure? = { _, _, _ in nil }
    /// Shows a terminal of the app (the one of a GitHub login).
    public var showTerminal: @MainActor (_ terminalID: String) -> Void = { _ in }
    /// The sheet "Add a project" of a Mac, on "Open a folder" or "Clone from GitHub".
    public var addProject: @MainActor (_ hostID: String, _ clone: Bool) -> Void = { _, _ in }
    /// Puts a text on the pasteboard. An install command is only ever copied.
    public var copy: @MainActor (String) -> Void = { _ in }

    public init() {}
}

/// Where the tab lives: the dock of the window.
@MainActor
public protocol GetStartedDock: AnyObject {
    /// Opens the tab in the chats' group, in front; `alone`, its group fills the window.
    func openGetStarted(_ panel: DockPanel, alone: Bool)
    /// Closes the tab, as its close button does.
    func closeGetStarted()
    var isGetStartedOpen: Bool { get }
    /// The person closed the tab.
    var onGetStartedClosed: (@MainActor () -> Void)? { get set }
}

@MainActor
public final class GetStartedController {
    public static let panelID = "getstarted"
    /// Set once the setup was seen through, or its tab closed: the first
    /// start of the app shows the tab only when it is not set.
    public static let doneKey = "bastion.getStarted.done"

    public let view = GetStartedView()
    weak var app: AppModel?
    var sleepRow: DashboardMachineSleep?
    let machineDetails = DashboardMachineLoad()
    var tailnet: GetStartedTailnet?
    private(set) var firstWorkspace: GetStartedFirstWorkspace?
    var branchCommit: GetStartedBranchCommit?
    private let projectReviewVisit = UUID()
    public private(set) var model = GetStartedModel()
    public var source = GetStartedSource() {
        didSet { refresh() }
    }
    public weak var dock: (any GetStartedDock)? {
        didSet {
            dock?.onGetStartedClosed = { [weak self] in self?.closedByPerson() }
        }
    }
    private let defaults: UserDefaults?
    /// The first start was looked at: the tab opened, or was not wanted.
    public private(set) var decided = false
    /// A first start with no workspace opens the tab (`AppConfig.opensGetStarted`).
    public var opensAtFirstStart = true
    /// Card A962. Plays the one-minute tour: "Start the tour" is on while it is set.
    public var onStartTour: (@MainActor () -> Void)? {
        didSet { view.tourIsBuilt = onStartTour != nil }
    }
    /// The answers of `check_agent`, by Mac and tool.
    private var statuses: [String: [GetStartedToolID: BNAgentStatus]] = [:]
    /// The account that each check asked about, by Mac and tool: "Log in" logs in that one (card A940b).
    private var checkedAccounts: [String: [GetStartedToolID: String]] = [:]
    private var checkedLogins: [String: [GetStartedToolID: GetStartedFacts.Login]] = [:]

    private func loginTarget(_ tool: GetStartedToolID, on hostID: String) -> GetStartedFacts.Login? {
        let machines = source.machines().filter { $0.id == hostID }
        guard machines.count == 1, let machine = machines.first, machine.isReady,
              machine.id.utf8.elementsEqual(hostID.utf8) else { return nil }
        let work = source.work(hostID)
        let organization = work?.organizations.first
        let account = tool.isAgent ? Self.account(of: tool.rawValue, in: work) : ""
        let accountID = tool.isAgent ? organization?.accounts.first { $0.agent == tool.rawValue }?.accountID : organization?.gitLoginID
        let mac = LiveMachineTarget.resolve(hostID, in: app)
        let generation = app?.dashboardGeneration(hostID)
        let epoch = app?.hosts[hostID]?.state.epoch
        if app != nil, mac == nil || generation == nil || epoch == nil || work == nil { return nil }
        return .init(machine: machine, organizationID: organization?.organizationID, created: organization?.createdMs,
                     account: Data(account.utf8), accountID: accountID, gitLogins: tool == .gh ? work?.gitLogins ?? [] : [],
                     generation: generation, connection: mac.map { ObjectIdentifier($0.connection) }, epoch: epoch)
    }

    private func canLogIn(_ target: GetStartedFacts.Login, tool: GetStartedToolID) -> Bool {
        let id = target.machine.id
        guard model.progress.current == .tools, model.chosen == target.machine,
              model.progress.chosenMachine == (target.machine.isLocal ? nil : id),
              loginTarget(tool, on: id) == target else { return false }
        if tool.isAgent {
            guard checkedLogins[id]?[tool] == target, let account = checkedAccounts[id]?[tool],
                  target.account.elementsEqual(account.utf8) else { return false }
        } else if githubMissing.contains(id) { return false }
        guard let dock = dock as? DockAppHost else { return app == nil }
        if let app {
            guard app.getStarted === self, !app.stopping, (app.host as? DockAppHost) === dock,
                  !app.anySheetOpen() else { return false }
        }
        guard let window = view.window, dock.window === window,
              dock.isGetStartedOpen, dock.controller.dock.panel(Self.panelID)?.view === view,
              dock.controller.dock.model.group(holding: Self.panelID)?.active == Self.panelID,
              !view.isHiddenOrHasHiddenAncestor, !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
              !dock.controller.palette.isOpen, !dock.controller.root.hasSheet,
              dock.controller.dock.draggedPanel == nil, dock.controller.dock.renaming == nil,
              TourPresenter.current == nil, window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        return true
    }

    func offerClaudeLogin(_ target: GetStartedFacts.Login) {
        guard model.facts.claudeLogin == target, canLogIn(target, tool: .claude) else { return }
        send(.logIn(.claude))
    }

    func offerLogin(_ tool: GetStartedToolID, target: GetStartedFacts.Login, from button: GSButton) {
        let current: @MainActor () -> Bool = { [weak self, weak button] in
            guard let self, let button, self.view.containsLogin(button),
                  self.model.facts.signedOutLogins[tool] == target, self.canLogIn(target, tool: tool) else { return false }
            if self.app == nil { return true }
            return button.window?.isVisible == true && !button.visibleRect.isEmpty && !PageCover.isCovered(button)
        }
        guard current() else { return }
        Task { [weak self] in
            guard let self else { return }
            // Marking the tool as waiting before this check would replace the row on any refresh.
            guard current() else { self.refresh(); return }
            if let login = self.prepareLogin(tool, on: target.machine.id) { await login() }
        }
    }
    /// Why a check failed, by Mac and tool.
    private var failures: [String: [GetStartedToolID: String]] = [:]
    /// The checks asked and not answered, as "<host>/<tool>".
    private var asking: Set<String> = []
    /// The tools whose login runs in a terminal now, by Mac.
    private var waiting: [String: Set<GetStartedToolID>] = [:]
    /// The GitHub login that the tab made on each Mac, and its terminal.
    private var githubLogin: [String: (loginID: String, terminalID: String)] = [:]
    private struct GitHubRecipient: Equatable {
        let machine: GetStartedFacts.Machine
        let mac: LiveMachineTarget?
        let generation: Int?
        let epoch: UInt32?
        let organizationID: String
        let created: UInt64
        let previousLogin: String
    }

    private struct GitHubAssignment {
        let recipient: GitHubRecipient
        var login: BNGitLogin?
        var seen = false
        var account: String?
    }

    private var loginForOrganization: [String: GitHubAssignment] = [:]
    /// The Macs whose `gh` was looked for with `check_git_login`, and those where it is missing.
    private var githubChecked: Set<String> = []
    private var githubMissing: Set<String> = []
    /// One object per attempt. A late reply cannot supply the terminal for a new attempt.
    final class AgentLogin {
        let account: String
        var terminalID: String?

        init(account: String) { self.account = account }
    }

    private var agentLogins: [String: [GetStartedToolID: AgentLogin]] = [:]
    private var agentTerminals: Set<String> = []

    func agentLogin(on hostID: String, agentID: String, account: String) -> AgentLogin? {
        guard let tool = GetStartedToolID(rawValue: agentID), let attempt = agentLogins[hostID]?[tool],
              attempt.account.utf8.elementsEqual(account.utf8) else { return nil }
        return attempt
    }

    /// The Macs before "Add a machine…": a new one becomes the chosen Mac.
    private var machinesBeforeAdd: Set<String>?

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        view.owner = self
        view.onAction = { [weak self] action in self?.send(action) }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
                     NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(commitContextChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: nil)
    }

    public var isOpen: Bool { dock?.isGetStartedOpen ?? false }

    /// The panel of the dock: the view, on the lit work color.
    public var panel: DockPanel {
        DockPanel(id: Self.panelID, title: GetStartedText.tabTitle, isWork: true, view: view)
    }

    /// Help → Get Started: the tab comes back, in front, as it was left.
    public func show() {
        decided = true
        refresh()
        dock?.openGetStarted(panel, alone: false)
        refreshBranchCommit()
    }

    @objc private func styleChanged(_ note: Notification) {
        // After the window put the new theme in `Theme.style`.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.view.applyColors() }
        }
    }

    // MARK: Following the app

    /// Reads the app again: after each change of its state. The first time
    /// every Mac is known, a first start with no workspace opens the tab.
    public func refresh() {
        let machines = source.machines()
        var probe = model
        probe.facts.machines = machines
        // The machine that "Add a machine…" added is the chosen one.
        if let before = machinesBeforeAdd, let added = machines.first(where: { !$0.isLocal && !before.contains($0.id) }) {
            machinesBeforeAdd = nil
            probe.choose(added.id)
            model.progress = probe.progress
        }
        followLogins()
        var facts = GetStartedFacts()
        facts.machines = machines
        facts.loaded = source.loaded()
        facts.workspaceCount = machines.reduce(0) { $0 + (source.work($1.id).map(WorkController.withoutChief)?.workspaces.count ?? 0) }
        let chosen = probe.chosen
        if let chosen {
            let work = source.work(chosen.id)
            // Part 30, card A3001: Chief's project is not the owner's first project.
            let projects = (work.map(WorkController.withoutChief)?.projects ?? []).sorted { ($0.createdMs, $0.projectID) < ($1.createdMs, $1.projectID) }
            facts.projects = projects.map {
                GetStartedFacts.Project(name: $0.name, folder: $0.folderName, origin: Self.origin($0.originURL))
            }
            if let work, let project = projects.last {
                projectStatus(project, on: chosen, work: work, facts: &facts)
            }
            for tool in GetStartedToolID.allCases {
                facts.tools[tool] = state(of: tool, on: chosen, work: work)
                if let version = statuses[chosen.id]?[tool]?.version, !version.isEmpty { facts.toolVersions[tool] = version }
                let optional = tool == .claude && facts.tools[tool]?.isReady == true && statuses[chosen.id]?[tool]?.login == .unknown
                guard optional || facts.tools[tool] == .signedOut, let target = loginTarget(tool, on: chosen.id),
                      !tool.isAgent || checkedLogins[chosen.id]?[tool] == target else { continue }
                if let status = statuses[chosen.id]?[tool] {
                    guard status.agentID == tool.rawValue,
                          status.account.isEmpty || target.account.elementsEqual(status.account.utf8) else { continue }
                }
                if optional { facts.claudeLogin = target } else { facts.signedOutLogins[tool] = target }
            }
            if chosen.isReady { askChecks(on: chosen.id, work: work) }
        }
        model.update(facts)
        if !decided, facts.loaded {
            decided = true
            if opensAtFirstStart, defaults?.bool(forKey: Self.doneKey) != true, facts.workspaceCount == 0 { dock?.openGetStarted(panel, alone: true) }
        }
        let target = GetStartedFirstWorkspace(self)
        if view.model != model || target != firstWorkspace {
            firstWorkspace = target
            view.show(model)
        }
        refreshSleep()
        refreshTailnet()
        refreshBranchCommit()
    }

    private func projectStatus(_ project: BNProject, on machine: GetStartedFacts.Machine,
                               work: WorkState, facts: inout GetStartedFacts) {
        guard let app, let (_, space, _) = projectBranch(project, on: machine, work: work, facts: facts) else { return }
        facts.projectBranch = space.branch
        // Only the already watched workspace can have verified counts for this connection and epoch.
        guard let selected = app.work.selected, selected.hostID == machine.id,
              selected.workspace == space, selected.workspace.branch.utf8.elementsEqual(space.branch.utf8),
              selected.project == project else { return }
        facts.projectChanges = app.review.feedReview(for: selected, visit: projectReviewVisit)?.changes
    }

    func projectBranch(_ project: BNProject, on machine: GetStartedFacts.Machine, work: WorkState,
                       facts: GetStartedFacts) -> (LiveMachineTarget, BNWorkspace, BranchHistory.Request)? {
        guard let app, app.getStarted === self, machine.isReady,
              model.progress.chosenMachine.map({ $0.utf8.elementsEqual(machine.id.utf8) }) ?? machine.isLocal,
              facts.machines.count(where: { $0.id == machine.id }) == 1,
              let live = LiveMachineTarget.resolve(machine.id, in: app), !live.welcome.isEmpty,
              live.record.name.utf8.elementsEqual(machine.name.utf8), live.record.isLocal == machine.isLocal,
              let host = app.hosts[machine.id], host.work == work, host.state.epoch != nil,
              app.work.isConnected(machine.id), project.createdMs > 0,
              work.projects.count(where: { $0.projectID == project.projectID }) == 1 else { return nil }
        let matches = work.workspaces.filter { $0.projectID == project.projectID }
        guard matches.count == 1, let space = matches.first,
              work.workspaces.count(where: { $0.workspaceID == space.workspaceID }) == 1,
              let request = BranchHistory.Request(workspace: space, project: project),
              !ToolCallText.sensitive(space.branch),
              space.branch.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .format }) else { return nil }
        return (live, space, request)
    }

    /// "github.com/owner/name" of an origin, for people.
    static func origin(_ url: String) -> String {
        var text = url
        for prefix in ["https://", "http://", "ssh://", "git@"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if text.hasSuffix(".git") { text.removeLast(4) }
        return text.replacingOccurrences(of: "github.com:", with: "github.com/")
    }

    private func state(of tool: GetStartedToolID, on machine: GetStartedFacts.Machine, work: WorkState?) -> GetStartedToolState {
        let hostID = machine.id
        if tool == .gh {
            let logins = work?.gitLogins ?? []
            if let login = logins.first(where: { $0.state == .loggedIn }) {
                return .ready(detail: login.account.isEmpty ? "Logged in" : "Logged in, \(login.account)")
            }
            // From "Log in" until the terminal of the login ends.
            if waiting[hostID]?.contains(.gh) == true { return .inTerminal }
            if githubMissing.contains(hostID) { return .missing(install: tool.install) }
            return machine.isReady ? .signedOut : .checking
        }
        if waiting[hostID]?.contains(tool) == true { return .inTerminal }
        if let status = statuses[hostID]?[tool] {
            if !status.found { return .missing(install: tool.install) }
            if status.login == .loggedOut { return .signedOut }
            return .ready(detail: status.login == .loggedIn ? "Logged in" : "Found on \(machine.name)")
        }
        if let reason = failures[hostID]?[tool] { return .failed(reason) }
        return .checking
    }

    /// `check_agent` for each agent that has no answer on this Mac, and
    /// `check_git_login` once when its logins are all logged out.
    private func askChecks(on hostID: String, work: WorkState?) {
        for tool in GetStartedToolID.allCases where tool.isAgent {
            let key = "\(hostID)/\(tool.rawValue)"
            guard statuses[hostID]?[tool] == nil, failures[hostID]?[tool] == nil, waiting[hostID]?.contains(tool) != true, !asking.contains(key) else { continue }
            asking.insert(key)
            let account = Self.account(of: tool.rawValue, in: work)
            checkedAccounts[hostID, default: [:]][tool] = account
            checkedLogins[hostID, default: [:]][tool] = loginTarget(tool, on: hostID)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let status = try await self.source.checkAgent(hostID, tool.rawValue, account)
                    self.statuses[hostID, default: [:]][tool] = status
                } catch {
                    getStartedLogger.error("check_agent \(tool.rawValue, privacy: .public) on \(hostID, privacy: .public): \(String(describing: error), privacy: .public)")
                    self.failures[hostID, default: [:]][tool] = Self.text(of: error)
                }
                self.asking.remove(key)
                self.refresh()
            }
        }
        let logins = work?.gitLogins ?? []
        guard !githubChecked.contains(hostID), !logins.isEmpty, !logins.contains(where: { $0.state == .loggedIn }), let login = logins.first else { return }
        githubChecked.insert(hostID)
        checkGitHub(login.gitLoginID, on: hostID)
    }

    /// `check_git_login`: `gh` missing on the Mac answers `NOT_FOUND` with its name.
    private func checkGitHub(_ loginID: String, on hostID: String) {
        var check = BNCheckGitLogin()
        check.gitLoginID = loginID
        Task { [weak self] in
            guard let self else { return }
            if case .failure(let failure) = await self.source.run(hostID, .checkGitLogin(check)) {
                getStartedLogger.error("check_git_login on \(hostID, privacy: .public): \(failure.message, privacy: .public)")
                if Self.isGitHubMissing(failure) { self.githubMissing.insert(hostID) }
            }
            self.refresh()
        }
    }

    /// The engine finds `git` and `gh` together: "the program gh is not in the PATH of the engine".
    static func isGitHubMissing(_ failure: GetStartedFailure) -> Bool {
        failure.code == .notFound && failure.message.contains(" gh ")
    }

    /// The account that a new chat of the agent would get (CONTRACTS-5.md 13.1): the first organization's.
    static func account(of agentID: String, in work: WorkState?) -> String {
        var entry = work?.agents.first { $0.agentID == agentID } ?? BNAgent()
        if entry.agentID.isEmpty {
            entry.agentID = agentID
            entry.kind = agentID == "codex" ? .codex : .claude
        }
        return AgentChoices.account(forNewChat: entry, accounts: work?.organizations.first?.accounts ?? [])
    }

    static func text(of error: any Error) -> String {
        if let failure = error as? GetStartedFailure { return failure.message }
        if let error = error as? CommandError { return error.message }
        return "\(error)"
    }

    /// A login terminal that closed: its agent is asked again. A GitHub
    /// login whose terminal ended is checked once, to find a missing `gh`.
    private func followLogins() {
        let open = source.agentTerminals()
        // Standalone sources only report the set. The app supplies the exact ID before presenting it.
        if app == nil, open.count == 1, let id = open.first, !agentTerminals.contains(id) {
            let pending = agentLogins.values.flatMap(\.values)
            if pending.count == 1, let only = pending.first, only.terminalID == nil { only.terminalID = id }
        }
        agentTerminals = open
        for (hostID, logins) in agentLogins {
            for (tool, attempt) in logins {
                guard let id = attempt.terminalID, !open.contains(id) else { continue }
                agentLogins[hostID]?[tool] = nil
                statuses[hostID]?[tool] = nil
                failures[hostID]?[tool] = nil
                waiting[hostID]?.remove(tool)
            }
        }
        for (hostID, made) in githubLogin {
            guard let login = source.work(hostID)?.gitLogins.first(where: { $0.gitLoginID == made.loginID }) else { continue }
            guard login.terminalID != made.terminalID || login.state == .loggedIn else { continue }
            githubLogin[hostID] = nil
            waiting[hostID]?.remove(.gh)
            if login.state != .loggedIn { checkGitHub(login.gitLoginID, on: hostID) }
        }
        giveLoginsToOrganizations()
    }

    // The first organization is chosen only at the start. While the terminal is open
    // the list can change, or a reconnect can replace the host behind the same ID.
    private func recipient(on hostID: String, in work: WorkState, id: String) -> (GitHubRecipient, BNOrganization)? {
        let machines = source.machines().filter { $0.id == hostID }
        guard machines.count == 1, let machine = machines.first, machine.isReady,
              !id.isEmpty, work.organizations.count(where: { $0.organizationID == id }) == 1,
              let organization = work.organizations.first(where: { $0.organizationID.utf8.elementsEqual(id.utf8) }),
              organization.createdMs > 0, organization.gitLoginID.isEmpty || !work.gitLogins.contains(where: {
                  $0.gitLoginID == organization.gitLoginID
              }) else { return nil }
        let mac = LiveMachineTarget.resolve(hostID, in: app)
        let generation = app?.dashboardGeneration(hostID)
        let epoch = app?.hosts[hostID]?.state.epoch
        if let app {
            guard app.getStarted === self, mac != nil, generation != nil, epoch != nil, BastionID.isValid(id) else { return nil }
        }
        let target = GitHubRecipient(machine: machine, mac: mac, generation: generation, epoch: epoch,
                                     organizationID: id, created: organization.createdMs, previousLogin: organization.gitLoginID)
        return (target, organization)
    }

    private func currentAssignment(_ assignment: GitHubAssignment) -> (BNOrganization, BNGitLogin?)? {
        let target = assignment.recipient
        let hostID = target.machine.id
        guard let work = source.work(hostID), let (live, organization) = recipient(on: hostID, in: work, id: target.organizationID),
              live == target else { return nil }
        guard let made = assignment.login else { return (organization, nil) }
        let matches = work.gitLogins.filter { $0.gitLoginID == made.gitLoginID }
        // The reply may precede the host stream. Once seen, a missing login is a removal.
        if matches.isEmpty && !assignment.seen { return (organization, nil) }
        guard matches.count == 1, let login = matches.first, login.gitLoginID.utf8.elementsEqual(made.gitLoginID.utf8),
              login.name.utf8.elementsEqual(made.name.utf8), login.terminalID.isEmpty || login.terminalID == made.terminalID,
              login.state == .loggedOut || (login.state == .loggedIn && !login.account.contains(where: \.isWhitespace))
        else { return nil }
        if let account = assignment.account, login.state != .loggedIn || !login.account.utf8.elementsEqual(account.utf8) { return nil }
        return (organization, login)
    }

    private func giveLoginsToOrganizations() {
        for (hostID, assignment) in loginForOrganization {
            guard let (_, login) = currentAssignment(assignment) else {
                loginForOrganization[hostID] = nil
                continue
            }
            guard let login else { continue }
            loginForOrganization[hostID]?.seen = true
            guard login.state == .loggedIn, assignment.account == nil else { continue }
            loginForOrganization[hostID]?.account = login.account
            Task { [weak self] in
                guard let self, let pending = self.loginForOrganization[hostID], pending.account == login.account,
                      pending.login == assignment.login, pending.recipient == assignment.recipient else { return }
                self.loginForOrganization[hostID] = nil
                // Re-read the whole row so an intervening settings edit is preserved.
                guard let (latest, _) = self.currentAssignment(pending) else { return }
                var update = BNUpdateOrganization()
                update.organization = latest
                update.organization.gitLoginID = login.gitLoginID
                if case .failure(let failure) = await self.source.run(hostID, .updateOrganization(update)) {
                    getStartedLogger.error("update_organization on \(hostID, privacy: .public), to give it its GitHub login: \(failure.message, privacy: .public)")
                }
            }
        }
    }

    // MARK: What the person does

    public func send(_ action: GetStartedAction) {
        let hostID = model.chosen?.id
        switch action {
        case .next:
            if model.isFinished { return }
            model.next()
        case .skip:
            model.skip()
        case .back:
            model.back()
        case .open(let step):
            model.open(step)
        case .choose(let machineID):
            model.choose(machineID)
        case .addMachine:
            clearTailnet()
            machinesBeforeAdd = Set(source.machines().map(\.id))
            source.addMachine()
        case .logIn(let tool):
            guard let hostID, let login = prepareLogin(tool, on: hostID) else { return }
            Task { await login() }
            return
        case .checkAgain:
            guard let hostID else { return }
            statuses[hostID] = nil
            failures[hostID] = nil
            agentLogins[hostID] = nil
            waiting[hostID] = waiting[hostID]?.filter { !$0.isAgent }
            githubChecked.remove(hostID)
            githubMissing.remove(hostID)
        case .copy(let text):
            source.copy(text)
        case .openFolder:
            guard let hostID else { return }
            source.addProject(hostID, false)
        case .clone:
            guard let hostID else { return }
            source.addProject(hostID, true)
        case .skipTour:
            defaults?.set(true, forKey: Self.doneKey)
            dock?.closeGetStarted()
        case .startTour:
            // Card A962. The setup is seen through; its tab closes into the tour's chat.
            defaults?.set(true, forKey: Self.doneKey)
            dock?.closeGetStarted()
            onStartTour?()
        }
        refresh()
    }

    private func prepareLogin(_ tool: GetStartedToolID, on hostID: String) -> (@MainActor () async -> Void)? {
        guard waiting[hostID, default: []].insert(tool).inserted else { return nil }
        let login = tool.isAgent ? logIn(tool, on: hostID) : logInGitHub(on: hostID)
        refresh()
        return login
    }

    /// The login terminal of an agent for the account its check asked about,
    /// so the check after the login asks about the account that logged in.
    private func logIn(_ tool: GetStartedToolID, on hostID: String) -> @MainActor () async -> Void {
        let account = checkedAccounts[hostID]?[tool] ?? Self.account(of: tool.rawValue, in: source.work(hostID))
        let optionalLogin = tool == .claude ? model.facts.claudeLogin : nil
        let attempt = AgentLogin(account: account)
        agentLogins[hostID, default: [:]][tool] = attempt
        return { [weak self] in
            guard let self, self.agentLogins[hostID]?[tool] === attempt else { return }
            if let optionalLogin, !self.canLogIn(optionalLogin, tool: tool) {
                self.agentLogins[hostID]?[tool] = nil
                self.waiting[hostID]?.remove(tool)
                self.refresh()
                return
            }
            if let failure = await self.source.logIn(hostID, tool.rawValue, account) {
                getStartedLogger.error("open_agent_login \(tool.rawValue, privacy: .public) on \(hostID, privacy: .public): \(failure.message, privacy: .public)")
                guard self.agentLogins[hostID]?[tool] === attempt else { return }
                self.agentLogins[hostID]?[tool] = nil
                self.waiting[hostID]?.remove(tool)
                self.refresh()
            }
        }
    }

    /// `create_git_login`: the host opens the terminal "GitHub login", where
    /// the owner types `gh auth login` (CONTRACTS-2.md section 7).
    private func logInGitHub(on hostID: String) -> @MainActor () async -> Void {
        let work = source.work(hostID)
        let existing = Set((work?.gitLogins ?? []).map(\.gitLoginID))
        let taken = Set((work?.gitLogins ?? []).map { $0.name.lowercased() })
        loginForOrganization[hostID] = nil
        if let work, let id = work.organizations.first?.organizationID, let (target, _) = recipient(on: hostID, in: work, id: id) {
            loginForOrganization[hostID] = GitHubAssignment(recipient: target)
        }
        var create = BNCreateGitLogin()
        create.name = (["GitHub"] + (2...9).map { "GitHub \($0)" }).first { !taken.contains($0.lowercased()) } ?? "GitHub \(taken.count + 1)"
        return { [weak self] in
            guard let self else { return }
            switch await self.source.run(hostID, .createGitLogin(create)) {
            case .success(.gitLogin(let login)):
                self.githubLogin[hostID] = (login.gitLoginID, login.terminalID)
                if !login.gitLoginID.isEmpty, !existing.contains(login.gitLoginID), !login.terminalID.isEmpty,
                   login.name == create.name, self.app == nil || BastionID.isValid(login.gitLoginID) {
                    self.loginForOrganization[hostID]?.login = login
                } else {
                    self.loginForOrganization[hostID] = nil
                }
                self.source.showTerminal(login.terminalID)
            case .success:
                self.loginForOrganization[hostID] = nil
                getStartedLogger.error("create_git_login on \(hostID, privacy: .public): an answer with no login")
                self.waiting[hostID]?.remove(.gh)
            case .failure(let failure):
                self.loginForOrganization[hostID] = nil
                getStartedLogger.error("create_git_login on \(hostID, privacy: .public): \(failure.message, privacy: .public)")
                self.waiting[hostID]?.remove(.gh)
                if Self.isGitHubMissing(failure) { self.githubMissing.insert(hostID) }
            }
            self.refresh()
        }
    }

    /// The tab was closed by its close button: it does not open by itself again.
    private func closedByPerson() {
        refreshBranchCommit(closing: true)
        clearTailnet()
        defaults?.set(true, forKey: Self.doneKey)
    }
}

/// The dock of the app holds the tab.
extension DockAppHost: GetStartedDock {}
