import AppKit
import Combine
import BastionKit

// Card A16 (lead). The views of part 2 joined to the hosts: which workspace
// is selected, the list panel, the sheets and their commands, and the bar of
// a workspace that is not ready. `AppModel` owns one controller and gives it
// the hosts. The fixture mode gives it sample data. CONTRACTS-2.md section 5,
// ARCHITECTURE.md section 20.

/// The identifiers of the views that this card adds, for tests.
public enum WorkShellID {
    /// The panel with the full list.
    public static let panel = "work.panel"
    /// One host chip at the top of the panel.
    public static func host(_ id: String) -> String { "work.host.\(id)" }
    /// The dimmed backdrop of a sheet. It exists only while a sheet is open.
    public static let sheet = "work.sheet"
    public static let discardText = "discard.text"
    public static let discardCancel = "discard.cancel"
    public static let discardConfirm = "discard.confirm"
}

/// The numbers of the panel and of the sheets.
enum WorkMetric {
    // Wide enough for a failed row: its step text beside "Try again" and "Discard".
    static let panelWidth: CGFloat = 360
    static let sheetRadius: CGFloat = 12
    static let discardSize = NSSize(width: 460, height: 124)
}

/// What the controller knows about one host.
public struct WorkHost: Equatable, Sendable {
    public var chip: HostChip
    public var work: WorkState

    public init(chip: HostChip, work: WorkState) {
        self.chip = chip
        self.work = work
    }
}

/// The repository and the place from which the owner opened the menu.
struct SidebarWorkspaceTarget: Equatable {
    let host: String
    let link: ObjectIdentifier
    let repository: BNProject
    let filter: String?
    let selectedHost: String?
    let selectedWorkspace: String?
    let sidebarVisit: Int
    let home: Bool
    let chief: Bool
    let page: DashboardPageID?
    let visit: Int?
}

/// A reused project or organization ID need not refer to the item that was displayed.
struct SidebarProjectRecord: Equatable {
    let created: UInt64
    let organization: String
    let ownerCreated: UInt64?
    let ownerName: String?
    let name: String
    let kind: BNProjectKind

    init?(_ project: BNProject, owners: [BNOrganization]) {
        guard owners.count <= 1, !project.chief else { return nil }
        created = project.createdMs
        organization = project.organizationID
        ownerCreated = owners.first?.createdMs
        ownerName = owners.first?.name
        name = project.name
        kind = project.kind
    }
}

/// The organization can come from an explicit filter or the workspace selected in All projects.
struct SidebarProjectTarget: Equatable {
    let addition: HomeRepositoryTarget
    let project: BNProject?
    let selectedHost: String?
    let workspace: String?
    let workspaceCreated: UInt64?
    let visit: Int
}

/// The selected workspace, with its project and its host.
public struct WorkSelection: Equatable, Sendable {
    public var hostID: String
    public var workspace: BNWorkspace
    public var project: BNProject?
}

/// Why a command did not work: the text of the host, or of the connection.
struct CommandFailure: Error, Equatable {
    var message: String
}

/// Card A927. A project of a host, as the Settings window's Projects page names it.
public struct ProjectSettingsRef: Hashable, Sendable {
    public var hostID: String
    public var projectID: String

    public init(hostID: String, projectID: String) {
        self.hostID = hostID
        self.projectID = projectID
    }
}

/// Card A927. The Settings window's Projects page (card A949: and its Account page) draws again at each change of the hosts (`render`) and of what
/// it shows of a project (`send(_: ProjectSettingsAction)`).
@MainActor
public final class WorkController: ObservableObject {
    /// The sheet over the window. One at a time.
    public enum Sheet: Equatable, Sendable {
        case addProject(AddProjectModel)
        /// The question before `discard_workspace`.
        case discard(workspaceID: String)
    }

    private let shell: any WorkShell

    /// The hosts in their order, with what each said about its work.
    var hosts: @MainActor () -> [WorkHost] = { [] }
    /// The connection to a host. `nil`: there is none.
    var connection: @MainActor (String) -> Connection? = { _ in nil }
    /// Called after each change: the owner draws the shell again and calls `render`.
    var changed: @MainActor () -> Void = {}
    var notice: @MainActor (String) -> Void = { _ in }
    /// Selects the tab of this terminal as soon as it exists.
    var showTerminal: @MainActor (String) -> Void = { _ in }
    /// Gives the keyboard back to the terminal after a sheet.
    var focusTerminal: @MainActor () -> Void = {}
    let machineTerminal = DashboardMachineTerminal()
    /// True while the chat has its own sheet over the window (card A23):
    /// this controller then leaves the sheet of the shell alone.
    var chatSheetIsOpen: @MainActor () -> Bool = { false }
    /// Card A35, round 3. The archived workspaces of the host of the list,
    /// for the group "Archived" under it, and what its buttons do.
    var archivedRows: @MainActor (_ hostID: String) -> [ArchivedRow] = { _ in [] }
    var archivedAction: @MainActor (_ action: ArchivedListAction, _ hostID: String) -> Void = { _, _ in }
    /// "Try again" of an archive that stopped at a step.
    var retryArchive: @MainActor (_ workspaceID: String, _ hostID: String) -> Void = { _, _ in }
    /// What opens the archive of a workspace of the list, in front or not. `nil`: it cannot be archived now.
    var archive: @MainActor (_ workspaceID: String, _ hostID: String) -> (@MainActor () -> Void)? = { _, _ in nil }
    /// The archive that can still be undone, for the line at the end of the list, and its "Undo".
    var heldArchive: @MainActor () -> ArchiveController.Held? = { nil }
    var undoArchive: @MainActor () -> Void = {}
    /// Card A806. The bar of a selected workspace in `MOVING`
    /// (`MoveBarModel`), or `nil`; and what its buttons do.
    var moveBar: @MainActor (WorkSelection) -> MoveBarModel? = { _ in nil }
    var moveBarAction: @MainActor (_ button: MoveBarButton, _ selection: WorkSelection) -> Void = { _, _ in }
    /// Card A806. The name of the record whose `Welcome.host_id` is this
    /// one, for the line of a `MOVED` row.
    var hostName: @MainActor (_ hostID: String) -> String? = { _ in nil }
    /// Card A926. The menu of a machine at the top of the list (its right
    /// click), and of a row of the list: part 8's items. `nil`: none.
    var hostMenu: @MainActor (_ hostID: String) -> NSMenu? = { _ in nil }
    var rowMenu: @MainActor (_ workspaceID: String, _ hostID: String) -> NSMenu? = { _, _ in nil }
    /// Card A1703. True for a machine that is connected now: the machine field of "Add a project" lists those, and
    /// the machine it was opened on. The app gives its connection states; with none given, every machine is.
    var isConnected: @MainActor (_ hostID: String) -> Bool = { _ in true }
    /// Card A1703. The latest steps of the long commands of a host (`HostState.commandSteps`, CONTRACTS-17.md 3.1):
    /// the sheet shows a clone's. The app gives its `host` stream's; with none given, there are none.
    var commandSteps: @MainActor (_ hostID: String) -> [String: BNCommandSteps] = { _ in [:] }
    /// Card A1703. The clock of the steps' times. A test or a picture gives its own.
    var now: @MainActor () -> Date = { Date() }

    /// The workspace that the window shows. `nil`: none, the window shows
    /// the terminals that belong to no workspace.
    public private(set) var selectedWorkspaceID: String?
    /// Part 30, card A3001 (CONTRACTS-30.md 10.2). Chief's workspace while Chief's place is in front: the window
    /// shows it as it shows a selected workspace (`selected`), and the list keeps the workspace that the owner picked,
    /// drawn lighter. `nil`: the place is not in front.
    public private(set) var chiefWorkspace: (hostID: String, workspaceID: String)?
    /// Card A3001. Called when a workspace that the owner picked, or a host, took the place of Chief's workspace:
    /// Chief's place goes. The window's place sets it.
    var chiefReplaced: @MainActor () -> Void = {}
    /// Card A3001. Asks the window for Chief's place: a thread shown from a notification, "Next Unread" or the usage
    /// (`show(workspaceID:onHost:)` with Chief's workspace). The window sets it.
    var chiefAsked: @MainActor () -> Void = {}
    /// The host that the owner picked in the panel.
    private var pickedHostID: String?
    var hostDefaults: UserDefaults?
    private static let lastHostKey = "bastion.sidebar.lastHost"

    /// Choose from the whole host file, independent of which machine answers first.
    func restoreHost(from records: [HostRecord]) {
        guard pickedHostID == nil else { return }
        if let saved = hostDefaults?.string(forKey: Self.lastHostKey), records.contains(where: { $0.id == saved }) {
            pickedHostID = saved
        } else {
            let remote = records.filter { !$0.isLocal }
            if remote.count == 1 { pickedHostID = remote.first?.id }
        }
    }

    /// The host of the last workspace picked: after a move the workspace is
    /// on two hosts, `MOVED` on one of them (card A806).
    private var selectedHostID: String?
    /// True while the panel with the full list is open.
    public private(set) var isListOpen = false
    public private(set) var sheet: Sheet?
    /// The host that the open sheet talks to.
    private var sheetHostID = ""
    /// Counts the sheets, so that an answer for a sheet that is closed
    /// changes nothing.
    private var sheetNumber = 0
    /// Keep the original destination through automatic reads, explicit edits and confirmation.
    private var firstRepositoryScope: (@MainActor () -> Bool)? {
        didSet { if firstRepositoryScope == nil { homeAddition = nil } }
    }
    private var homeAddition: HomeAddition?

    @MainActor private final class HomeAddition {
        weak var model: DashboardModel?
        let appGeneration: Int
        let source: HomeProjectChoice
        var visit: UUID
        let workspaceCreated: UInt64?
        var target: HomeRepositoryTarget
        var login: BNGitLogin?
        var connectionGeneration: Int?
        var assignment: BNOrganization?
        var terminalHost: String?
        weak var resumedOverlay: SheetOverlay?
        var currentList = UUID()
        var currentFolder = UUID()
        var retired = false

        init(_ source: HomeProjectChoice, target: HomeRepositoryTarget, model: DashboardModel, workspace: BNWorkspace?) {
            self.model = model
            appGeneration = model.appGeneration
            self.source = source
            visit = model.overviewVisit
            workspaceCreated = workspace?.createdMs
            self.target = target
            login = target.login
        }
    }
    /// Card A1703. "Log in" of "Add a project": the login whose terminal the owner uses, and the sheet to show again,
    /// on its list, once the login works (CONTRACTS-17.md 4.2 rule 3).
    private var waitingLogin: WaitingLogin?

    private struct WaitingLogin {
        var hostID: String
        var login: BNGitLogin
        var organizationID: String
        var model: AddProjectModel
        var home: HomeAddition?
        var sheet: Int
    }

    private var bar: WorkspaceBarView?
    private var moveBarView: MoveBarView?
    private var panel: WorkPanelView?
    private var warningPreference: UsageWarning?
    private var groupByOwner = false
    private var savingGroups: Set<String> = []
    @Published private(set) var creatingFromHome: AgentsProject.ID?
    @Published private(set) var creatingHomeOrganization: OrganizationRef?
    private var overlay: SheetOverlay?
    /// Card A3202 (CONTRACTS-32.md 5.1). The Mac's look by itself for the projects that need it.
    private lazy var iconMaker = ProjectIconMaker { [weak self] command, hostID in
        guard let self else { return .failure(CommandFailure(message: "no connection to this host")) }
        return await self.runIcon(command, onHost: hostID)
    }

    /// Card A927. Opens the Settings window at a page. A test gives its own, so that no window comes on the screen.
    var openSettings: @MainActor (SettingsPageID) -> Void = { SettingsWindowController.open(page: $0) }
    /// The project that the owner chose for the Projects page (the heading's button, the page's picker), and the
    /// workspace selected then.
    private var settingsChoice: (project: ProjectSettingsRef, workspaceID: String?)?
    /// The project of `notes`.
    private var notesProject: ProjectSettingsRef?
    /// A refused value or an error of the host, by row, for `notesProject` alone.
    private var notes: [String: String] = [:]
    /// Counts the visits of the page, so that the answer of a save made in one before changes nothing.
    private var settingsNumber = 0
    /// Card A927b. The last form sent for each project, until the host has its values: the next change of the
    /// page starts from it, so that a second save made before the host's update never sends the first one's
    /// row back as it was.
    private var settingsSent: [ProjectSettingsRef: SentSettings] = [:]
    /// Counts the saves, so that each answer knows whether it is the last one's.
    private var saveNumber = 0

    /// Card A949. The organization that the owner chose for the Account page (an opener, the page's picker), and
    /// the workspace selected then.
    private var organizationChoice: (organization: OrganizationRef, workspaceID: String?)?
    /// A refused value or an error of the host, by organization, then by row.
    private var organizationNotes: [OrganizationRef: [String: String]] = [:]
    /// The rows whose note is no problem (card A949b: a login made while the owner moved on).
    private var organizationInfo: [OrganizationRef: Set<String>] = [:]
    /// Counts the visits of the Account page: the answer of a command sent in one before shows nothing.
    private var organizationVisit = 0
    /// The last form sent for each organization, until the host has its values (as `settingsSent`).
    private var organizationSent: [OrganizationRef: SentOrganization] = [:]
    private var organizationSaves = 0
    /// Card A949. Brings the app's window in front of the Settings window: "New login" opened its terminal there.
    /// The app sets it; a test gives its own.
    var bringForward: @MainActor () -> Void = {}

    /// A form sent with `update_organization`, as the host has it once saved.
    private struct SentOrganization {
        var form: OrganizationForm
        var number: Int
        /// The organization as its host had it when the form went: once the host's is another one, the host has
        /// sent its update.
        var hostAtSend: BNOrganization
        var inFlight = true
    }

    /// A form sent with `update_project`, as the host has it once saved (`ProjectSettingsForm.asSaved`).
    private struct SentSettings {
        var form: ProjectSettingsForm
        var number: Int
        /// The project as its host had it when the form went: once the host's project is another one, the host
        /// has sent its update, and its project is the newer.
        var hostAtSend: BNProject
        var inFlight = true
    }

    public init(shell: any WorkShell) {
        self.shell = shell
    }

    // MARK: - What the window shows

    /// The selected workspace as its host has it now. `nil` when none is
    /// selected, and until the host names a workspace that was just made.
    public var selected: WorkSelection? {
        let all = hosts()
        // Card A3001: Chief's workspace in front, once its host lists it.
        if let chief = chiefWorkspace, let host = all.first(where: { $0.chip.id == chief.hostID }),
            let workspace = host.work.workspaces.first(where: { $0.workspaceID == chief.workspaceID })
        {
            return WorkSelection(hostID: host.chip.id, workspace: workspace, project: host.work.projects.first { $0.projectID == workspace.projectID })
        }
        guard let id = selectedWorkspaceID else { return nil }
        // After a move the workspace is on two hosts: the host where it was picked comes first.
        for host in all.filter({ $0.chip.id == selectedHostID }) + all.filter({ $0.chip.id != selectedHostID }) {
            // An archived workspace has no folder: the window shows none.
            // It is in the group "Archived" of the list, and shows again
            // when it is restored.
            if let workspace = host.work.workspaces.first(where: { $0.workspaceID == id }), !Self.isArchived(workspace) {
                return WorkSelection(
                    hostID: host.chip.id, workspace: workspace,
                    project: host.work.projects.first { $0.projectID == workspace.projectID })
            }
        }
        return nil
    }

    /// The host whose work the rail and the list show: the one that the
    /// owner picked, else the host of the selected workspace, else the first
    /// host that has a project, else the first host.
    public var currentHostID: String? {
        let all = hosts()
        if let picked = pickedHostID, all.contains(where: { $0.chip.id == picked }) { return picked }
        if let selected { return selected.hostID }
        return (all.first { !$0.work.projects.isEmpty } ?? all.first)?.chip.id
    }

    /// The full list of the current host.
    public var sections: [OrganizationSection] {
        guard let state = work(of: currentHostID) else { return [] }
        // A row that moves or moved says where it is (card A806).
        return WorkspaceMoveRows.apply(WorkspaceList.sections(Self.withoutChief(Self.active(state))), workspaces: state.workspaces) {
            self.hostName($0)
        }
    }

