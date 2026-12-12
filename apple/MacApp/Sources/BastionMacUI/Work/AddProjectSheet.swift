import AppKit
import BastionKit

// Card A12. The sheet "Add a project", with its three ways and the folder
// picker of the host. CONTRACTS-2.md sections 3.1, 5.1 and 5.2,
// ARCHITECTURE.md section 22.1.
//
// Card A1703 (CONTRACTS-17.md 3.4 and 4.2): a dialog in the language of "Add
// a machine" (`Theme.Dialog`). The machine is a field at its top ("On <machine>
// ▾"), the GitHub login is chosen by itself, a machine where no login works
// shows "Log in to GitHub on <machine>" in the list's place, a clone shows its
// steps as they come (the shared rows of `StepList.swift`), and after the add
// the sheet offers "Create first workspace" and "Done".

public enum AddProjectMode: String, Equatable, Sendable, CaseIterable {
    /// Open a folder of the host.
    case open
    /// Clone from GitHub.
    case clone
    /// A new project.
    case create

    /// "Open a folder", "Clone from GitHub", "New project".
    public var title: String {
        switch self {
        case .open: "Open a folder"
        case .clone: "Clone from GitHub"
        case .create: "New project"
        }
    }
}

/// One answer of `list_folder`, and what the owner picked in it.
public struct FolderPickerState: Equatable, Sendable {
    public var crumbs: [String] = []
    /// The folder that is listed. Empty before the first answer.
    public var folderToken = ""
    public var parentToken = ""
    public var entries: [BNFolderEntry] = []
    /// The entry that the owner clicked. `nil`: none.
    public var selectedToken: String?
    public var loading = false
    /// Why the last `list_folder` failed. `nil`: it worked.
    public var error: String?

    public init() {}

    /// Takes the answer of the host: the crumbs, the tokens and the entries
    /// of the list, no selection, not loading, no error.
    public mutating func show(_ list: BNFolderList) {
        crumbs = list.crumbs
        folderToken = list.folderToken
        parentToken = list.parentToken
        entries = list.entries
        selectedToken = nil
        loading = false
        error = nil
    }

    /// The path for people: "/" and the crumbs joined with "/". For the home
    /// folder of marc: "/Users/marc". Only shown, never sent.
    public var pathText: String {
        "/" + crumbs.joined(separator: "/")
    }
}

/// What the sheet asks the host to do when the owner confirms.
public enum AddProjectRequest: Equatable, Sendable {
    case open(folderToken: String, organizationID: String)
    case clone(gitLoginID: String, repo: String, organizationID: String)
    /// `gitLoginID` empty: no GitHub repository.
    case create(name: String, gitLoginID: String, isPrivate: Bool, organizationID: String)
}

/// Card A1703. One step of a clone as the sheet shows it (CONTRACTS-17.md 3.2 and 3.4).
public struct AddProjectStep: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case pending, running, done, failed
    }

    /// `check`, `clone` or `open`.
    public var id: String
    public var state: State
    /// "Checking the folder and the login", "Cloning <owner>/<repo>", "Opening the project".
    public var name: String
    /// The progress line of the step that runs, or the cause of a step that failed. Empty for the others.
    public var detail: String
    /// How long a step that ended took, in milliseconds.
    public var durationMs: UInt64?
    /// When the step that runs began, on this Mac's clock.
    public var since: Date?

    public init(id: String, state: State, name: String, detail: String = "", durationMs: UInt64? = nil, since: Date? = nil) {
        self.id = id
        self.state = state
        self.name = name
        self.detail = detail
        self.durationMs = durationMs
        self.since = since
    }
}

/// Card A1703. A clone, from the click to its answer (CONTRACTS-17.md 3.4).
public struct AddProjectClone: Equatable, Sendable {
    /// The IDs of the steps of a clone, in their order (3.2).
    public static let stepIDs = ["check", "clone", "open"]

    /// What "Try again" sends.
    public var request: AddProjectRequest
    /// "owner/name".
    public var repo: String
    /// The click, on this Mac's clock: the first step counts from it until the host's steps come.
    public var startedAt: Date
    /// The `command_id`s of the steps that the host had sent when the clone was sent: the clone's are not among them.
    public var known: Set<String>
    /// The `command_id` of the clone, once known: from its steps, or from its result.
    public var commandID: String?
    /// The latest steps of the clone. `nil` until the host sent the first.
    public var steps: BNCommandSteps?
    /// When this Mac first saw each step running, by step ID.
    public var began: [String: Date] = [:]
    /// The error of the command, once it failed.
    public var failure: String?
    /// True once the command answered.
    public var ended = false

    public init(request: AddProjectRequest, repo: String, startedAt: Date, known: Set<String>) {
        self.request = request
        self.repo = repo
        self.startedAt = startedAt
        self.known = known
    }

    /// True while the clone runs.
    public var isRunning: Bool { !ended }

    /// The clone's steps among the steps of the host: by `command_id` once it is known; before, the one entry that
    /// came after the send and has a step `clone`. `nil` when there is none, or more than one.
    /// (`Connection.run` makes the ID of a command inside: the app learns it from the result.)
    public func match(_ all: [String: BNCommandSteps]) -> BNCommandSteps? {
        if let commandID { return all[commandID] }
        let new = all.filter { !known.contains($0.key) && $0.value.steps.contains { $0.id == "clone" } }
        return new.count == 1 ? new.first?.value : nil
    }

    /// Takes the latest steps of the host. A step that this Mac sees running for the first time counts from `now`;
    /// the first one counts from the click.
    public mutating func take(_ steps: BNCommandSteps, now: Date) {
        if commandID == nil, !steps.commandID.isEmpty { commandID = steps.commandID }
        for step in steps.steps where step.state == .running && began[step.id] == nil {
            began[step.id] = step.id == steps.steps.first?.id ? startedAt : now
        }
        self.steps = steps
    }

    /// "Checking the folder and the login", "Cloning <owner>/<repo>", "Opening the project"; another ID as it is.
    public static func name(of stepID: String, repo: String) -> String {
        switch stepID {
        case "check": "Checking the folder and the login"
        case "clone": "Cloning \(repo)"
        case "open": "Opening the project"
        default: stepID
        }
    }

    /// The rows of the steps: the host's; before they come, `check` running since the click and the others waiting.
    /// A failure that no step holds fails the step that ran. After the answer of a clone that worked, every step is
    /// done.
    public var lines: [AddProjectStep] {
        var lines: [AddProjectStep]
        if let steps, !steps.steps.isEmpty {
            lines = steps.steps.map { step in
                let state: AddProjectStep.State
                switch step.state {
                case .running: state = .running
                case .done: state = .done
                case .failed: state = .failed
                case .pending, .unspecified, .UNRECOGNIZED: state = .pending
                }
                return AddProjectStep(
                    id: step.id, state: state, name: Self.name(of: step.id, repo: repo),
                    detail: state == .running || state == .failed ? step.detail : "",
                    durationMs: step.hasDurationMs ? step.durationMs : nil,
                    since: state == .running ? began[step.id] ?? startedAt : nil)
            }
        } else {
            lines = Self.stepIDs.enumerated().map { index, id in
                AddProjectStep(id: id, state: index == 0 ? .running : .pending, name: Self.name(of: id, repo: repo), since: index == 0 ? startedAt : nil)
            }
        }
        guard ended else { return lines }
        if let failure {
            if !lines.contains(where: { $0.state == .failed }),
                let index = lines.firstIndex(where: { $0.state == .running }) ?? lines.firstIndex(where: { $0.state == .pending })
            {
                lines[index].state = .failed
                lines[index].detail = failure
            }
        } else {
            for index in lines.indices where lines[index].state != .done {
                lines[index].state = .done
                lines[index].detail = ""
            }
        }
        // Nothing counts once the command answered.
        for index in lines.indices { lines[index].since = nil }
        return lines
    }
}

