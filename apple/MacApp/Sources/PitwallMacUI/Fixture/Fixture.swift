import AppKit
import PitwallKit

/// The sample data of the fixture mode: the app with no engine, for
/// screenshots and for a look by a person (ARCHITECTURE.md section 10,
/// "Agents verify their own UI work").
public enum Fixture {
    /// The model of `Resources/Fixtures/fixture.json`.
    public static func shellModel() throws -> ShellModel {
        let url = try resource("fixture", "json")
        return try JSONDecoder().decode(ShellModel.self, from: Data(contentsOf: url))
    }

    /// The bytes of a terminal recording and its size in cells.
    public static func recording(_ name: String) throws -> (bytes: Data, cols: Int, rows: Int) {
        struct Meta: Decodable {
            var cols: Int
            var rows: Int
        }
        let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: resource(name, "json")))
        return (try Data(contentsOf: resource(name, "bin")), meta.cols, meta.rows)
    }

    public struct Missing: Error, CustomStringConvertible {
        public var name: String
        public var description: String { "no fixture file \(name)" }
    }

    static func resource(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            throw Missing(name: "\(name).\(ext)")
        }
        return url
    }
}

// Card A16. The sample data of part 2: two organizations, three projects and
// five workspaces in different states, on the host "home" of `fixture.json`.

extension Fixture {
    /// What `--panel` can open over the window.
    public enum Panel: String, CaseIterable, Sendable {
        /// The full list of workspaces.
        case list
        /// The sheet "Add a project".
        case add
        /// The settings of a project.
        case project
        /// The settings of an organization.
        case organization
    }

    /// The host of `fixture.json` that has the sample projects.
    public static let workHostID = "home"
    /// The sample workspace that the window shows first.
    public static let workspaceID = "w-caracas"

    /// The sample projects and workspaces.
    public static func workState() -> WorkState {
        var state = WorkState()
        state.gitLogins = [login("l1", "Personal", account: "marc-dev"), login("l2", "Fitfight", account: "fitfight-team")]
        state.organizations = [
            organization("o1", "Personal", login: "l1", created: 1),
            organization("o2", "Fitfight", login: "l2", created: 2),
        ]
        state.projects = [
            project("p-fitfight", "fitfight", organization: "o2", kind: .git),
            project("p-ide", "ide", organization: "o1", kind: .git),
            project("p-notes", "notes", organization: "o1", kind: .folder),
        ]
        state.workspaces = [
            workspace("w-caracas", project: "p-fitfight", name: "caracas", branch: "marc/caracas", state: .ready, port: 41010, created: 1),
            workspace("w-lisbon", project: "p-fitfight", name: "lisbon", branch: "marc/lisbon", state: .creating, step: .copy, created: 2),
            workspace(
                "w-osaka", project: "p-fitfight", name: "osaka", branch: "marc/osaka", state: .failed, step: .shared,
                error: "git tracks data/cache", created: 3),
            workspace("w-nairobi", project: "p-ide", name: "nairobi", branch: "nairobi", state: .ready, port: 41020, created: 4),
            workspace("w-notes", project: "p-notes", name: "notes", branch: "", state: .ready, created: 5),
        ]
        return state
    }

    /// The window of the fixture mode: the shell of `fixture.json` with the
    /// sample workspaces in its rail, and with `panel` open over it.
    @MainActor
    public static func window(drawer: DrawerKind? = nil, panel: Panel? = nil) throws -> FixtureWindow {
        var model = try shellModel()
        model.drawer = drawer
        let window = FixtureWindow(model: model)
        window.work.railClick(workspaceID)
        if let panel {
            window.open(panel)
        }
        return window
    }

    private static func login(_ id: String, _ name: String, account: String) -> PWGitLogin {
        var login = PWGitLogin()
        login.gitLoginID = id
        login.name = name
        login.account = account
        login.state = .loggedIn
        return login
    }

    private static func organization(_ id: String, _ name: String, login: String, created: UInt64) -> PWOrganization {
        var organization = PWOrganization()
        organization.organizationID = id
        organization.name = name
        organization.gitLoginID = login
        organization.createdMs = created
        if id == "o2" {
            organization.gitName = "Marc"
            organization.gitEmail = "marc@fitfight.example"
            organization.accounts = [("claude", "Claude Max 1"), ("claude", "Claude Max 2"), ("codex", "Codex Pro")].enumerated().map { index, pair in
                var account = PWAgentAccount()
                account.accountID = "a\(index + 1)"
                account.agent = pair.0
                account.name = pair.1
                return account
            }
        }
        return organization
    }