    /// The workspace below another one in the list, else the one above it: it comes to the front when that one is archived.
    func neighbour(of workspaceID: String, onHost hostID: String) -> String? {
        guard hostID == currentHostID else { return nil }
        let rows = sections.flatMap(\.projects).flatMap(\.rows).map(\.id)
        guard let index = rows.firstIndex(of: workspaceID) else { return nil }
        return rows.dropFirst(index + 1).first ?? rows.prefix(index).last
    }

    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 3). The work of a host without Chief's project and its
    /// workspace: Chief's place shows them, and nothing else does (the list, New workspace, a picker of a project).
    public static func withoutChief(_ state: WorkState) -> WorkState {
        var state = state
        let chief = Set(state.projects.filter { $0.chief }.map(\.projectID) + [state.chief.home?.projectID].compactMap { $0 })
        state.projects.removeAll { chief.contains($0.projectID) }
        state.workspaces.removeAll { chief.contains($0.projectID) || $0.workspaceID == state.chief.home?.workspaceID }
        return state
    }

    /// True for a workspace of the group "Archived": archived, or being
    /// restored (CONTRACTS-6.md section 7).
    public static func isArchived(_ workspace: BNWorkspace) -> Bool {
        workspace.state == .archived || workspace.state == .restoring
    }

    /// The work of a host without its archived workspaces: what the rail
    /// and the list show.
    public static func active(_ state: WorkState) -> WorkState {
        var state = state
        state.workspaces.removeAll(where: isArchived)
        return state
    }

    /// The model of the shell with the header of the selected workspace.
    public func decorate(_ model: ShellModel) -> ShellModel {
        var model = model
        if let selected {
            model = WorkspaceHeader.apply(to: model, workspace: selected.workspace, project: selected.project, hostID: selected.hostID)
        }
        return model
    }

    /// Puts the bar, the panel and the sheet into the shell, as the state
    /// says now. A view that is there already is kept and gets the new data.
    public func render() {
        // Card A3202. The faces of the projects of now, before a row, Home or a menu draws one.
        let all = hosts()
        ProjectFaces.update(all)
        // Card A927. The Settings window's Projects page reads the hosts again.
        objectWillChange.send()
        renderBar()
        renderPanel()
        renderSheet()
        iconMaker.check(all, isConnected: isConnected)
    }

    private func renderBar() {
        // A workspace in `MOVING` has the bar of its move (card A806).
        if let selected, let model = moveBar(selected) {
            bar = nil
            if let moveBarView {
                if moveBarView.model != model { moveBarView.model = model }
            } else {
                let view = MoveBarView(model: model)
                view.onAction = { [weak self] button in
                    guard let self, let selected = self.selected else { return }
                    self.moveBarAction(button, selected)
                }
                moveBarView = view
            }
            shell.setBar(moveBarView, height: WorkspaceBarView.height)
            return
        }
        moveBarView = nil
        guard let selected, let model = WorkspaceBarModel.make(selected.workspace) ?? WorkspaceBarModel.archiving(selected.workspace) else {
            bar = nil
            shell.setBar(nil, height: 0)
            return
        }
        if let bar {
            if bar.model != model { bar.model = model }
        } else {
            let view = WorkspaceBarView(model: model)
            view.onAction = { [weak self] action in self?.send(action) }
            bar = view
        }
        shell.setBar(bar, height: WorkspaceBarView.height)
    }

    func usageWarning(in defaults: UserDefaults) -> UsageWarning {
        if let warningPreference, warningPreference.defaults === defaults { return warningPreference }
        let warning = UsageWarning(defaults: defaults) { [weak self] in self?.panel?.refreshUsageWarning() }
        warningPreference = warning
        return warning
    }

    private func renderPanel() {
        guard isListOpen else {
            panel = nil
            shell.setPanel(nil, width: 0)
            return
        }
        let view: WorkPanelView
        if let panel {
            view = panel
        } else {
            view = WorkPanelView()
            view.onSelectHost = { [weak self] id in self?.selectHost(id) }
            // Part 22, card A2205 (CONTRACTS-22.md 5.1): a workspace picked in the old list leaves Home first, as
            // one picked in the Sidebar does (which leaves it itself). Both send their actions here: one path.
            view.list.onAction = { [weak self, weak view] action in
                if case .select = action, view?.sidebar.isChiefOn != true || self?.chiefWorkspace == nil { view?.leaveHome() }
                self?.send(action)
            }
            view.sidebar.workspaceTarget = { [weak self, weak view] id in
                guard let view else { return nil }
                return self?.sidebarTarget(id, in: view.sidebar)
            }
            view.sidebar.addProjectTarget = { [weak self, weak view] in
                guard let view else { return nil }
                return self?.sidebarAddition(in: view.sidebar)
            }
            view.sidebar.onAction = { [weak self, weak view] action in
                guard let self, let view, self.panel === view else { return }
                if case .newWorkspace(let id) = action {
                    self.createSidebarWorkspace(.with { $0.projectID = id }, in: view.sidebar)
                } else if case .addProject = action {
                    self.addSidebarProject(in: view.sidebar)
                } else {
                    self.send(action)
                }
            }
            view.sidebar.projectIsCurrent = { [weak self, weak view] id, filtering in
                guard let self, let view, self.panel === view,
                      view.sidebar.hostID == self.currentHostID else { return false }
                // Needs you shares the local filter even when the workspace list isn't open.
                if !filtering {
                    guard self.isListOpen, !view.sidebar.isHiddenOrHasHiddenAncestor,
                          view.sidebar.selectedWorkspaceID == self.selectedWorkspaceID else { return false }
                }
                guard let host = view.sidebar.hostID else { return id == nil }
                let matches = self.hosts().filter { $0.chip.id == host }
                let link = self.isConnected(host) ? self.connection(host).map(ObjectIdentifier.init) : nil
                guard matches.count == 1, let state = matches.first?.work,
                      link == view.sidebar.workspaceConnection else { return false }
                guard let id else { return true }
                let projects = state.projects.filter { $0.projectID == id }
                guard projects.count == 1, let project = projects.first, state.chief.home?.projectID != id,
                      let shown = view.sidebar.projectRecords[id] else { return false }
                let owners = state.organizations.filter { $0.organizationID == project.organizationID }
                return shown == SidebarProjectRecord(project, owners: owners)
            }
            view.sidebar.onManageProjects = { [weak self, weak view] in
                guard let self, let view, view.window != nil else { return }
                if let id = view.sidebar.projectID {
                    self.send(.projectSettings(projectID: id))
                } else {
                    self.openSettings(.projects)
                }
            }
            view.sidebar.onGrouping = { [weak self] value in self?.groupByOwner = value }
            view.sidebar.onOwnerChange = { [weak self, weak view] source, command in
                guard let self, let view, self.panel === view else { return }
                if case .createWorkspace(let create) = command {
                    self.createSidebarWorkspace(create, in: view.sidebar, group: source)
                } else {
                    self.changeGroup(source, command)
                }
            }
            view.hostMenu = { [weak self] id in self?.hostMenu(id) }
            let rowMenu: (String) -> NSMenu? = { [weak self] id in
                guard let self, let hostID = self.currentHostID else { return nil }
                return self.menu(forRow: id, onHost: hostID)
            }
            view.list.rowMenu = rowMenu
            view.sidebar.rowMenu = rowMenu
            view.sidebar.archive = { [weak self] id in
                guard let self, let hostID = self.currentHostID else { return nil }
                return self.archive(id, hostID)
            }
            // CONTRACTS-2.md 6.7: a title kept in the field of a row goes to the host of the list.
            let renamed: (String, String) -> Void = { [weak self] id, title in
                guard let self, let hostID = self.currentHostID else { return }
                self.rename(id, to: title, onHost: hostID)
            }
            view.list.renamer.onRename = renamed
            view.sidebar.renamer.onRename = renamed
            panel = view
        }
        let chips = hosts().map(\.chip)
        view.show(hosts: chips, currentHostID: currentHostID, sections: sections, selectedWorkspaceID: selectedWorkspaceID)
        // Card A926. The rows of part 8 in the web's list: a workspace that
        // moves or moved is read-only, one that moves has the turning arc.
        let state = work(of: currentHostID) ?? WorkState()
        // The switcher belongs to this Mac. A project ID can also be present on another Mac.
        let uniqueHost = chips.count(where: { $0.id == view.sidebar.hostID }) == 1
        view.showPins(uniqueHost && state.supportsWorkspacePins ? state : nil)
        let records = uniqueHost ? state.projects : []
        let projects = Dictionary(grouping: records, by: \.projectID)
        let owners = Dictionary(grouping: state.organizations, by: \.organizationID)
        view.sidebar.projectRecords = projects.compactMapValues {
            guard $0.count == 1, let project = $0.first else { return nil }
            return SidebarProjectRecord(project, owners: owners[project.organizationID] ?? [])
        }
        view.sidebar.projectFaces = projects.compactMapValues {
            $0.count == 1 ? ProjectFace.of($0.first) : nil
        }
        view.sidebar.workspaceConnection = currentHostID.flatMap { isConnected($0) ? connection($0).map(ObjectIdentifier.init) : nil }
        view.sidebar.owner = SidebarOwnerGroups(hostID: currentHostID, work: state)
        view.sidebar.byOwner = groupByOwner
        view.sidebar.groupUndo.refresh(host: currentHostID, connection: currentHostID.flatMap(connection), work: state)
        view.sidebar.showArchiveUndo(heldArchive()) { [weak self] in self?.undoArchive() }
        view.sidebar.ownerBusy = currentHostID.map(savingGroups.contains) ?? false
        let workspaces = state.workspaces
        let moveStates = Dictionary(
            workspaces.filter(WorkspaceMoveRows.isReadOnly).map { ($0.workspaceID, $0.state) }, uniquingKeysWith: { first, _ in first })
        view.list.moveStates = moveStates
        // Card A1711. The chip of each workspace's stage; card A2205: the Sidebar's groups and lines.
        let progress = WorkspaceStages.shown(in: work(of: currentHostID))
        view.list.progress = progress
        view.sidebar.moveStates = moveStates
        view.sidebar.progress = progress
        // Card A3001 (CONTRACTS-30.md 10.2 rule 4): the level of each workspace where Chief drafts or steers.
        view.sidebar.levels = Dictionary(
            workspaces.filter { WorkspaceLevels.showsMark($0.level) }.map { ($0.workspaceID, WorkspaceLevels.level($0.level)) },
            uniquingKeysWith: { first, _ in first })
        let hostID = currentHostID ?? ""
        view.showArchived(archivedRows(hostID)) { [weak self] action in self?.archivedAction(action, hostID) }
        shell.setPanel(view, width: WorkMetric.panelWidth)
        view.refreshUsageWarning()
    }

    private func renderSheet() {
        let state = work(of: sheetHostID) ?? WorkState()
        // The lists of the host can change while a sheet is open.
        if case .addProject(var model) = sheet {
            model.organizations = state.organizations
            model.logins = state.gitLogins
            model.machines = machineChoices(keeping: sheetHostID)
            model.machineID = sheetHostID
            // Card A1703. A login that starts to work is chosen by itself, and its repositories load at once.
            var load = false
            if !model.loginPicked, !model.loginWorks, model.clone == nil, model.added == nil {
                let chosen = AddProjectModel.chosenLogin(organizationID: model.organizationID, organizations: model.organizations, logins: model.logins)
                if !chosen.isEmpty, chosen != model.loginID {
                    model.loginID = chosen
                    model.repos = []
                    model.selectedRepo = nil
                    load = true
                }
            }
            // The steps of the clone that runs, as the host sends them.
            if var clone = model.clone, clone.isRunning, let steps = clone.match(commandSteps(sheetHostID)), steps != clone.steps {
                clone.take(steps, now: now())
                model.clone = clone
            }
            if load, let current = firstRepositoryScope {
                // Pin the first choice now. A second update can arrive before the read task starts.
                sheet = .addProject(model)
                let matched = current()
                beginRepos(&model, initial: { matched && current() })
            } else if load {
                beginRepos(&model)
            }
            sheet = .addProject(model)
            if !load, let home = homeAddition, !checkAddition(home) {
                model.repos = []
                model.selectedRepo = nil
                model.error = "The Mac, project or login changed. Open Add repository again."
                sheet = .addProject(model)
            }
        }
        // A login that the owner made in its terminal works now: the sheet comes back on its list. Not inside this draw.
        if waitingLogin != nil {
            Task { @MainActor [weak self] in self?.finishLogin() }
        }
        switch sheet {
        case nil:
            overlay = nil
            if !chatSheetIsOpen() {
                shell.setSheet(nil)
            }
        case .addProject(let model):
            if let view = overlay?.content as? AddProjectSheet {
                if view.model != model { view.model = model }
            } else {
                let view = AddProjectSheet(model: model)
                view.now = { [weak self] in self?.now() ?? Date() }
                // Card A1703: in the dialogs' look, at its own size, in the middle.
                present(view, size: AddProjectSheet.size, dialog: true)
            }
            // A change of machine can reuse the same views with a new sheet number.
            if let overlay, let view = overlay.content as? AddProjectSheet {
                let number = sheetNumber
                let send: @MainActor (AddProjectAction) -> Void = { [weak self, weak overlay] action in
                    guard let self, let overlay, number == self.sheetNumber, self.overlay === overlay,
                          !overlay.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(overlay) else { return }
                    self.send(action)
                }
                view.onAction = { send($0) }
                overlay.onCancel = { send(.cancel) }
            }
        case .discard:
            if !(overlay?.content is DiscardSheet) {
                let view = DiscardSheet()
                view.onCancel = { [weak self] in self?.cancelDiscard() }
                view.onConfirm = { [weak self] in self?.confirmDiscard() }
                present(view, size: WorkMetric.discardSize)
            }
        }
    }

    private func present(_ content: NSView, size: NSSize, dialog: Bool = false) {
        let view = dialog ? SheetOverlay(dialog: content, size: size) : SheetOverlay(content: content, size: size)
        view.onCancel = { [weak self] in self?.closeSheet() }
        overlay = view
        shell.setSheet(view)
        // The keys go to the sheet now, not to the terminal under it.
        shell.window?.makeFirstResponder(view)
    }

    // MARK: - What the person does

    /// The button at the bottom of the rail: opens and closes the list.
    public func toggleList() {
        isListOpen.toggle()
        changed()
    }

    /// A chip at the top of the list: the list and the rail show this host.
    public func selectHost(_ hostID: String) {
        if let home = waitingLogin?.home ?? homeAddition, let pinned = home.terminalHost, pinned != hostID {
            home.retired = true
        }
        pickedHostID = hostID
        if hosts().contains(where: { $0.chip.id == hostID }) {
            hostDefaults?.set(hostID, forKey: Self.lastHostKey)
        }
        // Card A3001: Chief's place is of one host; the list of another one leaves it.
        if chiefWorkspace?.hostID != hostID { replaceChief() }
        changed()
    }

    /// A machine shell, like a login terminal, lives outside every workspace.
    func showMachineTerminal(_ terminalID: String, onHost hostID: String) {
        replaceChief()
        pickedHostID = hostID
        selectedHostID = nil
        selectedWorkspaceID = nil
        isListOpen = false
        showTerminal(terminalID)
        changed()
        focusTerminal()
    }

    // MARK: - Chief's place (part 30, card A3001)

    /// Chief's workspace comes in front of the selected one (CONTRACTS-30.md 10.2 rule 2): the window shows its
    /// threads as the chats of a workspace. The list keeps the owner's pick. Only Chief's place calls it.
    public func showChief(workspaceID: String, onHost hostID: String) {
        chiefWorkspace = (hostID, workspaceID)
        pickedHostID = hostID
        isListOpen = false
        changed()
    }

    /// Chief's workspace goes: the workspace that the owner picked shows again.
    public func leaveChief() {
        guard chiefWorkspace != nil else { return }
        chiefWorkspace = nil
        changed()
    }

    /// A workspace that the owner picked takes the place of Chief's: the place is told, the caller draws.
    private func replaceChief() {
        guard chiefWorkspace != nil else { return }
        chiefWorkspace = nil
        chiefReplaced()
    }

    /// A click on a dot of the rail. The dot of the selected workspace lets
    /// go of it: the window shows the terminals of no workspace again. A dot
    /// that is no workspace (the rail of the machines) does nothing.
    public func railClick(_ id: String) {
        guard let hostID = currentHostID, let state = work(of: hostID), state.workspaces.contains(where: { $0.workspaceID == id }) else {
            return
        }
        if selectedWorkspaceID == id {
            selectedWorkspaceID = nil
        } else {
            selectedWorkspaceID = id
            pickedHostID = hostID
            selectedHostID = hostID
        }
        replaceChief()
        changed()
    }

    public func send(_ action: WorkspaceListAction) {
        guard let hostID = currentHostID else { return }
        switch action {
        case .select(let workspaceID):
            replaceChief()
            selectedWorkspaceID = workspaceID
            pickedHostID = hostID
            selectedHostID = hostID
            isListOpen = false
            changed()
        case .newWorkspace(let projectID):
            Task {
                if case .failure(let failure) = await self.makeWorkspace(projectID: projectID, onHost: hostID, withChat: true) {
                    self.notice(failure.message)
                }
            }
        case .addProject:
            openAddProject(onHost: hostID)
        case .retry(let workspaceID):
            Task { await self.retry(workspaceID, onHost: hostID) }
        case .discard(let workspaceID):
            open(.discard(workspaceID: workspaceID), onHost: hostID)
        case .projectSettings(let projectID):
            // Card A927. The Settings window at Projects, with this project.
            guard work(of: hostID)?.projects.contains(where: { $0.projectID == projectID }) == true else { return }
            send(ProjectSettingsAction.choose(hostID: hostID, projectID: projectID))
            openSettings(.projects)
        case .organizationSettings(let organizationID):
            openOrganizationSettings(organizationID, onHost: hostID)
        }
    }

    /// Shows a workspace of a host: a click on a notification, and "Next
    /// Unread" (card A35). A workspace that the host does not have changes
    /// nothing.
    public func show(workspaceID: String, onHost hostID: String) {
        guard let state = work(of: hostID), state.workspaces.contains(where: { $0.workspaceID == workspaceID }) else { return }
        // Card A3001: Chief's workspace shows only as Chief's place.
        if state.isChiefWorkspace(workspaceID) {
            pickedHostID = hostID
            return chiefAsked()
        }
        replaceChief()
        selectedWorkspaceID = workspaceID
        pickedHostID = hostID
        selectedHostID = hostID
        isListOpen = false
        changed()
    }

    /// The bar of the selected workspace.
    public func send(_ action: WorkspaceBarAction) {
        guard let hostID = selected?.hostID else { return }
        switch action {
        case .retry(let workspaceID):
            // An archive that stopped goes on with `archive_workspace`, not
            // with the retry of a setup.
            if selected?.workspace.state == .archiving {
                retryArchive(workspaceID, hostID)
            } else {
                Task { await self.retry(workspaceID, onHost: hostID) }
            }
        case .discard(let workspaceID):
            open(.discard(workspaceID: workspaceID), onHost: hostID)
        }
    }

    /// Makes a workspace in a project and selects it. Returns its ID, or
    /// `nil` when the host refused: the notice says why.
    @discardableResult
    public func newWorkspace(projectID: String, onHost hostID: String) async -> String? {
        switch await makeWorkspace(projectID: projectID, onHost: hostID, withChat: false) {
        case .success(let workspaceID):
            return workspaceID
        case .failure(let failure):
            notice(failure.message)
            return nil
        }
    }

    /// Makes a workspace in a project and selects it, as the "+" of the project does. The failure says why, with the
    /// name of the host: "Home Mac did not make a workspace: …".
    private func makeWorkspace(projectID: String, onHost hostID: String, withChat: Bool) async -> Result<String, CommandFailure> {
        var create = BNCreateWorkspace()
        create.projectID = projectID
        let link = withChat ? connection(hostID) : nil
        let generation = await link?.chatActionGeneration
        let known = work(of: hostID)?.workspaces.map(\.workspaceID) ?? []
        switch await run(.createWorkspace(create), onHost: hostID) {
        case .success(.workspace(let workspace)):
            if let link, let generation, workspace.projectID == projectID, !known.contains(workspace.workspaceID),
               workspace.state == .creating || workspace.state == .ready {
                openBlankWorkspace(workspace, on: hostID, link: link, generation: generation)
            } else {
                selectCreatedWorkspace(workspace.workspaceID, onHost: hostID)
            }
            return .success(workspace.workspaceID)
        case .success:
            return .failure(CommandFailure(message: "\(name(of: hostID)) did not make a workspace: an answer with no workspace"))
        case .failure(let failure):
            return .failure(CommandFailure(message: "\(name(of: hostID)) did not make a workspace: \(failure.message)"))
        }
    }

    private func selectCreatedWorkspace(_ id: String, onHost hostID: String) {
        replaceChief()
        selectedWorkspaceID = id
        pickedHostID = hostID
        selectedHostID = hostID
        changed()
    }

    // The creation reply and the host's ready row can arrive in either order.
    // Only an interactive blank creation requests a chat.
    private var firstChat: (host: String, link: Connection, generation: Int, workspace: BNWorkspace)?

    private func openBlankWorkspace(_ workspace: BNWorkspace, on host: String, link: Connection, generation: Int) {
        firstChat = (host, link, generation, workspace)
        selectCreatedWorkspace(workspace.workspaceID, onHost: host)
    }

    func openFirstChatIfReady(using chat: ChatController) {
        guard let request = firstChat else { return }
        let made = request.workspace
        let host = request.host
        guard selectedWorkspaceID == made.workspaceID, selectedHostID == host, currentHostID == host,
              chiefWorkspace == nil, isConnected(host), connection(host) === request.link else {
            firstChat = nil
            return
        }
        // A missing row can still arrive. An archived row has already lost selection.
        guard let workspace = work(of: host)?.workspaces.first(where: { $0.workspaceID == made.workspaceID }) else { return }
        guard let selection = selected, selection.hostID == host, workspace.createdMs == made.createdMs,
              workspace.projectID == made.projectID, let project = selection.project, !project.chief, workspace.chiefThreadID.isEmpty,
              workspace.archivedMs == 0, workspace.movedMs == 0, workspace.moveID.isEmpty,
              chat.chats(ofWorkspace: made.workspaceID, onHost: host).isEmpty else {
            firstChat = nil
            return
        }
        if workspace.state == .creating { return }
        firstChat = nil
        // An unapproved command waits for Return in Setup. Leave it in view.
        guard workspace.state == .ready, project.settings.setupCommand.isEmpty || project.setupApproved else { return }
        chat.openFirstChat(in: selection, on: request.link, generation: request.generation)
    }

    private func sidebarAddition(in sidebar: SidebarView) -> SidebarProjectTarget? {
        guard panel?.sidebar === sidebar, isListOpen, !sidebar.isHidden, let id = currentHostID, id == sidebar.hostID,
              sidebar.selectedWorkspaceID == selectedWorkspaceID, isConnected(id), let link = connection(id),
              sidebar.workspaceConnection == ObjectIdentifier(link),
              let owner = shell.window?.windowController as? DockWindowController, owner.work === self,
              let app = owner.dashboard?.model.registeredApp(), app.work === self else { return nil }
        let matches = hosts().filter { $0.chip.id == id }
        let organization = sidebar.organization?.id ?? ""
        guard matches.count == 1, let host = matches.first, sidebar.sections == sections,
              let addition = HomeRepositoryTarget(organizationID: organization, on: host, in: app),
              addition.machine.connection === link else { return nil }

        let visible = Self.withoutChief(Self.active(host.work))
        var selected: BNWorkspace?
        if let workspace = selectedWorkspaceID, selectedHostID == id, sidebar.projectID == nil {
            let rows = visible.workspaces.filter { $0.workspaceID == workspace }
            guard rows.count == 1, let row = rows.first, row.workspaceID.utf8.elementsEqual(workspace.utf8) else { return nil }
            selected = row
        }
        var project: BNProject?
        if let key = sidebar.projectID ?? selected?.projectID {
            let projects = visible.projects.filter { $0.projectID == key }
            guard !key.isEmpty, projects.count == 1, let record = projects.first,
                  record.projectID.utf8.elementsEqual(key.utf8),
                  record.organizationID.utf8.elementsEqual(organization.utf8) else { return nil }
            project = record
        }
        return SidebarProjectTarget(addition: addition, project: project, selectedHost: selectedHostID,
                                    workspace: selectedWorkspaceID, workspaceCreated: selected?.createdMs, visit: sidebar.workspaceVisit)
    }

    /// A refresh may choose the first working login exactly once, for the same displayed owner.
    private func firstWorkingLogin(_ before: HomeRepositoryTarget, _ after: HomeRepositoryTarget, form: AddProjectModel) -> Bool {
        guard before.login == nil, let login = after.login else { return false }
        return before.machine == after.machine && before.generation == after.generation && before.epoch == after.epoch &&
            before.organization == after.organization && !form.loginPicked && form.machineID == after.machine.record.id &&
            form.organizationID == (after.organization?.organizationID ?? "") &&
            form.loginID.utf8.elementsEqual(login.gitLoginID.utf8) &&
            form.logins.filter { $0.gitLoginID == form.loginID } == [login]
    }

    private func addSidebarProject(in sidebar: SidebarView) {
        let owner = shell.window?.windowController as? DockWindowController
        guard sheet == nil, !chatSheetIsOpen(), owner?.root.hasSheet != true, shell.window?.attachedSheet == nil,
              owner?.palette.isOpen != true, !sidebar.ownerBusy, sidebar.ownerForm == nil, sidebar.renamer.field == nil,
              creatingFromHome == nil, creatingHomeOrganization == nil else { return }
        // The sample dock has no transport. Show its local form without starting any reads.
        if owner?.chiefSample != nil, let id = sidebar.hostID, currentHostID == id, connection(id) == nil {
            openAddProject(onHost: id, sample: sidebar)
            return
        }
        guard var shown = sidebarAddition(in: sidebar) else { return }
        let current: @MainActor () -> Bool = { [weak self, weak sidebar] in
            guard let self, let sidebar, let next = self.sidebarAddition(in: sidebar) else { return false }
            if next == shown { return true }
            guard shown.project == next.project, shown.visit == next.visit,
                  shown.selectedHost == next.selectedHost, shown.workspace == next.workspace, shown.workspaceCreated == next.workspaceCreated,
                  case .addProject(let form) = self.sheet, self.firstWorkingLogin(shown.addition, next.addition, form: form)
            else { return false }
            shown = next
            return true
        }
        openAddProject(onHost: shown.addition.machine.record.id, target: shown.addition, current: current)
        if case .addProject = sheet { firstRepositoryScope = current }
    }

    private func sidebarTarget(_ id: String, in sidebar: SidebarView) -> SidebarWorkspaceTarget? {
        let owner = shell.window?.windowController as? DockWindowController
        guard panel?.sidebar === sidebar, isListOpen, let host = currentHostID, host == sidebar.hostID,
              !id.isEmpty, sidebar.newWorkspaceProjects.count(where: { $0.id == id }) == 1,
              sheet == nil, !chatSheetIsOpen(), sidebar.ownerForm == nil, sidebar.renamer.field == nil,
              owner?.root.hasSheet != true, shell.window?.attachedSheet == nil, owner?.palette.isOpen != true,
              creatingFromHome == nil, creatingHomeOrganization == nil, isConnected(host),
              let link = connection(host), hosts().count(where: { $0.chip.id == host }) == 1,
              let state = work(of: host) else { return nil }
        let records = Self.withoutChief(state).projects.filter { $0.projectID == id }
        guard records.count == 1, let project = records.first, project.kind == .git,
              let section = sidebar.organization, section.id == project.organizationID ||
              (section.id.isEmpty && !state.organizations.contains { $0.organizationID == project.organizationID }) else { return nil }
        let home = owner?.home.isOn ?? sidebar.isHomeOn
        let dashboard = home ? owner?.dashboard?.model : nil
        return SidebarWorkspaceTarget(host: host, link: ObjectIdentifier(link), repository: project,
                                      filter: sidebar.projectID, selectedHost: selectedHostID, selectedWorkspace: selectedWorkspaceID,
                                      sidebarVisit: sidebar.workspaceVisit, home: home, chief: owner?.chief.isOn ?? sidebar.isChiefOn,
                                      page: dashboard?.page, visit: dashboard?.forward)
    }

    private func createSidebarWorkspace(_ command: BNCreateWorkspace, in sidebar: SidebarView, group: SidebarOwnerGroups? = nil) {
        guard !sidebar.ownerBusy else { return }
        let changed = "The Mac, project or selection changed. Open New workspace again."
        guard let target = sidebarTarget(command.projectID, in: sidebar),
              let link = connection(target.host), ObjectIdentifier(link) == target.link else {
            sidebar.ownerError = changed
            notice(changed)
            return
        }
        let host = target.host
        guard savingGroups.insert(host).inserted else { return }
        if group != nil { sidebar.groupUndo.clear() }
        sidebar.ownerBusy = true
        sidebar.ownerError = nil
        Task {
            defer {
                savingGroups.remove(host)
                if currentHostID == host { panel?.sidebar.ownerBusy = false }
            }
            @MainActor func current() -> Bool {
                guard sidebarTarget(command.projectID, in: sidebar) == target, connection(host) === link else { return false }
                guard let group else { return command.groupID.isEmpty }
                guard sidebar.byOwner, let state = work(of: host),
                      group.groups.count(where: { $0.groupID == command.groupID }) == 1 else { return false }
                return group.permits(.createWorkspace(command), now: SidebarOwnerGroups(hostID: host, work: state))
            }
            @MainActor func failed(_ message: String) {
                if currentHostID == host, panel?.sidebar === sidebar { sidebar.ownerError = message }
                notice(message)
            }
            guard let generation = await link.chatActionGeneration, let version = await link.connectionVersion else {
                failed("No connection to this Mac.")
                return
            }
            guard group == nil || version == Limits.protocolVersion else {
                failed("Update this Mac to use workspace groups.")
                return
            }
            guard current() else { failed(changed); return }
            let result = await requestWorkspace(command, on: link, generation: generation,
                                                machine: name(of: host), project: target.repository.name)
            switch result {
            case .failure(let error):
                failed(error.message)
            case .success(let made):
                guard await link.chatActionGeneration == generation, current() else {
                    notice("Workspace created in \(target.repository.name). Open it from the workspace list.")
                    return
                }
                if sidebar.window == nil { shell.window?.contentView?.tryToPerform(#selector(HomeActions.leaveHome(_:)), with: sidebar) }
                else { sidebar.leaveHome() }
                sidebar.showCreated(made.workspaceID, groupID: made.groupID)
                openBlankWorkspace(made, on: host, link: link, generation: generation)
            }
        }
    }

    /// Reserve the same Home action as blank creation until the whole first message has settled.
    func startHomeMessage(_ id: AgentsProject.ID, run: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard creatingFromHome == nil, creatingHomeOrganization == nil else { return nil }
        creatingFromHome = id
        return Task {
            defer { self.creatingFromHome = nil }
            await run()
        }
    }

    /// The host can publish a new row before its reply. Only IDs known before the request are ineligible.
    func requestWorkspace(_ command: BNCreateWorkspace, on link: Connection, generation: Int,
                          machine: String, project: String) async -> Result<BNWorkspace, CommandFailure> {
        let known = Set(hosts().flatMap { $0.work.workspaces.map(\.workspaceID) })
        let unknown = "Creation in \(project) was not confirmed. Check the workspace list before trying again."
        let result: BNCommandResult
        do {
            result = try await link.runWorkspaceStart(.createWorkspace(command), generation: generation)
        } catch {
            return .failure(CommandFailure(message: "\(unknown) \(error)"))
        }
        if case .error(let error) = result.result {
            return .failure(CommandFailure(message: "\(machine) did not make a workspace: \(error.message)"))
        }
        guard case .workspace(let made) = result.result,
              !made.workspaceID.isEmpty, !known.contains(made.workspaceID), made.projectID == command.projectID,
              made.groupID == command.groupID, made.state == .creating || made.state == .ready else {
            return .failure(CommandFailure(message: unknown))
        }
        return .success(made)
    }

    private func homeConnection(_ hostID: String, in model: DashboardModel, checkingSheet: Bool = false) -> Connection? {
        guard let owner = model.owner, owner.work === self, model.page == .overview,
              owner.home.isOn || owner.dashboard?.isInFront == true, !owner.chief.isOn,
              owner.window?.attachedSheet == nil, !owner.palette.isOpen,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil, !chatSheetIsOpen(),
              !savingGroups.contains(hostID), panel?.sidebar.ownerBusy != true,
              panel?.sidebar.ownerForm == nil, panel?.sidebar.workspacePress == nil,
              panel?.sidebar.renamer.field == nil, panel?.list.renamer.field == nil,
              isConnected(hostID), let link = connection(hostID),
              let source = NeedsYouWork.of(model)?.source,
              !HomeProjectSummary.unavailable(host: hostID, machines: source.machines()) else { return nil }
        if checkingSheet {
            guard case .addProject = sheet, sheetHostID == hostID, let overlay,
                  overlay.superview === owner.root, !overlay.isHidden, overlay.content is AddProjectSheet,
                  homeAddition == nil || !PageCover.isCovered(overlay) else { return nil }
        } else if owner.root.hasSheet || sheet != nil { return nil }
        return link
    }

    /// Capture the repository and the user's current place before showing the confirmation.
    func homeProject(_ project: AgentsProject, in model: DashboardModel) -> HomeProjectChoice? {
        let id = project.id
        guard creatingHomeOrganization == nil, model.titleProject == nil || model.titleProject == id,
              let owner = model.owner, let link = homeConnection(id.hostID, in: model) else { return nil }
        let all = hosts()
        let matching = all.filter { $0.chip.id == id.hostID }
        guard matching.count == 1, let host = matching.first, AgentsProject.byID(all)[id] == project else { return nil }
        let records = Self.withoutChief(host.work).projects.filter { $0.projectID == id.projectID }
        guard records.count == 1, let record = records.first else { return nil }
        let addition = HomeRepositoryTarget(record, on: host, in: model.registeredApp())
        return HomeProjectChoice(project: project, repository: record, addition: addition, connection: ObjectIdentifier(link),
                                 host: currentHostID, filter: panel?.sidebar.projectID, selectedHost: selectedHostID,
                                 selectedWorkspace: selectedWorkspaceID, inHome: owner.home.isOn, visit: model.forward)
    }

    func homeOrganizationTargets(in model: DashboardModel) -> [HomeOrganizationTarget] {
        guard model.layout() == .notion else { return [] }
        return homeOrganizationTargets(in: model, checkingSheet: false)
    }

    private func homeOrganizationTargets(in model: DashboardModel, checkingSheet: Bool) -> [HomeOrganizationTarget] {
        guard model.showsProjectOrganizations, creatingFromHome == nil else { return [] }
        let all = hosts()
        return all.compactMap { host in
            let chip = host.chip
            guard !chip.id.isEmpty, all.count(where: { $0.chip.id == chip.id }) == 1,
                  let link = homeConnection(chip.id, in: model, checkingSheet: checkingSheet) else { return nil }
            let label = HomeOrganization.label(chip.name, id: chip.id, duplicate: all.count(where: { $0.chip.name == chip.name }) > 1)
            return HomeOrganizationTarget(id: chip.id, machine: label, connection: ObjectIdentifier(link),
                                          host: currentHostID, selectedHost: selectedHostID, workspace: selectedWorkspaceID,
                                          filter: panel?.sidebar.projectID, opened: model.titleProject,
                                          home: model.owner?.home.isOn == true, visit: model.forward)
        }
    }

    func createHomeOrganization(_ name: String, on target: HomeOrganizationTarget, generation: Int, in model: DashboardModel,
                                current: @escaping @MainActor () -> Bool,
                                confirmed: @escaping @MainActor (HomeOrganizationReceipt) -> Void) -> CommandFailure? {
        let changed = CommandFailure(message: "The Mac or selection changed. Choose a Mac again.")
        guard creatingHomeOrganization == nil, current(), homeOrganizationTargets(in: model).contains(target),
              let link = connection(target.id), ObjectIdentifier(link) == target.connection else { return changed }
        let command: BNCreateOrganization
        switch target.request(name, hosts: hosts()) {
        case .failure(let problem): return problem
        case .success(let request): command = request
        }
        let ref = OrganizationRef(hostID: target.id, organizationID: command.organizationID)
        creatingHomeOrganization = ref
        Task { [weak self, weak model] in
            guard let self else { return }
            defer { self.creatingHomeOrganization = nil }
            @MainActor func stillHere() -> Bool {
                guard let model, current() else { return false }
                return self.homeOrganizationTargets(in: model).contains(target)
            }
            guard await link.chatActionGeneration == generation, stillHere() else {
                self.notice(changed.message)
                return
            }
            if let problem = target.duplicate(command.name, hosts: self.hosts()) {
                self.notice(problem.message)
                return
            }
            let unknown = "Creation of \(command.name) on \(target.machine) was not confirmed. Check the organization list."
            let result: BNCommandResult
            do {
                result = try await submitHomeOrganization(command, on: link, generation: generation)
            } catch {
                self.notice("\(unknown) \(error)")
                return
            }
            if case .error(let error) = result.result {
                self.notice("\(target.machine) did not create \(command.name): \(error.message)")
                return
            }
            guard case .organization(let made) = result.result, made.organizationID == command.organizationID,
                  made.name.utf8.elementsEqual(command.name.utf8) else {
                self.notice(unknown)
                return
            }
            guard await link.chatActionGeneration == generation, stillHere() else {
                self.notice("\(command.name) was created on \(target.machine). Find it in Projects.")
                return
            }
            confirmed(HomeOrganizationReceipt(id: ref, name: command.name, target: target, generation: generation))
        }
        return nil
    }

    func firstRepository(_ owner: HomeOrganization, in model: DashboardModel, checkingSheet: Bool = false) -> HomeFirstRepositoryChoice? {
        let id = owner.id
        let classic = model.layout() == .classic
        if classic {
            guard !model.needsYou.windowHidden, let board = model.owner?.dashboard,
                  board.presentationWindow != nil, !board.view.isHiddenOrHasHiddenAncestor else { return nil }
        }
        guard !owner.unavailable, creatingHomeOrganization == nil, waitingLogin == nil,
              let place = homeOrganizationTargets(in: model, checkingSheet: checkingSheet).first(where: { $0.id == id.hostID }),
              place.machine.utf8.elementsEqual(owner.machine.utf8),
              let host = hosts().first(where: { $0.chip.id == id.hostID }),
              !Self.withoutChief(host.work).projects.contains(where: { $0.organizationID == id.organizationID && $0.kind == .git }),
              let addition = HomeRepositoryTarget(organizationID: id.organizationID, on: host, in: model.registeredApp()),
              ObjectIdentifier(addition.machine.connection) == place.connection,
              addition.machine.record.name.utf8.elementsEqual(owner.machine.utf8),
              let record = addition.organization, record.createdMs > 0, !record.name.isEmpty,
              record.name.utf8.elementsEqual(owner.name.utf8) else { return nil }
        return HomeFirstRepositoryChoice(place: place, addition: addition, appGeneration: model.appGeneration,
                                         classicVisit: classic ? model.overviewVisit : nil,
                                         classicPlacement: classic ? model.owner?.dashboard?.placement : nil)
    }

    func addFirstRepository(_ choice: HomeFirstRepositoryChoice, for owner: HomeOrganization, in model: DashboardModel,
                            visible: @escaping @MainActor () -> Bool) {
        guard visible(), choice.classicVisit == nil || DashboardPageKeys(model).canPress,
              firstRepository(owner, in: model) == choice else { return }
        let current: @MainActor () -> Bool = { [weak self, weak model] in
            guard let self, let model, visible() else { return false }
            return self.firstRepository(owner, in: model, checkingSheet: self.sheet != nil) == choice
        }
        openAddProject(onHost: choice.place.id, target: choice.addition, mode: .clone, current: current)
        if case .addProject = sheet { firstRepositoryScope = current }
    }

    func addHomeRepository(_ choice: HomeProjectChoice, in model: DashboardModel) {
        let id = choice.project.id
        guard creatingFromHome == nil, let addition = choice.addition,
              addition.machine.connection === connection(id.hostID),
              homeProject(choice.project, in: model) == choice else { return }
        let home = HomeAddition(choice, target: addition, model: model, workspace: selected?.workspace)
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self, let model = home.model else { return false }
            if self.sheet == nil { return self.homeProject(choice.project, in: model) == choice }
            return self.checkAddition(home)
        }
        openAddProject(onHost: id.hostID, target: addition, mode: .clone, home: home, current: current)
    }

    private func pinAddition(_ home: HomeAddition) {
        homeAddition = home
        firstRepositoryScope = { [weak self] in self?.checkAddition(home) == true }
    }

    private func additionTarget(_ form: AddProjectModel, home: HomeAddition) -> HomeRepositoryTarget? {
        let id = form.machineID
        let matches = hosts().filter { $0.chip.id == id }
        guard let model = home.model, model.appGeneration == home.appGeneration,
              let app = model.registeredApp(), app.work === self, !home.retired,
              matches.count == 1, let host = matches.first, isConnected(id),
              let next = HomeRepositoryTarget(organizationID: form.organizationID, on: host, in: app),
              next.machine.connection === connection(id) else { return nil }
        let source = home.source
        if source.project.id.hostID == id {
            guard host.work.projects.filter({ $0.projectID == source.repository.projectID }) == [source.repository] else { return nil }
        }
        // A terminal deliberately replaces Home and clears the workspace selection.
        if let pinned = home.terminalHost {
            guard pickedHostID == pinned, currentHostID == pinned, selectedWorkspaceID == nil,
                  let owner = model.owner, owner.work === self, !owner.chief.isOn, !owner.palette.isOpen,
                  owner.window?.attachedSheet == nil, !chatSheetIsOpen() else { return nil }
            if sheet == nil {
                guard !owner.root.hasSheet, home.resumedOverlay == nil else { return nil }
            } else {
                guard home.visit == model.overviewVisit, let overlay, overlay === home.resumedOverlay,
                      overlay.superview === owner.root, !overlay.isHiddenOrHasHiddenAncestor,
                      overlay.content is AddProjectSheet, !PageCover.isCovered(overlay) else { return nil }
            }
        } else {
            guard homeConnection(sheetHostID, in: model, checkingSheet: true) != nil, home.visit == model.overviewVisit,
                  model.forward == source.visit, model.owner?.home.isOn == source.inHome,
                  currentHostID == source.host, panel?.sidebar.projectID == source.filter,
                  selectedHostID == source.selectedHost, selectedWorkspaceID == source.selectedWorkspace,
                  selected?.workspace.createdMs == home.workspaceCreated else { return nil }
        }
        return next
    }

    private func checkAddition(_ home: HomeAddition) -> Bool {
        guard homeAddition === home, case .addProject(let form) = sheet, form.machineID == sheetHostID else { return false }
        let current = matchesAddition(form, home: home)
        if !current { home.retired = true }
        return current
    }

    private func matchesAddition(_ form: AddProjectModel, home: HomeAddition) -> Bool {
        guard let next = additionTarget(form, home: home) else { return false }
        let old = home.target
        guard old.machine == next.machine, old.generation == next.generation, old.epoch == next.epoch else { return false }
        if old.organization != next.organization {
            guard let assignment = home.assignment, assignment == next.organization else { return false }
            home.target = next
            home.assignment = nil
        }
        if !form.loginPicked && home.terminalHost == nil && old.login != next.login {
            guard firstWorkingLogin(old, next, form: form) else { return false }
            home.target = next
            home.login = next.login
        }
        if form.loginID.isEmpty { return home.login == nil }
        guard let login = home.login, login.gitLoginID.utf8.elementsEqual(form.loginID.utf8),
              let state = work(of: form.machineID) else { return false }
        return state.gitLogins.filter { $0.gitLoginID == form.loginID } == [login]
    }

    /// A deliberate edit replaces the target only after the old scope has passed its checks.
    private func bindAddition(_ form: AddProjectModel) -> Bool {
        guard let home = homeAddition else { return true }
        let logins = form.logins.filter { $0.gitLoginID == form.loginID }
        guard let target = additionTarget(form, home: home),
              form.organizations.filter({ $0.organizationID == form.organizationID }) == [target.organization].compactMap({ $0 }),
              form.loginID.isEmpty || (logins.count == 1 && logins.first?.state == .loggedIn &&
                  work(of: form.machineID)?.gitLogins.filter({ $0.gitLoginID == form.loginID }) == logins)
        else { return false }
        if target.machine != home.target.machine { home.connectionGeneration = nil }
        home.target = target
        home.login = form.loginID.isEmpty ? nil : logins.first
        home.assignment = nil
        return true
    }

    /// The confirmation belongs to one connection. A lost reply must never submit a new creation.
    @discardableResult
    func createHomeWorkspace(_ choice: HomeProjectChoice, generation: Int, in model: DashboardModel,
                             stillSelected: @escaping @MainActor () -> Bool) -> Bool {
        let id = choice.project.id
        guard creatingFromHome == nil, choice.canCreate, stillSelected(), homeProject(choice.project, in: model) == choice,
              let link = connection(id.hostID), ObjectIdentifier(link) == choice.connection else { return false }
        creatingFromHome = id
        Task { [weak self, weak model] in
            guard let self else { return }
            defer { self.creatingFromHome = nil }
            @MainActor func current() -> Bool {
                guard let model else { return false }
                return stillSelected() && self.homeProject(choice.project, in: model) == choice
            }
            guard await link.chatActionGeneration == generation, current() else {
                self.notice("The Mac or project changed. No workspace was requested.")
                return
            }
            let command = BNCreateWorkspace.with { $0.projectID = id.projectID }
            let made: BNWorkspace
            switch await self.requestWorkspace(command, on: link, generation: generation,
                                               machine: choice.project.machine, project: choice.project.title) {
            case .success(let workspace): made = workspace
            case .failure(let error):
                self.notice(error.message)
                return
            }
            guard await link.chatActionGeneration == generation, current() else {
                self.notice("Workspace created in \(choice.project.title). Open it from the workspace list.")
                return
            }
            model?.leaveHome()
            if choice.host == id.hostID { self.panel?.sidebar.showCreated(made.workspaceID) }
            self.openBlankWorkspace(made, on: id.hostID, link: link, generation: generation)
            if choice.host != id.hostID { self.panel?.sidebar.showCreated(made.workspaceID) }
        }
        return true
    }

    /// A workspace row's menu: "Rename…" (CONTRACTS-2.md 6.7), then the app's items for it (part 8's moves).
    /// `nil` when it has none.
    private func menu(forRow workspaceID: String, onHost hostID: String) -> NSMenu? {
        let menu = rowMenu(workspaceID, hostID) ?? NSMenu()
        // A workspace that moves or moved is read-only here (CONTRACTS-8.md 7.12).
        if let workspace = work(of: hostID)?.workspaces.first(where: { $0.workspaceID == workspaceID }),
            workspace.state != .moved, workspace.state != .moving
        {
            WorkspaceRenamePick.add(to: menu) { [weak self] in self?.panel?.beginRename(workspaceID, title: workspace.label) }
            panel?.addPin(to: menu, for: workspace, onHost: hostID, in: self)
        }
        return menu.items.isEmpty ? nil : menu
    }

    /// CONTRACTS-2.md 6.7: the owner's title of a workspace, from the field of its row. Empty: the host's own
    /// title again. The host sends the workspace back with it; a refusal is a notice.
    func rename(_ workspaceID: String, to title: String, onHost hostID: String) {
        var rename = BNRenameWorkspace()
        rename.workspaceID = workspaceID
        rename.title = title
        Task {
            if case .failure(let failure) = await self.run(.renameWorkspace(rename), onHost: hostID) {
                self.notice("\(self.name(of: hostID)) did not rename the workspace: \(failure.message)")
            }
        }
    }

    private func retry(_ workspaceID: String, onHost hostID: String) async {
        var retry = BNRetryWorkspace()
        retry.workspaceID = workspaceID
        if case .failure(let failure) = await run(.retryWorkspace(retry), onHost: hostID) {
            notice("\(name(of: hostID)) did not try the workspace again: \(failure.message)")
        }
    }

    /// "Discard" of the question: sends `discard_workspace` and closes the question.
    public func confirmDiscard() {
        guard case .discard(let workspaceID) = sheet else { return }
        let hostID = sheetHostID
        closeSheet()
        Task {
            var discard = BNDiscardWorkspace()
            discard.workspaceID = workspaceID
            if case .failure(let failure) = await self.run(.discardWorkspace(discard), onHost: hostID) {
                self.notice("\(self.name(of: hostID)) did not discard the workspace: \(failure.message)")
            }
        }
    }

    /// "Cancel" of the question: nothing is removed.
    public func cancelDiscard() {
        guard case .discard = sheet else { return }
        closeSheet()
    }

    // MARK: - Add a project

    private func openAddProject(onHost hostID: String, target: HomeRepositoryTarget? = nil, mode: AddProjectMode = .open,
                                sample: SidebarView? = nil, home: HomeAddition? = nil, current: (@MainActor () -> Bool)? = nil) {
        let state = work(of: hostID) ?? WorkState()
        var model = AddProjectModel()
        model.organizations = state.organizations
        model.logins = state.gitLogins
        model.machines = machineChoices(keeping: hostID)
        model.machineID = hostID
        if let target {
            guard current?() == true else { return }
            model.organizationID = target.organization?.organizationID ?? ""
            model.mode = mode
        } else if let sample {
            model.organizationID = sample.organization?.id ?? ""
        } else if let first = state.organizations.first {
            model.organizationID = first.organizationID
        }
        // Card A1703. The organization's login when it works, else the first one of the machine that works.
        model.loginID = AddProjectModel.chosenLogin(organizationID: model.organizationID, organizations: model.organizations, logins: model.logins)
        open(.addProject(model), onHost: hostID)
        guard sample == nil else { return }
        if let home { pinAddition(home) }
        // An empty token is the home folder of the host user.
        listFolder("", initial: current)
        // The repositories load at once, so "Clone from GitHub" shows them with no wait.
        loadRepos(initial: current)
    }

    public func send(_ action: AddProjectAction) {
        guard case .addProject(let adding) = sheet else { return }
        if let scope = firstRepositoryScope {
            if case .cancel = action {
                closeSheet()
                return
            }
            guard initialRead(scope, sheet: sheetNumber) else { return }
            if homeAddition != nil && (adding.busy || adding.loggingIn) { return }
            if homeAddition != nil, case .confirm(.open) = action, adding.picker.loading { return }
            if case .confirm(let request) = action, adding.request != request {
                guard case .clone = request, let failed = adding.clone, failed.ended,
                      failed.failure != nil, failed.request == request, !adding.loggingIn else { return }
                // Try again keeps the failed steps visible. Revalidate the form underneath them.
                var reviewed = adding
                reviewed.clone = nil
                guard reviewed.request == request else { return }
            }
            if case .setOrganization(let id) = action, id != adding.organizationID {
                guard adding.organizations.count(where: { $0.organizationID == id }) == 1 else { return }
                if homeAddition == nil { firstRepositoryScope = nil }
            }
        }
        switch action {
        case .setMode(let mode):
            changeAdd {
                $0.mode = mode
                // After a clone that failed, the ways bring the form back.
                if $0.clone?.ended == true { $0.clone = nil }
            }
            if case .addProject(let model) = sheet, mode == .clone, model.repos.isEmpty, !model.reposLoading { loadRepos() }
        case .setOrganization(let id):
            var updated = adding
            updated.organizationID = id
            if updated.clone?.ended == true { updated.clone = nil }
            if !updated.loginPicked {
                updated.loginID = AddProjectModel.chosenLogin(organizationID: id, organizations: updated.organizations, logins: updated.logins)
            }
            let load = adding.loginID != updated.loginID
            if load { updated.repos = []; updated.selectedRepo = nil }
            guard bindAddition(updated) else { return }
            changeAdd { $0 = updated }
            if load { loadRepos() }
        case .listFolder(let token):
            listFolder(token)
        case .selectFolder(let token):
            changeAdd { $0.picker.selectedToken = token }
        case .setLogin(let id):
            var updated = adding
            updated.loginID = id
            updated.loginPicked = true
            updated.repos = []
            updated.selectedRepo = nil
            guard bindAddition(updated) else { return }
            changeAdd { $0 = updated }
            loadRepos()
        case .setRepoOwner(let owner):
            changeAdd {
                $0.repoOwner = owner
                $0.repos = []
                $0.selectedRepo = nil
            }
            loadRepos()
        case .setRepoFilter(let filter):
            changeAdd { $0.repoFilter = filter }
        case .selectRepo(let repo):
            changeAdd { $0.selectedRepo = repo }
        case .setNewName(let name):
            changeAdd { $0.newName = name }
        case .setPrivate(let isPrivate):
            changeAdd { $0.isPrivate = isPrivate }
        case .confirm(let request):
            confirm(request)
        case .cancel:
            closeSheet()
        case .setMachine(let hostID):
            switchMachine(to: hostID)
        case .logIn:
            logIn()
        case .createWorkspace:
            createFirstWorkspace()
        }
    }

    /// Changes the model of the sheet "Add a project", when sheet `number`
    /// is still the one that is open. False: it is not, and nothing changed.
    @discardableResult
    private func changeAdd(sheet number: Int? = nil, _ change: (inout AddProjectModel) -> Void) -> Bool {
        guard number == nil || number == sheetNumber, case .addProject(var model) = sheet else { return false }
        change(&model)
        sheet = .addProject(model)
        changed()
        return true
    }

    /// Card A1703. The machines of the field at the top of "Add a project": the connected ones, in the order of the
    /// hosts, and `hostID` whatever its state.
    private func machineChoices(keeping hostID: String) -> [HostChip] {
        hosts().map(\.chip).filter { $0.id == hostID || isConnected($0.id) }
    }

    /// Card A1703. Another machine in the field (CONTRACTS-17.md 4.2 rule 1): its organizations and logins, the
    /// login chosen again, its repositories and its home folder. An answer for the machine before changes nothing.
    private func switchMachine(to hostID: String) {
        guard case .addProject(var model) = sheet, hostID != sheetHostID, !model.busy, model.clone?.isRunning != true, model.added == nil,
            model.machines.contains(where: { $0.id == hostID }), let state = work(of: hostID)
        else { return }
        model.machineID = hostID
        model.machines = machineChoices(keeping: hostID)
        model.organizations = state.organizations
        model.logins = state.gitLogins
        // "Personal" has the same ID on every machine (CONTRACTS-2.md 2): the same organization stays chosen.
        if !state.organizations.contains(where: { $0.organizationID == model.organizationID }) {
            model.organizationID = state.organizations.first?.organizationID ?? ""
        }
        model.loginPicked = false
        model.loginID = AddProjectModel.chosenLogin(organizationID: model.organizationID, organizations: model.organizations, logins: model.logins)
        model.repos = []
        model.selectedRepo = nil
        model.reposError = nil
        model.reposLoading = false
        model.picker = FolderPickerState()
        model.clone = nil
        model.error = nil
        guard bindAddition(model) else { return }
        if homeAddition == nil { firstRepositoryScope = nil }
        sheetHostID = hostID
        sheetNumber += 1
        sheet = .addProject(model)
        changed()
        listFolder("")
        loadRepos()
    }

    /// Picking a different machine starts a new sheet.
    private func initialRead(_ current: (@MainActor () -> Bool)?, sheet number: Int) -> Bool {
        guard let current else { return true }
        guard number == sheetNumber, case .addProject = sheet else { return false }
        guard current() else {
            closeSheet()
            notice("The Mac, project or organization changed. Open Add repository again.")
            return false
        }
        return true
    }

    private func listFolder(_ token: String, initial: (@MainActor () -> Bool)? = nil) {
        let number = sheetNumber
        let hostID = sheetHostID
        let folderID = UUID()
        homeAddition?.currentFolder = folderID
        let initial = initial ?? firstRepositoryScope
        changeAdd {
            $0.picker.loading = true
            $0.picker.error = nil
        }
        Task {
            guard self.initialRead(initial, sheet: number) else { return }
            var list = BNListFolder()
            list.folderToken = token
            let result = await self.runAddition(.listFolder(list), onHost: hostID, sheet: number, folder: folderID)
            self.changeAdd(sheet: number) { model in
                guard self.homeAddition == nil || self.homeAddition?.currentFolder == folderID else { return }
                switch result {
                case .success(.folder(var folder)):
                    guard initial?() != false else {
                        model.picker.loading = false
                        model.picker.error = "The Mac or project changed. Open Add repository again."
                        return
                    }
                    // Card A3001 (CONTRACTS-30.md 10.2 rule 3): Chief's folder is not offered as a project.
                    let chief = Set((self.work(of: hostID)?.projects ?? []).filter(\.chief).map(\.folderName))
                    folder.entries.removeAll { $0.isProject && chief.contains($0.name) }
                    model.picker.show(folder)
                case .success:
                    model.picker.loading = false
                    model.picker.error = "The host sent no folder list."
                case .failure(let failure):
                    model.picker.loading = false
                    model.picker.error = failure.message
                }
            }
        }
    }

    /// Lists the repositories of the chosen login, for the way "Clone from
    /// GitHub". Without a login that is logged in there is nothing to ask.
    private func loadRepos(initial: (@MainActor () -> Bool)? = nil) {
        guard case .addProject(var model) = sheet, model.loginWorks else { return }
        beginRepos(&model, initial: initial)
        sheet = .addProject(model)
        changed()
    }

    /// Card A1703. Asks for the repositories of `model`'s login and marks them on their way; the answer comes into
    /// the sheet that is open then, when it is still this one and still wants them. It draws nothing itself, so the
    /// drawing of the sheet can call it.
    private func beginRepos(_ model: inout AddProjectModel, initial: (@MainActor () -> Bool)? = nil) {
        guard model.loginWorks else { return }
        let number = sheetNumber
        let hostID = sheetHostID
        let scope = initial ?? firstRepositoryScope
        let listID = UUID()
        homeAddition?.currentList = listID
        var list = BNListRepos()
        list.gitLoginID = model.loginID
        list.owner = model.repoOwner
        model.reposLoading = true
        model.reposError = nil
        Task {
            guard self.initialRead(scope, sheet: number) else { return }
            if initial != nil {
                guard case .addProject(let adding) = self.sheet, adding.loginID == list.gitLoginID,
                      adding.repoOwner == list.owner, !adding.loginPicked else { return }
            }
            let result = await self.runAddition(.listRepos(list), onHost: hostID, sheet: number, list: listID)
            self.changeAdd(sheet: number) { model in
                // The owner picked another login or owner in between.
                guard model.loginID == list.gitLoginID, model.repoOwner == list.owner,
                      self.homeAddition == nil || self.homeAddition?.currentList == listID,
                      initial == nil || !model.loginPicked else { return }
                model.reposLoading = false
                switch result {
                case .success(.repos(let repos)):
                    guard scope?() != false else {
                        model.reposError = "The Mac or project changed. Open Add repository again."
                        return
                    }
                    model.repos = repos.repos
                    model.reposError = nil
                case .success:
                    model.reposError = "\(self.name(of: hostID)) sent no repository list."
                case .failure(let failure):
                    model.reposError = "\(self.name(of: hostID)) did not list the repositories: \(failure.message)"
                }
            }
        }
    }

    private func runAddition(
        _ command: BNCommand.OneOf_Body, onHost hostID: String, sheet number: Int,
        id: String = BastionID.make(), list: UUID? = nil, folder: UUID? = nil
    ) async -> Result<BNCommandResult.OneOf_Result, CommandFailure> {
        guard let home = homeAddition else {
            return await runWithID(command, onHost: hostID, id: id).result
        }
        let machine = home.target.machine
        let stale = CommandFailure(message: "The Mac, project or login changed. Check the current state and open Add repository again.")
        @MainActor func current() -> Bool {
            number == sheetNumber && hostID == machine.record.id && (list == nil || list == home.currentList)
                && (folder == nil || folder == home.currentFolder) && checkAddition(home)
        }
        guard current() else { return .failure(stale) }
        let generation = await machine.connection.chatActionGeneration
        guard current() else { return .failure(stale) }
        guard let generation, home.connectionGeneration == nil || home.connectionGeneration == generation else {
            home.retired = true
            return .failure(stale)
        }
        home.connectionGeneration = generation
        do {
            let result = try await machine.connection.runRepositoryCommand(
                command, id: id, generation: generation, expectedHostID: machine.welcome)
            guard current() else { return .failure(stale) }
            switch result.result {
            case .error(let error)?: return .failure(CommandFailure(message: error.message))
            case let answer?: return .success(answer)
            case nil: return .failure(CommandFailure(message: "The Mac sent no result. Check its current state."))
            }
        } catch {
            if current() { home.retired = true }
            return .failure(CommandFailure(message: "The result was not confirmed. Check the Mac before trying again. \(error)"))
        }
    }

    private func confirm(_ request: AddProjectRequest) {
        let body: BNCommand.OneOf_Body
        var clone: AddProjectClone?
        let hostID = sheetHostID
        // Part 17 (CONTRACTS-17.md 3.4): the command's ID is made here, so the clone's live steps match from the first.
        let commandID = BastionID.make()
        switch request {
        case .open(let folderToken, let organizationID):
            var open = BNOpenProject()
            open.folderToken = folderToken
            open.organizationID = organizationID
            body = .openProject(open)
        case .clone(let gitLoginID, let repo, let organizationID):
            var command = BNCloneProject()
            command.gitLoginID = gitLoginID
            command.repo = repo
            command.organizationID = organizationID
            body = .cloneProject(command)
            // Card A1703. Its steps are the ones that come after this (CONTRACTS-17.md 3.4).
            clone = AddProjectClone(request: request, repo: repo, startedAt: now(), known: Set(commandSteps(hostID).keys))
            clone?.commandID = commandID
        case .create(let name, let gitLoginID, let isPrivate, let organizationID):
            var create = BNCreateProject()
            create.name = name
            create.gitLoginID = gitLoginID
            create.private = isPrivate
            create.organizationID = organizationID
            body = .createProject(create)
        }
        let number = sheetNumber
        let scope = firstRepositoryScope
        changeAdd {
            $0.busy = true
            $0.error = nil
            $0.clone = clone
        }
        Task {
            guard self.initialRead(scope, sheet: number) else { return }
            let result = await self.runAddition(body, onHost: hostID, sheet: number, id: commandID)
            if number == self.sheetNumber, self.homeAddition?.retired == true {
                self.closeSheet()
                if case .failure(let failure) = result { self.notice(failure.message) }
                else { self.notice("The project change could not be confirmed. Check the project list before trying again.") }
                return
            }
            switch result {
            case .success(.project(let project)):
                guard number == self.sheetNumber else { return }
                self.firstRepositoryScope = nil
                // "Open a folder" keeps its single answer: the sheet closes, the project is in the list.
                guard case .open = request else {
                    self.changeAdd(sheet: number) { model in
                        model.busy = false
                        model.added = AddedProject(projectID: project.projectID, name: project.name)
                        self.endClone(&model, commandID: commandID, failure: nil, onHost: hostID)
                    }
                    return
                }
                self.closeSheet()
            case .success:
                self.changeAdd(sheet: number) {
                    $0.busy = false
                    $0.error = "The host sent no project."
                    self.endClone(&$0, commandID: commandID, failure: "The host sent no project.", onHost: hostID)
                    if $0.clone != nil { $0.error = nil }
                }
            case .failure(let failure):
                self.changeAdd(sheet: number) {
                    $0.busy = false
                    $0.error = failure.message
                    self.endClone(&$0, commandID: commandID, failure: failure.message, onHost: hostID)
                    // A failed step holds the cause, in red under it (3.4 rule 2).
                    if $0.clone != nil { $0.error = nil }
                }
            }
        }
    }

    /// Card A1703. The clone answered: its steps are the host's last ones for its `command_id`, which the result
    /// names; `failure` is its error.
    private func endClone(_ model: inout AddProjectModel, commandID: String, failure: String?, onHost hostID: String) {
        guard var clone = model.clone else { return }
        if !commandID.isEmpty { clone.commandID = commandID }
        if let steps = clone.match(commandSteps(hostID)) { clone.take(steps, now: now()) }
        clone.failure = failure
        clone.ended = true
        model.clone = clone
    }

    /// Card A1703. "Create first workspace" (CONTRACTS-17.md 4.2 rule 4): a workspace as the "+" of the project
    /// makes it, selected, and the sheet closes. A failure stays in the sheet.
    private func createFirstWorkspace() {
        guard case .addProject(let model) = sheet, let added = model.added, !added.creatingWorkspace else { return }
        let number = sheetNumber
        let hostID = sheetHostID
        changeAdd {
            $0.added?.creatingWorkspace = true
            $0.error = nil
        }
        Task {
            switch await self.makeWorkspace(projectID: added.projectID, onHost: hostID, withChat: true) {
            case .success:
                if number == self.sheetNumber { self.closeSheet() }
            case .failure(let failure):
                let shown = self.changeAdd(sheet: number) {
                    $0.added?.creatingWorkspace = false
                    $0.error = failure.message
                }
                // The sheet was closed while it ran: the cause still shows.
                if !shown { self.notice(failure.message) }
            }
        }
    }

    /// Card A1703. "Log in" where no login works (CONTRACTS-17.md 4.2 rule 3): the terminal of a login of the
    /// machine that waits for its owner, else a new login and its terminal "GitHub login" (CONTRACTS-2.md 7). The
    /// sheet steps aside for the terminal; once the login works, it is the organization's and the sheet comes back
    /// with its repositories.
    private func logIn() {
        guard case .addProject(let model) = sheet, !model.loggingIn else { return }
        let hostID = sheetHostID
        let number = sheetNumber
        let logins = work(of: hostID)?.gitLogins ?? []
        if let open = logins.first(where: { $0.state != .loggedIn && !$0.terminalID.isEmpty }) {
            waitForLogin(open, model: model, onHost: hostID)
            return
        }
        let scope = firstRepositoryScope
        var create = BNCreateGitLogin()
        create.name = Self.newLoginName(taken: logins.map(\.name))
        changeAdd {
            $0.loggingIn = true
            $0.error = nil
        }
        Task {
            guard self.initialRead(scope, sheet: number) else { return }
            let failure: String
            switch await self.runAddition(.createGitLogin(create), onHost: hostID, sheet: number) {
            case .success(.gitLogin(let login)):
                guard number == self.sheetNumber, case .addProject(var model) = self.sheet else { return }
                model.loggingIn = false
                guard self.initialRead(scope, sheet: number) else { return }
                self.waitForLogin(login, model: model, onHost: hostID)
                return
            case .success:
                failure = "\(self.name(of: hostID)) did not open a login: an answer with no login."
            case .failure(let error):
                failure = "\(self.name(of: hostID)) did not open a login: \(error.message)"
            }
            let shown = self.changeAdd(sheet: number) {
                $0.loggingIn = false
                $0.error = failure
            }
            // The sheet was closed while it ran: the cause still shows.
            if !shown { self.notice(failure) }
        }
    }

    /// "GitHub", else "GitHub 2" to "GitHub 9": a name that no login of the machine has (CONTRACTS-2.md 3.1, a
    /// name is unique without case).
    nonisolated static func newLoginName(taken: [String]) -> String {
        let names = Set(taken.map { $0.lowercased() })
        return (["GitHub"] + (2...9).map { "GitHub \($0)" }).first { !names.contains($0.lowercased()) } ?? "GitHub \(taken.count + 1)"
    }

    /// The sheet steps aside and the login's terminal comes in front, as "New login" of the Account page shows it
    /// (card A949): among the terminals of no workspace.
    private func waitForLogin(_ login: BNGitLogin, model: AddProjectModel, onHost hostID: String) {
        let home = homeAddition
        if let home {
            guard checkAddition(home), !login.gitLoginID.isEmpty, !login.terminalID.isEmpty,
                  let state = work(of: hostID),
                  state.gitLogins.filter({ $0.gitLoginID == login.gitLoginID }).allSatisfy({ $0 == login }),
                  state.gitLogins.count(where: { $0.gitLoginID == login.gitLoginID }) <= 1 else {
                closeSheet()
                notice("The GitHub login changed. Open Add repository again.")
                return
            }
            home.terminalHost = hostID
            pickedHostID = hostID
            selectedHostID = nil
        }
        firstRepositoryScope = nil
        sheet = nil
        sheetNumber += 1
        waitingLogin = WaitingLogin(hostID: hostID, login: login, organizationID: model.organizationID,
                                    model: model, home: home, sheet: sheetNumber)
        selectedWorkspaceID = nil
        isListOpen = false
        showTerminal(login.terminalID)
        changed()
    }

    /// Card A1703. The login that "Log in" waits for works: it becomes the organization's login, and the sheet comes
    /// back on "Clone from GitHub" with its repositories loading. With another sheet open, only the organization
    /// changes: that sheet chooses the login by itself.
    private func finishLogin() {
        guard let waiting = waitingLogin else { return }
        if let home = waiting.home {
            guard waiting.sheet == sheetNumber, !chatSheetIsOpen(), selectedWorkspaceID == nil,
                  let next = additionTarget(waiting.model, home: home), next.machine == home.target.machine,
                  next.epoch == home.target.epoch, next.generation == home.target.generation,
                  next.organization == home.target.organization else {
                waitingLogin = nil
                notice("The project or Mac changed during login. Open Add repository again.")
                return
            }
        }
        guard let state = work(of: waiting.hostID) else { return }
        let matches = state.gitLogins.filter { $0.gitLoginID == waiting.login.gitLoginID }
        guard matches.count <= 1, matches.allSatisfy({ $0.name == waiting.login.name &&
            ($0.terminalID.isEmpty || $0.terminalID == waiting.login.terminalID) }) else {
            waitingLogin = nil
            notice("The GitHub login changed. Open Add repository again.")
            return
        }
        guard let login = matches.first, login.state == .loggedIn else { return }
        waitingLogin = nil
        var model = waiting.model
        model.mode = .clone
        model.logins = state.gitLogins
        model.loginID = login.gitLoginID
        model.loginPicked = false
        model.repos = []
        model.selectedRepo = nil
        model.error = nil
        if let home = waiting.home {
            home.login = login
            guard matchesAddition(model, home: home) else {
                notice("The destination changed during login. Open Add repository again.")
                return
            }
            var assignment = home.target.organization
            assignment?.gitLoginID = login.gitLoginID
            model.loggingIn = assignment != home.target.organization
            open(.addProject(model), onHost: waiting.hostID)
            home.resumedOverlay = overlay
            if let dashboard = home.model { home.visit = dashboard.overviewVisit }
            pinAddition(home)
            guard model.loggingIn, let assignment else {
                loadRepos()
                return
            }
            home.assignment = assignment
            let number = sheetNumber
            Task {
                guard number == self.sheetNumber, self.homeAddition === home else { return }
                let update = BNUpdateOrganization.with { $0.organization = assignment }
                let result = await self.runAddition(.updateOrganization(update), onHost: waiting.hostID, sheet: number)
                guard number == self.sheetNumber, self.homeAddition === home else { return }
                guard case .success(.organization(let confirmed)) = result, confirmed == assignment,
                      self.checkAddition(home) else {
                    self.closeSheet()
                    if case .failure(let problem) = result { self.notice(problem.message) }
                    else { self.notice("Login assignment was not confirmed. Check the organization before trying again.") }
                    return
                }
                self.changeAdd { $0.loggingIn = false }
                self.loadRepos()
            }
            return
        }
        if var organization = state.organizations.first(where: { $0.organizationID == waiting.organizationID }),
            organization.gitLoginID != login.gitLoginID
        {
            organization.gitLoginID = login.gitLoginID
            var update = BNUpdateOrganization()
            update.organization = organization
            let hostID = waiting.hostID
            Task {
                if case .failure(let failure) = await self.run(.updateOrganization(update), onHost: hostID) {
                    self.notice("\(self.name(of: hostID)) did not make \(login.name) the login of \(organization.name): \(failure.message)")
                }
            }
        }
        guard sheet == nil, !chatSheetIsOpen() else { return }
        open(.addProject(model), onHost: waiting.hostID)
        loadRepos()
    }

    /// For a try by a script: adds the folder at `path` as a project of a
    /// host, as the sheet does it. It walks the folder lists of the host
    /// from the top of the disk down by the names of the path, and opens
    /// the folder in the first organization. Returns the ID of the project.
    public func openProject(atPath path: String, onHost hostID: String) async throws -> String {
        func list(_ token: String) async throws -> BNFolderList {
            var command = BNListFolder()
            command.folderToken = token
            switch await run(.listFolder(command), onHost: hostID) {
            case .success(.folder(let folder)): return folder
            case .success: throw AppError.host("an answer with no folder list")
            case .failure(let failure): throw AppError.host(failure.message)
            }
        }
        var folder = try await list("")
        while !folder.crumbs.isEmpty {
            folder = try await list(folder.parentToken)
        }
        for name in URL(fileURLWithPath: path).resolvingSymlinksInPath().pathComponents.dropFirst() {
            guard let entry = folder.entries.first(where: { $0.name == name }) else {
                throw AppError.host("no folder \(name) in /\(folder.crumbs.joined(separator: "/"))")
            }
            folder = try await list(entry.folderToken)
        }
        var open = BNOpenProject()
        open.folderToken = folder.folderToken
        open.organizationID = work(of: hostID)?.organizations.first?.organizationID ?? ""
        switch await run(.openProject(open), onHost: hostID) {
        case .success(.project(let project)): return project.projectID
        case .success: throw AppError.host("an answer with no project")
        case .failure(let failure): throw AppError.host(failure.message)
        }
    }

    // MARK: - The settings of a project (card A927: the Settings window's Projects page)

    /// Every project of every host, sorted alphabetically by name (then host name and ID): what the Projects
    /// page's horizontal tab bar lists.
    public var settingsProjects: [ProjectSettingsRef] {
        // Card A3001: Chief's project is in no picker of a project (CONTRACTS-30.md 10.2 rule 3).
        let entries: [(ref: ProjectSettingsRef, name: String, host: String)] = hosts().flatMap { host in
            Self.withoutChief(host.work).projects.map {
                (ProjectSettingsRef(hostID: host.chip.id, projectID: $0.projectID), $0.name, host.chip.name)
            }
        }
        return entries.sorted { a, b in
            let byName = a.name.localizedCaseInsensitiveCompare(b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            let byHost = a.host.localizedCaseInsensitiveCompare(b.host)
            if byHost != .orderedSame { return byHost == .orderedAscending }
            return a.ref.projectID < b.ref.projectID
        }.map(\.ref)
    }

    /// The project that the page shows: the one chosen last while the workspace selected then is still the
    /// selected one (as the web's page starts again at the workspace's project), else the selected workspace's,
    /// else the first alphabetically. Nil when no host has a project.
    public var settingsProject: ProjectSettingsRef? {
        let all = settingsProjects
        if let choice = settingsChoice, choice.workspaceID == selectedWorkspaceID, all.contains(choice.project) { return choice.project }
        if let selected, let own = all.first(where: { $0.hostID == selected.hostID && $0.projectID == selected.workspace.projectID }) {
            return own
        }
        return all.first
    }

    /// A project as its host has it now, with the host's name and organizations.
    public func settingsHost(of ref: ProjectSettingsRef) -> (project: BNProject, hostName: String, organizations: [BNOrganization])? {
        guard let host = workHost(ref.hostID),
            let project = host.work.projects.first(where: { $0.projectID == ref.projectID })
        else { return nil }
        return (project, host.chip.name, host.work.organizations)
    }

    /// What the Projects page shows beside the host's values, by its row (`ProjectSettingsID`), or
    /// `ProjectSettingsID.problem` for the line under its title: a value that the form refused, or the host's
    /// error of the last save. Those of the project shown only.
    public var settingsNotes: [String: String] {
        notesProject != nil && notesProject == settingsProject ? notes : [:]
    }

    /// Sets the note of a row of `ref`; a note of another project forgets those of the one before.
    private func note(_ row: String, _ text: String?, of ref: ProjectSettingsRef) {
        if notesProject != ref {
            notesProject = ref
            notes = [:]
        }
        notes[row] = text
        objectWillChange.send()
    }

    /// The form that a change of the page starts from: the last form sent while it is on its way, or answered
    /// before the host's update came; else the project as its host has it. Card A927c: once the host's project
    /// changed after the send, whatever its values (its update, a hand edit of bastion.json), the host's wins.
    public func settingsForm(of ref: ProjectSettingsRef) -> ProjectSettingsForm? {
        guard let project = settingsHost(of: ref)?.project else { return nil }
        guard let sent = settingsSent[ref] else { return ProjectSettingsForm(project: project) }
        if sent.inFlight { return sent.form }
        guard project == sent.hostAtSend else {
            settingsSent[ref] = nil
            return ProjectSettingsForm(project: project)
        }
        return sent.form
    }

    /// True while a save of `ref` is on its way to its host: the page's switch waits for a new command then.
    public func isSaving(_ ref: ProjectSettingsRef) -> Bool {
        settingsSent[ref]?.inFlight == true
    }

    public func send(_ action: ProjectSettingsAction) {
        switch action {
        case .choose(let hostID, let projectID):
            let ref = ProjectSettingsRef(hostID: hostID, projectID: projectID)
            if ref != settingsProject { forgetSettingsNotes() }
            settingsChoice = (ref, selectedWorkspaceID)
            objectWillChange.send()
        case .change(let form, let row):
            guard let ref = settingsProject, ref.projectID == form.projectID else { return }
            change(form, row: row, of: ref, shown: true)
        case .leave(let form, let row, let hostID):
            change(form, row: row, of: ProjectSettingsRef(hostID: hostID, projectID: form.projectID), shown: false)
        case .save(let update):
            guard let ref = settingsProject, ref.projectID == update.projectID, let project = settingsHost(of: ref)?.project else { return }
            save(update, form: nil, ofRows: ProjectSettingsForm.rows(changedBy: update, from: project), to: ref)
        case .cancel:
            forgetSettingsNotes()
            objectWillChange.send()
        }
    }

    /// A row's change of `ref`: checked as the sheet checked it, then saved when it changes anything. `shown`:
    /// false for a field that left the page, whose refusal or error is not shown (nor any note touched).
    private func change(_ form: ProjectSettingsForm, row: String, of ref: ProjectSettingsRef, shown: Bool) {
        guard let base = settingsForm(of: ref) else { return }
        switch form.update() {
        case .failure(let problem):
            // Refused as the sheet refused it: nothing goes to the host.
            if shown { note(problem.row, problem.message, of: ref) }
        case .success(let update):
            // The same values written another way change nothing.
            if form.sameValues(as: base) {
                if shown { note(row, nil, of: ref) }
            } else {
                save(update, form: form, ofRows: [row], to: ref, shown: shown)
            }
        }
    }

    /// Sends `update_project` to the project's host. The notes of the rows it changes go; its error shows on its
    /// one row, or under the page's title when it changes several or none (not at all when not `shown`). `form`:
    /// what the next change starts from while this one is on its way.
    private func save(_ update: BNUpdateProject, form: ProjectSettingsForm?, ofRows rows: [String], to ref: ProjectSettingsRef, shown: Bool = true) {
        if shown {
            note(ProjectSettingsID.problem, nil, of: ref)
            for row in rows { note(row, nil, of: ref) }
        }
        let row = rows.count == 1 ? rows[0] : ProjectSettingsID.problem
        saveNumber += 1
        let save = saveNumber
        if let form, let project = settingsHost(of: ref)?.project {
            settingsSent[ref] = SentSettings(form: form.asSaved(), number: save, hostAtSend: project)
        }
        objectWillChange.send()
        let number = settingsNumber
        Task {
            let message: String
            let result = await self.run(.updateProject(update), onHost: ref.hostID)
            let last = self.settingsSent[ref]?.number == save
            switch result {
            case .success(.project):
                // Saved. The host publishes its update before it answers: once it is here, the host's project is
                // the one to start from, and this form goes (`settingsForm`).
                if last {
                    self.settingsSent[ref]?.inFlight = false
                    _ = self.settingsForm(of: ref)
                }
                self.objectWillChange.send()
                return
            case .success: message = "The host sent no project."
            case .failure(let failure): message = failure.message
            }
            // Not saved: the next change starts from the host's values again.
            if last { self.settingsSent[ref] = nil }
            // The answer of a save made in a visit of the page that is over, or by a field that left it, shows
            // nothing.
            guard shown, number == self.settingsNumber else {
                self.objectWillChange.send()
                return
            }
            let said = message.last.map { ".!?".contains($0) } == true ? message : "\(message)."
            self.note(row, "\(self.name(of: ref.hostID)) did not save it: \(said)", of: ref)
        }
    }

    private func forgetSettingsNotes() {
        notes = [:]
        notesProject = nil
        settingsNumber += 1
    }

    // MARK: - The settings of an organization (card A949: the Settings window's Account page)

    /// Opens the Settings window at Account with this organization of `hostID`: the heading's button in the list,
    /// the review's "Organization settings". The section "No organization" has no organization to change.
    public func openOrganizationSettings(_ organizationID: String, onHost hostID: String) {
        let ref = OrganizationRef(hostID: hostID, organizationID: organizationID)
        guard organizationHost(of: ref) != nil else { return }
        send(OrganizationSettingsAction.choose(ref))
        openSettings(.account)
    }

    /// The organization of the selected workspace's project. Nil when no workspace is selected, or its project
    /// has none.
    public var selectedOrganization: OrganizationRef? {
        guard let selected, let organizationID = selected.project?.organizationID, !organizationID.isEmpty else { return nil }
        let ref = OrganizationRef(hostID: selected.hostID, organizationID: organizationID)
        return organizationHost(of: ref) == nil ? nil : ref
    }

    /// Every organization of every host, the selected workspace's first, then each host's in the order it lists
    /// them: what the Account page's picker lists.
    public var settingsOrganizations: [OrganizationRef] {
        let all = hosts().flatMap { host in host.work.organizations.map { OrganizationRef(hostID: host.chip.id, organizationID: $0.organizationID) } }
        guard let own = selectedOrganization else { return all }
        return [own] + all.filter { $0 != own }
    }

    /// The organization that the Account page shows: the one chosen last while the workspace selected then is
    /// still the selected one (as the Projects page), else the selected workspace's, else the first. Nil when no
    /// host has one.
    public var settingsOrganization: OrganizationRef? {
        let all = settingsOrganizations
        if let choice = organizationChoice, choice.workspaceID == selectedWorkspaceID, all.contains(choice.organization) { return choice.organization }
        return all.first
    }

    /// An organization as its host has it now, with the host's name and its GitHub logins.
    public func organizationHost(of ref: OrganizationRef) -> (organization: BNOrganization, hostName: String, logins: [BNGitLogin])? {
        guard let host = workHost(ref.hostID),
            let organization = host.work.organizations.first(where: { $0.organizationID == ref.organizationID })
        else { return nil }
        return (organization, host.chip.name, host.work.gitLogins)
    }

    /// What the rows of `ref` show beside its values, by row (`OrganizationSettingsID`): a value that the form
    /// refused, or the host's error of the row's last command, in this visit of the page.
    public func organizationNotes(of ref: OrganizationRef) -> [String: String] {
        organizationNotes[ref] ?? [:]
    }

    /// The form that a row's change starts from: the last one sent while it is on its way, or answered before the
    /// host's update came; else the organization as its host has it. Once the host's organization changed after
    /// the send, the host's wins. (`update_organization` replaces every field: a second change made before the
    /// host's update never sends the first one's row back as it was.)
    public func organizationForm(of ref: OrganizationRef) -> OrganizationForm? {
        guard let organization = organizationHost(of: ref)?.organization else { return nil }
        guard let sent = organizationSent[ref] else { return OrganizationForm(organization: organization) }
        if sent.inFlight { return sent.form }
        guard organization == sent.hostAtSend else {
            organizationSent[ref] = nil
            return OrganizationForm(organization: organization)
        }
        return sent.form
    }

    public func send(_ action: OrganizationSettingsAction) {
        switch action {
        case .choose(let ref):
            // Card A949b: the notes are each organization's; an answer on its way still lands on its own (not on the
            // one shown now), and shows when the page comes back to it.
            organizationChoice = (ref, selectedWorkspaceID)
            objectWillChange.send()
        case .change(let form, let row, let ref, let quiet):
            changeOrganization(form, row: row, of: ref, quiet: quiet)
        case .newLogin(let name, let ref):
            newLogin(name, for: ref)
        case .checkLogin(let gitLoginID, let ref):
            guard !gitLoginID.isEmpty else { return }
            noteOrganization(OrganizationSettingsID.login, nil, of: ref)
            var check = BNCheckGitLogin()
            check.gitLoginID = gitLoginID
            let visit = organizationVisit
            Task {
                // The answer itself comes as an event of the host: the row shows the new state of the login.
                if case .failure(let failure) = await self.run(.checkGitLogin(check), onHost: ref.hostID) {
                    self.failOrganization(OrganizationSettingsID.login, "did not check the login", failure.message, of: ref, visit: visit)
                }
            }
        case .cancel:
            forgetOrganizationNotes()
            objectWillChange.send()
        }
    }

    /// A row's change of `ref`: checked as the sheet checked it, then saved when it changes anything. `quiet`: a
    /// field that left the page, whose refusal or error shows nowhere.
    private func changeOrganization(_ form: OrganizationForm, row: String, of ref: OrganizationRef, quiet: Bool) {
        guard let base = organizationForm(of: ref), form.organization.organizationID == ref.organizationID else { return }
        switch form.update() {
        case .failure(let problem):
            // Refused as the sheet refused it: nothing goes to the host.
            if !quiet { noteOrganization(row, problem.message, of: ref) }
        case .success(let update):
            // The same values written another way change nothing.
            if case .success(let before) = base.update(), before == update {
                if !quiet { noteOrganization(row, nil, of: ref) }
                return
            }
            saveOrganization(update, row: row, of: ref, quiet: quiet)
        }
    }

    /// Sends `update_organization` to the organization's host. The row's note goes; its error shows on the row
    /// (not at all when `quiet`, nor once the page's visit is over).
    private func saveOrganization(_ update: BNUpdateOrganization, row: String, of ref: OrganizationRef, quiet: Bool) {
        if !quiet { noteOrganization(row, nil, of: ref) }
        organizationSaves += 1
        let save = organizationSaves
        if let organization = organizationHost(of: ref)?.organization {
            organizationSent[ref] = SentOrganization(form: OrganizationForm(organization: update.organization), number: save, hostAtSend: organization)
        }
        objectWillChange.send()
        let visit = organizationVisit
        Task {
            let message: String
            let result = await self.run(.updateOrganization(update), onHost: ref.hostID)
            let last = self.organizationSent[ref]?.number == save
            switch result {
            case .success(.organization):
                // Saved. The host publishes its update before it answers: once it is here, the host's organization is
                // the one to start from, and this form goes (`organizationForm`).
                if last {
                    self.organizationSent[ref]?.inFlight = false
                    _ = self.organizationForm(of: ref)
                }
                self.objectWillChange.send()
                return
            case .success: message = "it sent no organization."
            case .failure(let failure): message = failure.message
            }
            // Not saved: the next change starts from the host's values again.
            if last { self.organizationSent[ref] = nil }
            guard !quiet else {
                self.objectWillChange.send()
                return
            }
            self.failOrganization(row, "did not save it", message, of: ref, visit: visit)
        }
    }

    /// "New login": the host makes it and opens its terminal "GitHub login", which belongs to no workspace. The
    /// window shows that group of tabs with nothing over it, in front of the Settings window: the owner types
    /// `gh auth login` there. The page goes on showing the organization.
    private func newLogin(_ name: String, for ref: OrganizationRef) {
        noteOrganization(OrganizationSettingsID.newLogin, nil, of: ref)
        var create = BNCreateGitLogin()
        create.name = name
        let visit = organizationVisit
        // Card A949b: what the window and the page showed at the click. A selection made since is the owner's: a
        // slow answer never undoes it, and says where the login's terminal is instead.
        let selectedThen = selectedWorkspaceID
        let shownThen = settingsOrganization
        Task {
            switch await self.run(.createGitLogin(create), onHost: ref.hostID) {
            case .success(.gitLogin(let login)):
                // An answer of a visit that is over shows nothing.
                guard visit == self.organizationVisit else { return }
                guard self.selectedWorkspaceID == selectedThen, self.settingsOrganization == shownThen else {
                    self.noteOrganization(
                        OrganizationSettingsID.newLogin,
                        "The login “\(login.name)” is made. Its terminal “GitHub login” waits among the terminals of no workspace: run gh auth login there.",
                        of: ref, info: true)
                    return
                }
                // With no workspace selected, the page would start again at the first organization: it keeps this one.
                if self.settingsOrganization == ref { self.organizationChoice = (ref, nil) }
                self.selectedWorkspaceID = nil
                self.isListOpen = false
                self.showTerminal(login.terminalID)
                self.changed()
                self.bringForward()
            case .success:
                self.failOrganization(OrganizationSettingsID.newLogin, "did not make the login", "it sent no login.", of: ref, visit: visit)
            case .failure(let failure):
                self.failOrganization(OrganizationSettingsID.newLogin, "did not make the login", failure.message, of: ref, visit: visit)
            }
        }
    }

    /// Sets the note of a row of `ref`, or clears it. `info`: it says what happened, it is no problem.
    private func noteOrganization(_ row: String, _ text: String?, of ref: OrganizationRef, info: Bool = false) {
        organizationNotes[ref, default: [:]][row] = text
        if info, text != nil {
            organizationInfo[ref, default: []].insert(row)
        } else {
            organizationInfo[ref]?.remove(row)
        }
        objectWillChange.send()
    }

    /// The rows of `ref` whose note says what happened, not a problem.
    public func organizationInfoRows(of ref: OrganizationRef) -> Set<String> {
        organizationInfo[ref] ?? []
    }

    /// Card A949b. A row's change that did not go: the organization's host is not connected. The row says so, and
    /// keeps what was typed for a later Return.
    public func organizationNotSent(_ row: String, of ref: OrganizationRef) {
        noteOrganization(row, "\(name(of: ref.hostID)) is not connected, so it was not saved.", of: ref)
    }

    /// A host's error on a row of `ref`: "Home Mac did not save it: …". `visit`: the visit of the page that the
    /// command was sent in; once it is over, the answer shows nothing.
    private func failOrganization(_ row: String, _ what: String, _ message: String, of ref: OrganizationRef, visit: Int) {
        guard visit == organizationVisit else {
            objectWillChange.send()
            return
        }
        let end = message.last.map { ".!?".contains($0) } == true ? message : "\(message)."
        noteOrganization(row, "\(name(of: ref.hostID)) \(what): \(end)", of: ref)
    }

    private func forgetOrganizationNotes() {
        organizationNotes = [:]
        organizationInfo = [:]
        organizationVisit += 1
    }

    // MARK: - Sheets and commands

    /// Only the host stream changes membership and order. The owner can switch hosts during a save.
    private func changeGroup(_ source: SidebarOwnerGroups, _ command: BNCommand.OneOf_Body) {
        guard let id = source.hostID, id == currentHostID, savingGroups.insert(id).inserted else { return }
        panel?.sidebar.groupUndo.clear()
        panel?.sidebar.ownerBusy = true
        let target = connection(id)
        if source.creation != nil, case .upsertWorkspaceGroup(let request) = command {
            panel?.sidebar.creatingGroupID = request.group.groupID
        }
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.savingGroups.remove(id)
                if self.currentHostID == id {
                    self.panel?.sidebar.creatingGroupID = nil
                    self.panel?.sidebar.ownerBusy = false
                }
            }
            @MainActor func failed(_ message: String, created: Bool = false) {
                let detail = created ? "Group created. Move failed. \(message)" : message
                if self.currentHostID == id { self.panel?.sidebar.ownerError = detail }
                self.notice(created ? "\(self.name(of: id)): \(detail)" : "\(self.name(of: id)) did not save the group change: \(detail)")
            }
            guard let connection = target, let version = await connection.connectionVersion,
                  let generation = await connection.chatActionGeneration else {
                failed("No connection to this host.")
                return
            }
            guard version != 1 else {
                failed("Update this host to use workspace groups.")
                return
            }
            guard self.currentHostID == id, self.connection(id) === connection, let work = self.work(of: id),
                  source.permits(command, now: SidebarOwnerGroups(hostID: id, work: work), projectID: self.panel?.sidebar.projectID) else {
                failed("Groups changed. Open the menu again.")
                return
            }
            if source.creation != nil, case .upsertWorkspaceGroup(let request) = command {
                guard let sidebar = self.panel?.sidebar, sidebar.creatingGroupID == request.group.groupID,
                      source.permitsCreation(now: sidebar.owner, projectID: sidebar.projectID) else {
                    failed("Groups or workspace changed. Open the menu again.")
                    return
                }
            }
            let undo: SidebarGroupUndo?
            if case .removeWorkspaceGroup(let request) = command {
                let latest = SidebarOwnerGroups(hostID: id, work: work)
                guard latest.members == source.members else { failed("Workspaces changed. Review My groups."); return }
                undo = SidebarGroupUndo(removing: request.groupID, on: id, work: work, connection: connection, generation: generation)
            } else {
                undo = nil
            }
            do {
                let result = try await connection.runWorkspaceGroup(command, generation: generation)
                guard SidebarOwnerGroups.matches(command, result) else { failed("Unexpected answer from the host."); return }
                if let undo, self.currentHostID == id, self.connection(id) === connection, self.groupByOwner,
                   let latest = self.work(of: id), let sidebar = self.panel?.sidebar {
                    sidebar.groupUndo.begin(undo) { [weak self] in self?.restoreGroup($0) }
                    sidebar.groupUndo.refresh(host: id, connection: connection, work: latest)
                }
                guard let creation = source.creation, case .upsertWorkspaceGroup(let request) = command,
                      case .workspaceGroup(let group) = result else { return }
                guard group.name == request.group.name, group.glyph == request.group.glyph, group.color == request.group.color else {
                    failed("Unexpected group from the host.")
                    return
                }
                let sidebar = self.panel?.sidebar
                if sidebar?.creatingGroupID == group.groupID { sidebar?.createdGroupID = group.groupID }
                guard let workspaceID = creation.workspaceID else { return }
                guard await connection.connectionVersion == version,
                      self.currentHostID == id, self.connection(id) === connection,
                      let sidebar, sidebar.creatingGroupID == group.groupID, let latest = self.work(of: id),
                      source.permitsCreation(now: sidebar.owner, projectID: sidebar.projectID, created: group),
                      source.permitsCreation(now: SidebarOwnerGroups(hostID: id, work: latest), projectID: sidebar.projectID, created: group)
                else {
                    failed("The host, group or workspace changed.", created: true)
                    return
                }
                let move = BNCommand.OneOf_Body.setWorkspaceGroup(.with { $0.workspaceID = workspaceID; $0.groupID = group.groupID })
                do {
                    let answer = try await connection.runWorkspaceGroup(move, generation: generation)
                    guard SidebarOwnerGroups.matches(move, answer), case .workspace(let workspace) = answer,
                          workspace.projectID == source.members[workspaceID]?.projectID,
                          workspace.createdMs == source.members[workspaceID]?.createdMs else {
                        failed("Unexpected workspace from the host.", created: true)
                        return
                    }
                } catch {
                    failed((error as? CommandError)?.message ?? AppModel.text(of: error), created: true)
                }
            } catch {
                failed((error as? CommandError)?.message ?? AppModel.text(of: error))
            }
        }
    }

    private func restoreGroup(_ undo: SidebarGroupUndo) {
        let id = undo.host
        guard currentHostID == id, connection(id) === undo.connection, groupByOwner,
              let sidebar = panel?.sidebar, sidebar.ownerForm == nil, !sidebar.ownerBusy,
              sidebar.workspacePress == nil, savingGroups.insert(id).inserted else {
            panel?.sidebar.ownerError = "The Sidebar changed. Review My groups."
            return
        }
        sidebar.ownerBusy = true
        sidebar.ownerError = nil
        Task {
            defer {
                savingGroups.remove(id)
                if self.currentHostID == id { sidebar.ownerBusy = false }
            }
            do {
                try await undo.restore {
                    guard self.currentHostID == id, self.connection(id) === undo.connection,
                          self.hosts().count(where: { $0.chip.id == id }) == 1 else { return nil }
                    return self.work(of: id)
                }
            } catch {
                let reason = (error as? CommandError)?.message ?? AppModel.text(of: error)
                let detail = "Couldn’t confirm the whole restore. \(reason)"
                if self.currentHostID == id { sidebar.ownerError = detail }
                self.notice("\(self.name(of: id)): \(detail)")
            }
        }
    }

    /// Opens a sheet. For the fixture mode too, which shows a sheet with no host.
    func open(_ sheet: Sheet, onHost hostID: String) {
        firstRepositoryScope = nil
        self.sheet = sheet
        sheetHostID = hostID
        sheetNumber += 1
        changed()
    }

    private func closeSheet() {
        guard sheet != nil else { return }
        firstRepositoryScope = nil
        sheet = nil
        sheetNumber += 1
        changed()
        focusTerminal()
    }

    private func work(of hostID: String?) -> WorkState? {
        hostID.flatMap(work(ofHost:))
    }

    private func name(of hostID: String) -> String {
        chip(ofHost: hostID)?.name ?? "The host"
    }

    /// Card S3201 (CONTRACTS-32.md 5.1 and 8.1): a command of the project icons sent to a host, for the Mac's
    /// look by itself (card A3202) and the Icon block of Settings → Projects (card A3203).
    func runIcon(_ command: BNCommand.OneOf_Body, onHost hostID: String) async -> Result<BNCommandResult.OneOf_Result, CommandFailure> {
        await run(command, onHost: hostID)
    }

    /// Sends a command to a host and waits for its result.
    private func run(_ command: BNCommand.OneOf_Body, onHost hostID: String) async -> Result<BNCommandResult.OneOf_Result, CommandFailure> {
        await runWithID(command, onHost: hostID).result
    }

    /// Card A1703. As `run`, with the `command_id` that the result names (empty when no result came): the steps of
    /// the command have it (CONTRACTS-17.md 3.1).
    private func runWithID(_ command: BNCommand.OneOf_Body, onHost hostID: String, id: String = BastionID.make()) async -> (
        commandID: String, result: Result<BNCommandResult.OneOf_Result, CommandFailure>
    ) {
        guard let connection = connection(hostID) else {
            return ("", .failure(CommandFailure(message: "no connection to this host")))
        }
        do {
            let result = try await connection.run(command, id: id)
            switch result.result {
            case .error(let error)?:
                return (result.commandID, .failure(CommandFailure(message: error.message)))
            case let answer?:
                return (result.commandID, .success(answer))
            case nil:
                return (result.commandID, .failure(CommandFailure(message: "an answer with no result")))
            }
        } catch {
            return ("", .failure(CommandFailure(message: "\(error)")))
        }
    }
}

