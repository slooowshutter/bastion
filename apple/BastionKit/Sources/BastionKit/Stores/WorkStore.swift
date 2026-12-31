import Foundation

// Card A10. The projects, workspaces, organizations and GitHub logins of a
// host, as the app keeps them, and the list that the app shows. Pure
// functions. CONTRACTS-2.md sections 3 and 5 (the events of the `host` stream).
// Card A17 added the chats (CONTRACTS-3.md section 3.1). Skeleton S5a added
// the agents (CONTRACTS-5.md 3.1). To-do 116 added the owner's groups of
// workspaces (CONTRACTS-2.md 6.8).

/// What one host said about its projects and workspaces.
public struct WorkState: Equatable, Sendable {
    /// In the order of `createdMs`, then of the ID.
    public var organizations: [BNOrganization] = []
    /// In the order of the name without case, then of the ID.
    public var gitLogins: [BNGitLogin] = []
    /// In the order of the name without case, then of the ID.
    public var projects: [BNProject] = []
    /// In the order of `createdMs`, then of the ID.
    public var workspaces: [BNWorkspace] = []
    /// Part 3. In the order of `activeMs`, newest first, then of the ID.
    public var chats: [BNChat] = []
    /// Part 5. The registry of agents (CONTRACTS-5.md 3.1), in the order of
    /// the host: the order of the snapshot, and a new entry at the end.
    public var agents: [BNAgent] = []
    /// Part 17 (CONTRACTS-17.md 6.3): where each workspace is, by
    /// `workspaceID`. Removed with its workspace, and when it is archived or
    /// moved (7.6).
    public var progress: [String: BNWorkspaceProgress] = [:]
    /// CONTRACTS-2.md 6.8: the owner's groups of workspaces, in the order of
    /// `position`, then of `createdMs` and the ID.
    public var workspaceGroups: [BNWorkspaceGroup] = []
    /// A legacy host has no pin decisions, even when its workspace list is empty.
    public var supportsWorkspacePins = false
    public var supportsIdeaDeletion = false
    public var supportsCheckedChiefAnswers = false
    public var supportsChiefWork = false
    public var supportsCheckedServerCopy = false
    public var supportsReviewedVaultEdits = false
    /// Part 30 (CONTRACTS-30.md 2.3): Chief's home, the actions that wait,
    /// the open items and the proposed and running plans. The level and the
    /// thread of a workspace, `chief` of a project and the author of a
    /// prompt are fields of their own records.
    public var chief = ChiefState()

    public init() {}

    /// The group of a workspace. `nil`: in no group, also for a group that
    /// this state does not know (CONTRACTS-2.md 6.8).
    public func group(of workspace: BNWorkspace) -> BNWorkspaceGroup? {
        workspace.groupID.isEmpty ? nil : workspaceGroups.first { $0.groupID == workspace.groupID }
    }

    /// The chats of one workspace, in the order of `chats`. Each has its
    /// title, its state and the counts of what waits (`queued`,
    /// `pendingApprovals`).
    public func chats(ofWorkspace workspaceID: String) -> [BNChat] {
        chats.filter { $0.workspaceID == workspaceID }
    }
}

