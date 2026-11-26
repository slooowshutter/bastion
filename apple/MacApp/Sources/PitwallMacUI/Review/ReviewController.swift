import AppKit
import PitwallKit

// Card A35 (lead). The review of the selected workspace joined to its host:
// the Files, Changes and Checks drawers and the editor, and the state of
// the workspace in the header (the counts of the diff, the pull
// request, "Push", "Behind", the port links). `AppModel` owns one
// controller and gives it the hosts. The fixture mode gives it sample data.
// CONTRACTS-6.md sections 3 to 6 and 11.
//
// The views are those of the cards A25a to A33b: each takes a model and
// sends actions. This file holds what they show and sends their commands.

/// What the fixture mode shows in place of the answers of a host.
public struct ReviewSample: Sendable {
    public var listing = FileListing()
    public var expanded: Set<String> = []
    public var files: [String: String] = [:]
    public var diff = PWWorkspaceDiff()
    public var fileDiffs: [String: String] = [:]
    public var git = PWGitState()
    public var ports: [PWListeningPort] = []
    /// The file whose diff shows first. `nil`: the first of the diff.
    public var selectedChange: String?
    /// The file that the Files drawer marks as open. `nil`: none.
    public var openFile: String?
    /// Card A923. The text of each sample file that has one, by path: what
    /// the Search tab searches in place of a host.
    public var searchFiles: [String: String] = [:]

    public init() {}
}

/// The identifiers of the views that this controller adds.
public enum ReviewID {
    /// The text and the button of a drawer that has nothing to show.
    public static let hintText = "review.hint.text"
    public static let hintButton = "review.hint.button"
    /// The parts of the header, by their name: "counts", "pr", "behind", "ports".
    public static func part(_ name: String) -> String { "review.header.\(name)" }
    /// Card A920. The header itself, the body that a drawer shows, and the
    /// editor of a file (design 15 named them in its `ShellID`).
    public static let header = "review.header"
    public static let drawerBody = "review.drawer.body"
    public static let editor = "review.editor"
}

@MainActor
public final class ReviewController {
    /// Its window: the dock (card A908).
    private let shell: any ReviewHost

    // MARK: What the owner gives

    var selection: @MainActor () -> WorkSelection? = { nil }
    var hosts: @MainActor () -> [WorkHost] = { [] }
    public var connection: @MainActor (String) -> Connection? = { _ in nil }
    var isReady: @MainActor (String) -> Bool = { _ in true }
    /// Called after a change that the shell shows: the owner draws again.
    var changed: @MainActor () -> Void = {}
    /// An error of a command, for the log and for the line above the composer.
    var notice: @MainActor (String) -> Void = { _ in }
    /// The ports that listen in the workspaces of a host.
    var ports: @MainActor (String) -> PortsState = { _ in PortsState() }
    /// Where a forward of a port of a workspace goes. `nil`: the host is
    /// this Mac, and the port is on its own `localhost` already.
    var forwardTarget: @MainActor (_ hostID: String, _ workspaceID: String, _ port: UInt16) -> ForwardTarget? = { _, _, _ in nil }
    /// The titles of the chats of the selected workspace, the newest first.
    var chatTitles: @MainActor () -> [String] = { [] }
    /// Sends a prompt of the app to the chat on the screen ("Rebase").
    /// It answers when the prompt was sent or refused.
    var sendPrompt: @MainActor (_ text: String, _ selection: WorkSelection) async -> Void = { _, _ in }
    /// Why no forward can go to a host (it has no token on this Mac), for
    /// the owner. `nil`: nothing stands in the way.
    var forwardProblem: @MainActor (_ hostID: String) -> String? = { _ in nil }
    /// "Try again" of a workspace whose setup failed, as its bar does.
    var retryWorkspace: @MainActor (_ workspaceID: String) -> Void = { _ in }
    /// Opens the settings of an organization (its GitHub login).
    var openOrganizationSettings: @MainActor (_ organizationID: String) -> Void = { _ in }
    /// Opens the list of the workspaces (the button of an empty drawer).
    var showWorkspaces: @MainActor () -> Void = {}
    /// Opens a drawer (a turn that edited files does not; the owner does).
    var otherSheetIsOpen: @MainActor () -> Bool = { false }
    /// Card A945c. The name of the record whose `Welcome.host_id` is
    /// `hostID`, as `ChatController.nameOfHostID`: the other host of a
    /// move, for the reason of a workspace that moves or moved. `nil`: no
    /// record has it ("another host").
    var nameOfHostID: @MainActor (_ hostID: String) -> String? = { _ in nil }

    /// Opens an address in the browser. Only `http` and `https` come here.
    public var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Asks before unsaved text of the editor is dropped. True: drop it.
    public var confirmDiscard: @MainActor (_ path: String) -> Bool = { path in
        let alert = NSAlert()
        alert.messageText = "Close \((path as NSString).lastPathComponent) without saving?"
        alert.informativeText = "Your changes to this file are not saved."
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Close without saving")
        return alert.runModal() == .alertSecondButtonReturn
    }
    /// The fixture mode: what shows with no host.
    public var sample: ReviewSample?
    /// The forwards of this app (CONTRACTS-6.md 11.2).
    public let forwarder = PortForwarder()
    /// Between two looks at the open file, and at the lists. A test makes them short.
    public var filePollInterval: TimeInterval = Limits.filePollInterval
    public var listPollInterval: TimeInterval = Limits.listPollInterval

    // MARK: State

    public struct Key: Hashable, Sendable {
        public var hostID: String
        public var workspaceID: String
    }

    @MainActor
    final class EditorSession {
        var path: String
        var model = EditorModel()
        /// Card A945c. The reason the editor is held (its workspace moves or moved) as it was last drawn: `nil`
        /// when it is not.
        var heldBy: String?
        /// The text of the view is not the text that was read or saved.
        var isDirty: Bool { view.isDirty }
        let view: EditorView
        /// Grows at each read of the file, and at the start and the answer
        /// of each save. The answer of a read that came after another step
        /// is old and changes nothing (review finding 15).
        var step = 0
        /// The save on its way, until its answer is used.
        var saving: Task<Void, Never>?
        /// A look at the revision is on its way: the next one waits for it
        /// (review finding 13).
        var isPolling = false

        init(path: String) {
            self.path = path
            view = EditorView(model: EditorModel())
        }
    }

    struct Forward: Equatable {
        var localPort: UInt16?
        var isOpening = false
        var error = ""
    }

    /// The workspace that the review shows: the selected one.
    public private(set) var key: Key?
    /// Grows when the workspace changes: an answer for the one before changes nothing.
    private var generation = 0
    /// The drawers that showed at the last render (card A908: several in the dock).
    private var shownDrawers: [DrawerKind] = []
    private var pollTask: Task<Void, Never>?

    /// The state of the `git:` stream of the workspace on the screen.
    public private(set) var git: PWGitState?
    private var gitEnded = ""

    public private(set) var listing: FileListing?
    private var filesError = ""
    private var expanded: Set<String> = []
    private var filter = ""
    private var filesLoading = false

    /// The editor of each workspace: what the owner typed stays while he
    /// looks at another workspace.
    private var editors: [Key: EditorSession] = [:]

    public private(set) var diff: PWWorkspaceDiff?
    private var diffError = ""
    private var diffLoading = false
    private var selectedChange: String?
    private var fileDiff: (path: String, text: String, cut: Bool)?
    private var fileDiffError = ""

    private var isPushing = false
    private var pushError = ""
    public private(set) var pullRequestSheet: PullRequestSheetModel?
    public private(set) var forcePush: ForcePushModel?
    /// The key of the workspace that a sheet belongs to.
    private var sheetKey: Key?
    private var forwards: [Key: [UInt16: Forward]] = [:]
    /// The workspaces whose "Rebase" prompt is on its way: one at a time.
    private var rebasing: Set<Key> = []

    private var filesView: FilesDrawerView?
    private var changesView: ChangesDrawerView?
    private var checksView: ChecksDrawerView?
    /// The hint of each drawer: in the dock, several show at once.
    private var hintViews: [DrawerKind: DrawerHintView] = [:]
    private let header = HeaderPartsView()
    private var overlay: SheetOverlay?

    public init(shell: any ReviewHost) {
        self.shell = shell
        header.counts.identifier = NSUserInterfaceItemIdentifier(ReviewID.part("counts"))
        header.pullRequest.identifier = NSUserInterfaceItemIdentifier(ReviewID.part("pr"))
        header.behind.identifier = NSUserInterfaceItemIdentifier(ReviewID.part("behind"))
        header.ports.identifier = NSUserInterfaceItemIdentifier(ReviewID.part("ports"))
        header.pullRequest.onAction = { [weak self] action in self?.send(action) }
        header.behind.onAction = { [weak self] action in self?.send(action) }
        header.ports.onAction = { [weak self] action in self?.send(action) }
    }

