import AppKit
import PitwallKit

// Card A14. The settings of a project. CONTRACTS-2.md sections 3.1 and 4:
// five of them live in `pitwall.json` of the project, three stay in the engine.

/// The fields of the sheet, as the owner types them.
public struct ProjectSettingsForm: Equatable, Sendable {
    public var projectID: String
    public var name: String
    public var organizationID: String
    public var baseBranch: String
    /// One pattern for each line.
    public var copyList: String
    /// One folder for each line.
    public var sharedFolders: String
    public var setupCommand: String
    /// One folder name for each line.
    public var rebuildable: String
    public var branchPrefix: String
    /// The five settings of the file as the host sent them. `update` leaves
    /// `settings` out of its command when the form still says the same, so
    /// that a new name alone never writes `pitwall.json`.
    public let saved: PWProjectSettings

    /// The form of a project as the host sent it. A list becomes its lines.
    /// `saved` is `project.settings`.
    public init(project: PWProject) {
        notBuilt("A14")
    }

    public enum Problem: Error, Equatable, Sendable {
        /// The name is empty after trimming, or longer than 64 characters,
        /// or holds a "/" or a control character.
        case name
        case baseBranch
        /// A line that is not a path of CONTRACTS-2.md 3.1. `field` is
        /// "copyList", "sharedFolders" or "rebuildable", and `line` is the text.
        case path(field: String, line: String)
        case branchPrefix
    }

    /// True for a path that CONTRACTS-2.md 3.1 allows in the three lists.
    public static func isValidPath(_ path: String) -> Bool {
        notBuilt("A14")
    }

    /// The lines of a text field as a list: each line trimmed, empty lines
    /// dropped, the order kept, a line that is there twice kept one time.
    public static func lines(_ text: String) -> [String] {
        notBuilt("A14")
    }

    /// The command for the host, or the first problem, in the order: name,
    /// base branch, copy list, shared folders, rebuildable, branch prefix.
    /// The base branch must not be empty and must hold no space and no
    /// control character. The setup command is trimmed. `settings` is set in
    /// the command (`hasSettings`) only when the five settings of the form
    /// differ from `saved`.
    public func update() -> Result<PWUpdateProject, Problem> {
        notBuilt("A14")
    }

    /// Where the settings came from, for the line under the title:
    /// - ENGINE: "No pitwall.json yet. Saving makes it."
    /// - FILE: "From pitwall.json."
    /// - FILE_CHANGED: "From pitwall.json, with changes that are not committed."
    /// - FILE_BROKEN: "pitwall.json cannot be read: <error>. Fix the file to change these settings."
    /// - anything else: an empty text.
    public static func sourceText(_ source: PWSettingsSource, error: String) -> String {
        notBuilt("A14")
    }
}

public enum ProjectSettingsAction: Equatable, Sendable {
    /// The owner typed: the new form.
    case change(ProjectSettingsForm)
    case save(PWUpdateProject)
    case cancel
}

public enum ProjectSettingsID {
    public static let source = "project.source"
    public static let name = "project.name"
    public static let organization = "project.organization"
    public static let baseBranch = "project.baseBranch"
    public static let copyList = "project.copyList"
    public static let sharedFolders = "project.sharedFolders"
    public static let setupCommand = "project.setupCommand"
    public static let rebuildable = "project.rebuildable"
    public static let branchPrefix = "project.branchPrefix"
    public static let problem = "project.problem"
    public static let save = "project.save"
    public static let cancel = "project.cancel"
}

@MainActor
public final class ProjectSettingsSheet: NSView {
    public static let size = NSSize(width: 560, height: 620)

    public var form: ProjectSettingsForm {
        didSet { notBuilt("A14") }
    }

    public var onAction: ((ProjectSettingsAction) -> Void)?

    /// `sourceText` is the line of `ProjectSettingsForm.sourceText`.
    public init(form: ProjectSettingsForm, organizations: [PWOrganization], sourceText: String) {
        notBuilt("A14")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
