import Foundation

// Card A10. The projects, workspaces, organizations and GitHub logins of a
// host, as the app keeps them, and the list that the app shows. Pure
// functions. CONTRACTS-2.md sections 3 and 5 (the events of the `host` stream).

/// What one host said about its projects and workspaces.
public struct WorkState: Equatable, Sendable {
    /// In the order of `createdMs`, then of the ID.
    public var organizations: [PWOrganization] = []
    /// In the order of the name without case, then of the ID.
    public var gitLogins: [PWGitLogin] = []
    /// In the order of the name without case, then of the ID.
    public var projects: [PWProject] = []
    /// In the order of `createdMs`, then of the ID.
    public var workspaces: [PWWorkspace] = []

    public init() {}
}

public enum WorkStore {
    /// Applies one message of a host.
    ///
    /// - `resume_reset` with a `host` state: the four lists are replaced by
    ///   the lists of the snapshot, sorted as `WorkState` says.
    /// - `host_event` with an event of part 2: an `*_upserted` replaces the
    ///   entry with the same ID or adds it, and the list is sorted again. A
    ///   `*_removed` removes the entry. To remove what is not there is no error.
    /// - Anything else changes nothing.
    ///
    /// The connection already checked the sequence number (card A4): this
    /// function does not. Returns true when the state changed.
    @discardableResult
    public static func reduce(_ state: inout WorkState, _ message: PWHostMessage) -> Bool {
        notBuilt("A10")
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
public struct WorkspaceRow: Equatable, Sendable, Identifiable {
    public var id: String
    /// The name of the workspace. "New workspace" while it has none.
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
        notBuilt("A10")
    }

    /// `PWWorkspaceState` as the app names it.
    public static func status(_ state: PWWorkspaceState) -> WorkspaceStatus {
        notBuilt("A10")
    }

    /// What a step does, for people: NAME "Picking a name", WORKTREE "Making
    /// the worktree", COPY "Copying files", SHARED "Linking shared folders",
    /// CONTEXT "Making .context", PORTS "Taking ports", SETUP "Starting
    /// setup". Any other value: "Working".
    public static func stepText(_ step: PWWorkspaceStep) -> String {
        notBuilt("A10")
    }
}
