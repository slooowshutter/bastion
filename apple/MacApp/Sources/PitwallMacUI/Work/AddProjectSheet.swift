import AppKit
import PitwallKit

// Card A12. The sheet "Add a project", with its three ways and the folder
// picker of the host. CONTRACTS-2.md sections 3.1, 5.1 and 5.2,
// ARCHITECTURE.md section 22.1.

public enum AddProjectMode: String, Equatable, Sendable, CaseIterable {
    /// Open a folder of the host.
    case open
    /// Clone from GitHub.
    case clone
    /// A new project.
    case create

    /// "Open a folder", "Clone from GitHub", "New project".
    public var title: String {
        notBuilt("A12")
    }
}

/// One answer of `list_folder`, and what the owner picked in it.
public struct FolderPickerState: Equatable, Sendable {
    public var crumbs: [String] = []
    /// The folder that is listed. Empty before the first answer.
    public var folderToken = ""
    public var parentToken = ""
    public var entries: [PWFolderEntry] = []
    /// The entry that the owner clicked. `nil`: none.
    public var selectedToken: String?
    public var loading = false
    /// Why the last `list_folder` failed. `nil`: it worked.
    public var error: String?

    public init() {}

    /// Takes the answer of the host: the crumbs, the tokens and the entries
    /// of the list, no selection, not loading, no error.
    public mutating func show(_ list: PWFolderList) {
        notBuilt("A12")
    }

    /// The path for people: "/" and the crumbs joined with "/". For the home
    /// folder of marc: "/Users/marc". Only shown, never sent.
    public var pathText: String {
        notBuilt("A12")
    }
}

/// What the sheet asks the host to do when the owner confirms.
public enum AddProjectRequest: Equatable, Sendable {
    case open(folderToken: String, organizationID: String)
    case clone(gitLoginID: String, repo: String, organizationID: String)
    /// `gitLoginID` empty: no GitHub repository.
    case create(name: String, gitLoginID: String, isPrivate: Bool, organizationID: String)
}

/// Everything that the sheet shows.
public struct AddProjectModel: Equatable, Sendable {
    public var mode: AddProjectMode = .open
    public var organizations: [PWOrganization] = []
    public var organizationID = ""
    public var picker = FolderPickerState()
    public var logins: [PWGitLogin] = []
    /// The login for clone and create. Empty: none.
    public var loginID = ""
    /// Whose repositories are listed: empty for the user of the login, else
    /// a GitHub organization or user.
    public var repoOwner = ""
    public var repos: [PWRepo] = []
    public var repoFilter = ""
    /// "owner/name" of the repository that the owner clicked.
    public var selectedRepo: String?
    public var newName = ""
    public var isPrivate = true
    /// True while the host works on the request. The buttons are off.
    public var busy = false
    /// The error of the last request. `nil`: none.
    public var error: String?

    public init() {}

    /// The repositories whose "owner/name" holds the filter, without case.
    /// An empty filter: all of them.
    public var visibleRepos: [PWRepo] {
        notBuilt("A12")
    }

    /// True for a name that a new project folder may have (CONTRACTS-2.md 3.1).
    public static func isValidFolderName(_ name: String) -> Bool {
        notBuilt("A12")
    }

    /// What a click on the confirm button sends, or `nil` when the button is
    /// off. Never while `busy`.
    /// - `open`: the selected entry, or the listed folder itself when no
    ///   entry is selected. `nil` when that folder is a project already, or
    ///   when nothing is listed yet.
    /// - `clone`: needs a login that is logged in and a selected repository
    ///   that is not a project already.
    /// - `create`: needs a valid name. With a login, the login must be logged in.
    public var request: AddProjectRequest? {
        notBuilt("A12")
    }

    /// "Open", "Clone" or "Create".
    public var confirmTitle: String {
        notBuilt("A12")
    }
}

/// What a click in the sheet asks for. The sheet changes nothing itself.
public enum AddProjectAction: Equatable, Sendable {
    case setMode(AddProjectMode)
    case setOrganization(String)
    /// Open this folder in the picker (a double click on an entry, a click
    /// on "up" with the parent token).
    case listFolder(token: String)
    case selectFolder(token: String?)
    case setLogin(String)
    /// The owner field of the clone part, when the owner presses Return in it.
    case setRepoOwner(String)
    case setRepoFilter(String)
    case selectRepo(String?)
    case setNewName(String)
    case setPrivate(Bool)
    case confirm(AddProjectRequest)
    case cancel
}

/// The identifiers of the views of the sheet, for tests.
public enum AddProjectID {
    public static func mode(_ mode: AddProjectMode) -> String { "add.mode.\(mode.rawValue)" }
    public static let organization = "add.organization"
    public static let path = "add.path"
    public static let up = "add.up"
    public static func folder(_ token: String) -> String { "add.folder.\(token)" }
    public static let login = "add.login"
    public static let repoOwner = "add.repoOwner"
    public static let repoFilter = "add.repoFilter"
    public static func repo(_ nameWithOwner: String) -> String { "add.repo.\(nameWithOwner)" }
    public static let newName = "add.newName"
    public static let isPrivate = "add.private"
    public static let error = "add.error"
    public static let confirm = "add.confirm"
    public static let cancel = "add.cancel"
}

@MainActor
public final class AddProjectSheet: NSView {
    /// The size of the sheet.
    public static let size = NSSize(width: 640, height: 520)

    /// What the sheet shows. Setting it draws the sheet again.
    public var model: AddProjectModel {
        didSet { notBuilt("A12") }
    }

    public var onAction: ((AddProjectAction) -> Void)?

    public init(model: AddProjectModel) {
        notBuilt("A12")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