    // MARK: - Which workspace shows

    /// The selected workspace, when it is one that review can show: ready.
    private var ready: WorkSelection? {
        guard let selection = selection(), selection.workspace.state == .ready else { return nil }
        return selection
    }

    private func isGit(_ selection: WorkSelection) -> Bool {
        selection.project?.kind == .git
    }

    /// Card A945c. Why the review sends nothing for the workspace of `key`:
    /// it moves or moved, and its host refuses what it is sent
    /// (CONTRACTS-8.md 7.12). The words of A945b's buttons
    /// (`WorkspaceHeader.movedReason`). `nil`: it is in neither state.
    func movedReason(_ key: Key) -> String? {
        let work = hosts().first { $0.chip.id == key.hostID }?.work
        guard let workspace = work?.workspaces.first(where: { $0.workspaceID == key.workspaceID }) else { return nil }
        return WorkspaceHeader.movedReason(workspace, nameOfHostID: nameOfHostID)
    }

    /// Card A945c. `movedReason` of the selected workspace, whatever its state.
    private var selectedMovedReason: String? {
        selection().flatMap { movedReason(Key(hostID: $0.hostID, workspaceID: $0.workspace.workspaceID)) }
    }

    /// Follows the selection: lets go of the `git:` stream of the workspace
    /// that showed, and watches the one that shows now. The owner calls it
    /// before it builds the model of the shell.
    public func follow() {
        let next = ready.map { Key(hostID: $0.hostID, workspaceID: $0.workspace.workspaceID) }
        if next != key {
            if let old = key, let connection = connection(old.hostID) {
                Task { await connection.unwatchGit(old.workspaceID) }
            }
            key = next
            generation += 1
            watched = false
            git = nil
            gitEnded = ""
            listing = nil
            filesError = ""
            filesLoading = false
            expanded = []
            filter = ""
            diff = nil
            diffError = ""
            diffLoading = false
            diffAsked = nil
            selectedChange = nil
            fileDiff = nil
            fileDiffError = ""
            isPushing = false
            pushError = ""
            shownDrawers = []
            filesView = nil
            changesView = nil
            if let sample, next != nil { seed(sample) }
        }
        // The connection of a host can come after its workspace is selected.
        // A stream that the host ended is not asked again here: only at a
        // new connection or on "Try again" (else each answer would ask again).
        if let key, !watched, gitEnded.isEmpty, let selection = ready, isGit(selection), let connection = connection(key.hostID) {
            watched = true
            Task { await connection.watchGit(key.workspaceID) }
            // The counts of the header are read when the workspace shows (4.3).
            loadDiff()
        }
    }

    private var watched = false

    /// Forgets what it shows of the workspace on the screen: the next
    /// `follow` reads it again. For a window that gets another source (the
    /// fixture window that a test joins to a host).
    public func forget() {
        if let old = key, let connection = connection(old.hostID) {
            Task { await connection.unwatchGit(old.workspaceID) }
        }
        key = nil
    }
    private var sampleOpenFile: String?

    private func seed(_ sample: ReviewSample) {
        git = sample.git
        listing = sample.listing
        expanded = sample.expanded
        diff = sample.diff
        selectedChange = sample.selectedChange ?? sample.diff.files.first?.path
        sampleOpenFile = sample.openFile
        if let path = selectedChange, let text = sample.fileDiffs[path] {
            fileDiff = (path, text, false)
        }
    }

    /// A state of the `git:` stream of a host.
    public func receive(_ event: GitStreamEvent, from hostID: String) {
        switch event {
        case .state(let workspaceID, let state):
            guard key == Key(hostID: hostID, workspaceID: workspaceID), git != state else { return }
            git = state
            changed()
        case .ended(let workspaceID, _, let message):
            guard key == Key(hostID: hostID, workspaceID: workspaceID) else { return }
            // The connection let go of the stream. It is asked again at the
            // next connection or on "Try again", never by itself.
            gitEnded = message.isEmpty ? "the host ended the stream" : message
            watched = false
            changed()
        }
    }

    /// The connection to a host is ready again: its streams start again,
    /// and what the window shows is read once, the open file too (no poll
    /// went out while the host was away).
    public func reconnected(_ hostID: String) {
        guard key?.hostID == hostID else { return }
        if gitEnded.isEmpty == false {
            gitEnded = ""
            watched = false
        }
        refresh()
        pollOpenFile()
    }

    /// "Try again" of a `git:` stream that the host ended.
    public func retryGit() {
        guard key != nil, !gitEnded.isEmpty else { return }
        gitEnded = ""
        watched = false
        changed()
    }

    /// The end of a turn that edited files in a workspace (3.5 and 4.3).
    public func turnEdited(hostID: String, workspaceID: String) {
        guard key == Key(hostID: hostID, workspaceID: workspaceID) else { return }
        refresh()
        pollOpenFile()
    }

    /// Reads again what the window shows: the list of the files when the
    /// Files drawer is open, and the diff (the counts of the
    /// header always, the diff of the selected file with the Changes drawer).
    public func refresh() {
        guard key != nil else { return }
        if shownDrawers.contains(.files) { loadFiles() }
        loadDiff()
    }

    // MARK: - The shell

    /// Puts the parts of the header, the bodies of the drawers, the editor
    /// and the sheets into the window, as the state says now.
    public func render() {
        closeStaleForwards()
        renderHeader()
        renderDrawer()
        renderEditor()
        renderSheet()
        keepPolling()
    }

    // MARK: - The header

    private func renderHeader() {
        guard let selection = ready, isGit(selection) || !portLinks().isEmpty else {
            shell.setHeaderRight(nil, width: 0)
            shell.changesCount = 0
            return
        }
        let counts = (added: diff?.added ?? 0, removed: diff?.removed ?? 0)
        header.showsCounts = diff != nil && (counts.added > 0 || counts.removed > 0)
        if header.counts.added != counts.added { header.counts.added = counts.added }
        if header.counts.removed != counts.removed { header.counts.removed = counts.removed }
        let bar = pullRequestBar(selection)
        if header.pullRequest.model != bar { header.pullRequest.model = bar }
        let behind = behindModel(selection)
        if header.behind.model != behind { header.behind.model = behind }
        let links = portLinks()
        if header.ports.links != links { header.ports.links = links }
        header.needsLayout = true
        shell.setHeaderRight(header, width: header.wantedWidth)
        shell.changesCount = diff?.files.count ?? 0
    }

    private func pullRequestBar(_ selection: WorkSelection) -> PullRequestBarModel {
        var bar = PullRequestBarModel()
        guard let git else { return bar }
        if git.hasPullRequest { bar.pullRequest = PullRequestInfo(git.pullRequest) }
        bar.canCreate = canCreatePullRequest(selection) && isReady(selection.hostID)
        // Only a GitHub origin is ever pushed (5.1): else the button could
        // only answer "this project has no GitHub origin".
        bar.unpushed = Self.isGitHub(selection.project?.originURL ?? "") ? git.unpushed : 0
        bar.isPushing = isPushing
        bar.error = pushError.isEmpty ? git.prError : pushError
        return bar
    }

    /// CONTRACTS-6.md 5.1: a GitHub origin, and an organization with a
    /// GitHub login.
    private func canCreatePullRequest(_ selection: WorkSelection) -> Bool {
        guard let project = selection.project, project.kind == .git, Self.isGitHub(project.originURL) else { return false }
        let work = hosts().first { $0.chip.id == selection.hostID }?.work
        let organization = work?.organizations.first { $0.organizationID == project.organizationID }
        return !(organization?.gitLoginID ?? "").isEmpty
    }

    /// The three forms of a GitHub origin (CONTRACTS-6.md 5.1).
    static func isGitHub(_ origin: String) -> Bool {
        ["https://github.com/", "git@github.com:", "ssh://git@github.com/"].contains { origin.hasPrefix($0) }
    }

    private func behindModel(_ selection: WorkSelection) -> BehindModel {
        guard let git, !git.noOrigin, git.behind > 0 else { return BehindModel() }
        let busy = key.map(rebasing.contains) ?? false
        return BehindModel(base: Self.base(selection), behind: git.behind, isEnabled: isReady(selection.hostID) && !busy)
    }

    /// The base as the owner reads it: "origin/main".
    static func base(_ selection: WorkSelection) -> String {
        let branch = selection.project?.settings.baseBranch ?? ""
        return "origin/\(branch.isEmpty ? "main" : branch)"
    }

    /// The ports that listen in a workspace now.
    private func listening(_ key: Key) -> [PWListeningPort] {
        if let sample, key == self.key { return sample.ports }
        return ports(key.hostID).byWorkspace[key.workspaceID] ?? []
    }