// MARK: - The views

/// The panel over the left part of the window: the host chips when there is
/// more than one host, and the full list under them. Part 22, card A2205
/// (CONTRACTS-22.md 2.1 rule 4, 5): under the chips, the old list in the
/// Classic layout, the Sidebar in the Notion layout; a change of the layout
/// draws the other one at once.
@MainActor
final class WorkPanelView: FlippedView {
    let list = WorkspaceListView(sections: [], selectedWorkspaceID: nil)
    let sidebar = SidebarView()
    let usageNote = shellLabel("", font: Theme.Font.ui(Theme.List.footerNameSize), color: Theme.Color.soft)
    var pinSource: WorkState?
    /// The layout the panel draws now.
    private(set) var layoutShown = AppearanceSettings.current.layout
    var onSelectHost: (@MainActor (String) -> Void)?
    /// Card A926. The menu of a machine's chip, on its right click.
    var hostMenu: (@MainActor (String) -> NSMenu?)?

    private var chips: [HostChipButton] = []
    private var shownHosts: [HostChip] = []
    private var shownHostID: String?
    private let chipLine = shellLine()
    private let edgeLine = shellLine()
    /// Card A35, round 3: the group "Archived" under the list. It scrolls
    /// by itself when it is taller than a third of the panel.
    private let archived = ArchivedListView(rows: [])
    private let archivedScroll = NSScrollView()
    private let archivedLine = shellLine()
    /// Card A914. The foot of the list in the web's look: the organization
    /// of the selected workspace.
    private let footer = ListFooterView()

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(WorkShellID.panel)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        // The list draws on the color of the panel, not on the window.
        list.layer?.backgroundColor = Theme.Color.surface.cgColor
        addSubview(list)
        addSubview(chipLine)
        addSubview(edgeLine)
        archivedScroll.drawsBackground = false
        archivedScroll.borderType = .noBorder
        archivedScroll.hasVerticalScroller = true
        archivedScroll.autohidesScrollers = true
        archivedScroll.scrollerStyle = .overlay
        let holder = FlippedView()
        holder.addSubview(archived)
        archivedScroll.documentView = holder
        archivedScroll.isHidden = true
        archivedLine.isHidden = true
        addSubview(archivedScroll)
        addSubview(archivedLine)
        footer.isHidden = true
        addSubview(footer)
        addSubview(sidebar)
        usageNote.isHidden = true
        usageNote.identifier = NSUserInterfaceItemIdentifier("work.usageWarning")
        addSubview(usageNote)
        showLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged(_:)), name: AppearanceSettings.layoutDidChange, object: nil)
    }

    @objc private func layoutChanged(_ note: Notification) {
        showLayout()
    }

    /// CONTRACTS-2.md 6.7: the field over the row of `workspaceID` in the list that shows, the Sidebar in the
    /// Notion layout.
    func beginRename(_ workspaceID: String, title: String) {
        if sidebar.isHidden {
            list.beginRename(workspaceID, title: title)
        } else {
            sidebar.beginRename(workspaceID, title: title)
        }
    }

    /// Part 22, card A2205. The old list and what goes with it in Classic, the Sidebar in Notion. The lines of
    /// the machines that do not answer stay at the top of the old list's view in both (`layout`).
    private func showLayout() {
        layoutShown = AppearanceSettings.current.layout
        let notion = layoutShown == .notion
        sidebar.isHidden = !notion
        sidebar.needsLayout = true
        refreshUsageWarning()
        needsLayout = true
    }

    /// Part 22, card A2205. The lines of the machines that do not answer as the Notion layout last placed them.
    private var placedNotices: [UnansweredNotice] = []

    /// Part 22, card A2205. The app gives the old list its lines after the work draws (`AppModel.render`): in the
    /// Notion layout the panel places them again when they changed.
    func followNotices() {
        if layoutShown == .notion, list.unanswered != placedNotices { needsLayout = true }
    }

    /// Part 22, card A2205. Leaves Home, through the responder chain: a workspace was picked in the old list.
    func leaveHome() {
        tryToPerform(#selector(HomeActions.leaveHome(_:)), with: self)
    }

    func showArchived(_ rows: [ArchivedRow], onAction: @escaping @MainActor (ArchivedListAction) -> Void) {
        archived.onAction = onAction
        guard archived.rows != rows else { return }
        archived.rows = rows
        needsLayout = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WorkPanelView is made in code")
    }

    /// A click in the panel never reaches the terminal under it.
    override func mouseDown(with event: NSEvent) {}

    func show(hosts: [HostChip], currentHostID: String?, sections: [OrganizationSection], selectedWorkspaceID: String?) {
        if hosts != shownHosts || currentHostID != shownHostID {
            shownHosts = hosts
            shownHostID = currentHostID
            makeChips()
        }
        if list.sections != sections { list.sections = sections }
        if list.selectedWorkspaceID != selectedWorkspaceID { list.selectedWorkspaceID = selectedWorkspaceID }
        sidebar.hostID = currentHostID
        sidebar.sections = sections
        sidebar.selectedWorkspaceID = selectedWorkspaceID
        // Card A914. The usual machine is the first host: the list of
        // another one names it on each row, as the web's rows away from home.
        let machine = hosts.first?.id == currentHostID ? nil : hosts.first { $0.id == currentHostID }
        if list.machine != machine { list.machine = machine }
        let organization = sections.first { section in
            section.projects.contains { project in project.rows.contains { $0.id == selectedWorkspaceID } }
        }
        if footer.name != organization?.name {
            footer.name = organization?.name
            needsLayout = true
        }
    }

    /// The chips of the hosts shown, made again.
    private func makeChips() {
        for chip in chips {
            chip.removeFromSuperview()
        }
        // One host needs no choice.
        chips = shownHosts.count > 1
            ? shownHosts.map { host in
                let chip = HostChipButton(host: host, selected: host.id == shownHostID)
                chip.onClick = { [weak self] in self?.onSelectHost?(host.id) }
                chip.contextMenu = { [weak self] in self?.hostMenu?(host.id) }
                addSubview(chip)
                return chip
            }
            : []
        needsLayout = true
    }

    /// Card A910. The colors of `Theme` again, after the dock's window
    /// changed its theme: the panel, its lines, and the chips and the rows,
    /// which take theirs when they are made.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.surface.cgColor
        list.applyColors()
        list.layer?.backgroundColor = Theme.Color.surface.cgColor
        for line in [chipLine, edgeLine, archivedLine] {
            line.layer?.backgroundColor = Theme.Color.line.cgColor
        }
        makeChips()
        footer.applyColors()
        sidebar.applyColors()
        usageNote.textColor = Theme.Color.soft
        usageNote.font = Theme.Font.ui(Theme.List.footerNameSize)
        needsLayout = true
    }

    /// Card A914. The web's look: the machines in one quiet line with no
    /// rule under it, the list, the group "Archived", and the footer at the
    /// bottom.
    override func layout() {
        super.layout()
        let width = bounds.width - 1
        let inset = Theme.List.inset
        var top: CGFloat = 0
        if !chips.isEmpty {
            var x = inset
            for chip in chips {
                let chipWidth = chip.measuredWidth()
                chip.frame = NSRect(x: x, y: Theme.List.machineTop, width: chipWidth, height: Theme.List.machineHeight)
                x += chipWidth + Theme.List.machineGap
            }
            top = Theme.List.machineTop + Theme.List.machineHeight
        }
        if !usageNote.isHidden {
            let left = inset + Theme.List.rowPaddingX
            usageNote.frame = NSRect(x: left, y: top, width: max(0, width - 2 * left), height: fittedSize(usageNote).height)
            top = usageNote.frame.maxY
        }
        chipLine.isHidden = true
        edgeLine.frame = NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
        if layoutShown == .notion {
            layoutSidebar(top: top, width: width)
            return
        }
        list.isHidden = false
        footer.isHidden = footer.name == nil
        let foot = footer.isHidden ? 0 : Theme.List.footerHeight + Theme.List.footerBottom
        footer.frame = NSRect(
            x: inset, y: bounds.height - Theme.List.footerBottom - Theme.List.footerHeight, width: max(0, width - 2 * inset),
            height: Theme.List.footerHeight)
        let wanted = archived.preferredHeight
        let shown = wanted == 0 ? 0 : min(wanted + 8, ((bounds.height - top - foot) / 3).rounded())
        archivedScroll.isHidden = wanted == 0
        archivedLine.isHidden = wanted == 0
        archivedScroll.frame = NSRect(x: 0, y: bounds.height - foot - shown, width: width, height: shown)
        archived.frame = NSRect(x: 0, y: 0, width: width, height: wanted)
        archivedScroll.documentView?.frame = NSRect(x: 0, y: 0, width: width, height: wanted)
        archivedLine.frame = NSRect(x: 0, y: bounds.height - foot - shown, width: width, height: 1)
        list.frame = NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top - shown - foot))
    }

    /// Part 22, card A2205. The Notion layout: under the chips, the old list's lines of the machines that do not
    /// answer (CONTRACTS-17.md 4.3 rule 3), which it lays out above its rows, so its view is cut to them; then
    /// the Sidebar to the bottom, with its own footer.
    private func layoutSidebar(top: CGFloat, width: CGFloat) {
        footer.isHidden = true
        archivedScroll.isHidden = true
        archivedLine.isHidden = true
        var below = top
        placedNotices = list.unanswered
        if list.unanswered.isEmpty {
            list.isHidden = true
        } else {
            list.isHidden = false
            list.frame = NSRect(x: 0, y: top, width: width, height: 0)
            list.needsLayout = true
            list.layoutSubtreeIfNeeded()
            // The old list puts its rows under its lines: where they start is where the lines end.
            let lines = list.subviews.first { $0 is NSScrollView }?.frame.minY ?? 0
            list.frame.size.height = lines
            below = top + lines
        }
        sidebar.frame = NSRect(x: 0, y: below, width: width, height: max(0, bounds.height - below))
    }
}