    private static func project(_ id: String, _ name: String, organization: String, kind: PWProjectKind) -> PWProject {
        var project = PWProject()
        project.projectID = id
        project.name = name
        project.folderName = name
        project.organizationID = organization
        project.kind = kind
        project.settings.baseBranch = "main"
        project.settings.copyList = [".env*"]
        if id == "p-fitfight" {
            project.settings.copyList = [".env*", "config/local.json"]
            project.settings.sharedFolders = ["data/cache"]
            project.settings.setupCommand = "npm install"
            project.settings.rebuildable = ["dist"]
            project.settingsSource = .file
            project.setupApproved = true
            project.branchPrefix = "marc/"
        } else {
            project.settingsSource = .engine
        }
        return project
    }

    private static func workspace(
        _ id: String, project: String, name: String, branch: String, state: PWWorkspaceState, step: PWWorkspaceStep = .setup,
        error: String = "", port: UInt32 = 0, created: UInt64
    ) -> PWWorkspace {
        var workspace = PWWorkspace()
        workspace.workspaceID = id
        workspace.projectID = project
        workspace.name = name
        workspace.branch = branch
        workspace.state = state
        workspace.step = step
        if !error.isEmpty {
            workspace.error.message = error
        }
        workspace.portBase = port
        workspace.createdMs = created
        return workspace
    }

    /// The sheet "Add a project" as the host "home" would fill it.
    fileprivate static func addProjectModel(_ state: WorkState) -> AddProjectModel {
        var model = AddProjectModel()
        model.organizations = state.organizations
        model.organizationID = "o2"
        model.logins = state.gitLogins
        model.loginID = "l2"
        var list = PWFolderList()
        list.crumbs = ["Users", "marc", "Code"]
        list.folderToken = "code"
        list.parentToken = "home"
        list.entries = [
            ("fitfight", true, true), ("ide", true, true), ("notes", false, true), ("pitwall-site", true, false), ("scratch", false, false),
        ].map { name, isGit, isProject in
            var entry = PWFolderEntry()
            entry.folderToken = "folder-\(name)"
            entry.name = name
            entry.isGit = isGit
            entry.isProject = isProject
            return entry
        }
        model.picker.show(list)
        model.picker.selectedToken = "folder-pitwall-site"
        return model
    }
}

/// The shell of the fixture mode with the controller of part 2 behind it.
/// No host: a command of a sheet answers "no connection to this host".
@MainActor
public final class FixtureWindow {
    public let shell: FocusShellView
    public let work: WorkController
    private var model: ShellModel
    private let state = Fixture.workState()

    init(model: ShellModel) {
        self.model = model
        shell = FocusShellView(model: model)
        work = WorkController(shell: shell)
        let hosts = model.hosts.map { chip in
            WorkHost(chip: chip, work: chip.id == Fixture.workHostID ? state : WorkState())
        }
        work.hosts = { hosts }
        work.changed = { [weak self] in self?.refresh() }
        work.notice = { text in NSLog("Pitwall: %@", text) }
        shell.onAction = { [weak self] action in self?.handle(action) }
        refresh()
    }

    /// Opens the list, or the list with one sheet over it: a sheet is
    /// always opened from the list.
    public func open(_ panel: Fixture.Panel) {
        if !work.isListOpen {
            work.toggleList()
        }
        switch panel {
        case .list:
            break
        case .add:
            work.open(.addProject(Fixture.addProjectModel(state)), onHost: Fixture.workHostID)
        case .project:
            work.send(WorkspaceListAction.projectSettings(projectID: "p-fitfight"))
        case .organization:
            work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        }
    }

    private func handle(_ action: ShellAction) {
        switch action {
        case .selectTab(let id): model.selectedTabID = id
        case .toggleDrawer(let kind): model.drawer = model.drawer == kind ? nil : kind
        case .closeDrawer: model.drawer = nil
        case .selectRailItem(let id): work.railClick(id)
        case .railButton: work.toggleList()
        case .addTab, .search: break
        }
        refresh()
    }

    private func refresh() {
        let decorated = work.decorate(model)
        if shell.model != decorated {
            shell.model = decorated
        }
        work.render()
    }
}