    /// A forward whose port stopped listening on the host is closed: its
    /// link is gone, so nothing else could stop it, and it would count in
    /// `FORWARDS_MAX` for good.
    private func closeStaleForwards() {
        for (key, open) in forwards {
            let listed = Set(listening(key).compactMap { UInt16(exactly: $0.port) })
            for (port, forward) in open where !listed.contains(port) && !forward.isOpening {
                forwards[key]?[port] = nil
                if forward.localPort != nil {
                    Task { await self.forwarder.close(workspaceID: key.workspaceID, port: port) }
                }
            }
            if forwards[key]?.isEmpty == true { forwards[key] = nil }
        }
    }

    private func portLinks() -> [PortLink] {
        guard let key else { return [] }
        let listening = listening(key)
        let open = forwards[key] ?? [:]
        return listening.compactMap { port in
            guard let number = UInt16(exactly: port.port) else { return nil }
            let forward = open[number] ?? Forward()
            return PortLink(port: number, command: port.command, localPort: forward.localPort, isOpening: forward.isOpening, error: forward.error)
        }
    }

    // MARK: - The drawers

    /// The body of each drawer that the window shows (card A908: design 15
    /// shows one at most, the dock each tab in front).
    private func renderDrawer() {
        let drawers = shell.shownDrawers
        let before = shownDrawers
        shownDrawers = drawers
        // A drawer that went lets go of its body first: in design 15 the
        // next drawer takes the same place.
        for drawer in before where !drawers.contains(drawer) {
            shell.setDrawerBody(nil, of: drawer)
        }
        for drawer in drawers {
            renderDrawer(drawer, opened: !before.contains(drawer))
        }
    }

    /// The body of one drawer that shows. `opened`: it did not show at the
    /// last render.
    private func renderDrawer(_ drawer: DrawerKind, opened: Bool) {
        if drawer == .tools {
            renderTools(opened: opened)
            return
        }
        guard drawer != .terminal else {
            shell.setDrawerBody(nil, of: drawer)
            return
        }
        func hint(_ text: String, button: String?, action: (@MainActor () -> Void)?) {
            self.hint(drawer, text, button: button, action: action)
        }
        guard let selection = selection() else {
            hint("No workspace is open.", button: "Show workspaces") { [weak self] in self?.showWorkspaces() }
            return
        }
        guard selection.workspace.state == .ready else {
            if selection.workspace.state == .failed {
                // A failed setup is never done by itself: the owner tries again.
                // The cause shows whole here: the list and the bar cut it.
                let id = selection.workspace.workspaceID
                let message = selection.workspace.error.message
                let cause = message.isEmpty
                    ? "Its \(drawer.title.lowercased()) show once it is ready."
                    : "\(WorkspaceList.stepText(selection.workspace.step)): \(message)"
                hintView(drawer).show(title: "The setup of this workspace failed.", detail: cause, button: "Try again") { [weak self] in
                    self?.retryWorkspace(id)
                }
            } else if let reason = WorkspaceHeader.movedReason(selection.workspace, nameOfHostID: nameOfHostID) {
                // Card A945c: its host reads nothing of it (CONTRACTS-8.md
                // 7.12); the drawer says why, in the words of its chats.
                let when = selection.workspace.state == .moving ? "during the move" : "here"
                // Given apart: a host's name can hold ". " or ": ", where `quietParts` would cut.
                hintView(drawer).show(title: "\(reason).", detail: "Its \(drawer.title.lowercased()) are not read \(when).", button: nil, action: nil)
            } else {
                hint("This workspace is being set up. Its \(drawer.title.lowercased()) show when that is done.", button: nil, action: nil)
            }
            return
        }
        switch drawer {
        case .files:
            if opened { loadFiles() }
            if listing == nil, !filesError.isEmpty {
                hint("The files were not read: \(filesError)", button: "Try again") { [weak self] in self?.loadFiles() }
                return
            }
            let model = filesModel()
            if let filesView {
                if filesView.model != model { filesView.model = model }
            } else {
                let view = FilesDrawerView(model: model)
                view.onAction = { [weak self] action in self?.send(action) }
                filesView = view
            }
            shell.setDrawerBody(filesView, of: .files)
            // The owner types a name at once (the file finder of the drawer).
            if opened, filesView?.window != nil, !hasSheet, !otherSheetIsOpen() { filesView?.focusFilter() }
        case .changes:
            guard isGit(selection) else {
                hint("This project is a plain folder, with no git: there is nothing to compare.", button: "Show its files") { [weak self] in
                    self?.openDrawer(.files)
                }
                return
            }
            if opened { loadDiff() }
            if diff == nil, !diffError.isEmpty {
                // Card A1701: the engine's message as it comes, with its cause
                // (CONTRACTS-17.md 2.2), never cut or capitalized ("macOS").
                hintView(drawer).show(title: "The changes were not read.", detail: diffError, button: "Try again") { [weak self] in
                    // The drawer says at once that it reads again.
                    self?.diffError = ""
                    self?.loadDiff()
                    self?.changed()
                }
                return
            }
            if diff == nil {
                // Card A1701: what the drawer waits for, never a bare "Loading…".
                let machine = hosts().first { $0.chip.id == selection.hostID }?.chip.name ?? "its machine"
                let text = Self.readingText(machine: machine, waited: diffAsked.map { now().timeIntervalSince($0) })
                hintView(drawer).show(title: text.title, detail: text.detail, button: nil, action: nil)
                countWhileReading()
                return
            }
            let model = changesModel()
            if let changesView {
                if changesView.model != model { changesView.model = model }
            } else {
                let view = ChangesDrawerView(model: model)
                view.onAction = { [weak self] action in self?.send(action) }
                changesView = view
            }
            shell.setDrawerBody(changesView, of: .changes)
        case .checks:
            guard isGit(selection) else {
                hint("This project is a plain folder, with no git: it has no pull request.", button: "Show its files") { [weak self] in
                    self?.openDrawer(.files)
                }
                return
            }
            // The stream ended before it said anything: the owner asks again.
            if git == nil, !gitEnded.isEmpty {
                hint("The state of the branch was not read: \(gitEnded)", button: "Try again") { [weak self] in self?.retryGit() }
                return
            }
            // A branch with no pull request: the drawer says the next step.
            if let git, !git.hasPullRequest {
                if canCreatePullRequest(selection) {
                    let pushes = git.unpushed > 0 || git.ahead > 0
                    hint(
                        pushes ? "This branch has no pull request." : "This branch has no pull request, and no commit to propose yet.",
                        button: pushes ? "Open PR" : "Show changes"
                    ) { [weak self] in
                        if pushes { self?.send(PullRequestBarAction.createPullRequest) } else { self?.openDrawer(.changes) }
                    }
                } else if Self.isGitHub(selection.project?.originURL ?? ""), let organizationID = selection.project?.organizationID {
                    hint(
                        "This branch has no pull request. To make one, the organization of this project needs a GitHub login.",
                        button: "Organization settings"
                    ) { [weak self] in self?.openOrganizationSettings(organizationID) }
                } else {
                    hint(
                        "This branch has no pull request. Pull requests are made on GitHub, and the origin of this project is not there.",
                        button: "Show changes"
                    ) { [weak self] in self?.openDrawer(.changes) }
                }
                return
            }
            let model = checksModel()
            if let checksView {
                if checksView.model != model { checksView.model = model }
            } else {
                let view = ChecksDrawerView(model: model)
                view.onAction = { [weak self] action in self?.send(action) }
                checksView = view
            }
            shell.setDrawerBody(checksView, of: .checks)
        case .terminal, .tools:
            break
        }
    }

    /// Asks the owner to open a drawer. The owner of this controller sets it.
    var openDrawer: @MainActor (DrawerKind) -> Void = { _ in }

    // MARK: - The Tools drawer (card A408)

    /// What the Tools drawer shows: the tools of the chat on the screen
    /// (CONTRACTS-4.md 11.1). `nil`: no chat is open, or its list is not
    /// read yet; the drawer says "Open a chat to see its tools.".
    var tools: @MainActor () -> ToolsDrawerModel? = { nil }
    /// A switch or a menu of the Tools drawer. The owner sends `set_tool_state`.
    var toolsAction: @MainActor (ToolsDrawerAction) -> Void = { _ in }
    /// The Tools drawer opened: the owner reads the list again (11.3).
    var toolsOpened: @MainActor () -> Void = {}
    private var toolsView: ToolsDrawerView?
    /// Card A945c. The reason that the controls of `toolsView` show, when
    /// they are off.
    private var toolsOff: String?