/// Card A914. The foot of the list in the web's look (its `WorkspacesPanel`
/// footer): the initial of the organization of the selected workspace in a
/// small square on `press`, and its name in `soft`. The web shows at its
/// right the share of the account's 5-hour window used; the list does not
/// know it (the usage sheet asks the host only while it is open, and the
/// chats keep their limits to themselves), so the name stands alone.
@MainActor
private final class ListFooterView: FlippedView {
    /// The name of the organization. `nil`: no workspace is selected, and
    /// the footer is hidden.
    var name: String? {
        didSet {
            nameField.stringValue = name ?? ""
            initialField.stringValue = name?.first.map { String($0).uppercased() } ?? ""
            toolTip = name
            setAccessibilityLabel(name)
            needsLayout = true
        }
    }

    private let square = NSView()
    private let initialField = shellLabel("", font: Theme.Font.ui(Theme.List.initialSize, .medium), color: Theme.Color.text)
    private let nameField = FadingLabel.make("", font: Theme.Font.ui(Theme.List.footerNameSize), color: Theme.Color.soft)

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(WorkID.footer)
        nameField.identifier = NSUserInterfaceItemIdentifier(WorkID.footerName)
        square.wantsLayer = true
        square.layer?.cornerRadius = Theme.List.initialRadius
        square.addSubview(initialField)
        addSubview(square)
        addSubview(nameField)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ListFooterView is made in code")
    }

    func applyColors() {
        square.layer?.backgroundColor = Theme.Color.hover.cgColor
        initialField.textColor = Theme.Color.text
        nameField.textColor = Theme.Color.soft
    }

    override func layout() {
        super.layout()
        let side = Theme.List.initialSide
        let left = Theme.List.rowPaddingX
        square.frame = NSRect(x: left, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        let initial = fittedSize(initialField)
        initialField.frame = NSRect(
            x: ((side - initial.width) / 2).rounded(), y: ((side - initial.height) / 2).rounded(), width: initial.width, height: initial.height)
        let nameLeft = left + side + Theme.List.footerGap
        let size = fittedSize(nameField)
        nameField.frame = NSRect(
            x: nameLeft, y: ((bounds.height - size.height) / 2).rounded(), width: max(0, bounds.width - Theme.List.rowPaddingX - nameLeft),
            height: size.height)
    }
}

