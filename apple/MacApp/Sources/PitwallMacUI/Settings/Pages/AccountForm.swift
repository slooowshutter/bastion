import PitwallKit

// Card A15. The settings of an organization: its name, its GitHub login, its git identity, the accounts of each
// agent in their order, and what a chat does at a limit (card A36b). CONTRACTS-2.md sections 3.1, 5.1 and 7,
// ARCHITECTURE.md section 19.
//
// Card A949: the organization's sheet is gone; these settings are the Settings window's Account page
// (`AccountPage.swift`). The form checks what the sheet checked, and the page sends the same commands, through
// `WorkController`.

/// An organization of a host, as the Account page names it.
public struct OrganizationRef: Hashable, Sendable {
    public var hostID: String
    public var organizationID: String

    public init(hostID: String, organizationID: String) {
        self.hostID = hostID
        self.organizationID = organizationID
    }
}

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

        /// What the row says when the form refuses its value.
        public var message: String {
            switch self {
            case .name: "A name is 1 to 64 characters, with no “/”."
            case .gitIdentity: "A git name or email cannot hold a control character."
            case .account(let index): "Account \(index + 1) needs a name, and an agent of claude, codex or acp."
            }
        }
    }

    /// Moves the account at `from` to the place `to`. Places outside the
    /// list change nothing.
    public mutating func moveAccount(from: Int, to: Int) {
        let count = organization.accounts.count
        guard from >= 0, from < count, to >= 0, to < count, from != to else { return }
        let account = organization.accounts.remove(at: from)
        organization.accounts.insert(account, at: to)
    }

    /// Adds an account at the end, with a new ID (`PitwallID.make()`).
    public mutating func addAccount(agent: String, name: String) {
        var account = PWAgentAccount()
        account.accountID = PitwallID.make()
        account.agent = agent
        account.name = name
        organization.accounts.append(account)
    }

    public mutating func removeAccount(id: String) {
        organization.accounts.removeAll { $0.accountID == id }
    }

    /// The command for the host, with the name, the git name and the git
    /// email trimmed, or the first problem, in the order: name, git
    /// identity, accounts.
    public func update() -> Result<PWUpdateOrganization, Problem> {
        let name = organization.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.count > 64 || name.contains("/") || OrganizationForm.hasControlCharacter(name) {
            return .failure(.name)
        }
        let gitName = organization.gitName.trimmingCharacters(in: .whitespacesAndNewlines)
        let gitEmail = organization.gitEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if OrganizationForm.hasControlCharacter(gitName) || OrganizationForm.hasControlCharacter(gitEmail) {
            return .failure(.gitIdentity)
        }
        let agents = ["claude", "codex", "acp"]
        for (index, account) in organization.accounts.enumerated() {
            let accountName = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if accountName.isEmpty || !agents.contains(account.agent) {
                return .failure(.account(index: index))
            }
        }

        var clean = organization
        clean.name = name
        clean.gitName = gitName
        clean.gitEmail = gitEmail
        var command = PWUpdateOrganization()
        command.organization = clean
        return .success(command)
    }

    /// True for a control character, which a name and a git identity refuse.
    static func hasControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}

/// What the Account page (and the Usage page's "Switch accounts at the limit") asks of `WorkController`. Each
/// change carries the organization it was made for: it goes there, also when the page shows another one by the
/// time it is sent (card A949, the rule of A927's and A948's blockers).
public enum OrganizationSettingsAction: Equatable, Sendable {
    /// The picker, or an opener: the page shows this organization.
    case choose(OrganizationRef)
    /// A row's new value: the organization as its host has it (or as it was last sent), with that one value
    /// changed. Checked as the sheet checked it, then sent with `update_organization` when it changes anything.
    /// `quiet`: a field that left the page as it was typed in; its refusal or error shows nowhere.
    case change(OrganizationForm, row: String, of: OrganizationRef, quiet: Bool = false)
    /// "New login": the host makes one with this name and opens its terminal.
    case newLogin(name: String, of: OrganizationRef)
    /// "Check": ask the host again if the login works.
    case checkLogin(gitLoginID: String, of: OrganizationRef)
    /// The page shows again, or its window closed: the notes of the visit go, and an answer of before shows
    /// nothing.
    case cancel
}

/// The identifiers of the Account page's rows and controls, as the sheet's were.
public enum OrganizationSettingsID {
    public static let picker = "organization.picker"
    public static let person = "organization.person"
    public static let name = "organization.name"
    public static let gitName = "organization.gitName"
    public static let gitEmail = "organization.gitEmail"
    public static let accounts = "organization.accounts"
    public static func account(_ id: String) -> String { "organization.account.\(id)" }
    public static func accountShare(_ id: String) -> String { "organization.accountShare.\(id)" }
    public static func accountUp(_ id: String) -> String { "organization.accountUp.\(id)" }
    public static func accountDown(_ id: String) -> String { "organization.accountDown.\(id)" }
    public static func accountRemove(_ id: String) -> String { "organization.accountRemove.\(id)" }
    /// Card A949b. The question under an account before it goes: "Remove" and "Cancel".
    public static func accountRemoveConfirm(_ id: String) -> String { "organization.accountRemoveConfirm.\(id)" }
    public static func accountRemoveCancel(_ id: String) -> String { "organization.accountRemoveCancel.\(id)" }
    public static let newAccountAgent = "organization.newAccountAgent"
    public static let newAccountName = "organization.newAccountName"
    public static let addAccount = "organization.addAccount"
    public static let accountChange = "organization.accountChange"
    /// To-do 23: "Continue after a reset", `Organization.continue_at_reset`.
    public static let continueAtReset = "organization.continueAtReset"
    public static let github = "organization.github"
    public static let login = "organization.login"
    public static let checkLogin = "organization.checkLogin"
    public static let newLoginName = "organization.newLoginName"
    public static let newLogin = "organization.newLogin"
    public static let tools = "organization.tools"
    public static let subAgents = "organization.subAgents"
    public static let openAgents = "organization.openAgents"
    /// The line under the title: why the rows are off.
    public static let problem = "organization.problem"
    /// The Usage page's "Switch accounts at the limit".
    public static let autoSwitch = "usage.autoSwitch"
}