    private func renderTools(opened: Bool) {
        if opened { toolsOpened() }
        guard let model = tools() else {
            shell.setDrawerBody(nil, of: .tools)
            return
        }
        // Card A945c: in a workspace that moves or moved, each switch and
        // menu (`set_tool_state` for the workspace) is off with the reason.
        // A new reason makes the view again, its controls as it makes them.
        let off = selectedMovedReason
        if off != toolsOff {
            toolsView = nil
            toolsOff = off
        }
        if let toolsView {
            if toolsView.model != model { toolsView.model = model }
        } else {
            let view = ToolsDrawerView(model: model)
            view.identifier = NSUserInterfaceItemIdentifier(ReviewID.drawerBody)
            view.onAction = { [weak self] action in
                guard let self, self.selectedMovedReason == nil else { return }
                self.toolsAction(action)
            }
            toolsView = view
        }
        if let off, let toolsView { Self.turnOffControls(in: toolsView, reason: off) }
        shell.setDrawerBody(toolsView, of: .tools)
    }

    /// Card A945c. Every switch and menu under `view` off, with `reason` as
    /// its tooltip. The scroller and the labels stay as they are.
    private static func turnOffControls(in view: NSView, reason: String) {
        for child in view.subviews {
            if child is NSSwitch || child is NSPopUpButton, let control = child as? NSControl {
                control.isEnabled = false
                control.toolTip = reason
            } else {
                turnOffControls(in: child, reason: reason)
            }
        }
    }

    /// The drawer `drawer` has nothing to show: it says why, in a hint of its own.
    private func hint(_ drawer: DrawerKind, _ text: String, button: String?, action: (@MainActor () -> Void)?) {
        hintView(drawer).show(text: text, button: button, action: action)
    }

    /// The hint of `drawer`, made the first time, in the drawer.
    private func hintView(_ drawer: DrawerKind) -> DrawerHintView {
        let view = hintViews[drawer] ?? DrawerHintView()
        hintViews[drawer] = view
        shell.setDrawerBody(view, of: drawer)
        return view
    }

    private func filesModel() -> FilesDrawerModel {
        guard let listing else {
            var model = FilesDrawerModel()
            model.emptyText = "Loading…"
            return model
        }
        var model = FilesDrawerModel.make(
            items: listing.items, expanded: expanded, filter: filter, selectedPath: shownEditor?.path ?? sampleOpenFile, cut: listing.cut,
            skippedNames: listing.skippedNames)
        if !filesError.isEmpty {
            // The list is the last one that was read.
            model.note = ["The list could not be read again: \(filesError)", model.note].filter { !$0.isEmpty }.joined(separator: " ")
        }
        return model
    }

    private func changesModel() -> ChangesDrawerModel {
        var model = ChangesDrawerModel()
        guard let diff else {
            model.emptyText = "Loading…"
            return model
        }
        model.files = diff.files.map(ChangedFile.init)
        model.emptyText = diff.files.isEmpty ? "No changes against \(diff.base)." : ""
        var notes: [String] = []
        if diff.cut { notes.append("The list is cut: more than \(diff.files.count) files changed.") }
        if !diff.skipped.isEmpty {
            notes.append(
                diff.skipped.count == 1 ? "1 file is too large for the diff." : "\(diff.skipped.count) files are too large for the diff.")
        }
        if !diffError.isEmpty { notes.append("The changes could not be read again: \(diffError)") }
        model.note = notes.joined(separator: " ")
        guard let path = selectedChange, let file = model.files.first(where: { $0.path == path }) else { return model }
        model.selectedPath = path
        if let fileDiff, fileDiff.path == path {
            model.hunks = UnifiedDiff.parse(fileDiff.text)
            if fileDiff.cut {
                model.diffNote = "The diff is cut: the file changed too much."
            } else if model.hunks.isEmpty {
                model.diffNote = file.binary ? "A binary file." : "No line of this file changed (its mode or its name did)."
            }
        } else {
            model.diffNote = fileDiffError.isEmpty ? "Loading…" : "The diff was not read: \(fileDiffError)"
        }
        return model
    }

    private func checksModel() -> ChecksDrawerModel {
        guard let git else {
            var model = ChecksDrawerModel()
            model.emptyText = gitEnded.isEmpty ? "Loading…" : "The state of the branch was not read: \(gitEnded)"
            return model
        }
        return ChecksDrawerModel.make(pullRequest: git.hasPullRequest ? PullRequestInfo(git.pullRequest) : nil, error: git.prError)
    }

    // MARK: - Files

    /// Reads the list of the files again (CONTRACTS-6.md 3.2 and 3.5).
    public func loadFiles() {
        guard let key, sample == nil, !filesLoading else { return }
        guard let connection = connection(key.hostID) else {
            filesError = "no connection to this host"
            return
        }
        filesLoading = true
        let mine = generation
        Task {
            let result = await Self.attempt { try await connection.listFiles(workspaceID: key.workspaceID) }
            guard mine == self.generation else { return }
            self.filesLoading = false
            switch result {
            case .success(let listing):
                let changes = listing != self.listing || !self.filesError.isEmpty
                self.listing = listing
                self.filesError = ""
                if changes { self.changed() }
            case .failure(let failure):
                self.filesError = failure.message
                self.changed()
            }
        }
    }

    /// Card A42. "Show the folder" of a blocked chat (CONTRACTS-5.md 18.6):
    /// the Files drawer, with that folder and every folder above it open.
    /// `path` is relative to the workspace, with or without "/" at its end.
    public func showFolder(_ path: String) {
        var folder = ""
        for part in path.split(separator: "/") {
            folder = folder.isEmpty ? String(part) : folder + "/" + part
            expanded.insert(folder)
        }
        filter = ""
        openDrawer(.files)
    }

    func send(_ action: FilesDrawerAction) {
        switch action {
        case .toggleFolder(let path):
            if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
            renderDrawer()
        case .filterChanged(let text):
            filter = text
            renderDrawer()
        case .open(let path):
            openFile(path, line: nil)
        }
    }

    // MARK: - Opening a file

    /// Card A920, in place of design 15's peek. Opens a file in the editor,
    /// at a line when one is given: a file of Files, a line of a diff, a
    /// changed file, a link of the chat. The editor comes forward, also
    /// when its file was open already. With unsaved text of another file
    /// the owner is asked first; when he keeps it, that file comes forward
    /// and the line goes nowhere.
    public func openFile(_ path: String, line: Int?) {
        // Card A945c: a workspace that is not ready opens no file; the editor of one that moves stays as it is.
        guard key != nil else { return }
        let content = sample?.files[path].map { text in
            var content = PWFileContent()
            content.path = path
            content.data = Data(text.utf8)
            content.bytes = UInt64(content.data.count)
            content.revision = "sample"
            content.text = true
            return content
        }
        openEditor(path, content: content)
        guard let session = shownEditor else { return }
        shell.showCover()
        if let line, session.path == path { session.view.show(line: line) }
    }

    // MARK: - The editor

    private var shownEditor: EditorSession? { editorKey.flatMap { editors[$0] } }