/// One host at the top of the panel. Card A914, the web's look: no dot and
/// no border; the machine shown in `text` on `press`, another in `mute`,
/// on `tint` under the pointer.
@MainActor
private final class HostChipButton: ShellButton {
    private let label: NSTextField
    private let selected: Bool
    /// Card A926. The machine's menu (part 8's items), on a right click.
    var contextMenu: (@MainActor () -> NSMenu?)?
    /// The menu while it is open: a menu keeps its targets weakly.
    private var shownMenu: NSMenu?

    override func menu(for event: NSEvent) -> NSMenu? {
        shownMenu = contextMenu?()
        return shownMenu
    }

    init(host: HostChip, selected: Bool) {
        self.selected = selected
        label = shellLabel(host.name, font: Theme.Font.ui(Theme.List.machineSize), color: selected ? Theme.Color.text : Theme.List.mute)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(WorkShellID.host(host.id))
        toolTip = host.name
        setAccessibilityLabel(host.name)
        layer?.cornerRadius = Theme.List.machineRadius
        layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HostChipButton is made in code")
    }

    func measuredWidth() -> CGFloat {
        fittedSize(label).width + 2 * Theme.List.machinePaddingX
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard !selected else {
            super.mouseEntered(with: event)
            return
        }
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
        label.textColor = Theme.Color.soft
    }

