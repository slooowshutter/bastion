import Foundation
import BastionKit

// Card A14. The settings of a project. CONTRACTS-2.md sections 3.1 and 4:
// five of them live in `bastion.json` of the project, three stay in the engine.
// Card A927: the sheet that showed them is gone; the Settings window's
// Projects page (`ProjectsPage.swift`) shows them, a row at a time, and this
// form checks and makes each change as the sheet's did.

/// The numbers of the rules of CONTRACTS-2.md 3.1 that this card needs. They
/// are written once, here.
private enum NameLimits {
    /// A path of the three lists: at most this many UTF-8 bytes.
    static let pathBytes = 255
    /// A project name: at most this many characters after trimming.
    static let nameCharacters = 64
    /// A branch prefix: at most this many characters.
    static let branchPrefixCharacters = 32
}

/// The settings of a project as the owner types them: the sheet's fields, and since card A927 the page's rows.
public struct ProjectSettingsForm: Equatable, Sendable {
    public var projectID: String
    public var name: String
    public var organizationID: String
    public var baseBranch: String
    /// One pattern for each line.
    public var copyList: String
    /// One folder for each line.
    public var sharedFolders: String
    /// A new text is a command that the owner did not approve yet: the tick
    /// goes away, and comes back only for the text that the host has approved.
    public var setupCommand: String {
        didSet {
            guard setupCommand != oldValue else { return }
            approveSetup = savedApproved && trimmedSetupCommand == saved.setupCommand
        }
    }
    /// The tick "Run it by itself" (the sheet's "Run this command by itself in new workspaces", CONTRACTS-2.md
    /// section 12, item 22). True: the owner approves the setup command of
    /// this form. False on a save of the settings: the host takes a stored
    /// approval back.
    public var approveSetup: Bool
    /// One folder name for each line.
    public var rebuildable: String
    public var branchPrefix: String
    /// The five settings of the file as the host sent them. `update` leaves
    /// `settings` out of its command when the form still says the same, so
    /// that a new name alone never writes `bastion.json`.
    public private(set) var saved: BNProjectSettings
    /// True when the host has approved `saved.setupCommand` already.
    private var savedApproved: Bool

    /// The form of a project as the host sent it. A list becomes its lines.
    /// `saved` is `project.settings`.
    public init(project: BNProject) {
        projectID = project.projectID
        name = project.name
        organizationID = project.organizationID
        baseBranch = project.settings.baseBranch
        copyList = project.settings.copyList.joined(separator: "\n")
        sharedFolders = project.settings.sharedFolders.joined(separator: "\n")
        setupCommand = project.settings.setupCommand
        rebuildable = project.settings.rebuildable.joined(separator: "\n")
        branchPrefix = project.branchPrefix
        saved = project.settings
        savedApproved = project.setupApproved
        approveSetup = project.setupApproved
    }