    /// Card A945c. The workspace whose editor shows: the one on the screen (`key`), and the selected one while
    /// it moves or moved, so text that was not saved stays in sight to be copied.
    private var editorKey: Key? {
        if let key { return key }
        guard let selection = selection(), WorkspaceMoveRows.isReadOnly(selection.workspace) else { return nil }
        return Key(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
    }

    /// Card A922. The file in front, for the command bar's `:` and `@`: the
    /// path and the text of the editor of the workspace on the screen, with
    /// what is not saved yet. Nil when no file is open.
    public var fileInFront: (path: String, text: String)? {
        shownEditor.map { ($0.path, $0.view.text) }
    }

    /// Card A922. The keyboard goes to the text of the open file, after the
    /// command bar opened it. False when no file is open on the screen.
    @discardableResult
    public func focusEditor() -> Bool {
        shownEditor?.view.takeKeyboard() ?? false
    }

    /// True while the editor of the workspace on the screen has text that
    /// is not saved.
    public var editorIsDirty: Bool { shownEditor?.isDirty ?? false }

    /// Shows a file in the editor, in the place of the chat. With unsaved
    /// text of another file, the owner is asked first.
    public func openEditor(_ path: String, content: PWFileContent? = nil) {
        guard let key else { return }
        if let open = editors[key] {
            if open.path == path {
                changed()
                return
            }
            if open.isDirty, !confirmDiscard(open.path) { return }
        }
        let session = EditorSession(path: path)
        session.view.identifier = NSUserInterfaceItemIdentifier(ReviewID.editor)
        session.view.onAction = { [weak self, weak session] action in
            guard let self, let session else { return }
            self.send(action, in: session, of: key)
        }
        if let host = hosts().first(where: { $0.chip.id == key.hostID })?.chip {
            session.model.hostName = host.name
            session.model.hostColorHex = host.colorHex
        }
        editors[key] = session
        if let content {
            session.model.document = Self.document(path, content)
            session.view.model = session.model
        } else {
            session.view.model = session.model
            readForEditor(session, of: key, asked: true)
        }
        changed()
    }

    private static func document(_ path: String, _ content: PWFileContent) -> EditorDocument {
        EditorDocument.open(path: path, data: content.data, revision: content.revision, bytes: content.bytes, binary: content.binary, isText: content.text)
    }

    /// Draws the model of `session` in its view. Card A945c: while its workspace moves or moved, the reason is
    /// worked out here and drawn in the notice line (never kept in the model, so it goes with the move), the
    /// text cannot change but can be selected and copied, and each button that would send is off.
    private func show(_ session: EditorSession) {
        let key = editors.first { $0.value === session }?.key
        let reason = key.flatMap(movedReason)
        var shown = session.model
        if let reason { shown.error = "\(reason). This copy is read-only: nothing is saved here, and your text stays to copy." }
        let released = session.heldBy != nil && reason == nil
        session.heldBy = reason
        // Released: drawn again in full, so the editor shows its own buttons again.
        if released || session.view.model != shown { session.view.model = shown }
        hold(session, reason: reason)
    }

    /// Card A945c. The editor of a workspace that moves or moved: Save, Save as new, Reload, Keep mine and
    /// Take theirs are hidden (each would ask the host, which refuses), and the code takes no typing. Released
    /// (`reason` nil), the code is editable again as its document allows.
    private func hold(_ session: EditorSession, reason: String?) {
        let view = session.view
        if reason != nil {
            for id in [EditorID.save, EditorID.saveAsNew, EditorID.reload, EditorID.keepMine, EditorID.takeTheirs] {
                Self.view(in: view, withID: id)?.isHidden = true
            }
        }
        guard let code = Self.view(in: view, withID: EditorID.code) as? CodeView else { return }
        let document = session.model.document
        code.isEditable = reason == nil && document != nil && document?.readOnly == nil
    }

    /// Reads the file of the editor again. `asked`: the owner asked for it
    /// (the first read, "Reload", "Try again", "Take theirs"), and the text
    /// that he had then is replaced. Else it is the reload after a poll,
    /// and a text that is not saved stays. Either way, when the owner typed
    /// while the read was on its way, his text stays and the editor says
    /// "Changed on disk" (CONTRACTS-6.md 3.6). An answer that another read
    /// or a save overtook changes nothing: it may be older than the file.
    @discardableResult
    private func readForEditor(_ session: EditorSession, of key: Key, asked: Bool) -> Task<Void, Never>? {
        guard let connection = connection(key.hostID) else {
            session.model.error = "The file was not read: no connection to this host"
            show(session)
            return nil
        }
        let path = session.path
        session.step += 1
        let mine = session.step
        // A click on "Reload" agrees to lose this text, not what comes after it (review finding 15).
        let typed = session.view.text
        return Task {
            let result = await Self.attempt { try await connection.readFile(workspaceID: key.workspaceID, path: path) }
            guard self.editors[key] === session, session.step == mine else { return }
            switch result {
            case .success(let content):
                if session.view.text != typed || (!asked && session.isDirty) {
                    if content.revision != session.model.document?.revision { session.model.diskChanged = true }
                } else {
                    session.model.document = Self.document(path, content)
                    session.model.diskChanged = false
                    session.model.deleted = false
                    session.model.conflict = nil
                    session.model.error = ""
                }
            case .failure(let failure):
                if failure.code == .notFound, session.model.document != nil {
                    // The file is gone: the text of the owner stays, with a way on.
                    session.model.deleted = true
                    session.model.conflict = nil
                } else if asked || session.model.document == nil {
                    session.model.error = "The file was not read: \(failure.message)"
                }
            }
            self.show(session)
        }
    }

    /// Writes the text of the editor with the revision that was read
    /// (CONTRACTS-6.md 3.4). An answer `written` false shows both texts.
    /// `create`: a new file, for one that was deleted on disk.
    private func write(_ text: String, baseRevision: String, create: Bool = false, in session: EditorSession, of key: Key) {
        guard let document = session.model.document, !session.model.isSaving else { return }
        // Card A945c: no file change in a workspace that moves or moved
        // (CONTRACTS-8.md 7.12). The text stays, and the editor says why.
        if movedReason(key) != nil {
            show(session)
            return
        }
        guard let connection = connection(key.hostID) else {
            session.model.error = "Not saved: no connection to this host"
            show(session)
            return
        }
        guard create || !baseRevision.isEmpty else {
            // The file on disk became binary or too large: it has no revision to write over.
            session.model.error = "Not saved: the file on disk cannot be written over now. Take theirs, or close."
            show(session)
            return
        }
        let data = document.data(for: text)
        guard data.count <= Limits.fileWriteMaxBytes else {
            session.model.error = "Not saved: the file is larger than \(Limits.fileWriteMaxBytes / 1024) KB now."
            show(session)
            return
        }
        session.model.isSaving = true
        session.model.error = ""
        session.step += 1
        show(session)
        let path = session.path
        session.saving = Task {
            let result = await Self.attempt {
                let answer = try await connection.writeFile(
                    workspaceID: key.workspaceID, path: path, baseRevision: create ? "" : baseRevision, data: data, create: create)
                // Not written: the file on disk is another one. Its text is "theirs".
                let theirs = answer.written || create ? nil : try await connection.readFile(workspaceID: key.workspaceID, path: path)
                return (answer, theirs)
            }
            guard self.editors[key] === session else { return }
            session.model.isSaving = false
            // A read sent before this answer may hold the file before the save.
            session.step += 1
            switch result {
            case .success(let (answer, theirs)):
                if answer.written {
                    // Only the revision and the saved text change. The view
                    // keeps what the owner typed while the save was on its
                    // way: it is dirty again when that differs.
                    var saved = document
                    saved.revision = answer.revision
                    saved.text = text
                    session.model.document = saved
                    session.model.conflict = nil
                    session.model.diskChanged = false
                    session.model.deleted = false
                    session.view.saved(session.model)
                    // The tree and the diff show the change at once.
                    self.refresh()
                } else if let theirs {
                    session.model.conflict = EditorModel.Conflict(theirs: Self.document(path, theirs).text, revision: theirs.revision)
                } else {
                    session.model.error = "Not saved: the host wrote nothing."
                }
            case .failure(let failure):
                if failure.code == .notFound, !create {
                    session.model.deleted = true
                    session.model.conflict = nil
                } else if failure.code == .alreadyExists, create {
                    // Something is at the path again: the owner sees both texts.
                    session.model.deleted = false
                    session.model.error = "Not saved: a file is at this path again. Reload it, or save over it."
                    session.model.diskChanged = true
                } else {
                    session.model.error = "Not saved: \(failure.message)"
                }
            }
            self.show(session)
        }
    }

    private func send(_ action: EditorAction, in session: EditorSession, of key: Key) {
        switch action {
        case .save(let text):
            guard let document = session.model.document else { return }
            if session.model.deleted {
                write(text, baseRevision: "", create: true, in: session, of: key)
            } else {
                write(text, baseRevision: document.revision, in: session, of: key)
            }
        case .saveAsNew(let text):
            write(text, baseRevision: "", create: true, in: session, of: key)
        case .keepMine(let text):
            guard let conflict = session.model.conflict else { return }
            write(text, baseRevision: conflict.revision, in: session, of: key)
        case .takeTheirs, .reload:
            // Card A945c: the host reads nothing of a workspace that moves or moved.
            guard movedReason(key) == nil else {
                show(session)
                return
            }
            session.model.error = ""
            readForEditor(session, of: key, asked: true)
        case .dirtyChanged:
            // The view is asked when it matters (`EditorSession.isDirty`).
            break
        case .close:
            if session.isDirty, !confirmDiscard(session.path) { return }
            editors[key] = nil
            changed()
        }
    }

    private func renderEditor() {
        // Card A945c: the hold of a move comes and goes with the state of the workspace.
        if let shownEditor { show(shownEditor) }
        shell.setCover(shownEditor?.view, path: shownEditor?.path)
    }

    // MARK: - Quit (review finding 5)

    /// The editors whose text is not saved, in every workspace, also those
    /// that are not on the screen: the one on the screen first, then in the
    /// order of their workspaces.
    public var unsavedEditors: [(key: Key, path: String)] {
        editors.filter { $0.value.isDirty }
            .sorted { ($0.key == key ? 0 : 1, $0.key.hostID, $0.key.workspaceID) < ($1.key == key ? 0 : 1, $1.key.hostID, $1.key.workspaceID) }
            .map { ($0.key, $0.value.path) }
    }

    /// Saves every editor whose text is not saved, as its "Save" does, and
    /// waits for the answers: the app quits after them. Returns the first
    /// editor whose text is not on disk now (a conflict, an error, text
    /// typed during the save), or `nil` when every one was written. A host
    /// that is not connected is not asked: the save would wait for it, and
    /// the app with it.
    func saveUnsavedEditors() async -> (key: Key, path: String)? {
        // A save on its way first: its answer tells what is on disk.
        for session in editors.values { await session.saving?.value }
        let unsaved = unsavedEditors.compactMap { item in editors[item.key].map { (key: item.key, session: $0) } }
        for (key, session) in unsaved {
            guard isReady(key.hostID) else {
                session.model.error = "Not saved: no connection to this host"
                show(session)
                continue
            }
            send(.save(session.view.text), in: session, of: key)
        }
        for (_, session) in unsaved { await session.saving?.value }
        return unsaved.first { key, session in
            editors[key] === session && (session.isDirty || session.model.conflict != nil || !session.model.error.isEmpty)
        }.map { ($0.key, $0.session.path) }
    }

    /// The revision of the open file, every `FILE_POLL_INTERVAL` (3.5). The
    /// editor never replaces what the owner typed: it says "Changed on
    /// disk" (3.6).
    ///
    /// One look at a time for each file, the read of a new text included,
    /// and none while the host is not connected: a slow or absent host
    /// would else get a new command at each interval, kept and sent again
    /// all at once at the reconnect. `reconnected` looks once (review
    /// finding 13).
    public func pollOpenFile() {
        guard let key, sample == nil, isReady(key.hostID), let connection = connection(key.hostID) else { return }
        if let session = editors[key], let document = session.model.document, !document.revision.isEmpty, !session.model.isSaving,
            session.model.conflict == nil, !session.model.deleted, !session.isPolling
        {
            let path = session.path
            session.isPolling = true
            Task {
                defer { session.isPolling = false }
                let result = await Self.attempt { try await connection.readFile(workspaceID: key.workspaceID, path: path, maxBytes: 0) }
                guard self.editors[key] === session, session.model.document?.revision == document.revision, !session.model.isSaving else { return }
                switch result {
                case .success(let now):
                    guard now.revision != document.revision else { return }
                    if session.isDirty {
                        session.model.diskChanged = true
                        self.show(session)
                    } else {
                        await self.readForEditor(session, of: key, asked: false)?.value
                    }
                case .failure(let failure):
                    // Deleted on disk: said, with "Save as new file" and "Close".
                    guard failure.code == .notFound else { return }
                    session.model.deleted = true
                    self.show(session)
                }
            }
        }
    }

    // MARK: - Changes

    /// Card A1701. When the read of a diff began while none had come: the
    /// Changes drawer counts its wait from there (CONTRACTS-17.md 2.3).
    private(set) var diffAsked: Date?
    /// Card A1701. The clock of that count. A test gives its own.
    var now: @MainActor () -> Date = { Date() }
    private var readingTicker: Task<Void, Never>?

    /// Card A1701 (CONTRACTS-17.md 2.3 rule 1). What the Changes drawer says
    /// while no diff has come: what it reads, at once, and after
    /// `Limits.slowHintAfter` how long in whole seconds and the likely
    /// cause. `waited`: the time since the read began, `nil` before one.
    nonisolated static func readingText(machine: String, waited: TimeInterval?) -> (title: String, detail: String) {
        let title = "Reading the changes on \(machine)…"
        guard let waited, waited >= Limits.slowHintAfter else { return (title, "") }
        return (title, "No answer from git for \(Int(waited)) s. macOS may be waiting for an approval on \(machine).")
    }

    /// Card A1701. While the Changes drawer says that it reads, it draws
    /// again at each whole second of the wait: the count is live.
    private func countWhileReading() {
        guard readingTicker == nil else { return }
        readingTicker = Task { [weak self] in
            while let wait = self?.untilNextSecond() {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled, self.shownDrawers.contains(.changes) else { break }
                self.renderDrawer(.changes, opened: false)
            }
            self?.readingTicker = nil
        }
    }

    /// The time until the count of the wait grows by one. `nil`: no wait shows.
    private func untilNextSecond() -> TimeInterval? {
        guard diff == nil, diffError.isEmpty, let asked = diffAsked else { return nil }
        let waited = max(0, now().timeIntervalSince(asked))
        return waited.rounded(.down) + 1 - waited
    }

    /// Card A1701. The fixture's pictures (`PitwallApp --fixture
    /// --quiet-waits`): the sample's Changes as while its diff is on its
    /// way since `asked`, or after its read failed with `error`.
    func showSampleRead(asked: Date?, error: String = "") {
        guard sample != nil else { return }
        diff = nil
        diffAsked = asked
        diffError = error
        changed()
    }

    /// `diff_workspace`, and the diff of the selected file while the
    /// Changes drawer is open (CONTRACTS-6.md 4.3).
    public func loadDiff() {
        guard let key, sample == nil, !diffLoading, let selection = ready, isGit(selection) else { return }
        guard let connection = connection(key.hostID) else {
            diffError = "no connection to this host"
            return
        }
        diffLoading = true
        if diff == nil { diffAsked = now() }
        let mine = generation
        Task {
            let result = await Self.attempt { try await connection.diffWorkspace(workspaceID: key.workspaceID) }
            guard mine == self.generation else { return }
            self.diffLoading = false
            switch result {
            case .success(let diff):
                self.diff = diff
                self.diffError = ""
                if !diff.files.contains(where: { $0.path == self.selectedChange }) {
                    self.selectedChange = diff.files.first?.path
                    self.fileDiff = nil
                }
                if self.shownDrawers.contains(.changes) { self.loadFileDiff() }
            case .failure(let failure):
                self.diffError = failure.message
            }
            self.changed()
        }
    }

    private func loadFileDiff() {
        guard let key, sample == nil, let path = selectedChange, let file = diff?.files.first(where: { $0.path == path }) else { return }
        guard let connection = connection(key.hostID) else {
            fileDiffError = "no connection to this host"
            return
        }
        let mine = generation
        Task {
            let result = await Self.attempt { try await connection.diffFile(workspaceID: key.workspaceID, path: path, oldPath: file.oldPath) }
            guard mine == self.generation, self.selectedChange == path else { return }
            switch result {
            case .success(let answer):
                self.fileDiff = (path, answer.text, answer.cut)
                self.fileDiffError = ""
            case .failure(let failure):
                self.fileDiffError = failure.message
            }
            self.renderDrawer()
        }
    }

    func send(_ action: ChangesDrawerAction) {
        switch action {
        case .select(let path):
            guard path != selectedChange else { return }
            selectedChange = path
            fileDiffError = ""
            if let text = sample?.fileDiffs[path] {
                fileDiff = (path, text, false)
            } else {
                fileDiff = nil
                loadFileDiff()
            }
            renderDrawer()
        case .openLine(let path, let line):
            openFile(path, line: line)
        }
    }

    // MARK: - The pull request, the push and the checks

    func send(_ action: ChecksDrawerAction) {
        if case .openURL(let url) = action { open(url) }
    }

    /// Only an `https` address opens (CONTRACTS-6.md 5.4 rule 6).
    private func open(_ url: String) {
        guard isOpenableURL(url), let address = URL(string: url) else { return }
        openURL(address)
    }

    func send(_ action: PullRequestBarAction) {
        guard let key, let selection = ready else { return }
        switch action {
        case .openURL(let url):
            open(url)
        case .push:
            push(force: false, key)
        case .createPullRequest:
            guard !otherSheetIsOpen() else { return }
            var model = PullRequestSheetModel()
            model.draft = PullRequestDraft.make(chatTitles: chatTitles())
            model.branch = selection.workspace.branch
            model.baseBranch = selection.project?.settings.baseBranch ?? ""
            model.uncommitted = listing?.uncommitted ?? 0
            pullRequestSheet = model
            sheetKey = key
            changed()
            // The count of files that are not committed: the list of now.
            guard let connection = connection(key.hostID), sample == nil else { return }
            Task {
                guard let listing = try? await connection.listFiles(workspaceID: key.workspaceID), self.sheetKey == key,
                    self.pullRequestSheet != nil
                else { return }
                if self.key == key { self.listing = listing }
                self.pullRequestSheet?.uncommitted = listing.uncommitted
                self.renderSheet()
            }
        }
    }

    /// The text of `push_branch` when origin moved (CONTRACTS-6.md 5.2).
    /// The app offers "Push with force" for it, and for no other refusal:
    /// a project with no GitHub origin has the same code.
    static let originMoved = "origin has commits that this branch does not have"

    private func push(force: Bool, _ key: Key) {
        // Card A945c: nothing is pushed for a workspace that moves or moved
        // (CONTRACTS-8.md 7.12); its sheet shows "Push with force" off, with why.
        guard !isPushing, movedReason(key) == nil else { return }
        guard let connection = connection(key.hostID) else {
            pushFailed("no connection to this host", key)
            return
        }
        isPushing = true
        pushError = ""
        forcePush?.isPushing = true
        forcePush?.error = ""
        changed()
        let branch = selection()?.workspace.branch ?? ""
        Task {
            let result = await Self.attempt { try await connection.pushBranch(workspaceID: key.workspaceID, force: force) }
            // The sheet belongs to the workspace of the push (`sheetKey`),
            // the header to the one on the screen: the owner may look at
            // another workspace by now, and the sheet must still close.
            let onScreen = self.key == key
            let hasSheet = self.sheetKey == key && self.forcePush != nil
            if onScreen { self.isPushing = false }
            if hasSheet { self.forcePush?.isPushing = false }
            switch result {
            case .success(let pullRequest):
                if hasSheet { self.forcePush = nil }
                if onScreen {
                    // The stream says the same a moment later.
                    self.git?.unpushed = 0
                    if let pullRequest { self.git?.pullRequest = pullRequest }
                }
            case .failure(let failure):
                if failure.code == .failedPrecondition, failure.message == Self.originMoved, !force {
                    guard onScreen else { break }
                    var model = ForcePushModel()
                    model.branch = branch
                    self.forcePush = model
                    self.sheetKey = key
                } else if hasSheet {
                    self.forcePush?.error = failure.message
                } else if onScreen {
                    self.pushFailed(failure.message, key)
                    return
                } else {
                    self.notice("The push failed: \(failure.message)")
                }
            }
            self.changed()
        }
    }

    private func pushFailed(_ message: String, _ key: Key) {
        pushError = "The push failed: \(message)"
        notice(pushError)
        changed()
    }

    func send(_ action: ForcePushAction) {
        guard let key = sheetKey, forcePush != nil else { return }
        switch action {
        case .cancel:
            guard forcePush?.isPushing != true else { return }
            forcePush = nil
            changed()
        case .forcePush:
            push(force: true, key)
        }
    }

    func send(_ action: PullRequestSheetAction) {
        guard let key = sheetKey, let model = pullRequestSheet else { return }
        switch action {
        case .cancel:
            guard !model.isCreating else { return }
            pullRequestSheet = nil
            changed()
        case .create(let draft):
            // Card A945c: no pull request for a workspace that moves or moved
            // (CONTRACTS-8.md 7.12); "Create" is off, with why.
            guard !model.isCreating, movedReason(key) == nil else { return }
            guard let connection = connection(key.hostID) else {
                pullRequestSheet?.error = "no connection to this host"
                renderSheet()
                return
            }
            pullRequestSheet?.isCreating = true
            pullRequestSheet?.error = ""
            renderSheet()
            Task {
                let result = await Self.attempt {
                    try await connection.createPullRequest(workspaceID: key.workspaceID, title: draft.title, body: draft.body, draft: draft.isDraft)
                }
                guard self.sheetKey == key, self.pullRequestSheet != nil else { return }
                switch result {
                case .success(let pullRequest):
                    self.pullRequestSheet = nil
                    if self.key == key {
                        self.git?.unpushed = 0
                        if let pullRequest { self.git?.pullRequest = pullRequest }
                    }
                    self.changed()
                case .failure(let failure):
                    // The sheet stays with what the owner wrote, and the reason.
                    self.pullRequestSheet?.isCreating = false
                    self.pullRequestSheet?.error = failure.message
                    self.renderSheet()
                }
            }
        }
    }

    /// True while a sheet of this controller is over the window.
    public var hasSheet: Bool { pullRequestSheet != nil || forcePush != nil }

    private func renderSheet() {
        // Card A945c: a sheet opened before its workspace began to move keeps
        // what the owner wrote; the button that sends is off, with why.
        let off = sheetKey.flatMap(movedReason)
        if var model = forcePush {
            model.offReason = off
            if let sheet = overlay?.content as? ForcePushSheet {
                if sheet.model != model { sheet.model = model }
            } else {
                let sheet = ForcePushSheet(model: model)
                sheet.onAction = { [weak self] action in self?.send(action) }
                present(sheet, size: ForcePushSheet.size) { [weak self] in self?.send(ForcePushAction.cancel) }
            }
        } else if var model = pullRequestSheet {
            model.offReason = off
            if let sheet = overlay?.content as? PullRequestSheet {
                if sheet.model != model { sheet.model = model }
            } else {
                let sheet = PullRequestSheet(model: model)
                sheet.onAction = { [weak self] action in self?.send(action) }
                present(sheet, size: PullRequestSheet.size) { [weak self] in self?.send(PullRequestSheetAction.cancel) }
                if let title = Self.view(in: sheet, withID: PullRequestSheetID.title) { shell.window?.makeFirstResponder(title) }
            }
        } else if overlay != nil {
            overlay = nil
            shell.setSheet(nil)
        }
    }

    private func present(_ content: NSView, size: NSSize, cancel: @escaping @MainActor () -> Void) {
        let view = SheetOverlay(content: content, size: size)
        view.onCancel = cancel
        overlay = view
        shell.setSheet(view)
        shell.window?.makeFirstResponder(view)
    }

    private static func view(in root: NSView, withID id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = view(in: child, withID: id) { return hit }
        }
        return nil
    }