    override func mouseExited(with event: NSEvent) {
        guard !selected else {
            super.mouseExited(with: event)
            return
        }
        layer?.backgroundColor = nil
        label.textColor = Theme.List.mute
    }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        label.frame = NSRect(
            x: Theme.List.machinePaddingX, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

/// A sheet over the window: a dimmed backdrop that takes every click, and
/// the sheet in its middle. It is a plain view of the shell, so the app
/// never waits in a modal session.
@MainActor
final class SheetOverlay: FlippedView {
    let content: NSView
    private let size: NSSize
    /// Escape closes the sheet.
    var onCancel: (@MainActor () -> Void)?

    /// Card A926. A dialog in the web's look (`Theme.Dialog`): its corners,
    /// its ring and its shadow; as high as it says (`DialogSizing`), up to
    /// the height of `size`, its top where the tallest would have it.
    private let isDialog: Bool

    init(content: NSView, size: NSSize) {
        self.content = content
        self.size = size
        isDialog = false
        super.init(frame: .zero)
        build(radius: WorkMetric.sheetRadius, ring: Theme.Color.lineStrong)
    }

    /// Card A926. The overlay of a dialog of part 8: the scrim of the
    /// dock's other sheets, and the dialog drawn as the web's (1840).
    init(dialog content: NSView, size: NSSize) {
        self.content = content
        self.size = size
        isDialog = true
        super.init(frame: .zero)
        build(radius: Theme.Dialog.radius, ring: Theme.Dialog.white(Theme.Dialog.ringAlpha))
    }

    private func build(radius: CGFloat, ring: NSColor) {
        identifier = NSUserInterfaceItemIdentifier(WorkShellID.sheet)
        wantsLayer = true
        // Card A970: the theme's scrim (A958), as the pairing sheet's.
        layer?.backgroundColor = Theme.Dialog.scrim.cgColor

        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.masksToBounds = true
        content.layer?.borderWidth = 1
        content.layer?.borderColor = ring.cgColor
        addSubview(content)
    }

    /// The shadow under a dialog, drawn on the scrim (a picture of the
    /// window draws it too).
    override func draw(_ dirtyRect: NSRect) {
        guard isDialog else { return }
        Depth.outer([Theme.Dialog.shadow], of: content.frame, radius: Theme.Dialog.radius, fill: Theme.Dialog.ground)
    }

    /// The frame of the content: in the middle, or for a dialog with its
    /// top where the tallest one would have it, so it grows downwards.
    private func contentFrame() -> NSRect {
        let width = min(size.width, bounds.width)
        let tallest = min(size.height, bounds.height)
        guard isDialog, let sizing = content as? DialogSizing else {
            return NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - tallest) / 2).rounded(), width: width, height: tallest)
        }
        let room = max(0, min(tallest, bounds.height - 2 * Theme.Dialog.margin))
        let height = min(room, ceil(sizing.dialogHeight))
        let top = max(0, ((bounds.height - room) / 2).rounded())
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: top, width: width, height: height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SheetOverlay is made in code")
    }

    override var acceptsFirstResponder: Bool { true }

    /// A click beside the sheet does nothing, and never reaches the window under it.
    override func mouseDown(with event: NSEvent) {}

    override func scrollWheel(with event: NSEvent) {}

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        // Key code 53 is Escape. Every other key stops here: the terminal
        // under the sheet must not get it.
        if event.keyCode == 53 {
            onCancel?()
        }
    }

    override func layout() {
        super.layout()
        let frame = contentFrame()
        if content.frame != frame {
            content.frame = frame
            needsDisplay = true
        }
    }
}