/// Card A1703. The project that the sheet added (CONTRACTS-17.md 4.2 rule 4).
public struct AddedProject: Equatable, Sendable {
    public var projectID: String
    public var name: String
    /// True while "Create first workspace" waits for the host.
    public var creatingWorkspace = false

    public init(projectID: String, name: String) {
        self.projectID = projectID
        self.name = name
    }
}

/// Everything that the sheet shows.
public struct AddProjectModel: Equatable, Sendable {
    public var mode: AddProjectMode = .open
    public var organizations: [BNOrganization] = []
    public var organizationID = ""
    public var picker = FolderPickerState()
    public var logins: [BNGitLogin] = []
    /// The login for clone and create. Empty: none.
    public var loginID = ""
    /// Whose repositories are listed: empty for the user of the login, else
    /// a GitHub organization or user.
    public var repoOwner = ""
    public var repos: [BNRepo] = []
    public var repoFilter = ""
    /// "owner/name" of the repository that the owner clicked.
    public var selectedRepo: String?
    public var newName = ""
    public var isPrivate = true
    /// True while the host works on the request. The buttons are off.
    public var busy = false
    /// The error of the last request. `nil`: none.
    public var error: String?

    /// Card A1703. The machines that the field at the top lists: the connected ones, and the one the sheet talks to.
    public var machines: [HostChip] = []
    /// The machine that the sheet talks to.
    public var machineID = ""
    /// True once the owner picked a login in this sheet: none is chosen for him after that.
    public var loginPicked = false
    /// The repositories of the login are on their way.
    public var reposLoading = false
    /// Why the last `list_repos` failed. `nil`: it worked.
    public var reposError: String?
    /// "Log in" waits for the host's login and its terminal.
    public var loggingIn = false
    /// The clone that runs, failed, or worked. `nil`: none since the form showed.
    public var clone: AddProjectClone?
    /// The project that the sheet added: the sheet offers its first workspace.
    public var added: AddedProject?

    public init() {}

    /// The repositories whose "owner/name" holds the filter, without case.
    /// An empty filter: all of them.
    public var visibleRepos: [BNRepo] {
        guard !repoFilter.isEmpty else { return repos }
        return repos.filter { $0.nameWithOwner.range(of: repoFilter, options: .caseInsensitive) != nil }
    }

    /// True for a name that a new project folder may have (CONTRACTS-2.md 3.1).
    public static func isValidFolderName(_ name: String) -> Bool {
        guard (1...64).contains(name.count) else { return false }
        guard name != "." && name != ".." else { return false }
        guard let first = name.first, first != ".", first != "-" else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// What a click on the confirm button sends, or `nil` when the button is
    /// off. Never while `busy`, while a clone shows its steps, or after the add.
    /// - `open`: the selected entry, or the listed folder itself when no
    ///   entry is selected. `nil` when that folder is a project already, or
    ///   when nothing is listed yet.
    /// - `clone`: needs a login that is logged in and a selected repository
    ///   that is not a project already.
    /// - `create`: needs a valid name. With a login, the login must be logged in.
    public var request: AddProjectRequest? {
        guard !busy, clone == nil, added == nil else { return nil }
        switch mode {
        case .open:
            guard !picker.folderToken.isEmpty else { return nil }
            if let selected = picker.selectedToken {
                guard let entry = picker.entries.first(where: { $0.folderToken == selected }), !entry.isProject else {
                    return nil
                }
                return .open(folderToken: selected, organizationID: organizationID)
            }
            return .open(folderToken: picker.folderToken, organizationID: organizationID)
        case .clone:
            guard let login = logins.first(where: { $0.gitLoginID == loginID }), login.state == .loggedIn else {
                return nil
            }
            guard let repo = selectedRepo,
                let known = repos.first(where: { $0.nameWithOwner == repo }), !known.isProject
            else {
                return nil
            }
            return .clone(gitLoginID: loginID, repo: repo, organizationID: organizationID)
        case .create:
            guard AddProjectModel.isValidFolderName(newName) else { return nil }
            if !loginID.isEmpty {
                guard let login = logins.first(where: { $0.gitLoginID == loginID }), login.state == .loggedIn else {
                    return nil
                }
            }
            return .create(name: newName, gitLoginID: loginID, isPrivate: isPrivate, organizationID: organizationID)
        }
    }

    /// "Open", "Clone" or "Create".
    public var confirmTitle: String {
        switch mode {
        case .open: "Open"
        case .clone: "Clone"
        case .create: "Create"
        }
    }

    /// Card A1703. The name of the machine that the sheet talks to.
    public var machineName: String {
        machines.first { $0.id == machineID }?.name ?? "this machine"
    }

    /// The name of the chosen organization, or empty.
    public var organizationName: String {
        organizations.first { $0.organizationID == organizationID }?.name ?? ""
    }

    /// True when the chosen login is logged in.
    public var loginWorks: Bool {
        logins.contains { $0.gitLoginID == loginID && $0.state == .loggedIn }
    }

    /// True when a login of the machine is logged in.
    public var anyLoginWorks: Bool {
        logins.contains { $0.state == .loggedIn }
    }

    /// The login that the sheet chooses by itself (CONTRACTS-17.md 4.2 rule 2): the organization's when it works,
    /// else the first login of the machine that works. Empty: none works.
    public static func chosenLogin(organizationID: String, organizations: [BNOrganization], logins: [BNGitLogin]) -> String {
        let works = logins.filter { $0.state == .loggedIn }
        if let own = organizations.first(where: { $0.organizationID == organizationID })?.gitLoginID,
            works.contains(where: { $0.gitLoginID == own })
        {
            return own
        }
        return works.first?.gitLoginID ?? ""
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
    /// Card A1703. The machine field at the top: another machine.
    case setMachine(String)
    /// "Log in" where no login works: the login terminal of the machine.
    case logIn
    /// "Create first workspace", after the add.
    case createWorkspace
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
    /// Card A1703. The close button of the header.
    public static let dismiss = "add.dismiss"
    /// The machine field: a pop up button whose items have the machine's ID.
    public static let machine = "add.machine"
    /// Loading, empty or failed: the line in the list's place.
    public static let listNote = "add.listNote"
    /// "Log in to GitHub on <machine>", its text and its button.
    public static let noLogin = "add.noLogin"
    public static let noLoginText = "add.noLoginText"
    public static let logIn = "add.logIn"
    /// The steps of a clone: the list, a row, the heading and the line under them.
    public static let steps = "add.steps"
    public static func step(_ id: String) -> String { "add.step.\(id)" }
    public static let stepsTitle = "add.stepsTitle"
    public static let stepsNote = "add.stepsNote"
    /// After the add: what was added, "Create first workspace" and "Done".
    public static let added = "add.added"
    public static let createWorkspace = "add.createWorkspace"
    public static let done = "add.done"
    /// "Try again" of a clone that failed.
    public static let tryAgain = "add.tryAgain"
}

/// The words of the sheet that are ours.
public enum AddProjectText {
    /// "Log in to GitHub on <machine>" (CONTRACTS-17.md 4.2 rule 3).
    public static func logInTitle(_ machine: String) -> String { "Log in to GitHub on \(machine)" }

    /// The command that logs `gh` in, set in the code face.
    public static let logInCommand = "gh auth login"

    /// What "Log in" does: the login terminal of `gh` on that machine. The engine finds the login when it ends.
    public static func logInText(_ machine: String) -> String {
        "Log in opens a terminal on \(machine). Run \(logInCommand) there, then close the terminal: your repositories show here."
    }

    /// The line under the steps of a clone that runs.
    public static func cloneGoesOn(_ machine: String) -> String { "Closing this does not stop the clone on \(machine)." }

    /// After the add: "Added <name> to <organization> on <machine>."
    public static func added(_ name: String, organization: String, machine: String) -> String {
        organization.isEmpty ? "Added \(name) on \(machine)." : "Added \(name) to \(organization) on \(machine)."
    }
}

/// The numbers of the sheet that `Theme.Dialog` does not give.
enum AddProjectMetric {
    /// The width of the controls at the right of a row: the field of "Add a machine".
    static var control: CGFloat { Theme.Dialog.fieldWidth }
    /// The owner field beside the filter.
    static var ownerWidth: CGFloat { Theme.Dialog.menuWidth }
    /// The segmented control of the three ways (Settings' `Segmented`).
    static var segmentHeight: CGFloat { SettingsMetrics.segmentHeight + 2 * SettingsMetrics.segmentPadding }
    /// The error under the page shows at most this many lines.
    static let errorLines: CGFloat = 2
}

@MainActor
public final class AddProjectSheet: NSView, NSTextFieldDelegate, DialogSizing {
    /// The size of the sheet: the ways and their lists always have all of it, so a click on a way never changes
    /// it. The steps of a clone and what was added are as high as they need (`dialogHeight`).
    public static let size = NSSize(width: 600, height: 600)

    private var storedModel: AddProjectModel

    /// What the sheet shows. Setting it draws the sheet again.
    public var model: AddProjectModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
        }
    }

