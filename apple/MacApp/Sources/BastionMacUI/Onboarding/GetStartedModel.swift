import Foundation
import BastionKit

// Card A940. The onboarding's setup as the tab "Get started" of the dock:
// variant 2 of card A930 (testing-ui/app/onboarding/v2-checklist.tsx, its
// words in content.ts). A checklist at the left (Welcome, Where agents run,
// Agent tools, First project, then "Next: a one-minute tour") and the real
// thing of the step in front at the right. Each step ticks from the app's
// real state; "Skip for now" moves on and leaves it unticked.
//
// The lead's decisions over the web's drawing: another Mac is added with
// part 8's "Add a machine…" (no pairing code, no list of the tailnet); the
// first project is "Open a folder…" or "Clone…" with the app's own sheet
// (no scan of ~/Code); the tour is not built here: its line shows off.
//
// This file is pure: what the app knows (`GetStartedFacts`), what the
// person did (`GetStartedProgress`), and what the tab shows from both.

/// The four steps, in order.
public enum GetStartedStep: Int, CaseIterable, Equatable, Sendable {
    case welcome, machine, tools, project

    /// The web's `steps` labels.
    public var label: String {
        switch self {
        case .welcome: "Welcome"
        case .machine: "Where agents run"
        case .tools: "Agent tools"
        case .project: "First project"
        }
    }
}

/// One tool of the step "Agent tools", as the Mac that runs the agents has it.
public enum GetStartedToolState: Equatable, Sendable {
    /// No answer yet.
    case checking
    /// Found and usable. `detail`: the web's second line ("Logged in, …").
    case ready(detail: String)
    /// Found, not logged in.
    case signedOut
    /// Not on that Mac. `install`: the command to copy; the app never runs it.
    case missing(install: String)
    /// A login runs in a terminal of that Mac now.
    case inTerminal
    /// The check itself failed, with its reason.
    case failed(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// The three tools of the web, in its order.
public enum GetStartedToolID: String, CaseIterable, Equatable, Sendable {
    case claude, codex, gh

    /// The web's `tools`: the name, the program, the login command.
    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gh: "GitHub"
        }
    }

    public var command: String { rawValue }

    /// What the login terminal runs (the web's `tool.login`).
    public var login: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex login"
        case .gh: "gh auth login"
        }
    }

    /// An agent has a face; GitHub is a tool, so it gets an icon.
    public var isAgent: Bool { self != .gh }

    /// The install command: the app's own for an agent (`AgentInstall`), and
    /// the probe's for `gh` (CONTRACTS-8.md 4.4).
    public var install: String {
        switch self {
        case .claude, .codex: AgentInstall.commands[rawValue] ?? ""
        case .gh: "brew install gh"
        }
    }
}

/// What the app knows now, read from its hosts.
public struct GetStartedFacts: Equatable, Sendable {
    /// A Mac (or a machine of part 8) that can run the agents.
    public struct Machine: Equatable, Sendable {
        public var id: String
        public var name: String
        public var isLocal: Bool
        /// Its engine answers and sent its first state.
        public var isReady: Bool

        public init(id: String, name: String, isLocal: Bool, isReady: Bool) {
            self.id = id
            self.name = name
            self.isLocal = isLocal
            self.isReady = isReady
        }
    }

    /// One project of the chosen Mac, for the step's last picture.
    public struct Project: Equatable, Sendable {
        public var name: String
        public var folder: String
        public var origin: String

        public init(name: String, folder: String, origin: String) {
            self.name = name
            self.folder = folder
            self.origin = origin
        }
    }

    /// In the order of the host file: This Mac first.
    public var machines: [Machine] = []
    /// The state of each tool on the chosen Mac.
    public var tools: [GetStartedToolID: GetStartedToolState] = [:]
    /// The version that each tool printed, when it did.
    public var toolVersions: [GetStartedToolID: String] = [:]
    // A Claude installation can be verified without knowing whether it is logged in.
    var claudeLogin: Login?
    var signedOutLogins: [GetStartedToolID: Login] = [:]

    struct Login: Equatable, Sendable {
        let machine: Machine
        let organizationID: String?
        let created: UInt64?
        let account: Data
        let accountID: String?
        let gitLogins: [BNGitLogin]
        let generation: Int?
        let connection: ObjectIdentifier?
        let epoch: UInt32?
    }
    /// The projects of the chosen Mac, oldest first.
    public var projects: [Project] = []
    // The Git observation can change without changing the project the owner picked.
    var projectBranch: String?
    var projectChanges: String?
    /// Every host sent its first state: the app can tell if it has a workspace.
    public var loaded = false
    /// The workspaces of every host.
    public var workspaceCount = 0