    // MARK: - Behind

    func send(_ action: BehindAction) {
        // Card A945c: only a `READY` workspace (`ready`) shows "Rebase" and
        // sends its prompt: one that moves or moved has no `git:` stream
        // and no header (CONTRACTS-8.md 7.12), and the chat holds the prompt.
        guard let key, let selection = ready, case .rebase(let prompt) = action else { return }
        // One at a time: a second click would make a second chat, or send
        // the prompt twice, and two agents would rebase one worktree.
        guard !rebasing.contains(key) else { return }
        rebasing.insert(key)
        Task {
            // The button is off while the prompt is on its way.
            self.renderHeader()
            await self.sendPrompt(prompt, selection)
            self.rebasing.remove(key)
            self.changed()
        }
    }

    // MARK: - Ports

    func send(_ action: PortLinksAction) {
        guard let key else { return }
        switch action {
        case .open(let port):
            Task { await self.openPort(port, of: key) }
        case .close(let port):
            forwards[key]?[port] = nil
            changed()
            Task { await self.forwarder.close(workspaceID: key.workspaceID, port: port) }
        }
    }

    /// Card A1712: a forward that "Needs you" opened for the page of a test
    /// item, kept with the header's own: it closes when its port stops
    /// listening (`closeStaleForwards`), and the header shows its Stop.
    func keepForward(_ localPort: UInt16, port: UInt16, of key: Key) {
        forwards[key, default: [:]][port] = Forward(localPort: localPort)
        changed()
    }