/// The question before a workspace is discarded: one line and two buttons.
@MainActor
final class DiscardSheet: FlippedView {
    var onCancel: (@MainActor () -> Void)?
    var onConfirm: (@MainActor () -> Void)?

    private let textField = shellLabel(
        "Discard this workspace? Files that were made in it are removed.",
        font: Theme.Font.ui(Theme.Metric.headerTitleSize), color: Theme.Color.text)
    private let cancelButton = DiscardButton(title: "Cancel", identifier: WorkShellID.discardCancel, color: Theme.Color.body)
    private let confirmButton = DiscardButton(title: "Discard", identifier: WorkShellID.discardConfirm, color: Theme.Color.del)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        textField.identifier = NSUserInterfaceItemIdentifier(WorkShellID.discardText)
        cancelButton.onClick = { [weak self] in self?.onCancel?() }
        confirmButton.onClick = { [weak self] in self?.onConfirm?() }
        addSubview(textField)
        addSubview(cancelButton)
        addSubview(confirmButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DiscardSheet is made in code")
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 24
        let textSize = fittedSize(textField)
        textField.frame = NSRect(x: pad, y: pad, width: bounds.width - 2 * pad, height: textSize.height)

        let buttonHeight: CGFloat = 28
        let confirmWidth = confirmButton.measuredWidth()
        let cancelWidth = cancelButton.measuredWidth()
        let y = bounds.height - pad - buttonHeight
        confirmButton.frame = NSRect(x: bounds.width - pad - confirmWidth, y: y, width: confirmWidth, height: buttonHeight)
        cancelButton.frame = NSRect(x: confirmButton.frame.minX - 8 - cancelWidth, y: y, width: cancelWidth, height: buttonHeight)
    }
}

/// A button of the question: a dark pill with a title.
@MainActor
private final class DiscardButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    init(title: String, identifier: String, color: NSColor) {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = 6
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium), .foregroundColor: color])
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DiscardButton is made in code")
    }

    func measuredWidth() -> CGFloat {
        max(72, shellTextSize(title, font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium)).width + 28)
    }

    @objc private func fire() {
        onClick?()
    }
}
