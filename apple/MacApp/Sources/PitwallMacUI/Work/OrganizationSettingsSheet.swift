import AppKit
import PitwallKit

// Card A15. The settings of an organization: its name, its GitHub login,
// its git identity, and the accounts of each agent in their order.
// CONTRACTS-2.md sections 3.1, 5.1 and 7, ARCHITECTURE.md section 19.

/// The organization as the owner edits it.
public struct OrganizationForm: Equatable, Sendable {
    public var organization: PWOrganization

    public init(organization: PWOrganization) {
        self.organization = organization
    }

    public enum Problem: Error, Equatable, Sendable {
        /// Empty after trimming, over 64 characters, a "/" or a control character.
        case name
        /// A control character in the git name or the git email.
        case gitIdentity
        /// An account with an empty name, or an agent that is not "claude",
        /// "codex" or "acp". `index` is its place in the list.
        case account(index: Int)
    }

    /// Moves the account at `from` to the place `to`. Places outside the
    /// list change nothing.
    public mutating func moveAccount(from: Int, to: Int) {
        notBuilt("A15")
    }

    /// Adds an account at the end, with a new ID (`PitwallID.make()`).
    public mutating func addAccount(agent: String, name: String) {
        notBuilt("A15")
    }

    public mutating func removeAccount(id: String) {
        notBuilt("A15")
    }

    /// The command for the host, with the name, the git name and the git
    /// email trimmed, or the first problem, in the order: name, git
    /// identity, accounts.
    public func update() -> Result<PWUpdateOrganization, Problem> {
        notBuilt("A15")
    }

    /// The line of a login in the menu: "<name> (<account>)" when it is
    /// logged in, "<name> (not logged in)" when it is not.
    public static func loginText(_ login: PWGitLogin) -> String {
        notBuilt("A15")
    }

    /// The note under the login menu when another organization of `all`
    /// uses the same login: "Shared with <names joined with ", ">. Commits
    /// use the identity of the organization that was saved last." Else an
    /// empty text. (CONTRACTS-2.md section 7.)
    public func sharedLoginNote(all: [PWOrganization]) -> String {
        notBuilt("A15")
    }
}

public enum OrganizationSettingsAction: Equatable, Sendable {
    case change(OrganizationForm)
    case save(PWUpdateOrganization)
    /// "New login": the host makes one with this name and opens its terminal.
    case newLogin(name: String)
    /// "Check": ask the host again if the login works.
    case checkLogin(gitLoginID: String)
    case cancel
}

public enum OrganizationSettingsID {
    public static let name = "organization.name"
    public static let login = "organization.login"
    public static let loginNote = "organization.loginNote"
    public static let newLoginName = "organization.newLoginName"
    public static let newLogin = "organization.newLogin"
    public static let checkLogin = "organization.checkLogin"
    public static let gitName = "organization.gitName"
    public static let gitEmail = "organization.gitEmail"
    public static func account(_ id: String) -> String { "organization.account.\(id)" }
    public static func accountUp(_ id: String) -> String { "organization.accountUp.\(id)" }
    public static func accountDown(_ id: String) -> String { "organization.accountDown.\(id)" }
    public static func accountRemove(_ id: String) -> String { "organization.accountRemove.\(id)" }
    public static let newAccountAgent = "organization.newAccountAgent"
    public static let newAccountName = "organization.newAccountName"
    public static let addAccount = "organization.addAccount"
    public static let problem = "organization.problem"
    public static let save = "organization.save"
    public static let cancel = "organization.cancel"
}

@MainActor
public final class OrganizationSettingsSheet: NSView {
    public static let size = NSSize(width: 560, height: 620)

    public var form: OrganizationForm {
        didSet { notBuilt("A15") }
    }

    /// The logins of the host, for the menu.
    public var logins: [PWGitLogin] {
        didSet { notBuilt("A15") }
    }

    public var onAction: ((OrganizationSettingsAction) -> Void)?

    /// `all` holds every organization of the host, for the note about a
    /// shared login.
    public init(form: OrganizationForm, logins: [PWGitLogin], all: [PWOrganization]) {
        notBuilt("A15")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