    /// A click on a port link: the forward first (CONTRACTS-6.md 11.2),
    /// then the browser at `localhost`. A port of this Mac needs no forward.
    public func openPort(_ port: UInt16, of key: Key? = nil) async {
        guard let key = key ?? self.key else { return }
        // Card A945c: no forward to a workspace that moves or moved (CONTRACTS-8.md 7.12).
        guard movedReason(key) == nil else { return }
        // Only a port that the host lists for this workspace (11.2 rule 3).
        guard listening(key).contains(where: { $0.port == UInt32(port) }) else { return }
        // A host with no token would give a dead page: no forward, and the reason.
        if let problem = forwardProblem(key.hostID) {
            forwards[key, default: [:]][port] = Forward(error: problem)
            notice(problem)
            changed()
            return
        }
        guard let target = forwardTarget(key.hostID, key.workspaceID, port) else {
            if let url = URL(string: "http://localhost:\(port)") { openURL(url) }
            return
        }
        if let open = forwards[key]?[port]?.localPort {
            if let url = PortLink(port: port, localPort: open).url { openURL(url) }
            return
        }
        guard forwards[key]?[port]?.isOpening != true else { return }
        forwards[key, default: [:]][port] = Forward(isOpening: true)
        changed()
        do {
            let info = try await forwarder.open(target)
            forwards[key, default: [:]][port] = Forward(localPort: info.localPort)
            changed()
            if let url = PortLink(port: port, localPort: info.localPort).url { openURL(url) }
        } catch is CancellationError {
            // The owner closed the link while it opened: nothing to say.
            forwards[key]?[port] = nil
            changed()
        } catch {
            let text: String =
                switch error as? ForwardError {
                case .tooManyForwards: "\(Limits.forwardsMax) forwards are open already. Stop one first."
                case .noFreePort: "no port is free on this Mac"
                case .badHost: "the address of the host is not a WebSocket address"
                case nil: "\(error)"
                }
            forwards[key, default: [:]][port] = Forward(error: text)
            notice("The forward of port \(port) did not open: \(text)")
            changed()
        }
    }