    public init() {}

    public func machine(_ id: String?) -> Machine? {
        machines.first { $0.id == id }
    }

    public var localMachine: Machine? { machines.first { $0.isLocal } }
}

/// What the person did in the tab.
public struct GetStartedProgress: Equatable, Sendable {
    /// The step that is open, `nil` once the last one was passed.
    public var current: GetStartedStep? = .welcome
    /// "Set up Bastion" was pressed.
    public var started = false
    /// The steps passed with "Skip for now".
    public var skipped: Set<GetStartedStep> = []
    /// The Mac picked in "Where agents run". `nil`: This Mac.
    public var chosenMachine: String?

    public init() {}
}

/// The words of the tab: the web's `content.ts`, with the lead's changes.
public enum GetStartedText {
    public static let tabTitle = "Get started"
    public static let title = "Set up Bastion"
    public static let length = "Four short steps, then a one-minute tour."
    public static let footNote = "This tab stays until you close it. It comes back from the Help menu."
    public static let start = "Set up Bastion"
    public static let next = "Continue"
    public static let skip = "Skip for now"
    public static let back = "Back"

    public static let welcomeBody =
        "Bastion runs many AI coding agents in parallel, on your own Macs, with a real editor, real terminals and your data one tab away."
    public static let windowTitle = "Your window after the tour"
    public static let windowAside = "Every panel is a tab you can move"

    public static let machineTitle = "Where should your agents run?"
    public static let machineBody = "Agents, builds and tests run on a Mac you own. Pick the one that stays awake: close this laptop and nothing stops."
    public static let machineAside = "You can add more Macs later, in Settings."
    public static let thisMacDetail = "Agents run on this Mac. They pause when it sleeps."
    public static let otherTitle = "My home Mac"
    public static let otherTag = "Recommended"
    public static let otherDetail = "Or any machine of yours that stays awake, over Tailscale. Agents keep working when this laptop is closed."
    public static let addMachine = "Add a machine…"
    public static let addedDetail = "Added over SSH. Agents keep working when this laptop is closed."

    public static func toolsTitle(_ mac: String) -> String { "Agent tools on \(mac)" }
    public static let toolsReadyTitle = "Every tool is ready"
    public static let toolsBody = "Bastion drives the command-line agents you already use, on your own subscriptions. GitHub and one agent are enough to start."
    public static func never(_ mac: String) -> String { "A login is never copied between Macs. Each one opens in a terminal on \(mac)." }
    public static let checked = "Checked just now"
    public static let checking = "Checking…"
    public static let logIn = "Log in"
    public static let checkAgain = "Check again"

    public static let projectTitle = "Your first project"
    public static let projectBody =
        "Open a git repository, or clone one. Each workspace gets its own worktree and branch, so the folder you pick stays as it is."
    public static let openFolder = "Open a folder…"
    public static func openFolderDetail(_ mac: String) -> String { "A git repository that is on \(mac) already." }
    public static let clone = "Clone…"
    public static func cloneDetail(_ mac: String) -> String { "A repository of your GitHub account, cloned on \(mac)." }
    public static let chosenTitle = "Ready for your first agent"
    public static func chosenBody(_ project: String, _ mac: String) -> String {
        "\(project) is ready on \(mac). Your first agent starts in a workspace of its own, on a new branch."
    }

    public static let tourNext = "Next: a one-minute tour"
    public static let tourDetail = "The window starts with one tab, the chat, and adds a panel at each step."
    public static let tourStart = "Start the tour"
    public static let tourSkip = "Skip the tour"
    /// Card A940: the tour is not built yet.
    public static let tourLater = "Comes with the tour"
    public static let skipped = "Skipped"

    /// The second line of a tool row, by its state.
    public static func status(_ tool: GetStartedToolID, _ state: GetStartedToolState, mac: String) -> String {
        switch state {
        case .checking: "Checking on \(mac)…"
        case .ready(let detail): detail
        case .signedOut: tool == .gh ? "Not logged in" : "Found, not logged in"
        case .missing: "Not on \(mac)"
        case .inTerminal: "In the terminal"
        case .failed(let reason): "Not checked: \(reason)"
        }
    }