public enum WorkStore {
    /// Applies one message of a host.
    ///
    /// - `resume_reset` with a `host` state: the six lists are replaced by
    ///   the lists of the snapshot, sorted as `WorkState` says.
    /// - `host_event` with an event of part 2, a chat or an agent: an `*_upserted` replaces the
    ///   entry with the same ID or adds it, and the list is sorted again (the
    ///   agents keep the order of the host: a new one goes last). A
    ///   `*_removed` removes the entry. To remove what is not there is no error.
    /// - Part 30: a `host` state also replaces `chief` by the four fields of
    ///   the snapshot, and `chief_action_upserted`, `chief_item_upserted` and
    ///   `plan_upserted` go to `ChiefState.fold`: an entry that left its open
    ///   set is dropped. `chief.home` is the one of the snapshot; with none,
    ///   it is Chief's project and its workspace as soon as the lists hold
    ///   both (no event carries the home), and `nil` again when that project
    ///   is removed.
    /// - Anything else changes nothing.
    ///
    /// The connection already checked the sequence number (card A4): this
    /// function does not. Returns true when the state changed.
    @discardableResult
    public static func reduce(_ state: inout WorkState, _ message: BNHostMessage) -> Bool {
        let before = state
        switch message.body {
        case .resumeReset(let reset)?:
            if case .host(let host)? = reset.state {
                let snapshot = host.snapshot
                state.organizations = sortedOrganizations(snapshot.organizations)
                state.gitLogins = sortedGitLogins(snapshot.gitLogins)
                state.projects = sortedProjects(snapshot.projects)
                state.workspaces = sortedWorkspaces(snapshot.workspaces)
                state.chats = sortedChats(snapshot.chats)
                state.agents = snapshot.agents
                state.progress = Dictionary(
                    snapshot.workspaceProgress.map { ($0.workspaceID, $0) }, uniquingKeysWith: { _, last in last })
                state.workspaceGroups = sortedGroups(snapshot.workspaceGroups)
                state.supportsWorkspacePins = snapshot.supportsWorkspacePins
                state.supportsIdeaDeletion = snapshot.supportsIdeaDeletion
                state.supportsCheckedChiefAnswers = snapshot.supportsCheckedChiefAnswers
                state.supportsChiefWork = snapshot.supportsChiefWork
                state.supportsCheckedServerCopy = snapshot.supportsCheckedServerCopy
                state.supportsReviewedVaultEdits = snapshot.supportsReviewedVaultEdits
                state.chief = ChiefState(snapshot: snapshot)
                if state.chief.home == nil { state.chief.home = state.chiefHomeOfLists() }
            }
        case .hostEvent(let hostEvent)?:
            switch hostEvent.event {
            case .organizationUpserted(let organization)?:
                upsert(&state.organizations, organization, id: \.organizationID)
                state.organizations = sortedOrganizations(state.organizations)
            case .gitLoginUpserted(let login)?:
                upsert(&state.gitLogins, login, id: \.gitLoginID)
                state.gitLogins = sortedGitLogins(state.gitLogins)
            case .projectUpserted(let project)?:
                upsert(&state.projects, project, id: \.projectID)
                state.projects = sortedProjects(state.projects)
                if state.chief.home == nil { state.chief.home = state.chiefHomeOfLists() }
            case .projectRemoved(let removed)?:
                state.projects.removeAll { $0.projectID == removed.id }
                if state.chief.home?.projectID == removed.id { state.chief.home = nil }
            case .workspaceUpserted(let workspace)?:
                upsert(&state.workspaces, workspace, id: \.workspaceID)
                state.workspaces = sortedWorkspaces(state.workspaces)
                if state.chief.home == nil { state.chief.home = state.chiefHomeOfLists() }
                // An archived or moved workspace has no progress (CONTRACTS-17.md 7.6): the host takes it out of its
                // snapshot with this event, and sends none of its own.
                switch workspace.state {
                case .archiving, .archived, .restoring, .moving, .moved: state.progress[workspace.workspaceID] = nil
                default: break
                }
            case .workspaceRemoved(let removed)?:
                state.workspaces.removeAll { $0.workspaceID == removed.id }
                state.progress[removed.id] = nil
            case .workspaceProgressUpserted(let progress)?:
                state.progress[progress.workspaceID] = progress
            case .chatUpserted(let chat)?:
                upsert(&state.chats, chat, id: \.chatID)
                state.chats = sortedChats(state.chats)
            case .chatRemoved(let removed)?:
                state.chats.removeAll { $0.chatID == removed.id }
            case .agentUpserted(let agent)?:
                upsert(&state.agents, agent, id: \.agentID)
            case .agentRemoved(let removed)?:
                state.agents.removeAll { $0.agentID == removed.id }
            case .workspaceGroupUpserted(let group)?:
                upsert(&state.workspaceGroups, group, id: \.groupID)
                state.workspaceGroups = sortedGroups(state.workspaceGroups)
            case .workspaceGroupRemoved(let removed)?:
                state.workspaceGroups.removeAll { $0.groupID == removed.id }
            case .chiefActionUpserted(let action)?:
                state.chief.fold(action)
            case .chiefItemUpserted(let item)?:
                state.chief.fold(item)
            case .planUpserted(let plan)?:
                state.chief.fold(plan)
            default:
                break
            }
        default:
            break
        }
        return state != before
    }

