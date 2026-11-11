import AppKit
import PitwallKit

// Card A11. The full list of workspaces by organization, project and status,
// and the rail of the shell made from the same data. ARCHITECTURE.md section
// 20, PLAN.md section 4 (part 2: "a sidebar shows all workspaces by status
// and by organization").

/// What a click in the list asks for. The view changes nothing itself.
public enum WorkspaceListAction: Equatable, Sendable {
    case select(workspaceID: String)
    case newWorkspace(projectID: String)
    case addProject
    case retry(workspaceID: String)
    case discard(workspaceID: String)
    case projectSettings(projectID: String)
    case organizationSettings(organizationID: String)
}

/// The identifiers of the views of the list, for tests.
public enum WorkID {
    public static let addProject = "work.addProject"
    public static func organization(_ id: String) -> String { "work.organization.\(id)" }
    public static func organizationSettings(_ id: String) -> String { "work.organizationSettings.\(id)" }
    public static func project(_ id: String) -> String { "work.project.\(id)" }
    public static func projectSettings(_ id: String) -> String { "work.projectSettings.\(id)" }
    public static func newWorkspace(_ projectID: String) -> String { "work.newWorkspace.\(projectID)" }
    public static func row(_ workspaceID: String) -> String { "work.row.\(workspaceID)" }
    public static func rowDetail(_ workspaceID: String) -> String { "work.rowDetail.\(workspaceID)" }
    public static func retry(_ workspaceID: String) -> String { "work.retry.\(workspaceID)" }
    public static func discard(_ workspaceID: String) -> String { "work.discard.\(workspaceID)" }
}

public enum RailBuilder {
    /// The color of a status, as "#rrggbb": `failed` is `Theme.Color.del`,
    /// `settingUp` is `Theme.Color.amber`, `ready` is `Theme.Color.add`,
    /// `other` is `Theme.Color.mute`.
    public static func colorHex(_ status: WorkspaceStatus) -> String {
        notBuilt("A11")
    }

    /// The rail of the shell: one group for each organization that has a
    /// workspace, in the order of the sections. One item for each workspace,
    /// in the order of the projects and of their rows: its ID is the
    /// workspace ID, its label is the name of the workspace, its color is
    /// the color of its status, it pulses while it is `settingUp`, and it is
    /// selected when its ID is `selected`.
    public static func groups(_ sections: [OrganizationSection], selected: String?) -> [RailGroup] {
        notBuilt("A11")
    }
}

/// The full list. A flipped view that scrolls when it is taller than its place.
@MainActor
public final class WorkspaceListView: NSView {
    /// What the list shows. Setting it draws the list again.
    public var sections: [OrganizationSection] {
        didSet { notBuilt("A11") }
    }

    public var selectedWorkspaceID: String? {
        didSet { notBuilt("A11") }
    }

    public var onAction: ((WorkspaceListAction) -> Void)?

    public init(sections: [OrganizationSection], selectedWorkspaceID: String?) {
        notBuilt("A11")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