    public var onAction: ((AddProjectAction) -> Void)?

    /// The clock of the steps' times. A test or a picture gives its own.
    var now: @MainActor () -> Date = { Date() } {
        didSet { stepList.now = now }
    }

    private let header = DialogHeader(closeID: AddProjectID.dismiss)
    private let modes = AddModeTabs()
    private let machinePicker = AddMachinePicker()
    private let organizationLabel = DialogText.label("Organization", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let organizationMenu = AddPickMenu()

    // Open a folder.
    private let pathField = DialogText.label("", size: Theme.Dialog.codeSize, color: Theme.Color.soft, mono: true)
    private let upButton = DialogButton()

    // Clone from GitHub.
    private let loginLabel = DialogText.label("GitHub login", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let loginMenu = AddPickMenu()
    private let filterBox = DialogField(placeholder: "Filter repositories")
    private let ownerBox = DialogField(placeholder: "Owner: your own")

    // New project.
    private let nameLabel = DialogText.label("Name", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let nameBox = DialogField(placeholder: "my-app")
    private let repositoryLabel = DialogText.label("GitHub repository", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let privateLabel = DialogText.label("Private repository", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let privateSwitch = DialogSwitch()

    // The list of folders or repositories: one scroll view in a box.
    private let listBox = AddBox()
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private var listRows: [AddListRow] = []
    private var shownRows: [AddListRow.Content] = []
    private let noteMark = DialogMark(.run, name: "Loading")
    private let noteField = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.soft, line: Theme.Dialog.textLine)

    // No login works: in the list's place.
    private let noLoginTitle = DialogText.label("", size: SettingsMetrics.labelFont, weight: .medium, color: Theme.Color.text)
    private let noLoginText = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.soft, line: Theme.Dialog.textLine)
    private let logInButton = DialogButton()

    // The steps of a clone, and what was added.
    private let stepsTitle = DialogText.label("", size: SettingsMetrics.labelFont, weight: .medium, color: Theme.Color.text)
    private let stepsAside = DialogText.label("", size: SettingsMetrics.noteFont, color: Theme.Color.soft)
    private let stepList = StepListView()
    private let stepsNote = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.soft, line: Theme.Dialog.textLine)
    private let addedMark = DialogMark(.ok, name: "Added")
    private let addedField = DialogText.wrapping(size: SettingsMetrics.labelFont, color: Theme.Color.text, line: SettingsMetrics.labelLeading)

    // The foot.
    private let errorField = DialogText.wrapping(size: SettingsMetrics.descriptionFont, color: Theme.Color.del, line: Theme.Dialog.detailLine)
    private let cancelButton = DialogButton()
    private let doneButton = DialogButton()
    private let confirmButton = DialogButton()
    private let tryAgainButton = DialogButton()
    private let createButton = DialogButton()

    /// The last name that the name field sent: its action after a change that it sent already sends nothing.
    private var sentName: String?

    public init(model: AddProjectModel) {
        storedModel = model
        super.init(frame: NSRect(origin: .zero, size: AddProjectSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        DialogGround.draw(bounds, footLine: nil)
    }

    private func send(_ action: AddProjectAction) {
        onAction?(action)
    }

    // MARK: - Build

    private func build() {
        header.titleField.stringValue = "Add a project"
        header.closeButton.onPress = { [weak self] in self?.send(.cancel) }
        modes.onPick = { [weak self] mode in self?.send(.setMode(mode)) }
        machinePicker.identifier = NSUserInterfaceItemIdentifier(AddProjectID.machine)
        machinePicker.setAccessibilityLabel("Machine")
        machinePicker.onPick = { [weak self] id in self?.send(.setMachine(id)) }
        organizationMenu.identifier = NSUserInterfaceItemIdentifier(AddProjectID.organization)
        organizationMenu.setAccessibilityLabel("Organization")
        loginMenu.identifier = NSUserInterfaceItemIdentifier(AddProjectID.login)
        loginMenu.setAccessibilityLabel("GitHub login")

        pathField.identifier = NSUserInterfaceItemIdentifier(AddProjectID.path)
        pathField.lineBreakMode = .byTruncatingHead
        upButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.up)
        upButton.onPress = { [weak self] in
            guard let self else { return }
            self.send(.listFolder(token: self.storedModel.picker.parentToken))
        }

        // The filter answers each key; the owner and the name are sent with Return (the owner lists again).
        filterBox.field.identifier = NSUserInterfaceItemIdentifier(AddProjectID.repoFilter)
        filterBox.field.setAccessibilityLabel("Filter repositories")
        filterBox.field.delegate = self
        ownerBox.field.identifier = NSUserInterfaceItemIdentifier(AddProjectID.repoOwner)
        ownerBox.field.setAccessibilityLabel("Owner")
        ownerBox.field.target = self
        ownerBox.field.action = #selector(repoOwnerChanged(_:))
        nameBox.field.identifier = NSUserInterfaceItemIdentifier(AddProjectID.newName)
        nameBox.field.setAccessibilityLabel("Name")
        nameBox.field.delegate = self
        nameBox.field.target = self
        nameBox.field.action = #selector(newNameChanged(_:))
        privateSwitch.identifier = NSUserInterfaceItemIdentifier(AddProjectID.isPrivate)
        privateSwitch.setAccessibilityLabel("Private repository")
        privateSwitch.target = self
        privateSwitch.action = #selector(privateChanged(_:))

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = document
        noteField.identifier = NSUserInterfaceItemIdentifier(AddProjectID.listNote)

        noLoginTitle.identifier = NSUserInterfaceItemIdentifier(AddProjectID.noLogin)
        noLoginText.identifier = NSUserInterfaceItemIdentifier(AddProjectID.noLoginText)
        logInButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.logIn)
        logInButton.onPress = { [weak self] in self?.send(.logIn) }

        stepsTitle.identifier = NSUserInterfaceItemIdentifier(AddProjectID.stepsTitle)
        stepsTitle.lineBreakMode = .byTruncatingMiddle
        stepsAside.alignment = .right
        stepList.identifier = NSUserInterfaceItemIdentifier(AddProjectID.steps)
        stepsNote.identifier = NSUserInterfaceItemIdentifier(AddProjectID.stepsNote)
        addedField.identifier = NSUserInterfaceItemIdentifier(AddProjectID.added)

        errorField.identifier = NSUserInterfaceItemIdentifier(AddProjectID.error)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.cancel)
        cancelButton.onPress = { [weak self] in self?.send(.cancel) }
        doneButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.done)
        doneButton.onPress = { [weak self] in self?.send(.cancel) }
        confirmButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.confirm)
        confirmButton.onPress = { [weak self] in
            guard let self, let request = self.storedModel.request else { return }
            self.send(.confirm(request))
        }
        tryAgainButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.tryAgain)
        tryAgainButton.onPress = { [weak self] in
            guard let self, let clone = self.storedModel.clone, clone.ended, clone.failure != nil else { return }
            self.send(.confirm(clone.request))
        }
        createButton.identifier = NSUserInterfaceItemIdentifier(AddProjectID.createWorkspace)
        createButton.onPress = { [weak self] in self?.send(.createWorkspace) }

        listBox.addSubview(scroll)
        listBox.addSubview(noteMark)
        listBox.addSubview(noteField)
        listBox.addSubview(noLoginTitle)
        listBox.addSubview(noLoginText)
        listBox.addSubview(logInButton)
        for view: NSView in [
            header, modes, machinePicker, organizationLabel, organizationMenu, pathField, upButton, loginLabel, loginMenu, filterBox, ownerBox,
            nameLabel, nameBox, repositoryLabel, loginMenu, privateLabel, privateSwitch, listBox, stepsTitle, stepsAside, stepList, stepsNote,
            addedMark, addedField, errorField, cancelButton, doneButton, confirmButton, tryAgainButton, createButton,
        ] where view.superview == nil {
            addSubview(view)
        }
    }

    // MARK: - Drawing from the model

    /// What the page shows below the organization.
    private enum Page: Equatable {
        case folders, repositories, noLogin, steps, created, newProject
    }

    private var page: Page {
        let model = storedModel
        if model.clone != nil { return .steps }
        switch model.mode {
        case .open: return .folders
        case .clone: return model.anyLoginWorks ? .repositories : .noLogin
        case .create: return model.added == nil ? .newProject : .created
        }
    }

    private func refresh() {
        let model = storedModel
        let page = self.page
        // While the host works, and while a clone runs, the form stays as it is.
        let still = model.busy || model.clone?.isRunning == true || model.added != nil || model.loggingIn

        modes.show(selected: model.mode, enabled: !still)
        machinePicker.show(machines: model.machines, selected: model.machineID, enabled: !still)
        organizationMenu.configure(
            choices: model.organizations.map { ($0.organizationID, $0.name) }, selected: model.organizationID, placeholder: "No organization",
            enabled: !still
        ) { [weak self] id in self?.send(.setOrganization(id)) }

        let folders = page == .folders
        pathField.isHidden = !folders
        pathField.stringValue = model.picker.pathText
        pathField.toolTip = model.picker.pathText
        upButton.isHidden = !folders
        upButton.show(title: "Up", style: .normal, enabled: !model.picker.parentToken.isEmpty && !still)

        let repositories = page == .repositories
        let newProject = page == .newProject
        loginLabel.isHidden = !repositories
        repositoryLabel.isHidden = !newProject
        loginMenu.isHidden = !(repositories || newProject)
        loginMenu.configure(choices: loginChoices(model, none: newProject), selected: model.loginID, placeholder: "Choose a login", enabled: !still) {
            [weak self] id in self?.send(.setLogin(id))
        }
        for box in [filterBox, ownerBox] { box.isHidden = !repositories }
        if filterBox.field.stringValue != model.repoFilter { filterBox.field.stringValue = model.repoFilter }
        // The owner is sent with Return only: a redraw must not wipe what he is typing.
        if ownerBox.field.currentEditor() == nil, ownerBox.field.stringValue != model.repoOwner { ownerBox.field.stringValue = model.repoOwner }
        filterBox.field.isEnabled = !still
        ownerBox.field.isEnabled = !still

        for view: NSView in [nameLabel, nameBox, privateLabel, privateSwitch] { view.isHidden = !newProject }
        if nameBox.field.stringValue != model.newName { nameBox.field.stringValue = model.newName }
        sentName = model.newName
        nameBox.field.isEnabled = !still
        privateSwitch.state = model.isPrivate ? .on : .off
        privateSwitch.isEnabled = !still && !model.loginID.isEmpty
        privateSwitch.needsDisplay = true

        listBox.isHidden = !(folders || repositories || page == .noLogin)
        refreshList(model, page: page)
        refreshNoLogin(model, shown: page == .noLogin)
        refreshSteps(model, page: page)

        let error = model.error ?? (folders ? model.picker.error : nil)
        errorField.set(error ?? "")
        errorField.isHidden = error == nil
        refreshFoot(model, page: page)

        needsLayout = true
        needsDisplay = true
        // The overlay sizes the dialog from what it shows.
        superview?.needsLayout = true
    }

    /// The items of the login menu: each login, with its GitHub account when it works; one that does not work is
    /// there, off. A new project can have no GitHub repository.
    private func loginChoices(_ model: AddProjectModel, none: Bool) -> [AddPickMenu.Choice] {
        var choices: [AddPickMenu.Choice] = none ? [AddPickMenu.Choice(id: "", title: "No GitHub repository")] : []
        for login in model.logins {
            let works = login.state == .loggedIn
            let title = works ? (login.account.isEmpty ? login.name : "\(login.name) · \(login.account)") : "\(login.name) · logged out"
            choices.append(AddPickMenu.Choice(id: login.gitLoginID, title: title, enabled: works))
        }
        return choices
    }

    private func refreshList(_ model: AddProjectModel, page: Page) {
        var rows: [AddListRow.Content] = []
        var note = ""
        var loading = false
        switch page {
        case .folders:
            rows = model.picker.entries.map { entry in
                AddListRow.Content(
                    identifier: AddProjectID.folder(entry.folderToken), name: entry.name, detail: "", chips: entry.isProject ? ["added"] : [],
                    selected: model.picker.selectedToken == entry.folderToken, quiet: entry.isProject, opens: true)
            }
            if rows.isEmpty, model.picker.error == nil {
                loading = model.picker.loading || model.picker.folderToken.isEmpty
                note = loading ? "Reading the folders on \(model.machineName)…" : "No folders here."
            }
        case .repositories:
            rows = model.visibleRepos.map { repo in
                var chips: [String] = []
                if repo.private { chips.append("Private") }
                if repo.isProject { chips.append("added") }
                return AddListRow.Content(
                    identifier: AddProjectID.repo(repo.nameWithOwner), name: repo.nameWithOwner, detail: repo.description_p, chips: chips,
                    selected: model.selectedRepo == repo.nameWithOwner, quiet: repo.isProject, opens: false)
            }
            if rows.isEmpty {
                if let error = model.reposError {
                    note = error
                } else if model.reposLoading || !model.loginWorks {
                    loading = model.reposLoading
                    let account = model.logins.first { $0.gitLoginID == model.loginID }?.account ?? ""
                    note = model.loginWorks ? (account.isEmpty ? "Listing the repositories…" : "Listing the repositories of \(account)…") : "Choose a login."
                } else {
                    note = model.repos.isEmpty ? "No repositories." : "No repository holds “\(model.repoFilter)”."
                }
            }
        case .noLogin, .steps, .created, .newProject:
            break
        }
        if rows != shownRows {
            shownRows = rows
            for row in listRows { row.removeFromSuperview() }
            listRows = rows.map { content in
                let row = AddListRow(content: content)
                row.onPress = { [weak self] in self?.pressed(content) }
                row.onDoubleClick = { [weak self] in
                    guard content.opens else { return }
                    self?.send(.listFolder(token: String(content.identifier.dropFirst(AddProjectID.folder("").count))))
                }
                document.addSubview(row)
                return row
            }
        }
        noteField.set(note, color: page == .repositories && model.reposError != nil ? Theme.Color.del : Theme.Color.soft)
        noteField.isHidden = note.isEmpty || !(page == .folders || page == .repositories)
        noteMark.isHidden = noteField.isHidden || !loading
        scroll.isHidden = !(page == .folders || page == .repositories)
    }

    /// A click on a row: the folder or the repository is selected.
    private func pressed(_ content: AddListRow.Content) {
        switch page {
        case .folders:
            let token = String(content.identifier.dropFirst(AddProjectID.folder("").count))
            send(.selectFolder(token: token))
        case .repositories:
            send(.selectRepo(String(content.identifier.dropFirst(AddProjectID.repo("").count))))
        case .noLogin, .steps, .created, .newProject:
            break
        }
    }

    private func refreshNoLogin(_ model: AddProjectModel, shown: Bool) {
        for view: NSView in [noLoginTitle, noLoginText, logInButton] { view.isHidden = !shown }
        noLoginTitle.stringValue = AddProjectText.logInTitle(model.machineName)
        noLoginTitle.alignment = .center
        noLoginText.set(AddProjectText.logInText(model.machineName))
        noLoginText.attributedStringValue = AddProjectSheet.centered(AddProjectSheet.code(AddProjectText.logInCommand, in: noLoginText.attributedStringValue))
        logInButton.show(title: model.loggingIn ? "Opening…" : "Log in", style: .main, enabled: !model.loggingIn)
    }

    /// `text` with `command` in the code face, as "Add a machine" sets `claude` in its hint.
    private static func code(_ command: String, in text: NSAttributedString) -> NSAttributedString {
        let range = (text.string as NSString).range(of: command)
        guard range.location != NSNotFound else { return text }
        let line = NSMutableAttributedString(attributedString: text)
        line.addAttribute(.font, value: Theme.Font.mono(Theme.Dialog.codeSize), range: range)
        line.addAttribute(.foregroundColor, value: Theme.Color.text, range: range)
        return line
    }

    /// `text` with its lines in the middle.
    private static func centered(_ text: NSAttributedString) -> NSAttributedString {
        guard text.length > 0, let style = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
        else { return text }
        style.alignment = .center
        let line = NSMutableAttributedString(attributedString: text)
        line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
        return line
    }

    private func refreshSteps(_ model: AddProjectModel, page: Page) {
        let steps = page == .steps
        for view: NSView in [stepsTitle, stepsAside, stepList] { view.isHidden = !steps }
        let clone = model.clone
        stepsTitle.stringValue = clone?.repo ?? ""
        stepsAside.stringValue = [model.organizationName, model.machineName].filter { !$0.isEmpty }.joined(separator: " · ")
        stepList.show(
            (clone?.lines ?? []).map { line in
                let mark: StepMark
                switch line.state {
                case .pending: mark = .pending
                case .running: mark = .run
                case .done: mark = .ok
                case .failed: mark = .fail
                }
                var time: StepTime?
                if let since = line.since {
                    time = .since(since)
                } else if let duration = line.durationMs {
                    time = .took(duration)
                }
                return StepRow.Content(
                    identifier: AddProjectID.step(line.id), mark: mark, name: line.name, layout: .stacked, text: line.detail,
                    tone: line.state == .failed ? .failure : .quiet, time: time)
            })

        let added = model.added
        var note = ""
        if steps, let clone {
            if clone.isRunning { note = AddProjectText.cloneGoesOn(model.machineName) }
            if let added { note = AddProjectText.added(added.name, organization: model.organizationName, machine: model.machineName) }
        }
        stepsNote.set(note, color: added == nil ? Theme.Color.soft : Theme.Color.text)
        stepsNote.isHidden = note.isEmpty

        let created = page == .created
        addedMark.isHidden = !created
        addedField.isHidden = !created
        addedField.set(added.map { AddProjectText.added($0.name, organization: model.organizationName, machine: model.machineName) } ?? "")
    }

    private func refreshFoot(_ model: AddProjectModel, page: Page) {
        let cloning = model.clone?.isRunning == true
        let failed = model.clone?.ended == true && model.clone?.failure != nil
        let added = model.added

        cancelButton.isHidden = added != nil
        cancelButton.show(title: cloning ? "Close" : "Cancel", style: .normal, enabled: true)
        doneButton.isHidden = added == nil
        doneButton.show(title: "Done", style: .normal, enabled: added?.creatingWorkspace != true)

        // "Open a folder" and "New project" have one answer: "Working…" while it runs (3.4 rule 3). A clone shows
        // its steps in place of the button.
        // With no login, "Log in" is the way on: no button that cannot be pressed.
        confirmButton.isHidden = cloning || failed || added != nil || page == .noLogin
        let working = model.busy && model.clone == nil
        confirmButton.show(title: working ? "Working…" : model.confirmTitle, style: .main, enabled: model.request != nil)
        tryAgainButton.isHidden = !failed
        tryAgainButton.show(title: "Try again", style: .main, enabled: failed && !model.busy)
        createButton.isHidden = added == nil
        createButton.show(title: added?.creatingWorkspace == true ? "Creating…" : "Create first workspace", style: .main, enabled: added?.creatingWorkspace == false)
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let width = bounds.width
        let inset = Theme.Dialog.inset
        let content = max(0, width - 2 * inset)
        let right = inset + content
        header.frame = NSRect(x: 0, y: 0, width: width, height: SettingsMetrics.header)

        // The foot: the main button at the right edge, the other at its left.
        let buttonsY = bounds.height - SettingsMetrics.pageInset - SettingsMetrics.buttonHeight
        var x = right
        for button in [confirmButton, tryAgainButton, createButton, cancelButton, doneButton] {
            guard !button.isHidden else {
                button.frame = .zero
                continue
            }
            let buttonWidth = DialogButton.width(of: button.title, style: button.style)
            button.frame = NSRect(x: x - buttonWidth, y: buttonsY, width: buttonWidth, height: SettingsMetrics.buttonHeight)
            x = button.frame.minX - SettingsMetrics.buttonSpacing
        }
        var bottom = buttonsY - Theme.Dialog.footTop
        if !errorField.isHidden {
            let height = min(errorField.height(forWidth: content), AddProjectMetric.errorLines * Theme.Dialog.detailLine)
            errorField.frame = NSRect(x: inset, y: bottom - height, width: content, height: height)
            bottom = errorField.frame.minY - SettingsMetrics.rowPadding
        } else {
            errorField.frame = .zero
        }

        // The ways at the left, the machine at the right.
        var y = SettingsMetrics.header + SettingsMetrics.pageTop
        let rowHeight = AddProjectMetric.segmentHeight
        modes.frame = NSRect(x: inset, y: y, width: modes.width, height: rowHeight)
        let pickerWidth = min(machinePicker.width, max(0, content - modes.width - SettingsMetrics.rowSpacing))
        machinePicker.frame = NSRect(x: right - pickerWidth, y: y, width: pickerWidth, height: rowHeight)
        y += rowHeight + SettingsMetrics.rowPadding

        y = row(organizationLabel, organizationMenu, at: y, height: SettingsMetrics.menuHeight)

        let page = self.page
        switch page {
        case .folders:
            let upWidth = DialogButton.width(of: "Up")
            upButton.frame = NSRect(x: right - upWidth, y: y, width: upWidth, height: SettingsMetrics.buttonHeight)
            let path = fittedSize(pathField)
            pathField.frame = NSRect(
                x: inset, y: y + ((SettingsMetrics.buttonHeight - path.height) / 2).rounded(), width: max(0, content - upWidth - SettingsMetrics.rowSpacing),
                height: path.height)
            y += SettingsMetrics.buttonHeight + SettingsMetrics.rowPadding
            layOutList(NSRect(x: inset, y: y, width: content, height: max(0, bottom - y)))
        case .repositories:
            y = row(loginLabel, loginMenu, at: y, height: SettingsMetrics.menuHeight)
            let owner = AddProjectMetric.ownerWidth
            filterBox.frame = NSRect(x: inset, y: y, width: max(0, content - owner - SettingsMetrics.buttonSpacing), height: Theme.Dialog.fieldHeight)
            ownerBox.frame = NSRect(x: right - owner, y: y, width: owner, height: Theme.Dialog.fieldHeight)
            y += Theme.Dialog.fieldHeight + SettingsMetrics.rowPadding
            layOutList(NSRect(x: inset, y: y, width: content, height: max(0, bottom - y)))
        case .noLogin:
            layOutNoLogin(NSRect(x: inset, y: y, width: content, height: max(0, bottom - y)))
        case .steps:
            _ = layOutSteps(x: inset, width: content)
        case .newProject:
            y = row(nameLabel, nameBox, at: y, height: Theme.Dialog.fieldHeight)
            y = row(repositoryLabel, loginMenu, at: y, height: SettingsMetrics.menuHeight)
            let switchSize = privateSwitch.intrinsicContentSize
            _ = row(privateLabel, privateSwitch, at: y, height: SettingsMetrics.menuHeight, controlWidth: switchSize.width)
        case .created:
            _ = layOutCreated(x: inset, width: content)
        }
        if page != .folders && page != .repositories && page != .noLogin { listBox.frame = .zero }
    }

    /// A row of the page (`SettingRow`): the label at the left, the control at the right, `controlWidth` wide (the
    /// field's width when `nil`). Answers the top of the next row.
    private func row(_ label: NSTextField, _ control: NSView, at y: CGFloat, height: CGFloat, controlWidth: CGFloat? = nil) -> CGFloat {
        let inset = Theme.Dialog.inset
        let content = max(0, bounds.width - 2 * inset)
        let width = min(controlWidth ?? AddProjectMetric.control, content / 2)
        let size = fittedSize(label)
        label.frame = NSRect(x: inset, y: y + ((height - size.height) / 2).rounded(), width: max(0, content - width - SettingsMetrics.rowSpacing), height: size.height)
        control.frame = NSRect(x: inset + content - width, y: y, width: width, height: height)
        return y + height + SettingsMetrics.rowPadding
    }

    private func layOutList(_ frame: NSRect) {
        listBox.frame = frame
        let pad = Theme.List.inset
        scroll.frame = listBox.bounds.insetBy(dx: pad, dy: pad)
        let docWidth = scroll.contentSize.width > 0 ? scroll.contentSize.width : scroll.bounds.width
        let stride = Theme.List.rowHeight + Theme.List.rowGap
        document.frame = NSRect(x: 0, y: 0, width: docWidth, height: max(scroll.contentSize.height, CGFloat(listRows.count) * stride))
        var y: CGFloat = 0
        for row in listRows {
            row.frame = NSRect(x: 0, y: y, width: docWidth, height: Theme.List.rowHeight)
            y += stride
        }
        // A note in the list's place: the turning arc while it loads, at the left of its words.
        let boxPad = Theme.Dialog.boxPadding
        let slot = Theme.Dialog.markSlot
        let textX = noteMark.isHidden ? boxPad : boxPad + slot + Theme.Dialog.markGap
        let textWidth = max(0, frame.width - textX - boxPad)
        noteField.frame = NSRect(x: textX, y: boxPad, width: textWidth, height: noteField.height(forWidth: textWidth))
        noteMark.frame = NSRect(x: boxPad, y: boxPad + ((Theme.Dialog.textLine - slot) / 2).rounded(), width: slot, height: slot)
    }

    /// "Log in to GitHub on <machine>" as an empty state: its title, its text and "Log in", in the middle of the
    /// list's place.
    private func layOutNoLogin(_ frame: NSRect) {
        listBox.frame = frame
        let pad = Theme.Dialog.boxPadding
        let width = min(max(0, frame.width - 2 * pad), SettingsMetrics.descriptionWidth)
        let x = ((frame.width - width) / 2).rounded()
        let text = noLoginText.height(forWidth: width)
        let block = SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap + text + SettingsMetrics.headingBottom + SettingsMetrics.rowPadding + SettingsMetrics.buttonHeight
        var y = max(pad, ((frame.height - block) / 2).rounded())
        let title = fittedSize(noLoginTitle)
        noLoginTitle.frame = NSRect(x: x, y: y + ((SettingsMetrics.labelLeading - title.height) / 2).rounded(), width: width, height: title.height)
        y += SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap
        noLoginText.frame = NSRect(x: x, y: y, width: width, height: text)
        y += text + SettingsMetrics.headingBottom + SettingsMetrics.rowPadding
        let buttonWidth = max(DialogButton.width(of: "Log in", style: .main), DialogButton.width(of: "Opening…", style: .main))
        logInButton.frame = NSRect(x: ((frame.width - buttonWidth) / 2).rounded(), y: y, width: buttonWidth, height: SettingsMetrics.buttonHeight)
    }

    /// Where the page under the organization begins.
    private static var pageTop: CGFloat {
        SettingsMetrics.header + SettingsMetrics.pageTop + AddProjectMetric.segmentHeight + SettingsMetrics.rowPadding + SettingsMetrics.menuHeight + SettingsMetrics.rowPadding
    }

    /// Where a page that answers (the steps, what was added) begins: a heading's room under the organization.
    private static var resultTop: CGFloat { pageTop + SettingsMetrics.headingTop - SettingsMetrics.rowPadding }

    /// What was added, for a new project: the mark and the line. Answers its bottom.
    private func layOutCreated(x: CGFloat, width: CGFloat) -> CGFloat {
        let top = Self.resultTop
        let slot = Theme.Dialog.markSlot
        let textX = x + slot + Theme.Dialog.markGap
        let textWidth = max(0, x + width - textX)
        addedMark.frame = NSRect(x: x, y: top + ((SettingsMetrics.labelLeading - slot) / 2).rounded(), width: slot, height: slot)
        addedField.frame = NSRect(x: textX, y: top, width: textWidth, height: addedField.height(forWidth: textWidth))
        return addedField.frame.maxY
    }

    /// The steps of a clone: the repository and where it goes, the steps, and the line under them. Answers its bottom.
    private func layOutSteps(x: CGFloat, width: CGFloat) -> CGFloat {
        var y = Self.resultTop
        let aside = fittedSize(stepsAside)
        let asideWidth = min(aside.width, width / 2)
        stepsAside.frame = NSRect(x: x + width - asideWidth, y: y + ((Theme.Dialog.headingLine - aside.height) / 2).rounded(), width: asideWidth, height: aside.height)
        let title = fittedSize(stepsTitle)
        stepsTitle.frame = NSRect(
            x: x, y: y + ((Theme.Dialog.headingLine - title.height) / 2).rounded(), width: max(0, width - asideWidth - SettingsMetrics.rowSpacing),
            height: title.height)
        y += Theme.Dialog.headingLine + SettingsMetrics.headingBottom
        let height = stepList.height(forWidth: width)
        stepList.frame = NSRect(x: x, y: y, width: width, height: height)
        guard !stepsNote.isHidden else {
            stepsNote.frame = .zero
            return y + height
        }
        y += height + SettingsMetrics.rowPadding
        stepsNote.frame = NSRect(x: x, y: y, width: width, height: stepsNote.height(forWidth: width))
        return stepsNote.frame.maxY
    }

    /// The height that the sheet needs now (`DialogSizing`): all of `size` for the ways; for the steps of a clone
    /// and what was added, their page, the error and the foot.
    var dialogHeight: CGFloat {
        let full = AddProjectSheet.size.height
        let inset = Theme.Dialog.inset
        let content = max(0, AddProjectSheet.size.width - 2 * inset)
        let bottom: CGFloat
        switch page {
        case .steps: bottom = layOutSteps(x: inset, width: content)
        case .created: bottom = layOutCreated(x: inset, width: content)
        case .folders, .repositories, .noLogin, .newProject: return full
        }
        needsLayout = true
        var height = bottom + Theme.Dialog.footTop + DialogGround.foot
        if !errorField.isHidden {
            height += min(errorField.height(forWidth: content), AddProjectMetric.errorLines * Theme.Dialog.detailLine) + SettingsMetrics.rowPadding
        }
        return min(full, ceil(height))
    }

    // MARK: - Fields

    public func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === filterBox.field {
            send(.setRepoFilter(field.stringValue))
        } else if field === nameBox.field {
            sendName(field.stringValue)
        }
    }

    @objc private func repoOwnerChanged(_ sender: NSTextField) {
        send(.setRepoOwner(sender.stringValue))
    }

    @objc private func newNameChanged(_ sender: NSTextField) {
        sendName(sender.stringValue)
    }

    /// The name, once for each change: each key sends it, and Return after that sends nothing new.
    private func sendName(_ name: String) {
        guard name != sentName else { return }
        sentName = name
        send(.setNewName(name))
    }

    @objc private func privateChanged(_ sender: NSButton) {
        send(.setPrivate(!storedModel.isPrivate))
    }
}