    /// Replaces the entry with the same ID, or adds it.
    private static func upsert<T>(_ list: inout [T], _ item: T, id: (T) -> String) {
        if let index = list.firstIndex(where: { id($0) == id(item) }) {
            list[index] = item
        } else {
            list.append(item)
        }
    }

    private static func sortedOrganizations(_ list: [BNOrganization]) -> [BNOrganization] {
        list.sorted { ($0.createdMs, $0.organizationID) < ($1.createdMs, $1.organizationID) }
    }

    private static func sortedGitLogins(_ list: [BNGitLogin]) -> [BNGitLogin] {
        list.sorted { ($0.name.lowercased(), $0.gitLoginID) < ($1.name.lowercased(), $1.gitLoginID) }
    }

    private static func sortedProjects(_ list: [BNProject]) -> [BNProject] {
        list.sorted { ($0.name.lowercased(), $0.projectID) < ($1.name.lowercased(), $1.projectID) }
    }

    private static func sortedChats(_ list: [BNChat]) -> [BNChat] {
        list.sorted { $0.activeMs != $1.activeMs ? $0.activeMs > $1.activeMs : $0.chatID < $1.chatID }
    }

    private static func sortedWorkspaces(_ list: [BNWorkspace]) -> [BNWorkspace] {
        list.sorted { ($0.createdMs, $0.workspaceID) < ($1.createdMs, $1.workspaceID) }
    }

    private static func sortedGroups(_ list: [BNWorkspaceGroup]) -> [BNWorkspaceGroup] {
        list.sorted { ($0.position, $0.createdMs, $0.groupID) < ($1.position, $1.createdMs, $1.groupID) }
    }
}

/// How the app names the state of a workspace in part 2.
public enum WorkspaceStatus: String, Equatable, Sendable, CaseIterable {
    /// FAILED. Shown first: it needs the owner.
    case failed
    /// CREATING.
    case settingUp
    /// READY.
    case ready
    /// Every other state of the schema (parts 6 and 8).
    case other
}

/// One workspace in the list.
extension BNWorkspace {
    /// What a person reads as the name of the workspace (CONTRACTS-2.md
    /// 6.7): its title, from the first message of its first chat or the
    /// owner's, else its city name, else "New workspace" while it has none.
    /// The city stays its branch and its folder.
    public var label: String {
        if !title.isEmpty { return title }
        return name.isEmpty ? "New workspace" : name
    }
}

public struct WorkspaceRow: Equatable, Sendable, Identifiable {
    public var id: String
    /// `BNWorkspace.label`: its title, else its city name, else "New workspace".
    public var name: String
    public var branch: String
    public var status: WorkspaceStatus
    /// `settingUp`: what the step does (`WorkspaceList.stepText`). `failed`:
    /// the step text, ": ", and the message of the error. Else empty.
    public var detail: String
    /// 0: no port block yet.
    public var portBase: Int

    public init(id: String, name: String, branch: String, status: WorkspaceStatus, detail: String, portBase: Int) {
        self.id = id
        self.name = name
        self.branch = branch
        self.status = status
        self.detail = detail
        self.portBase = portBase
    }
}