    /// The line under a tool that needs something.
    public static func detail(_ tool: GetStartedToolID, _ state: GetStartedToolState, mac: String) -> String? {
        switch state {
        case .signedOut:
            tool == .codex
                ? "Log in starts \(tool.login) in a terminal on \(mac)."
                : "Log in opens a terminal on \(mac). Type \(tool.login) there."
        case .missing: tool.isAgent ? "Install it to use \(tool.name) in chats." : "Needed for branches, pull requests and checks."
        case .inTerminal:
            tool == .codex
                ? "Follow the prompts for \(tool.login) in the terminal on \(mac). Close the terminal when you finish."
                : "Type \(tool.login) in the terminal on \(mac). Finish there, then close the terminal."
        case .checking, .ready, .failed: nil
        }
    }
}

/// The tab, from the facts and the progress: each step's tick, the step in
/// front, the Mac of the steps after "Where agents run".
public struct GetStartedModel: Equatable, Sendable {
    public var facts = GetStartedFacts()
    public var progress = GetStartedProgress()

    public init(facts: GetStartedFacts = GetStartedFacts(), progress: GetStartedProgress = GetStartedProgress()) {
        self.facts = facts
        self.progress = progress
    }

    /// The Mac that runs the agents: the one picked, else This Mac.
    public var chosen: GetStartedFacts.Machine? {
        facts.machine(progress.chosenMachine) ?? facts.localMachine
    }

    public var chosenName: String { chosen?.name ?? "This Mac" }

    /// GitHub, and one agent, are ready: the web's "enough to start".
    public var toolsReady: Bool {
        facts.tools[.gh]?.isReady == true && (facts.tools[.claude]?.isReady == true || facts.tools[.codex]?.isReady == true)
    }

    /// The tick of a step, from the real state.
    public func isDone(_ step: GetStartedStep) -> Bool {
        switch step {
        case .welcome: progress.started
        case .machine: chosen?.isReady == true
        case .tools: toolsReady
        case .project: !facts.projects.isEmpty
        }
    }

    public var doneCount: Int { GetStartedStep.allCases.filter(isDone).count }

    /// The last step was passed: the tour's line is lit.
    public var isFinished: Bool { progress.current == nil }

    /// "Continue" of the step in front: on only when its thing is done.
    public var canContinue: Bool {
        guard let step = progress.current else { return false }
        return step == .welcome || isDone(step)
    }

    /// What a closed row of a step shows at its right.
    public func summary(_ step: GetStartedStep) -> String? {
        if !isDone(step) { return progress.skipped.contains(step) ? GetStartedText.skipped : nil }
        switch step {
        case .welcome: return nil
        case .machine: return chosenName
        case .tools:
            let ready = GetStartedToolID.allCases.filter { facts.tools[$0]?.isReady == true }.count
            return "\(ready) of \(GetStartedToolID.allCases.count) ready"
        case .project: return facts.projects.last?.name
        }
    }

    // MARK: What the person does

    /// "Set up Bastion", and "Continue" of a step whose thing is done.
    public mutating func next() {
        guard let step = progress.current else { return }
        if step == .welcome { progress.started = true }
        guard step == .welcome || isDone(step) else { return }
        progress.skipped.remove(step)
        progress.current = GetStartedStep(rawValue: step.rawValue + 1)
    }

    /// "Skip for now": the next step, this one unticked.
    public mutating func skip() {
        guard let step = progress.current else { return }
        if !isDone(step) { progress.skipped.insert(step) }
        progress.current = GetStartedStep(rawValue: step.rawValue + 1)
    }

    /// "Back".
    public mutating func back() {
        guard let step = progress.current, step != .welcome else {
            if progress.current == nil { progress.current = .project }
            return
        }
        progress.current = GetStartedStep(rawValue: step.rawValue - 1)
    }

    /// A closed row of a step that is done or skipped: that step opens again.
    public mutating func open(_ step: GetStartedStep) {
        guard step == progress.current || isDone(step) || progress.skipped.contains(step) || step.rawValue < (progress.current?.rawValue ?? 4) else { return }
        progress.current = step
    }

    /// A Mac picked in "Where agents run". An unknown one changes nothing.
    public mutating func choose(_ machineID: String) {
        guard let machine = facts.machine(machineID) else { return }
        progress.chosenMachine = machine.isLocal ? nil : machine.id
    }

    /// The facts of now. A project that came while "First project" was in
    /// front ends the setup: the tour's line comes.
    public mutating func update(_ facts: GetStartedFacts) {
        let hadProject = !self.facts.projects.isEmpty
        self.facts = facts
        if progress.current == .project, !hadProject, !facts.projects.isEmpty {
            progress.skipped.remove(.project)
            progress.current = nil
        }
    }
}