// MARK: - The parts of the sheet

/// The three ways as the Settings window's segmented control: the track on
/// `tint` with a ring in `line`, the way in front on white at
/// `segmentOnAlpha` with its small shadow.
@MainActor
private final class AddModeTabs: FlippedView {
    var onPick: ((AddProjectMode) -> Void)?
    private var tabs: [AddModeTab] = []

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("How to add the project")
        tabs = AddProjectMode.allCases.map { mode in
            let tab = AddModeTab(mode: mode)
            tab.onPress = { [weak self] in self?.onPick?(mode) }
            addSubview(tab)
            return tab
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddModeTabs is made in code")
    }

    var width: CGFloat {
        tabs.reduce(2 * SettingsMetrics.segmentPadding) { $0 + $1.itemWidth }
    }

    func show(selected: AddProjectMode, enabled: Bool) {
        for tab in tabs {
            tab.selected = tab.mode == selected
            tab.isEnabled = enabled
            tab.needsDisplay = true
        }
        alphaValue = enabled ? 1 : SettingsMetrics.offAlpha
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = SettingsMetrics.segmentRadius
        Theme.Color.hoverWash.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        Depth.band(of: bounds, radius: radius, inset: 1, color: Theme.Color.line)
    }

    override func layout() {
        super.layout()
        var x = SettingsMetrics.segmentPadding
        for tab in tabs {
            tab.frame = NSRect(x: x, y: SettingsMetrics.segmentPadding, width: tab.itemWidth, height: SettingsMetrics.segmentHeight)
            x += tab.itemWidth
        }
    }
}