    /// Closes every forward: the app quits.
    public func stop() async {
        pollTask?.cancel()
        pollTask = nil
        forwards = [:]
        await forwarder.closeAll()
    }

    // MARK: - The polls

    /// While a file or a list is on the screen, it is read again: the
    /// revision of the open file every `filePollInterval`, the lists every
    /// `listPollInterval` (CONTRACTS-6.md 3.5 and 4.3).
    private func keepPolling() {
        let needed = key != nil && sample == nil && (shownEditor != nil || shownDrawers.contains(.files) || shownDrawers.contains(.changes))
        if !needed {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            var sinceLists: TimeInterval = 0
            while !Task.isCancelled {
                let wait = self?.filePollInterval ?? Limits.filePollInterval
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                // Nothing in the background while the host is not connected:
                // `reconnected` reads what shows once it is back.
                guard let key = self.key, self.isReady(key.hostID) else { continue }
                self.pollOpenFile()
                sinceLists += wait
                if sinceLists >= self.listPollInterval {
                    sinceLists = 0
                    self.refresh()
                }
            }
        }
    }

    // MARK: - Commands

    struct Failure: Error, Equatable {
        var code: PWErrorCode
        var message: String
    }

    private static func attempt<T: Sendable>(_ run: @Sendable () async throws -> T) async -> Result<T, Failure> {
        do {
            return .success(try await run())
        } catch let error as CommandError {
            return .failure(Failure(code: error.code, message: error.message))
        } catch {
            return .failure(Failure(code: .unspecified, message: "\(error)"))
        }
    }
}

// MARK: - From the schema to the views

extension ChangedFile {
    /// An entry of `diff_workspace`.
    public init(_ entry: PWDiffEntry) {
        let status: Status =
            switch entry.status {
            case .added: .added
            case .deleted: .deleted
            case .renamed: .renamed
            case .typeChanged: .typeChanged
            default: .modified
            }
        self.init(
            path: entry.path, oldPath: entry.oldPath, status: status, added: entry.hasAdded ? entry.added : nil,
            removed: entry.hasRemoved ? entry.removed : nil, binary: entry.binary)
    }
}

extension PullRequestInfo {
    /// `GitState.pull_request`.
    public init(_ pullRequest: PWPullRequest) {
        let state: State =
            switch pullRequest.state {
            case .draft: .draft
            case .merged: .merged
            case .closed: .closed
            default: .open
            }
        self.init(
            number: pullRequest.number, url: pullRequest.url, state: state, checks: pullRequest.checks.map(CheckInfo.init),
            passed: pullRequest.checksPassed, failed: pullRequest.checksFailed, pending: pullRequest.checksPending)
    }
}

extension CheckInfo {
    public init(_ check: PWCheck) {
        let state: State =
            switch check.state {
            case .passed: .passed
            case .failed: .failed
            case .skipped: .skipped
            case .cancelled: .cancelled
            default: .pending
            }
        self.init(name: check.name, state: state, url: check.url)
    }
}

// MARK: - The views of this controller

/// The parts at the right of the header, from the left: "Behind", the port
/// links, the pull request, the counts of the diff. With little room the
/// parts at the left go first.
@MainActor
final class HeaderPartsView: FlippedView {
    let behind = BehindView(model: BehindModel())
    let ports = PortLinksView(links: [])
    let pullRequest = PullRequestBarView(model: PullRequestBarModel())
    let counts = DiffCountView(added: 0, removed: 0)
    var showsCounts = false {
        didSet { needsLayout = true }
    }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ReviewID.header)
        for part in parts { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HeaderPartsView is made in code")
    }

    private var parts: [NSView] { [behind, ports, pullRequest, counts] }

    private func width(of part: NSView) -> CGFloat {
        if part === counts, !showsCounts { return 0 }
        return ceil(part.intrinsicContentSize.width)
    }

    /// The width of every part with the gaps between them.
    var wantedWidth: CGFloat {
        let widths = parts.map(width(of:)).filter { $0 > 0 }
        return widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * Theme.Review.headerGap
    }

    override var fittingSize: NSSize {
        NSSize(width: wantedWidth, height: Theme.Review.chipHeight)
    }

    override func layout() {
        super.layout()
        // From the right edge: the part nearest to the host chip stays longest.
        var right = bounds.width
        for part in parts.reversed() {
            let width = width(of: part)
            guard width > 0, right - width >= 0 else {
                part.isHidden = true
                if width > 0 { right = -1 }
                continue
            }
            part.isHidden = false
            let height = min(bounds.height, max(part.intrinsicContentSize.height, 1))
            part.frame = NSRect(x: right - width, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
            right -= width + Theme.Review.headerGap
        }
    }
}

/// The body of a drawer that has nothing to show: one text that says why
/// and what to do, and a button when there is something to do (the owner's
/// rule: no dead end).
@MainActor
final class DrawerHintView: FlippedView {
    private let text = NSTextField(wrappingLabelWithString: "")
    private let button = HintButton()
    private var action: (@MainActor () -> Void)?
    /// Card A915. The hint is the web's `Quiet` (1062): its title in `text`
    /// and the rest of what it says in `detail`.
    private let detail = NSTextField(wrappingLabelWithString: "")

    /// The identifier of the line under the title.
    static let detailID = "review.hint.detail"

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ReviewID.drawerBody)
        text.identifier = NSUserInterfaceItemIdentifier(ReviewID.hintText)
        addSubview(text)
        button.onClick = { [weak self] in self?.action?() }
        addSubview(button)
        quietLabel(text, detail: false)
        quietLabel(detail, detail: true)
        detail.identifier = NSUserInterfaceItemIdentifier(Self.detailID)
        addSubview(detail)
    }

    /// Card A915. A hint as the web's `Quiet` says it: its first sentence,
    /// or what comes before its first colon, as the title; the rest, with a
    /// capital, as the line under it. One sentence is a title alone.
    static func quietParts(_ hint: String) -> (title: String, detail: String) {
        let cuts = [hint.range(of: ": "), hint.range(of: ". ")].compactMap { $0 }
        guard let cut = cuts.min(by: { $0.lowerBound < $1.lowerBound }) else { return (hint, "") }
        let rest = hint[cut.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return (hint, "") }
        // The title ends with a full stop, also where the hint had a colon.
        return (hint[..<cut.lowerBound] + ".", rest.prefix(1).uppercased() + rest.dropFirst())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DrawerHintView is made in code")
    }

    /// Card A908. The colors of `Theme.Color` again, after a change of the
    /// theme: the text and the button.
    func applyColors() {
        text.textColor = Theme.Color.soft
        detail.attributedStringValue = quietDetailText(detail.stringValue)
        button.applyColors()
    }

    func show(text: String, button title: String?, action: (@MainActor () -> Void)?) {
        let parts = Self.quietParts(text)
        show(title: parts.title, detail: parts.detail, button: title, action: action)
    }

    /// Card A945c. A hint whose title and line under it are given apart: a title that holds ". " or ": " (a
    /// host's name) is not cut.
    func show(title text: String, detail line: String, button title: String?, action: (@MainActor () -> Void)?) {
        self.text.stringValue = text
        detail.attributedStringValue = quietDetailText(line)
        detail.isHidden = line.isEmpty
        self.action = action
        button.isHidden = title == nil
        if let title { button.show(title) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        placeQuiet(title: text, detail: detail, button: button, buttonWidth: button.measuredWidth(), in: bounds)
    }
}

/// The button of a hint: card A915, the web's quiet button ("Always
/// allow", 526): 13 in `text` on `press`, corners of 8, `px-3`.
@MainActor
private final class HintButton: NSButton {
    var onClick: (@MainActor () -> Void)?
    private let titleFont = Theme.Font.ui(Theme.Review.buttonSize)

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ReviewID.hintButton)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        layer?.backgroundColor = Theme.Color.hover.cgColor
        layer?.cornerRadius = Theme.Review.buttonRadius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HintButton is made in code")
    }

    func show(_ title: String) {
        attributedTitle = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: Theme.Color.text])
    }

    func measuredWidth() -> CGFloat {
        shellTextSize(title, font: titleFont).width + 2 * Theme.Review.buttonPaddingX
    }

    /// Card A908. The colors of `Theme.Color` again, after a change of the theme.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.hover.cgColor
        show(title)
    }

    @objc private func fire() {
        onClick?()
    }
}