    private var trimmedSetupCommand: String {
        setupCommand.trimmingCharacters(in: .whitespacesAndNewlines)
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
        guard !path.isEmpty, path.utf8.count <= NameLimits.pathBytes else { return false }
        guard !path.hasPrefix("/") else { return false }
        guard !Self.holdsControl(path) else { return false }
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            if part.isEmpty || part == "." || part == ".." || part == ".git" { return false }
        }
        return true
    }

    /// The lines of a text field as a list: each line trimmed, empty lines
    /// dropped, the order kept, a line that is there twice kept one time.
    public static func lines(_ text: String) -> [String] {
        var out: [String] = []
        for piece in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || out.contains(line) { continue }
            out.append(line)
        }
        return out
    }

    /// The command for the host, or the first problem, in the order: name,
    /// base branch, copy list, shared folders, rebuildable, branch prefix.
    /// The base branch must not be empty and must hold no space and no
    /// control character. The setup command is trimmed. `settings` is set in
    /// the command (`hasSettings`) only when the five settings of the form
    /// differ from `saved`, or when the tick is not what the host has for
    /// this command. Whenever `settings` is set, `approveSetup` of the
    /// command is the tick as it stands (never set for an empty command):
    /// the host stores the approval for the text of the same request when
    /// it is true, and removes a stored approval when it is false
    /// (CONTRACTS-2.md section 6.1, step 7).
    public func update() -> Result<BNUpdateProject, Problem> {
        guard isValidName(name) else { return .failure(.name) }
        guard !baseBranch.isEmpty, !baseBranch.contains(" "), !Self.holdsControl(baseBranch) else {
            return .failure(.baseBranch)
        }

        let copyLines = Self.lines(copyList)
        if let bad = copyLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "copyList", line: bad))
        }
        let sharedLines = Self.lines(sharedFolders)
        if let bad = sharedLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "sharedFolders", line: bad))
        }
        let rebuildLines = Self.lines(rebuildable)
        if let bad = rebuildLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "rebuildable", line: bad))
        }
        guard isValidBranchPrefix(branchPrefix) else { return .failure(.branchPrefix) }

        var command = BNUpdateProject()
        command.projectID = projectID
        command.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        command.organizationID = organizationID
        command.branchPrefix = branchPrefix

        let trimmedSetup = trimmedSetupCommand
        // An empty command has no tick: there is nothing to approve.
        let tick = approveSetup && !trimmedSetup.isEmpty
        let hostHasTick = savedApproved && !trimmedSetup.isEmpty && trimmedSetup == saved.setupCommand
        let settingsChanged = baseBranch != saved.baseBranch
            || copyLines != saved.copyList
            || sharedLines != saved.sharedFolders
            || trimmedSetup != saved.setupCommand
            || rebuildLines != saved.rebuildable
        if settingsChanged || tick != hostHasTick {
            var settings = BNProjectSettings()
            settings.baseBranch = baseBranch
            settings.copyList = copyLines
            settings.sharedFolders = sharedLines
            settings.setupCommand = trimmedSetup
            settings.rebuildable = rebuildLines
            command.settings = settings
            command.approveSetup = tick
        }
        return .success(command)
    }

    /// Where the settings came from, for the line under the title:
    /// - ENGINE: "No bastion.json yet. Saving makes it."
    /// - FILE: "From bastion.json."
    /// - FILE_CHANGED: "From bastion.json, with changes that are not committed."
    /// - FILE_BROKEN: "bastion.json cannot be read: <error>. Fix the file to change these settings."
    /// - anything else: an empty text.
    public static func sourceText(_ source: BNSettingsSource, error: String) -> String {
        switch source {
        case .engine: return "No bastion.json yet. Saving makes it."
        case .file: return "From bastion.json."
        case .fileChanged: return "From bastion.json, with changes that are not committed."
        case .fileBroken: return "bastion.json cannot be read: \(error). Fix the file to change these settings."
        default: return ""
        }
    }

    /// True for a name of CONTRACTS-2.md 3.1: 1 to 64 characters after
    /// trimming, no "/", no control character.
    private func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= NameLimits.nameCharacters else { return false }
        guard !trimmed.contains("/"), !Self.holdsControl(trimmed) else { return false }
        return true
    }

    /// True for a branch prefix of CONTRACTS-2.md 3.1: empty, or at most 32
    /// characters of the allowed set, with no "..", not starting with "-"
    /// or "/".
    private func isValidBranchPrefix(_ prefix: String) -> Bool {
        if prefix.isEmpty { return true }
        guard prefix.count <= NameLimits.branchPrefixCharacters else { return false }
        guard !prefix.hasPrefix("-"), !prefix.hasPrefix("/"), !prefix.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/-")
        return prefix.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// True when the text holds a control character.
    private static func holdsControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}


/// Card A927. What the Projects page asks of `WorkController`.
public enum ProjectSettingsAction: Equatable, Sendable {
    /// The page shows this project of this host: the button of a project's heading in the list, the page's picker.
    case choose(hostID: String, projectID: String)
    /// A row (a `ProjectSettingsID`) ended its edit: the form of the project shown, with the row's new value.
    /// It is checked as the sheet checked it: a problem shows on its row and nothing is sent; else its command
    /// goes to the host when it changes anything, and the host's error shows on the row.
    case change(ProjectSettingsForm, row: String)
    /// Card A927c. A row's field left the page (another page, its window closed) with this text, for the project
    /// of `hostID` it was typed for, shown or not: it goes as `change` does, but a refusal or the host's error of
    /// it is not shown, since that visit of the page is over.
    case leave(ProjectSettingsForm, row: String, hostID: String)
    /// `update_project` to the host of the project shown. The host's error shows on the row whose value it
    /// changes, or under the page's title when it changes none or several.
    case save(BNUpdateProject)
    /// The page goes: its problems and the host's errors are forgotten.
    case cancel
}

/// The identifiers of the page's rows, and of its two lines that are no row.
public enum ProjectSettingsID {
    /// The line under the picker: where the settings come from, or why they cannot change now.
    public static let source = "project.source"
    public static let picker = "project.picker"
    public static let name = "project.name"
    public static let organization = "project.organization"
    public static let baseBranch = "project.baseBranch"
    public static let copyList = "project.copyList"
    public static let sharedFolders = "project.sharedFolders"
    public static let setupCommand = "project.setupCommand"
    public static let approveSetup = "project.approveSetup"
    public static let rebuildable = "project.rebuildable"
    public static let branchPrefix = "project.branchPrefix"
    /// The line under the page's title: an error of the host that names no row.
    public static let problem = "project.problem"
}

extension ProjectSettingsForm.Problem {
    /// The row that it is on, a `ProjectSettingsID`.
    public var row: String {
        switch self {
        case .name: return ProjectSettingsID.name
        case .baseBranch: return ProjectSettingsID.baseBranch
        case .branchPrefix: return ProjectSettingsID.branchPrefix
        case .path(let field, _):
            switch field {
            case "copyList": return ProjectSettingsID.copyList
            case "sharedFolders": return ProjectSettingsID.sharedFolders
            default: return ProjectSettingsID.rebuildable
            }
        }
    }