/// One way of `AddModeTabs`: its title in `text` when it is in front, else in `soft`.
@MainActor
private final class AddModeTab: HoverControl {
    let mode: AddProjectMode
    var selected = false {
        didSet { setAccessibilityValue(selected) }
    }

    init(mode: AddProjectMode) {
        self.mode = mode
        super.init()
        identifier = NSUserInterfaceItemIdentifier(AddProjectID.mode(mode))
        title = mode.title
        setAccessibilityRole(.radioButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddModeTab is made in code")
    }

    private var titleFont: NSFont { DialogText.font(SettingsMetrics.controlFont, .medium) }

    var itemWidth: CGFloat {
        shellTextSize(mode.title, font: titleFont).width + 2 * SettingsMetrics.segmentItemPadding
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = SettingsMetrics.black.color(SettingsMetrics.segmentShadowAlpha)
            shadow.shadowOffset = NSSize(width: 0, height: -SettingsMetrics.shadowY)
            shadow.shadowBlurRadius = SettingsMetrics.knobShadowBlur
            shadow.set()
            Theme.Dialog.white(SettingsMetrics.segmentOnAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SettingsMetrics.segmentItemRadius, yRadius: SettingsMetrics.segmentItemRadius).fill()
            NSGraphicsContext.restoreGraphicsState()
        } else if isHovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SettingsMetrics.segmentItemRadius, yRadius: SettingsMetrics.segmentItemRadius).fill()
        }
        let color = selected || isHovered ? Theme.Color.text : Theme.Color.soft
        let size = shellTextSize(mode.title, font: titleFont)
        mode.title.draw(
            at: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded()),
            withAttributes: [.font: titleFont, .foregroundColor: color])
    }
}