/// One project in the list, with its workspaces.
public struct ProjectSection: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// False for a plain folder: it has one workspace and cannot get more.
    public var isGit: Bool
    /// By status in the order of `WorkspaceStatus.allCases`, then by
    /// `createdMs`, newest first, then by the ID.
    public var rows: [WorkspaceRow]

    public init(id: String, name: String, isGit: Bool, rows: [WorkspaceRow]) {
        self.id = id
        self.name = name
        self.isGit = isGit
        self.rows = rows
    }
}

/// One organization in the list, with its projects.
public struct OrganizationSection: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// In the order of `WorkState.projects`.
    public var projects: [ProjectSection]

    public init(id: String, name: String, projects: [ProjectSection]) {
        self.id = id
        self.name = name
        self.projects = projects
    }
}

public enum WorkspaceList {
    /// The whole list: every organization in the order of the state, also
    /// one with no project. A project of an organization that the state does
    /// not have goes into a last section with an empty ID and the name
    /// "No organization".
    public static func sections(_ state: WorkState) -> [OrganizationSection] {
        let known = Set(state.organizations.map(\.organizationID))
        var sections = state.organizations.map { organization in
            OrganizationSection(
                id: organization.organizationID,
                name: organization.name,
                projects: state.projects
                    .filter { $0.organizationID == organization.organizationID }
                    .map { projectSection($0, state: state) }
            )
        }
        let orphans = state.projects.filter { !known.contains($0.organizationID) }
        if !orphans.isEmpty {
            sections.append(
                OrganizationSection(
                    id: "",
                    name: "No organization",
                    projects: orphans.map { projectSection($0, state: state) }
                )
            )
        }
        return sections
    }

    private static func projectSection(_ project: BNProject, state: WorkState) -> ProjectSection {
        let rows = state.workspaces
            .filter { $0.projectID == project.projectID }
            .sorted { first, second in
                let firstStatus = statusIndex(status(first.state))
                let secondStatus = statusIndex(status(second.state))
                if firstStatus != secondStatus { return firstStatus < secondStatus }
                if first.createdMs != second.createdMs { return first.createdMs > second.createdMs }
                return first.workspaceID < second.workspaceID
            }
            .map(row)
        return ProjectSection(id: project.projectID, name: project.name, isGit: project.kind == .git, rows: rows)
    }

    private static func row(_ workspace: BNWorkspace) -> WorkspaceRow {
        let status = status(workspace.state)
        let detail: String
        switch status {
        case .settingUp:
            detail = stepText(workspace.step)
        case .failed:
            let step = stepText(workspace.step)
            detail = workspace.error.message.isEmpty ? step : step + ": " + workspace.error.message
        default:
            detail = ""
        }
        return WorkspaceRow(
            id: workspace.workspaceID,
            name: workspace.label,
            branch: workspace.branch,
            status: status,
            detail: detail,
            portBase: Int(workspace.portBase)
        )
    }

    private static func statusIndex(_ status: WorkspaceStatus) -> Int {
        WorkspaceStatus.allCases.firstIndex(of: status) ?? 0
    }

    /// `BNWorkspaceState` as the app names it.
    public static func status(_ state: BNWorkspaceState) -> WorkspaceStatus {
        switch state {
        case .creating: return .settingUp
        case .ready: return .ready
        case .failed: return .failed
        default: return .other
        }
    }

    /// What a step does, for people: NAME "Picking a name", WORKTREE "Making
    /// the worktree", COPY "Copying files", SHARED "Linking shared folders",
    /// CONTEXT "Making .context", PORTS "Taking ports", SETUP "Starting
    /// setup". Any other value: "Working".
    public static func stepText(_ step: BNWorkspaceStep) -> String {
        switch step {
        case .name: return "Picking a name"
        case .worktree: return "Making the worktree"
        case .copy: return "Copying files"
        case .shared: return "Linking shared folders"
        case .context: return "Making .context"
        case .ports: return "Taking ports"
        case .setup: return "Starting setup"
        default: return "Working"
        }
    }
}