    /// What its row says, as the sheet said it.
    public var message: String {
        switch self {
        case .name:
            return "The name must be 1 to 64 characters, with no “/”."
        case .baseBranch:
            return "The base branch must not be empty and must hold no space."
        case .path(let field, let line):
            let title = ["copyList": "Files to copy", "sharedFolders": "Shared folders", "rebuildable": "Rebuildable folders"][field] ?? field
            return "\(title): “\(line)” is not a valid path."
        case .branchPrefix:
            return "The branch prefix is not valid: up to 32 letters, digits, “.”, “_”, “-” and “/”, with no “..”, not starting with “-” or “/”."
        }
    }
}

extension ProjectSettingsForm {
    /// The text of a list as a row shows it: one item for each line, as the sheet had them (an item may hold a
    /// comma).
    public static func listText(_ items: [String]) -> String {
        items.joined(separator: "\n")
    }

    /// This form with one row (a `ProjectSettingsID`) set to `text`, as the row ends its edit, untrimmed: the
    /// form checks it as the sheet did. A list is one item for each line; the tick takes "true" or "false"; the
    /// organization its ID. Another ID changes nothing.
    public func setting(_ row: String, to text: String) -> ProjectSettingsForm {
        var form = self
        switch row {
        case ProjectSettingsID.name: form.name = text
        case ProjectSettingsID.organization: form.organizationID = text
        case ProjectSettingsID.baseBranch: form.baseBranch = text
        case ProjectSettingsID.branchPrefix: form.branchPrefix = text
        case ProjectSettingsID.copyList: form.copyList = text
        case ProjectSettingsID.sharedFolders: form.sharedFolders = text
        case ProjectSettingsID.setupCommand: form.setupCommand = text
        case ProjectSettingsID.approveSetup: form.approveSetup = text == "true"
        case ProjectSettingsID.rebuildable: form.rebuildable = text
        default: break
        }
        return form
    }

    /// Card A927c. This form as the host has it once it is saved: its settings and its tick become what is
    /// `saved`, so that a change made before the host's update is measured against them (a value changed back
    /// goes too) and a new command text still takes the tick away.
    public func asSaved() -> ProjectSettingsForm {
        var form = self
        var settings = BNProjectSettings()
        settings.baseBranch = baseBranch
        settings.copyList = Self.lines(copyList)
        settings.sharedFolders = Self.lines(sharedFolders)
        settings.setupCommand = trimmedSetupCommand
        settings.rebuildable = Self.lines(rebuildable)
        form.saved = settings
        form.savedApproved = approveSetup && !trimmedSetupCommand.isEmpty
        return form
    }

    /// The values this form gives the host, as `update` writes them: true when `other` gives the same.
    public func sameValues(as other: ProjectSettingsForm) -> Bool {
        func values(_ form: ProjectSettingsForm) -> [String] {
            let setup = form.setupCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            return [
                form.name.trimmingCharacters(in: .whitespacesAndNewlines), form.organizationID, form.branchPrefix, form.baseBranch,
                Self.lines(form.copyList).joined(separator: "\n"), Self.lines(form.sharedFolders).joined(separator: "\n"), setup,
                Self.lines(form.rebuildable).joined(separator: "\n"), form.approveSetup && !setup.isEmpty ? "tick" : "",
            ]
        }
        return values(self) == values(other)
    }

    /// The rows whose values `update` changes from `project`'s (`ProjectSettingsID`s), in the page's order. A
    /// new setup command takes the tick with it: it counts as the command's row alone.
    public static func rows(changedBy update: BNUpdateProject, from project: BNProject) -> [String] {
        var rows: [String] = []
        if update.hasSettings, update.settings.baseBranch != project.settings.baseBranch { rows.append(ProjectSettingsID.baseBranch) }
        if update.branchPrefix != project.branchPrefix { rows.append(ProjectSettingsID.branchPrefix) }
        if update.hasSettings {
            let new = update.settings
            let old = project.settings
            if new.copyList != old.copyList { rows.append(ProjectSettingsID.copyList) }
            if new.sharedFolders != old.sharedFolders { rows.append(ProjectSettingsID.sharedFolders) }
            if new.setupCommand != old.setupCommand {
                rows.append(ProjectSettingsID.setupCommand)
            } else if update.approveSetup != (project.setupApproved && !old.setupCommand.isEmpty) {
                rows.append(ProjectSettingsID.approveSetup)
            }
            if new.rebuildable != old.rebuildable { rows.append(ProjectSettingsID.rebuildable) }
        }
        if update.name != project.name { rows.append(ProjectSettingsID.name) }
        if update.organizationID != project.organizationID { rows.append(ProjectSettingsID.organization) }
        return rows
    }

    /// The row whose value `update` changes from `project`'s, or nil when it changes none or several.
    public static func row(changedBy update: BNUpdateProject, from project: BNProject) -> String? {
        let rows = rows(changedBy: update, from: project)
        return rows.count == 1 ? rows[0] : nil
    }
}