/// The machine field (CONTRACTS-17.md 4.2 rule 1): "On <machine>" after the
/// machine's dot, and a chevron; a click opens the machines as a menu, each
/// item with the machine's ID as its `representedObject`.
@MainActor
private final class AddMachinePicker: NSPopUpButton {
    var onPick: ((String) -> Void)?
    private var machines: [HostChip] = []
    private var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        focusRingType = .none
        autoenablesItems = false
        font = DialogText.font(SettingsMetrics.labelFont)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddMachinePicker is made in code")
    }

    override var isFlipped: Bool { true }

    private var label: String {
        let name = machines.first { $0.id == selectedItem?.representedObject as? String }?.name ?? selectedItem?.title ?? ""
        return name.isEmpty ? "No machine" : "On \(name)"
    }

    private var textFont: NSFont { DialogText.font(SettingsMetrics.labelFont, .medium) }

    /// As wide as its words, its dot and its chevron.
    var width: CGFloat {
        let pad = SettingsMetrics.buttonPadding
        return pad + Theme.Dialog.dot + Theme.Dialog.modelGap + shellTextSize(label, font: textFont).width + Theme.Dialog.modelGap + SettingsMetrics.menuGlyph + pad
    }

    func show(machines: [HostChip], selected: String, enabled: Bool) {
        if machines != self.machines || numberOfItems != machines.count {
            self.machines = machines
            removeAllItems()
            for machine in machines {
                let item = NSMenuItem(title: machine.name, action: #selector(picked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = machine.id
                menu?.addItem(item)
            }
        }
        if let index = machines.firstIndex(where: { $0.id == selected }) { selectItem(at: index) }
        // One machine: the field only says which. Several: a menu, faint while the sheet waits.
        isEnabled = enabled && machines.count > 1
        alphaValue = enabled || machines.count < 2 ? 1 : SettingsMetrics.offAlpha
        setAccessibilityValue(label)
        toolTip = machines.count > 1 ? "The machine that gets the project" : "The only machine that is connected"
        needsDisplay = true
    }

    @objc private func picked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onPick?(id)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let radius = SettingsMetrics.buttonRadius
        if machines.count > 1 {
            Theme.Dialog.white(isHovered ? Theme.Dialog.buttonHoverAlpha : Theme.Dialog.buttonAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        let pad = SettingsMetrics.buttonPadding
        let dot = Theme.Dialog.dot
        let chip = machines.first { $0.id == selectedItem?.representedObject as? String }
        (chip.flatMap { NSColor(hexString: $0.colorHex) } ?? Theme.Color.soft).setFill()
        NSBezierPath(ovalIn: NSRect(x: pad, y: ((bounds.height - dot) / 2).rounded(), width: dot, height: dot)).fill()
        let text = NSAttributedString(string: label, attributes: [.font: textFont, .foregroundColor: Theme.Color.text])
        let size = text.size()
        let glyph = SettingsMetrics.menuGlyph
        let textX = pad + dot + Theme.Dialog.modelGap
        let room = max(0, bounds.width - textX - Theme.Dialog.modelGap - glyph - pad)
        text.draw(
            with: NSRect(x: textX, y: ((bounds.height - size.height) / 2).rounded(), width: room, height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if machines.count > 1 {
            let box = NSRect(x: bounds.width - pad - glyph, y: (bounds.height - glyph) / 2, width: glyph, height: glyph)
            DialogGlyph.chevronDown.draw(in: box, size: glyph, color: Theme.Color.soft)
        }
    }
}

/// A picker of the sheet (the web's `Select`): an item for each choice, with
/// its ID as `representedObject`; a choice can be there and off. While
/// nothing is chosen, a first item with no ID names what to do.
@MainActor
private final class AddPickMenu: DialogMenu {
    struct Choice: Equatable {
        var id: String
        var title: String
        var enabled = true
    }

    private var onPick: ((String) -> Void)?
    private var shown: [Choice] = []
    private var shownPlaceholder: String?

    override init() {
        super.init()
        autoenablesItems = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddPickMenu is made in code")
    }

    func configure(choices: [(String, String)], selected: String, placeholder: String, enabled: Bool, onPick: @escaping (String) -> Void) {
        configure(choices: choices.map { Choice(id: $0.0, title: $0.1) }, selected: selected, placeholder: placeholder, enabled: enabled, onPick: onPick)
    }

    func configure(choices: [Choice], selected: String, placeholder: String, enabled: Bool, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        let chosen = choices.contains { $0.id == selected }
        let wanted = chosen ? nil : placeholder
        if choices != shown || wanted != shownPlaceholder {
            shown = choices
            shownPlaceholder = wanted
            removeAllItems()
            if let wanted {
                let item = NSMenuItem(title: wanted, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu?.addItem(item)
            }
            for choice in choices {
                let item = NSMenuItem(title: choice.title, action: #selector(itemPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = choice.id
                item.isEnabled = choice.enabled
                menu?.addItem(item)
            }
        }
        if let index = menu?.items.firstIndex(where: { $0.representedObject as? String == selected }) {
            selectItem(at: index)
        } else if numberOfItems > 0 {
            selectItem(at: 0)
        }
        isEnabled = enabled
        needsDisplay = true
    }

    @objc private func itemPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onPick?(id)
    }
}

/// The ground of the list and of "Log in to GitHub": `tint`, rounded as a
/// box of the dialogs.
@MainActor
private final class AddBox: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        let radius = Theme.Dialog.boxRadius
        Theme.Color.hoverWash.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

/// A folder or a repository: a row of the web's list (`h-8 rounded-[10px]
/// px-3`), the name in `text` (in `soft` when it is a project already), its
/// description after it in `mute`, and its chips at the right ("Private",
/// "added"). A click selects it; a double click on a folder opens it.
@MainActor
private final class AddListRow: HoverControl {
    struct Content: Equatable {
        var identifier: String
        var name: String
        var detail: String
        var chips: [String]
        var selected: Bool
        var quiet: Bool
        /// A double click opens it (a folder).
        var opens: Bool
    }

    let content: Content
    var onDoubleClick: (() -> Void)?
    private let nameField: NSTextField
    private let detailField: NSTextField
    private let chipViews: [AddChip]

    init(content: Content) {
        self.content = content
        nameField = DialogText.label(content.name, size: Theme.List.nameSize, weight: content.selected ? .medium : .regular, color: content.quiet ? Theme.Color.soft : Theme.Color.text)
        detailField = DialogText.label(content.detail, size: Theme.List.detailSize, color: Theme.Color.mute)
        chipViews = content.chips.map(AddChip.init)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(content.identifier)
        setAccessibilityLabel(([content.name] + content.chips + [content.detail]).filter { !$0.isEmpty }.joined(separator: ", "))
        setAccessibilityValue(content.selected)
        addSubview(nameField)
        if !content.detail.isEmpty { addSubview(detailField) }
        for chip in chipViews { addSubview(chip) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddListRow is made in code")
    }

    /// A label never takes the click: the row does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = Theme.List.rowRadius
        if content.selected {
            Theme.Color.hover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        } else if isHovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
    }

    override func layout() {
        super.layout()
        let pad = Theme.List.rowPaddingX
        var right = bounds.width - pad
        for chip in chipViews.reversed() {
            let width = chip.width
            chip.frame = NSRect(x: right - width, y: ((bounds.height - Theme.List.chipHeight) / 2).rounded(), width: width, height: Theme.List.chipHeight)
            right = chip.frame.minX - Theme.List.buttonGap
        }
        if !chipViews.isEmpty { right -= Theme.List.rowInnerGap - Theme.List.buttonGap }
        let name = fittedSize(nameField)
        let nameWidth = min(name.width, max(0, right - pad))
        nameField.frame = NSRect(x: pad, y: ((bounds.height - name.height) / 2).rounded(), width: nameWidth, height: name.height)
        let detail = fittedSize(detailField)
        let detailX = nameField.frame.maxX + Theme.List.rowInnerGap
        detailField.frame = NSRect(
            x: detailX, y: nameField.frame.maxY - detail.height - ((name.height - detail.height) / 2).rounded(), width: max(0, min(detail.width, right - detailX)),
            height: detail.height)
        detailField.isHidden = detailField.frame.width < Theme.List.fade
    }
}

/// A chip of a row: the list's machine chip (`rounded-[5px] px-1.5
/// text-[11px] leading-[18px]` on `tint`, in `soft`).
@MainActor
private final class AddChip: FlippedView {
    private let field: NSTextField

    init(_ text: String) {
        field = DialogText.label(text, size: Theme.List.chipSize, color: Theme.Color.soft)
        super.init(frame: .zero)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddChip is made in code")
    }

    var width: CGFloat { fittedSize(field).width + 2 * Theme.List.chipPaddingX }

    override func draw(_ dirtyRect: NSRect) {
        Theme.Color.hoverWash.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Theme.List.chipRadius, yRadius: Theme.List.chipRadius).fill()
    }

    override func layout() {
        super.layout()
        let size = fittedSize(field)
        field.frame = NSRect(x: Theme.List.chipPaddingX, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}
