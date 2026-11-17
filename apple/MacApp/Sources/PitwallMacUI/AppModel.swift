import AppKit
import PitwallKit
import UserNotifications

// Card A9 (lead). The real mode of the app: the hosts and their connections,
// the stores, the tabs, and the terminal bytes from the socket to the view
// (ARCHITECTURE.md section 10).

/// Where the app finds its programs and keeps its files.
public struct AppConfig: Sendable {
    /// The program `pitwalld`.
    public var enginePath: URL
    /// The program `pitwall`.
    public var toolPath: URL
    /// The file of host records.
    public var hostsFile: URL
    /// The root of the Local engine. The path of its socket is at most 103
    /// bytes long, so this folder cannot be deep.
    public var localRoot: URL

    public init(enginePath: URL, toolPath: URL, hostsFile: URL, localRoot: URL) {
        self.enginePath = enginePath
        self.toolPath = toolPath
        self.hostsFile = hostsFile
        self.localRoot = localRoot
    }

    /// The places of the installed app: `~/Library/Application Support/Pitwall`
    /// (CONTRACTS.md section 9.1), with the two programs in `bin`.
    public static func standard(bin: URL) -> AppConfig {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pitwall")
        return AppConfig(
            enginePath: bin.appendingPathComponent("pitwalld"),
            toolPath: bin.appendingPathComponent("pitwall"),
            hostsFile: support.appendingPathComponent("hosts.json"),
            localRoot: support.appendingPathComponent("local"))
    }
}

/// Writes a file that only the user can read, and that is never readable by
/// anyone else, not even for a moment: a new file with mode 0600 beside the
/// target, then a rename over it.
public enum PrivateFile {
    public static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let temp = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}

/// Tokens in one file, for a try of the app with its own folder (`--root`).
/// The app that people run keeps its tokens in the Keychain. A program built
/// by hand has no stable signature, and the Keychain then asks the person
/// for a password at each new build.
public struct FileTokenStore: TokenStore {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    private func read() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
    }

    public func token(forHost hostID: String) throws -> String? {
        try read()[hostID]
    }

    public func setToken(_ token: String?, forHost hostID: String) throws {
        var tokens = try read()
        tokens[hostID] = token
        try PrivateFile.write(JSONEncoder().encode(tokens), to: url)
    }
}

/// The app behind the window. It owns its window (`host`) and changes its model.
@MainActor
public final class AppModel {
    /// What the app holds for one host.
    private struct Host {
        var record: HostRecord
        var connection: Connection
        var listener: Task<Void, Never>
        /// Reads the events of the chats of this connection (card A23).
        var chatListener: Task<Void, Never>
        /// Reads the `git:` streams of this connection (card A35).
        var gitListener: Task<Void, Never>
        /// The ports that listen in the workspaces of the host (part 6).
        var ports = PortsState()
        var connectionState = ConnectionState.disconnected
        /// Why the last try to connect failed (`Connection.lastFailure`).
        var failure: String?
        var state = HostState()
        /// The projects and workspaces of the host (part 2).
        var work = WorkState()
        /// The terminals whose stream is behind.
        var catchingUp: Set<String> = []
        /// The terminals that this connection watches.
        var watched: Set<String> = []
        /// True after one new token was made for a host that refused the old one.
        var tokenRenewed = false
        /// The outside servers, sub-agents and devices of the host (part 4).
        let tools: ToolsStore
        /// Reads the `device` stream of this connection (card A408).
        var deviceListener: Task<Void, Never>?
    }

    /// Design 15's window. With the dock as the window (card A911) it is
    /// made but shows nowhere, and nothing draws into it: it goes with
    /// design 15 in step 5.
    public let shell: FocusShellView
    /// The window of the app: `shell`, or the dock (card A911).
    public let host: any AppHost
    /// The dock, when it is the window (card A911).
    private let dock: DockAppHost?
    /// The workspaces, the list, the sheets and their commands (card A16).
    public let work: WorkController
    /// The chat of the selected workspace (card A23).
    public let chat: ChatController
    /// The review of the selected workspace: files, changes, checks and
    /// the state of the workspace in the header (card A35).
    public let review: ReviewController
    /// The usage sheet (card A35; its view is card A32b).
    public let usage: UsageController
    /// The archive of a workspace, and the archived group of the list
    /// (card A35, round 3; the views are cards A30a and A30b).
    public let archive: ArchiveController
    /// The notifications of the chats (card A31). A test gives its own.
    public var notifier = Notifier(bundleIdentifier: Bundle.main.bundleIdentifier, makePoster: { SystemNotificationPoster() }) {
        didSet { wireNotifier() }
    }
    /// True while the app is the active app of the Mac. A test sets its own.
    public var appIsActive: @MainActor () -> Bool = { NSApp?.isActive ?? false }
    /// Opens Screen Sharing for a host (card A34). A test sets its own.
    public var openScreenSharing: @MainActor (URL) -> Void = { _ = HostChipMenu.openScreenSharing($0) }
    /// The menu of the host chip, while it is open: a menu keeps its target weakly.
    private var chipMenu: NSMenu?
    private let config: AppConfig
    private let tokens: any TokenStore
    private let engine: LocalEngine
    private let views = TerminalViews()
    private var hosts: [String: Host] = [:]
    /// The host IDs in the order of the host file.
    private var order: [String] = []
    private var selectedTabID: String?
    /// A terminal that this app just opened, until its tab exists.
    private var openedTabID: String?
    private var drawer: DrawerKind?
    /// True from the start of `stop`: nothing starts the engine again.
    private var stopping = false
    private var reviving = false
    private var lastRevival = ContinuousClock.now - .seconds(60)
    /// The last notice for the person, for the log and for tests.
    public private(set) var lastNotice: String?

    /// `defaults`: where the chat screen keeps the selected chat, the seen
    /// position and the draft of each chat. `dock` (card A911): the dock is
    /// the window in place of design 15's shell.
    public init(config: AppConfig, tokens: any TokenStore, defaults: UserDefaults = .standard, dock: DockAppHost? = nil) {
        self.config = config
        self.tokens = tokens
        self.engine = LocalEngine(
            config: LocalEngineConfig(enginePath: config.enginePath, toolPath: config.toolPath, root: config.localRoot),
            tokens: tokens)
        let shell = FocusShellView(
            model: ShellModel(
                title: "Pitwall", subtitle: "", hosts: [], headerHostID: nil, rail: [], railButtonLabel: "P", tabs: [],
                selectedTabID: nil, drawer: nil))
        let host: any AppHost = dock ?? shell
        self.shell = shell
        self.host = host
        self.dock = dock
        self.work = WorkController(shell: host)
        self.chat = ChatController(shell: host, defaults: defaults)
        self.review = ReviewController(shell: host)
        self.usage = UsageController(shell: host)
        self.archive = ArchiveController(shell: host)
        host.onAction = { [weak self] action in self?.handle(action) }
        work.hosts = { [weak self] in self?.workHosts() ?? [] }
        work.connection = { [weak self] hostID in self?.hosts[hostID]?.connection }
        work.changed = { [weak self] in self?.render() }
        work.notice = { [weak self] text in self?.notice(text) }
        work.showTerminal = { [weak self] terminalID in
            self?.openedTabID = terminalID
            self?.render()
        }
        work.focusTerminal = { [weak self] in self?.focusContent() }
        work.chatSheetIsOpen = { [weak self] in
            (self?.chat.hasSheet ?? false) || (self?.review.hasSheet ?? false) || (self?.usage.hasSheet ?? false)
                || (self?.archive.hasSheet ?? false) || self?.serversSheet != nil || (self?.pairing.hasSheet ?? false)
        }
        work.archivedRows = { [weak self] hostID in self?.archive.rows(ofHost: hostID) ?? [] }
        work.archivedAction = { [weak self] action, hostID in self?.archive.send(action, onHost: hostID) }
        work.retryArchive = { [weak self] workspaceID, hostID in self?.archive.resend(workspaceID, onHost: hostID) }
        archive.selection = { [weak self] in self?.work.selected }
        archive.hosts = { [weak self] in self?.workHosts() ?? [] }
        archive.connection = { [weak self] hostID in self?.hosts[hostID]?.connection }
        archive.changed = { [weak self] in self?.render() }
        archive.notice = { [weak self] text in
            self?.notice(text)
            self?.chat.showNotice(text)
        }
        archive.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.chat.hasSheet == true || self?.review.hasSheet == true || self?.usage.hasSheet == true
                || self?.serversSheet != nil || self?.pairing.hasSheet == true
        }
        archive.terminalTitle = { [weak self] hostID, terminalID in
            guard let terminal = self?.hosts[hostID]?.state.terminals.first(where: { $0.id == terminalID }) else { return "" }
            return terminal.name.isEmpty ? terminal.title : terminal.name
        }
        archive.showWorkspace = { [weak self] workspaceID, hostID in self?.work.show(workspaceID: workspaceID, onHost: hostID) }
        chat.selection = { [weak self] in self?.work.selected }
        chat.hosts = { [weak self] in self?.workHosts() ?? [] }
        chat.connection = { [weak self] hostID in self?.hosts[hostID]?.connection }
        chat.isReady = { [weak self] hostID in self?.hosts[hostID]?.connectionState == .ready }
        chat.changed = { [weak self] in self?.render() }
        chat.notice = { [weak self] text in self?.notice(text) }
        // The peek takes Return and Escape too: no approval is answered under it.
        chat.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.review.hasSheet == true || self?.review.hasPeek == true || self?.usage.hasSheet == true
                || self?.archive.hasSheet == true || self?.serversSheet != nil || self?.pairing.hasSheet == true
        }
        chat.turnEdited = { [weak self] hostID, workspaceID in self?.review.turnEdited(hostID: hostID, workspaceID: workspaceID) }
        // Card A42: the terminals, the editor and the Files drawer that the
        // buttons of part 5 open.
        chat.showTerminal = { [weak self] _, terminalID in
            self?.openedTabID = terminalID
            self?.render()
        }
        chat.openTerminalThere = { [weak self] hostID, workspaceID in
            Task { [weak self] in
                do {
                    try await self?.newTerminal(onHost: hostID, workspaceID: workspaceID)
                } catch {
                    self?.notice("No terminal was opened in the workspace: \(error)")
                }
            }
        }
        chat.openFile = { [weak self] path in self?.review.openEditor(path) }
        chat.showFolder = { [weak self] path in self?.review.showFolder(path) }
        review.selection = { [weak self] in self?.work.selected }
        review.hosts = { [weak self] in self?.workHosts() ?? [] }
        review.connection = { [weak self] hostID in self?.hosts[hostID]?.connection }
        review.isReady = { [weak self] hostID in self?.hosts[hostID]?.connectionState == .ready }
        review.changed = { [weak self] in self?.render() }
        review.notice = { [weak self] text in
            self?.notice(text)
            self?.chat.showNotice(text)
        }
        review.ports = { [weak self] hostID in self?.hosts[hostID]?.ports ?? PortsState() }
        review.forwardTarget = { [weak self] hostID, workspaceID, port in self?.forwardTarget(hostID, workspaceID, port) }
        review.chatTitles = { [weak self] in
            guard let self, let selected = self.work.selected else { return [] }
            // The newest chat first: its title is the title of the pull request.
            return self.chat.chats(ofWorkspace: selected.workspace.workspaceID, onHost: selected.hostID)
                .sorted { ($0.createdMs, $0.chatID) > ($1.createdMs, $1.chatID) }.map(\.title)
        }
        review.sendPrompt = { [weak self] text, selection in
            _ = await self?.chat.sendPrompt(text, inWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        }
        review.forwardProblem = { [weak self] hostID in self?.forwardProblem(hostID) }
        review.retryWorkspace = { [weak self] workspaceID in self?.work.send(WorkspaceBarAction.retry(workspaceID: workspaceID)) }
        review.openOrganizationSettings = { [weak self] organizationID in
            self?.work.send(WorkspaceListAction.organizationSettings(organizationID: organizationID))
        }
        review.showWorkspaces = { [weak self] in
            guard let self, !self.work.isListOpen else {
                // The dock's list is always open: its tab comes forward.
                self?.dock?.showWorkspaces()
                return
            }
            self.work.toggleList()
        }
        review.openDrawer = { [weak self] kind in
            self?.drawer = kind
            self?.render()
        }
        review.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.chat.hasSheet == true || self?.usage.hasSheet == true || self?.archive.hasSheet == true
                || self?.serversSheet != nil || self?.pairing.hasSheet == true
        }
        review.tools = { [weak self] in self?.toolsDrawerModel() }
        review.toolsAction = { [weak self] action in self?.changeTool(action) }
        review.toolsOpened = { [weak self] in
            self?.toolsChanged = ChangedToolKeys()
            self?.readChatTools()
        }
        // The usage of the host whose work the window shows.
        usage.host = { [weak self] in
            guard let self, let id = self.work.currentHostID, let connection = self.hosts[id]?.connection else { return nil }
            return (id, connection)
        }
        usage.names = { [weak self] hostID in
            guard let work = self?.hosts[hostID]?.work else { return [:] }
            var names: [String: String] = [:]
            for organization in work.organizations { names[organization.organizationID] = organization.name }
            for workspace in work.workspaces { names[workspace.workspaceID] = WorkspaceHeader.title(workspace) }
            for chat in work.chats { names[chat.chatID] = chat.title.isEmpty ? "New chat" : chat.title }
            return names
        }
        usage.openChat = { [weak self] chatID in
            guard let self, let chat = self.hosts.values.flatMap(\.work.chats).first(where: { $0.chatID == chatID }) else { return }
            self.showChat(chatID, inWorkspace: chat.workspaceID)
        }
        usage.changed = { [weak self] in self?.render() }
        // Card A42: the limit lines follow the capability `limits` (CONTRACTS-5.md 18.2).
        usage.chatsAndAgents = { [weak self] hostID in
            let work = self?.hosts[hostID]?.work
            return (work?.chats ?? [], work?.agents ?? [])
        }
        host.onHostChip = { [weak self] chip in self?.showHostChipMenu(at: chip) }
        wireNotifier()
        dock?.plusSource = DockPlusSource(
            agents: { [weak self] in self?.plusAgents() },
            newChat: { [weak self] agent in self?.plusNewChat(agent) },
            machines: { [weak self] in self?.plusMachines() },
            newTerminal: { [weak self] hostID in self?.plusNewTerminal(onHost: hostID) },
            newTerminalSized: { [weak self] hostID, room in self?.plusNewTerminal(onHost: hostID, room: room) })
        // Card A911: each terminal of the dock is a tab with its own view,
        // and closing that tab closes the terminal.
        dock?.join(
            work: work, chat: chat, review: review,
            terminalView: { [weak self] terminalID in self?.terminalView(terminalID, self?.surface(of: terminalID)) },
            closeTerminal: { [weak self] terminalID in
                Task { await self?.closeTerminal(terminalID) }
            })
    }

    /// Where a forward to a port of a workspace goes (CONTRACTS-6.md
    /// 11.2): the address of the host with this device and its token.
    /// `nil` for the Local engine: its ports are on this Mac already.
    private func forwardTarget(_ hostID: String, _ workspaceID: String, _ port: UInt16) -> ForwardTarget? {
        guard let record = hosts[hostID]?.record, case .webSocket(let url) = record.endpoint else { return nil }
        // `forwardProblem` refused a host with no token before this is asked.
        guard let token = (try? tokens.token(forHost: hostID)) ?? nil, !token.isEmpty else { return nil }
        return ForwardTarget(socketURL: url, deviceID: record.deviceID, token: token, workspaceID: workspaceID, port: port)
    }

    /// Why no forward can go to a host: it is on the tailnet and has no
    /// token on this Mac (a forward with an empty token would open a dead
    /// page). `nil` for the Local engine and for a host with its token.
    func forwardProblem(_ hostID: String) -> String? {
        guard let record = hosts[hostID]?.record, case .webSocket = record.endpoint else { return nil }
        if let token = (try? tokens.token(forHost: hostID)) ?? nil, !token.isEmpty { return nil }
        return "\(record.name) has no token on this Mac. Pair it again."
    }

    // MARK: - Notifications, "Next Unread" and the host chip (cards A31 and A34)

    private func wireNotifier() {
        notifier.onOpen = { [weak self] chatID, workspaceID in
            self?.showChat(chatID, inWorkspace: workspaceID)
            NSApp?.activate(ignoringOtherApps: true)
            self?.host.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Shows a chat: its workspace is selected, and the chat in it.
    public func showChat(_ chatID: String, inWorkspace workspaceID: String) {
        guard let hostID = chat.hostID(ofWorkspace: workspaceID) else { return }
        chat.show(chatID, inWorkspace: workspaceID)
        work.show(workspaceID: workspaceID, onHost: hostID)
        chat.focusComposer()
    }

    /// True when "Next Unread" has a chat to show (the menu item is on).
    public var hasNextUnread: Bool {
        NextUnread.next(rail: chat.railDots(), currentChatID: chat.shown?.chatID) != nil
    }

    /// "Next Unread" (cmd-J): the next chat that needs the owner, then
    /// the unread ones, then the failed ones (CONTRACTS-6.md section 8).
    public func showNextUnread() {
        let rail = chat.railDots()
        guard let next = NextUnread.next(rail: rail, currentChatID: chat.shown?.chatID), let info = rail.first(where: { $0.id == next }) else {
            NSSound.beep()
            return
        }
        showChat(info.id, inWorkspace: info.workspaceID)
    }

    /// The menu of the host chip of the header: "Screen Sharing" for a
    /// host on the tailnet. `nil` for the Local engine: this Mac is the screen.
    /// `hostID` `nil`: the host of the chip.
    public func hostChipMenu(forHost hostID: String? = nil) -> NSMenu? {
        guard let hostID = hostID ?? host.model.headerHostID, let record = hosts[hostID]?.record else { return nil }
        return HostChipMenu.make(endpoint: record.endpoint) { [weak self] url in self?.openScreenSharing(url) }
    }

    private func showHostChipMenu(at chip: NSView) {
        guard let menu = fullHostChipMenu() else { return }
        chipMenu = menu
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: chip.bounds.maxY + 6), in: chip)
    }

    /// The usage sheet (card A32b) and the archive of a workspace (cards
    /// A30a, A30b and E45) are merged and wired.
    public static let usageIsBuilt = true
    public static let archiveIsBuilt = true

    /// Gives the keyboard to what the window shows: the terminal, when it
    /// is on the screen, else the composer of the chat.
    private func focusContent() {
        if let id = selectedTabID, let view = surface(of: id), view.window != nil {
            host.window?.makeFirstResponder(view)
        } else {
            chat.focusComposer()
        }
    }

    /// The app as people run it: the tokens of its hosts are in the Keychain.
    /// With `tokensFile`, for a try: the tokens are in that file. `dock`
    /// (card A911): the dock is the window in place of design 15's shell.
    public convenience init(config: AppConfig, tokensFile: URL? = nil, dock: DockAppHost? = nil) {
        if let tokensFile {
            // A try keeps what it remembers of its chats away from the
            // settings of the installed app.
            self.init(
                config: config, tokens: FileTokenStore(url: tokensFile), defaults: UserDefaults(suiteName: "dev.pitwall.try") ?? .standard,
                dock: dock)
        } else {
            self.init(config: config, tokens: KeychainTokenStore(service: AppModel.keychainService), dock: dock)
        }
    }

    // MARK: - Start and stop

    /// Starts the Local engine and connects to every host of the host file.
    public func start() async throws {
        let file = HostRecordFile(url: config.hostsFile)
        var records = try file.load()
        startDeviceRequests()
        let local = try await startLocalEngine(records.first { $0.isLocal })
        if let index = records.firstIndex(where: { $0.id == local.id }) {
            records[index] = local
        } else {
            records.insert(local, at: 0)
            try file.save(records)
        }
        order = records.map(\.id)
        presence.start()
        for record in records {
            try await connect(record)
        }
        render()
    }

    /// Ends every connection, then the Local engine. The terminals of the
    /// other hosts live on. The drafts of the chats are written first: the
    /// app may end before their timer fires (review finding 19).
    public func stop() async {
        chat.saveDrafts()
        stopping = true
        presence.stop()
        for id in order {
            guard let host = hosts[id] else { continue }
            await host.connection.stop()
            host.listener.cancel()
            host.chatListener.cancel()
            host.gitListener.cancel()
            host.deviceListener?.cancel()
        }
        hosts = [:]
        // Every forward ends when the app quits (CONTRACTS-6.md 11.2 rule 5).
        await review.stop()
        await engine.stop()
    }

    // MARK: - Quit (review finding 5)

    /// What the owner chose for the text of the editors that is not saved,
    /// when the app quits.
    public enum QuitChoice: Sendable {
        case keepEditing
        case save
        case discard
    }

    /// Asks the owner about the files whose text is not saved, when the app
    /// quits: each with the name of its workspace. A test sets its own.
    public var confirmQuit: @MainActor (_ files: [(path: String, workspace: String)]) -> QuitChoice = { files in
        let names = files.map { ($0.path as NSString).lastPathComponent }
        let alert = NSAlert()
        if files.count == 1 {
            alert.messageText = "Quit without saving \(names[0])?"
            alert.informativeText = "Your changes to this file in \(files[0].workspace) are not saved."
        } else {
            alert.messageText = "Quit without saving \(files.count) files?"
            alert.informativeText =
                "Your changes to these files are not saved:\n" + zip(names, files).map { "\($0) in \($1.workspace)" }.joined(separator: "\n")
        }
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: "Save and quit")
        alert.addButton(withTitle: "Quit without saving")
        switch alert.runModal() {
        case .alertSecondButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .keepEditing
        }
    }

    /// The saves of "Save and quit", until their answers came.
    private var quitSaves: Task<Void, Never>?

    /// The app is asked to quit: cmd-Q, or its window was closed. True:
    /// nothing is lost, and the app may `stop` and end.
    ///
    /// Text of an editor that is not saved, in any workspace, also one that
    /// is not on the screen, is asked about first. "Keep editing": false,
    /// and nothing changes. "Quit without saving": true. "Save and quit":
    /// false for now. Every such editor saves as its "Save" does, and once
    /// every one was written, `quitAgain` runs: the app quits then, with
    /// the connections still up until the last answer. A save that is not
    /// written keeps the app and the text: the workspace of that editor
    /// shows, with the reason in the editor.
    public func mayQuit(then quitAgain: @escaping @MainActor () -> Void) -> Bool {
        let unsaved = review.unsavedEditors
        guard !unsaved.isEmpty else { return true }
        let workspaces = work.hosts().flatMap { host in host.work.workspaces.map { (host.chip.id, $0) } }
        let files = unsaved.map { item in
            let workspace = workspaces.first { $0.0 == item.key.hostID && $0.1.workspaceID == item.key.workspaceID }?.1
            return (path: item.path, workspace: workspace.map(WorkspaceHeader.title) ?? "another workspace")
        }
        switch confirmQuit(files) {
        case .keepEditing:
            return false
        case .discard:
            return true
        case .save:
            // The saves of an earlier question quit the app when they are done.
            guard quitSaves == nil else { return false }
            quitSaves = Task {
                let failed = await review.saveUnsavedEditors()
                quitSaves = nil
                guard let failed else {
                    quitAgain()
                    return
                }
                notice("Pitwall did not quit: \((failed.path as NSString).lastPathComponent) was not saved")
                work.show(workspaceID: failed.key.workspaceID, onHost: failed.key.hostID)
            }
            return false
        }
    }

    /// Stops the Local engine and starts it again. Its terminals get a new
    /// shell and keep their history (CONTRACTS.md section 7.7).
    public func restartLocalEngine() async throws {
        guard let local = hosts.values.first(where: { $0.record.isLocal })?.record else { return }
        reviving = true
        defer { reviving = false }
        await engine.stop()
        _ = try await startLocalEngine(local)
    }

    private func startLocalEngine(_ record: HostRecord?) async throws -> HostRecord {
        var record = try await engine.start(record: record)
        // The socket is where this app starts the engine, whatever the file says.
        record.endpoint = .local(socketPath: LocalEngineConfig(enginePath: config.enginePath, toolPath: config.toolPath, root: config.localRoot).socketPath)
        return record
    }

    /// How the app reaches a host. A test gives a host in memory.
    var dialer: @MainActor (HostRecord) -> any TransportDialer = { record in
        switch record.endpoint {
        case .local(let socketPath): LocalSocketDialer(path: socketPath)
        case .webSocket(let url): WebSocketDialer(url: url)
        }
    }

    /// Tests only (card A713): the connection of a host, in place of one to its endpoint.
    var makeConnection: (@MainActor (HostRecord) -> Connection)?

    /// Connects one more host, after those of the start. For a test with a
    /// host in memory (`dialer`): the Local engine is not started.
    func addHost(_ record: HostRecord) async throws {
        try await connect(record)
        render()
    }

    /// Connects to a host. A test calls it with `makeConnection` set: a host in memory, no engine.
    func connect(_ record: HostRecord) async throws {
        if !order.contains(record.id) { order.append(record.id) }
        guard let token = try tokens.token(forHost: record.id) else {
            notice("\(record.name) has no token on this Mac. Pair it again.")
            return
        }
        let dialer = dialer(record)
        // A host takes only a client of its own build. The Local engine is
        // the one of this app. A remote host gets the same programs from the
        // same deploy, so its build is the build of this engine too.
        let build = await engine.build ?? ""
        let connection = makeConnection?(record) ?? Connection(dialer: dialer, credentials: Credentials(deviceID: record.deviceID, token: token, build: build))
        let id = record.id
        let listener = Task { [weak self] in
            for await event in connection.events {
                self?.handle(event, from: id)
            }
        }
        let chatListener = Task { [weak self] in
            for await event in connection.chatEvents {
                self?.chat.receive(event, from: id)
                // A new session of the chat on the screen can have other tools (11.3).
                if case .event(let chatID, let agentEvent) = event, case .sessionStarted? = agentEvent.body {
                    self?.sessionStarted(chatID)
                }
            }
        }
        let gitListener = Task { [weak self] in
            for await event in connection.gitEvents {
                self?.review.receive(event, from: id)
            }
        }
        var host = Host(
            record: record, connection: connection, listener: listener, chatListener: chatListener, gitListener: gitListener, tools: ToolsStore())
        // The device tool is for the hosts on the tailnet: the Local engine
        // refuses it on its local socket (CONTRACTS-4.md 14.2 rule 3).
        if !record.isLocal {
            let switches = deviceSwitches(of: record)
            await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: record.firstHostID ?? "")
            if let devices { perform(devices.setSwitches(switches, hostRecord: id), host: id) }
            host.deviceListener = Task { [weak self] in
                for await event in connection.deviceEvents {
                    self?.handle(event, from: id)
                }
            }
        }
        hosts[id] = host
        await connection.start()
        if !record.isLocal {
            warnWhenUnreachable(id)
        }
    }

    // MARK: - What a connection tells

    private func handle(_ event: ConnectionEvent, from hostID: String) {
        guard var host = hosts[hostID] else { return }
        switch event {
        case .state(let state):
            host.connectionState = state
            if state == .ready { host.failure = nil }
            hosts[hostID] = host
            if state == .ready { review.reconnected(hostID) }
            if state != .ready {
                presence.hostGone(hostID)
                // The reason of the last failure, for the "+" menu.
                let (connection, name) = (host.connection, host.record.name)
                Task { [weak self] in
                    var failure = await connection.lastFailure
                    // The "+" menu says which side to update (CONTRACTS-7.md 2.2).
                    if state == .rejected(.updateRequired) { failure = Self.updateText(await connection.lastReject, hostName: name) }
                    guard let self, var current = self.hosts[hostID], current.failure != failure else { return }
                    current.failure = failure
                    self.hosts[hostID] = current
                    self.render()
                }
            }
            if case .rejected(let code) = state {
                rejected(hostID, code)
            }
            if state == .disconnected, host.record.isLocal {
                reviveLocalEngine(host.record)
            }
        case .welcome(let welcome):
            host.record = firstWelcome(welcome, of: host)
            hosts[hostID] = host
            connections[hostID, default: 0] += 1
            presence.hostReady(hostID, version: welcome.protocol)
        case .host(let message):
            let (effect, change) = HostStore.reduce(&host.state, message, tools: host.tools)
            if effect == .subscribeAgain {
                // The connection follows the `host` stream by itself: a gap
                // there ends with a new snapshot at the next connection.
                notice("\(host.record.name): an event of the terminal list is missing")
            }
            WorkStore.reduce(&host.work, message)
            PortsStore.reduce(&host.ports, message)
            hosts[hostID] = host
            // A snapshot after a start or a reconnect: what changed while
            // the app did not look notifies nothing (CONTRACTS-6.md section 8).
            if case .resumeReset? = message.body { notifier.reset() }
            chat.receive(message, from: hostID)
            followTerminals(of: hostID)
            if case .resumeReset(let reset)? = message.body { hostStream(of: hostID, epoch: reset.epoch) }
            for terminal in hosts[hostID]?.state.terminals ?? [] {
                if case .exited = terminal.state {
                    forgetSize(terminal.id)
                } else {
                    hostSize(terminal.id, TerminalSizeRule.Size(cols: terminal.cols, rows: terminal.rows))
                }
            }
            if let change { toolsChanged(change, onHost: hostID) }
        case .terminalReset(let terminalID, let cols, let rows):
            views.surface(for: terminalID).reset(cols: cols, rows: rows)
            hostSize(terminalID, TerminalSizeRule.Size(cols: cols, rows: rows))
        case .terminalOutput(let terminalID, let bytes):
            views.surface(for: terminalID).feed(bytes)
            return
        case .terminalCatchingUp(let terminalID, let behind):
            if behind {
                host.catchingUp.insert(terminalID)
                hosts[hostID] = host
            } else {
                // The snapshot was drawn at the size of the host. Now the
                // view takes the size of its frame, and the size goes out
                // one time, below. A view that keeps the size of another
                // device keeps it (CONTRACTS-7.md 11.4).
                becameCurrent(terminalID, onHost: hostID)
                let surface = views.surface(for: terminalID)
                if let sized = sizing[terminalID], sized.rule.yielded {
                    surface.takeHostSize(cols: sized.host.cols, rows: sized.host.rows)
                } else {
                    surface.fit()
                }
                host.catchingUp.remove(terminalID)
                hosts[hostID] = host
                // Not only when the view saw a change: the view may have
                // changed its size while the connection was down
                // (CONTRACTS.md section 12). The rule sends the view's size
                // unless the host has it already, or will have it.
                if sizing[terminalID]?.rule.yielded != true {
                    frameChanged(terminalID, cols: surface.cols, rows: surface.rows)
                }
            }
        case .terminalClosed(let terminalID):
            host.watched.remove(terminalID)
            host.catchingUp.remove(terminalID)
            forgetSize(terminalID)
            hosts[hostID] = host
        case .terminalStreamFailed(let terminalID, _, let message):
            notice("\(host.record.name): the stream of terminal \(terminalID.prefix(8)) stopped: \(message)")
        case .notice(_, let text):
            notice(text)
        }
        pairing.receive(event, fromHost: hostID)
        render()
    }

    /// Watches every terminal of the host, and lets go of the ones that are gone.
    private func followTerminals(of hostID: String) {
        guard var host = hosts[hostID] else { return }
        let now = Set(host.state.terminals.map(\.id))
        let connection = host.connection
        for terminalID in now.subtracting(host.watched) {
            let surface = views.surface(for: terminalID)
            surface.onInput = { [weak self] bytes in self?.input(bytes, to: terminalID) }
            surface.onResize = { [weak self] cols, rows in self?.frameChanged(terminalID, cols: cols, rows: rows) }
            surface.onOwnerUsed = { [weak self] in self?.ownerUsed(terminalID) }
            host.catchingUp.insert(terminalID)
            Task { await connection.watchTerminal(terminalID) }
        }
        for terminalID in host.watched.subtracting(now) {
            host.catchingUp.remove(terminalID)
            forgetSize(terminalID)
            Task { await connection.unwatchTerminal(terminalID) }
        }
        host.watched = now
        hosts[hostID] = host
        views.keep(only: Set(hosts.values.flatMap(\.watched)))
        // A login tab that closed: the agent is checked again (card A42).
        chat.terminalsListed(now, onHost: hostID)
    }

    /// The connection to the Local engine is down. When its process is gone
    /// (a crash, or someone ended it), the app starts it again: its
    /// terminals get a new shell and keep their history. At most one start
    /// every 2 seconds, so an engine that ends at once is not started in a loop.
    private func reviveLocalEngine(_ record: HostRecord) {
        guard !stopping, !reviving, ContinuousClock.now - lastRevival >= .seconds(2) else { return }
        reviving = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.reviving = false }
            guard !(await self.engine.isRunning), !self.stopping else { return }
            self.lastRevival = ContinuousClock.now
            do {
                _ = try await self.startLocalEngine(record)
            } catch {
                self.notice("The Local engine did not start again: \(error)")
            }
        }
    }

    /// A host refused this client. For the Local engine with a token that it
    /// does not know (its folder was removed), the app makes a new token one
    /// time. Every other case waits for the owner.
    private func rejected(_ hostID: String, _ code: PWRejectCode) {
        guard var host = hosts[hostID] else { return }
        guard host.record.isLocal, code == .unknownDevice, !host.tokenRenewed else {
            guard code == .updateRequired else {
                notice("\(host.record.name) refused this Mac: \(code)")
                return
            }
            // Which side is too old: the range of the reject (CONTRACTS-7.md 2.2).
            let (connection, name) = (host.connection, host.record.name)
            Task { [weak self] in self?.notice(Self.updateText(await connection.lastReject, hostName: name)) }
            return
        }
        host.tokenRenewed = true
        hosts[hostID] = host
        let record = host.record
        Task { [weak self] in
            guard let self else { return }
            do {
                await host.connection.stop()
                host.listener.cancel()
                host.chatListener.cancel()
                host.gitListener.cancel()
                host.deviceListener?.cancel()
                try self.tokens.setToken(nil, forHost: record.id)
                await self.engine.stop()
                let fresh = try await self.startLocalEngine(record)
                try await self.connect(fresh)
                self.hosts[hostID]?.tokenRenewed = true
            } catch {
                self.notice("The Local engine did not start again: \(error)")
            }
            self.render()
        }
    }

    // MARK: - What the person does

    private func handle(_ action: ShellAction) {
        switch action {
        case .selectTab(let id):
            select(id)
        case .addTab:
            addTab()
        case .toggleDrawer(let kind):
            drawer = drawer == kind ? nil : kind
            render()
            // With a chat in the middle, the keyboard follows the Terminal drawer.
            if chat.showsChat { focusContent() }
        case .closeDrawer:
            drawer = nil
            render()
            if chat.showsChat { focusContent() }
        case .selectRailItem(let id):
            work.railClick(id)
        case .railButton:
            work.toggleList()
        case .search:
            break
        }
    }

    /// The "+" of the tab bar. With a workspace selected: a terminal in that
    /// workspace. Else, with one machine, a terminal there, and with more,
    /// the menu of the machines.
    /// Opens or closes the list of the workspaces (the menu item "Workspaces",
    /// the button at the bottom of the rail).
    public func toggleWorkspaceList() {
        // The dock's list is always open: its tab comes forward (card A911).
        if let dock {
            dock.showWorkspaces()
            return
        }
        work.toggleList()
    }

    public func addTab() {
        if let selected = work.selected {
            Task { try? await self.newTerminal(onHost: selected.hostID, workspaceID: selected.workspace.workspaceID) }
            return
        }
        let inputs = tabInputs()
        if inputs.count <= 1 {
            // One machine: no menu. While it is not connected, nothing opens.
            guard let only = inputs.first, only.connection == .ready else {
                NSSound.beep()
                return
            }
            Task { try? await self.newTerminal(onHost: only.chip.id) }
            return
        }
        let menu = TerminalTabs.newTerminalMenu(hosts: inputs) { [weak self] hostID in
            Task { try? await self?.newTerminal(onHost: hostID) }
        }
        // Design 15's shell is a view; the dock's menu goes into the content of its window.
        guard let view = host as? NSView ?? host.window?.contentView else { return }
        let place = view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        menu.popUp(positioning: nil, at: place, in: view)
    }

    // MARK: The "+" of the dock (card A913)

    /// The agents of a new chat in the selected workspace, the one that "+"
    /// takes first. `nil` with no workspace, or one that is not ready.
    private func plusAgents() -> [DockPlusSource.Agent]? {
        guard let selected = work.selected, selected.workspace.state == .ready else { return nil }
        let hostID = selected.hostID
        let lines = AgentChoices.lines(
            agents: chat.agents(onHost: hostID), statuses: chat.part5.statuses[hostID] ?? [:], hostName: hosts[hostID]?.record.name ?? "")
        let first = chat.agentForNewChat(inWorkspace: selected.workspace.workspaceID, onHost: hostID, chosen: nil)
        let agents = lines.map { DockPlusSource.Agent(id: $0.id, name: $0.name, isBlocked: $0.isBlocked) }
        return agents.filter { $0.id == first } + agents.filter { $0.id != first }
    }

    private func plusNewChat(_ agent: String?) {
        guard let selected = work.selected else { return }
        Task { await self.chat.newChat(inWorkspace: selected.workspace.workspaceID, onHost: selected.hostID, agent: agent) }
    }

    /// The machines of a new terminal, as ⌘T: with a workspace, its own
    /// machine (and it must be ready); else every machine. `nil`: none.
    private func plusMachines() -> [DockPlusSource.Machine]? {
        let inputs = tabInputs()
        let machines = inputs.map {
            DockPlusSource.Machine(
                id: $0.chip.id, name: $0.chip.name, colorHex: $0.chip.colorHex, isConnected: $0.connection == .ready,
                reason: TerminalTabs.reason(for: $0))
        }
        if let selected = work.selected {
            guard selected.workspace.state == .ready else { return nil }
            return machines.filter { $0.id == selected.hostID }
        }
        return machines.isEmpty ? nil : machines
    }

    /// `room` is the place of the tab that the terminal lands in, when the
    /// "+" knows it (the dock's group).
    private func plusNewTerminal(onHost hostID: String, room: CGSize? = nil) {
        let workspaceID = work.selected?.hostID == hostID ? work.selected?.workspace.workspaceID ?? "" : ""
        let size = room.flatMap { SwiftTermSurface.grid(fitting: $0, webLook: true) }
        Task { try? await self.newTerminal(onHost: hostID, workspaceID: workspaceID, size: size) }
    }

    /// The size that a new terminal will have when nothing says it: the
    /// grid of the terminal in front, which the new one replaces in the same
    /// place (design 15's slot). `nil` with no such view: the host's default.
    private func shownTerminalSize() -> TerminalSizeRule.Size? {
        guard let id = shownTerminalID, let surface = surface(of: id), surface.window != nil else { return nil }
        let size = surface.fittedSize
        return size.cols >= Limits.minTerminalSize && size.rows >= Limits.minTerminalSize ? size : nil
    }

    /// Opens a terminal on a host and selects its tab. Returns its ID. With
    /// `workspaceID`, the terminal starts in the folder of that workspace,
    /// with its environment (CONTRACTS-2.md section 3.4). It opens at `size`,
    /// the size of the tab it lands in, so its first prompt is drawn once;
    /// with no `size`, at the size of the terminal in front, else the host's
    /// default.
    @discardableResult
    public func newTerminal(
        onHost hostID: String, folder: String = "", workspaceID: String = "", size: TerminalSizeRule.Size? = nil
    ) async throws -> String {
        guard let host = hosts[hostID] else { throw AppError.noSuchHost(hostID) }
        var open = PWOpenTerminal()
        open.folder = folder
        open.workspaceID = workspaceID
        if let size = size ?? shownTerminalSize(),
            (Limits.minTerminalSize...Limits.maxTerminalSize).contains(size.cols),
            (Limits.minTerminalSize...Limits.maxTerminalSize).contains(size.rows)
        {
            open.cols = UInt32(size.cols)
            open.rows = UInt32(size.rows)
        }
        let sized = open.cols > 0
        if sized { sizedOpensInFlight += 1 }
        let result: PWCommandResult
        do {
            result = try await host.connection.run(.openTerminal(open))
        } catch {
            if sized { settleHeldFrames(opened: nil) }
            throw error
        }
        var openedID: String?
        if case .terminal(let info)? = Optional(result.result) { openedID = info.terminalID }
        if sized { settleHeldFrames(opened: openedID) }
        switch result.result {
        case .terminal(let info):
            if sized { openedAtSize.insert(info.terminalID) }
            openedTabID = info.terminalID
            render()
            return info.terminalID
        case .error(let error):
            notice("\(host.record.name) did not open a terminal: \(error.message)")
            throw AppError.host(error.message)
        default:
            throw AppError.host("an answer with no terminal")
        }
    }

    /// How long a host on the tailnet may take until it is ready, before the
    /// person is told. A test makes it short.
    var unreachableNoticeAfter: TimeInterval = Limits.handshakeTimeout

    /// One notice for a host on the tailnet that is not ready in time, with
    /// the error of the socket and what a person can check. Found in step I2
    /// and again on 12 Nov: macOS blocked the app bundle (App Transport
    /// Security), and the app showed nothing.
    private func warnWhenUnreachable(_ hostID: String) {
        let wait = unreachableNoticeAfter
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !self.stopping, let host = self.hosts[hostID] else { return }
            switch host.connectionState {
            case .ready, .rejected: return
            default: break
            }
            let failure = await host.connection.lastFailure
            self.chat.showNotice(
                "\(host.record.name) does not answer\(failure.map { " (\($0))" } ?? ""). Check that Tailscale is connected on both Macs."
            )
            self.notice(
                "\(host.record.name) does not answer\(failure.map { " (\($0))" } ?? ""). Check that Tailscale is connected on both Macs, and that the engine runs there (pitwall doctor)."
            )
        }
    }

    /// The Keychain service of the tokens of the hosts.
    public static let keychainService = "dev.pitwall.hosts"

    /// For a try by a script: waits until the host of that name is ready (at
    /// most 15 seconds) and opens a terminal there.
    @discardableResult
    public func openTerminal(onHostNamed name: String) async throws -> String {
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            if let host = hosts.values.first(where: { $0.record.name == name }), host.connectionState == .ready, host.state.epoch != nil {
                return try await newTerminal(onHost: host.record.id)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AppError.host("\(name) was not ready in 15 seconds")
    }

    /// For a try by a script: adds the folder at `path` as a project of the
    /// Local engine. With `newWorkspace` it also makes one workspace there,
    /// waits until it is ready (at most 60 seconds) and opens a terminal in it.
    public func openProject(atPath path: String, newWorkspace: Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while !hosts.values.contains(where: { $0.record.isLocal && $0.connectionState == .ready && $0.state.epoch != nil }) {
            guard ContinuousClock.now < deadline else { throw AppError.host("the Local engine was not ready in 15 seconds") }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let hostID = hosts.values.first(where: { $0.record.isLocal })?.record.id else { return }
        let projectID = try await work.openProject(atPath: path, onHost: hostID)
        guard newWorkspace else { return }
        guard let workspaceID = await work.newWorkspace(projectID: projectID, onHost: hostID) else {
            throw AppError.host(lastNotice ?? "no workspace was made")
        }
        let ready = ContinuousClock.now + .seconds(60)
        while work.selected?.workspace.state != .ready {
            guard ContinuousClock.now < ready, work.selected?.workspace.state != .failed else {
                throw AppError.host("the workspace was not ready: \(work.selected?.workspace.error.message ?? "60 seconds are over")")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await newTerminal(onHost: hostID, workspaceID: workspaceID)
    }

    /// At the start of the app: one terminal on the Local engine when no
    /// terminal exists, so the window is not empty. It waits for the
    /// connection, at most 10 seconds.
    public func openFirstTerminal() async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let local = hosts.values.first(where: { $0.record.isLocal }), local.connectionState == .ready, local.state.epoch != nil {
                if local.state.terminals.isEmpty {
                    _ = try? await newTerminal(onHost: local.record.id)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Stops the processes of a terminal and removes its tab.
    public func closeTerminal(_ terminalID: String) async {
        guard let host = hosts.values.first(where: { $0.watched.contains(terminalID) }) else { return }
        var close = PWCloseTerminal()
        close.terminalID = terminalID
        do {
            let result = try await host.connection.run(.closeTerminal(close))
            if case .error(let error) = result.result {
                notice("\(host.record.name) did not close the terminal: \(error.message)")
            }
        } catch {
            notice("\(host.record.name) did not close the terminal: \(error)")
        }
    }

    public func select(_ terminalID: String) {
        selectedTabID = terminalID
        render()
    }

    /// The tab after the selected one (`offset` 1) or before it (-1), around the ends.
    public func selectNeighbor(_ offset: Int) {
        let tabs = host.model.tabs
        guard !tabs.isEmpty else { return }
        let at = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        select(tabs[(at + offset + tabs.count) % tabs.count].id)
    }

    /// The terminal ID of the selected tab.
    public var selectedTerminalID: String? { selectedTabID }

    /// The view of a terminal that has a tab.
    public func surface(of terminalID: String) -> SwiftTermSurface? {
        views.terminalIDs.contains(terminalID) ? views.surface(for: terminalID) : nil
    }

    /// Copies the selection of the selected terminal.
    public func copySelection() {
        guard let id = selectedTabID else { return }
        surface(of: id)?.copySelection()
    }

    /// Pastes the text of the pasteboard into the selected terminal.
    public func paste(from pasteboard: NSPasteboard = .general) {
        guard let id = selectedTabID, let text = pasteboard.string(forType: .string) else { return }
        surface(of: id)?.paste(text)
    }

    /// Copies the selection of the selected terminal. False with no selection.
    @discardableResult
    public func copySelection(to pasteboard: NSPasteboard) -> Bool {
        guard let id = selectedTabID else { return false }
        return surface(of: id)?.copySelection(to: pasteboard) ?? false
    }

    public func selectAll() {
        guard let id = selectedTabID else { return }
        surface(of: id)?.selectAll()
    }

    /// The Mac woke up, or the app came to the front: every connection finds
    /// out now if its socket is dead (CONTRACTS.md section 4.3).
    public func probeConnections() {
        for host in hosts.values {
            Task { await host.connection.probe() }
        }
    }

    private func input(_ bytes: Data, to terminalID: String) {
        guard let host = hosts.values.first(where: { $0.watched.contains(terminalID) }) else { return }
        Task { await host.connection.sendInput(bytes, to: terminalID) }
    }

    private func resize(_ terminalID: String, cols: Int, rows: Int) {
        guard let host = hosts.values.first(where: { $0.watched.contains(terminalID) }),
            host.connectionState == .ready,
            !host.catchingUp.contains(terminalID),
            (Limits.minTerminalSize...Limits.maxTerminalSize).contains(cols),
            (Limits.minTerminalSize...Limits.maxTerminalSize).contains(rows)
        else { return }
        var resize = PWResizeTerminal()
        resize.terminalID = terminalID
        resize.cols = UInt32(cols)
        resize.rows = UInt32(rows)
        Task { _ = try? await host.connection.run(.resizeTerminal(resize)) }
    }

    // MARK: - The size of a terminal with two viewers (card A713, CONTRACTS-7.md 11.4)

    /// The size rule of a watched terminal, and the last size that its host told.
    private struct TerminalSizing {
        var rule: TerminalSizeRule
        var host: TerminalSizeRule.Size
        /// The number of the connection at which the stream last became current.
        var connection = -1
        /// The grid that the frame gave while the connection was down.
        var frameWhileDown: TerminalSizeRule.Size?
    }

    private var sizing: [String: TerminalSizing] = [:]
    /// The `resize_terminal` commands of each terminal that wait for their answer.
    private var resizesWaiting: [String: Int] = [:]
    /// The welcomes of each host: the number of its connection.
    private var connections: [String: Int] = [:]
    /// The epoch of each host's `host` stream: the start count of its engine.
    private var engineStarts: [String: UInt32] = [:]

    /// A snapshot of the `host` stream. Another epoch: the engine started
    /// again, and may have come back at older sizes. The next size of each
    /// terminal counts as known, as at a first watch, so the Mac sends its
    /// own size as it always did.
    private func hostStream(of hostID: String, epoch: UInt32) {
        if let known = engineStarts[hostID], known != epoch {
            for terminal in hosts[hostID]?.state.terminals ?? [] { forgetSize(terminal.id) }
        }
        engineStarts[hostID] = epoch
    }

    /// The rule of a terminal starts again, and its banner goes.
    private func forgetSize(_ terminalID: String) {
        sizing[terminalID] = nil
        openedAtSize.remove(terminalID)
        if views.terminalIDs.contains(terminalID) { views.surface(for: terminalID).isYielded = false }
    }

    /// The stream of a terminal became current. On a new connection the
    /// sizes on their way are gone, unless their commands still wait (the
    /// connection sends those again); a stream reset on the same connection
    /// keeps them. A frame changed while the connection was down counts now.
    private func becameCurrent(_ terminalID: String, onHost hostID: String) {
        guard var sized = sizing[terminalID] else { return }
        let wasYielded = sized.rule.yielded
        var size: TerminalSizeRule.Size?
        let connection = connections[hostID, default: 0]
        if sized.connection != connection {
            sized.connection = connection
            if resizesWaiting[terminalID, default: 0] == 0 { size = sized.rule.becameCurrent() }
        }
        if let frame = sized.frameWhileDown {
            sized.frameWhileDown = nil
            size = sized.rule.frameChanged(fitted: frame) ?? size
        }
        sizing[terminalID] = sized
        if let size { sendSize(terminalID, size) }
        obey(terminalID, wasYielded: wasYielded, take: nil)
    }

    /// Sends a size that the rule gave, also while the stream catches up.
    private func sendSize(_ terminalID: String, _ size: TerminalSizeRule.Size) {
        guard let connection = hosts.values.first(where: { $0.watched.contains(terminalID) })?.connection else { return }
        var resize = PWResizeTerminal()
        resize.terminalID = terminalID
        resize.cols = UInt32(size.cols)
        resize.rows = UInt32(size.rows)
        resizesWaiting[terminalID, default: 0] += 1
        Task { [weak self] in
            _ = try? await connection.run(.resizeTerminal(resize))
            self?.resizesWaiting[terminalID, default: 1] -= 1
        }
    }

    /// A size of a terminal from its host: its record on the `host` stream,
    /// or the size of a reset. Only a change is news for the rule. The first
    /// size is not: the Mac then sends its own size, as it always did (11.1).
    private func hostSize(_ terminalID: String, _ size: TerminalSizeRule.Size) {
        guard var sized = sizing[terminalID] else {
            var rule = TerminalSizeRule(fitted: size)
            _ = rule.hostSize(size)
            sizing[terminalID] = TerminalSizing(rule: rule, host: size)
            return
        }
        guard sized.host != size else { return }
        sized.host = size
        let wasYielded = sized.rule.yielded
        let take = sized.rule.hostSize(size)
        sizing[terminalID] = sized
        obey(terminalID, wasYielded: wasYielded, take: take ? size : nil)
    }

    /// The terminals that were opened with a size (`newTerminal`) and whose view is not in a window yet.
    private var openedAtSize: Set<String> = []
    /// How many opens with a size wait for their answer, and the grids that
    /// views without a window told meanwhile.
    private var sizedOpensInFlight = 0
    private var heldFrames: [String: TerminalSizeRule.Size] = [:]

    /// An open with a size is answered. The view of the terminal that it
    /// opened keeps no stand-in grid; the views of others tell theirs now.
    private func settleHeldFrames(opened: String?) {
        sizedOpensInFlight -= 1
        guard sizedOpensInFlight == 0 else { return }
        let held = heldFrames
        heldFrames = [:]
        for (id, grid) in held where id != opened {
            frameChanged(id, cols: grid.cols, rows: grid.rows)
        }
    }

    /// The frame of a view gave it a new grid.
    private func frameChanged(_ terminalID: String, cols: Int, rows: Int) {
        // A terminal opened at the size of its tab: until its view is in a
        // window, the grid of the view is a stand-in (the size of a view
        // nobody placed), and sending it would make the shell draw its
        // prompt again for nothing. The view's place tells the real size.
        // While an open is on its way the terminal is not known yet: the
        // frame waits for the answer (`newTerminal`).
        if openedAtSize.contains(terminalID) {
            guard views.terminalIDs.contains(terminalID), views.surface(for: terminalID).window != nil else { return }
            openedAtSize.remove(terminalID)
        } else if sizedOpensInFlight > 0, views.terminalIDs.contains(terminalID), views.surface(for: terminalID).window == nil {
            heldFrames[terminalID] = TerminalSizeRule.Size(cols: cols, rows: rows)
            return
        }
        guard var sized = sizing[terminalID] else { return resize(terminalID, cols: cols, rows: rows) }
        let grid = TerminalSizeRule.Size(cols: cols, rows: rows)
        // A drag while the connection is down would queue a burst of sizes:
        // the last one counts when the stream is current again.
        guard hosts.values.first(where: { $0.watched.contains(terminalID) })?.connectionState == .ready else {
            sized.frameWhileDown = grid
            sizing[terminalID] = sized
            return
        }
        let wasYielded = sized.rule.yielded
        let size = sized.rule.frameChanged(fitted: grid)
        sizing[terminalID] = sized
        if let size { sendSize(terminalID, size) }
        obey(terminalID, wasYielded: wasYielded, take: nil)
    }

    /// The owner clicked or typed into a view, or clicked its banner.
    private func ownerUsed(_ terminalID: String) {
        guard var sized = sizing[terminalID] else { return }
        let wasYielded = sized.rule.yielded
        let size = sized.rule.ownerUsed()
        sizing[terminalID] = sized
        if let size { sendSize(terminalID, size) }
        obey(terminalID, wasYielded: wasYielded, take: nil)
    }

    /// The view does what the rule answered: it takes the host's size, or,
    /// when it stops yielding, the grid of its own frame again (11.4, the
    /// fourth change). The banner shows while it yields.
    private func obey(_ terminalID: String, wasYielded: Bool, take: TerminalSizeRule.Size?) {
        guard let yielded = sizing[terminalID]?.rule.yielded else { return }
        let surface = views.surface(for: terminalID)
        surface.isYielded = yielded
        if let take {
            surface.takeHostSize(cols: take.cols, rows: take.rows)
        } else if wasYielded, !yielded {
            surface.fit()
        }
    }

    // MARK: - The model of the shell

    private func workHosts() -> [WorkHost] {
        order.compactMap { id in
            guard let host = hosts[id] else { return nil }
            let record = host.record
            return WorkHost(
                chip: HostChip(id: record.id, name: record.name, shortName: record.shortName, colorHex: record.colorHex), work: host.work)
        }
    }

    func tabInputs() -> [HostTabsInput] {
        order.compactMap { id in
            guard let host = hosts[id] else { return nil }
            let record = host.record
            return HostTabsInput(
                chip: HostChip(id: record.id, name: record.name, shortName: record.shortName, colorHex: record.colorHex),
                isLocal: record.isLocal, connection: host.connectionState, state: host.state, catchingUp: host.catchingUp,
                failure: host.failure)
        }
    }

    /// Builds the model of the shell from the stores and shows the view of
    /// the selected tab.
    private func render() {
        // Card A911. The list of workspaces lives in a tab of the dock: a
        // choice closes it, as in design 15, and it opens again at once.
        if dock != nil, !work.isListOpen {
            work.toggleList()
            return
        }
        let inputs = tabInputs()
        // The tab bar shows the terminals of the selected workspace. With no
        // workspace: the terminals that belong to none.
        let workspace = work.selected
        let workspaceID = workspace?.workspace.workspaceID ?? ""
        // The chat of the workspace fills the middle (card A23): its
        // terminals are in the Terminal drawer then.
        chat.follow()
        review.follow()
        // A terminal of `open_agent_login` belongs to no workspace: it shows
        // in every one while it is open (card A42).
        let shown = inputs.map { input in
            var input = input
            input.state.terminals.removeAll { $0.workspaceID != workspaceID && !chat.isAgentTerminal($0.id) }
            return input
        }
        // A terminal that the host named ("Setup", "GitHub login") shows that name.
        let names = Dictionary(
            shown.flatMap(\.state.terminals).filter { !$0.name.isEmpty }.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let tabs = TerminalTabs.tabs(for: shown).map { tab in
            var tab = tab
            if let name = names[tab.id] { tab.title = name }
            return tab
        }
        // The terminal "Setup" of a workspace shows by itself one time: the
        // owner sees what the setup command prints.
        if let setup = workspace?.workspace.setupTerminalID, !setup.isEmpty, tabs.contains(where: { $0.id == setup }), !setupsShown.contains(setup) {
            setupsShown.insert(setup)
            if chat.showsChat { openedTabID = setup }
        }
        // A terminal that was just opened is selected before the list of
        // its host holds it: the event of the list comes a moment later.
        if let opened = openedTabID, tabs.contains(where: { $0.id == opened }) {
            selectedTabID = opened
            openedTabID = nil
            // Behind a chat it would open unseen.
            if chat.showsChat { drawer = .terminal }
        }
        if !tabs.contains(where: { $0.id == selectedTabID }) {
            // Back in a workspace: the tab that was selected there last.
            selectedTabID = tabs.first { $0.id == lastTabs[workspaceID] }?.id ?? tabs.last?.id
        }
        lastTabs[workspaceID] = selectedTabID
        let selected = tabs.first { $0.id == selectedTabID }
        let terminal = hosts.values.flatMap(\.state.terminals).first { $0.id == selectedTabID }
        let base = ShellModel(
            title: selected?.title ?? "Pitwall",
            subtitle: terminal?.folder ?? "",
            hosts: inputs.map(\.chip),
            headerHostID: selected?.hostID ?? inputs.first?.chip.id,
            // A host with no workspace yet: the rail shows the machines.
            rail: inputs.isEmpty
                ? []
                : [
                    RailGroup(
                        items: inputs.map { input in
                            RailItem(
                                id: input.chip.id, label: input.chip.name, colorHex: input.chip.colorHex,
                                selected: input.chip.id == selected?.hostID, pulses: false)
                        })
                ],
            railButtonLabel: "P",
            tabs: tabs,
            selectedTabID: selected?.id,
            drawer: drawer)
        // The rail of the workspaces and the header of the selected one,
        // then the dots of the agents and the header of a chat.
        let model = review.decorate(chat.decorate(work.decorate(base), railHostID: work.currentHostID))
        // The shell builds its views again, and the terminal leaves the
        // window for a moment. It keeps the keyboard when it had it: the
        // steps of a new workspace change the model while the owner types.
        let shownView = shownTerminalID.flatMap { surface(of: $0) }
        let hadKeyboard = shownView.map { (host.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } ?? false
        if host.model != model {
            host.model = model
        }
        // The dock has every drawer as a tab: a drawer only brings its tab
        // forward once, and the next ask does it again.
        if dock != nil { drawer = nil }
        work.render()
        chat.render()
        if host.shownDrawers.contains(.tools), let shown = chat.shown, toolsAsked != shown.chatID {
            readChatTools()
        }
        review.render()
        usage.render()
        archive.render()
        renderOrganizationTabs()
        renderServersSheet()
        pairing.render()
        // The count of the rail and the notifications, from the dots of now.
        let dots = chat.railDots()
        host.unreadCount = NextUnread.count(rail: dots)
        notifier.update(current: dots, onScreenChatID: chat.shown?.chatID, appActive: appIsActive(), now: Date())
        presence.chatInFront(chat.shown)
        if hadKeyboard, let shownView, shownView.window != nil {
            host.window?.makeFirstResponder(shownView)
        }
        let view = selected.flatMap { surface(of: $0.id) }
        loginViews = loginViews.filter { chat.isAgentTerminal($0.key) }
        if shownTerminalID != selected?.id {
            shownTerminalID = selected?.id
            host.setTerminalView(terminalView(selected?.id, view))
            // Under an open sheet the keyboard stays with the sheet. A
            // terminal in a closed drawer is not on the screen.
            if let view, view.window != nil, work.sheet == nil, !chat.hasSheet, !pairing.hasSheet {
                host.window?.makeFirstResponder(view)
            }
        }
        onChange?()
    }

    /// The "Setup" terminals that showed by themselves already.
    private var setupsShown: Set<String> = []
    /// Card A42: the terminals of `open_agent_login` with their line.
    private var loginViews: [String: LoginTerminalView] = [:]

    /// The view of a terminal in the slot: a terminal of `open_agent_login`
    /// has its line above it (CONTRACTS-5.md 18.5).
    private func terminalView(_ terminalID: String?, _ surface: NSView?) -> NSView? {
        guard let terminalID, let surface, let line = chat.loginLine(ofTerminal: terminalID) else { return surface }
        if let known = loginViews[terminalID], known.terminal === surface { return known }
        let view = LoginTerminalView(terminal: surface, line: line)
        loginViews[terminalID] = view
        return view
    }

    /// Card A42. The agents sheet of the host whose work the window shows:
    /// the menu of the app (CONTRACTS-5.md 18.4). Not while another sheet
    /// is over the window.
    public func openAgentsSheet() {
        let otherSheet = work.sheet != nil || review.hasSheet || usage.hasSheet || archive.hasSheet || serversSheet != nil
        guard !otherSheet, let hostID = work.currentHostID ?? order.first else {
            NSSound.beep()
            return
        }
        chat.openAgentsSheet(onHost: hostID)
    }
    private var shownTerminalID: String?
    /// The tab that was selected last in each workspace. The key "" is for
    /// the terminals of no workspace.
    private var lastTabs: [String: String] = [:]

    /// Called after each change of the model. For tests.
    public var onChange: (@MainActor () -> Void)?

    // MARK: Part 4 (card A408)

    /// Opens the login page of an outside server (8.5). A test sets its own.
    public var openLoginPage: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Posts a notification of the device tool (14.4 rules 6 and 7). A test sets its own.
    public var postDeviceNotice: @MainActor (String) -> Void = { AppModel.postSystemNotice($0) }
    /// The list of the chat on the screen, as its host gave it last.
    private var chatTools: (chatID: String, tools: PWChatTools)?
    /// The chat whose list was asked last for the Tools drawer.
    private var toolsAsked: String?
    /// The chats whose list is being read, and those to read once more.
    private var toolsReading: Set<String> = []
    private var toolsReadAgain: Set<String> = []
    /// The rows that the owner changed since the Tools drawer opened, and
    /// the chat they were changed in: another chat never shows them.
    private var toolsChanged = ChangedToolKeys()
    /// The organizations ("<host>/<organization>") whose "Tools" tab asked
    /// for the list of one of their chats since the settings opened.
    private var organizationToolsAsked: Set<String> = []
    /// The last list read for each organization ("<host>/<organization>"),
    /// for the "Tools" tab of its settings (11.2).
    private var organizationTools: [String: (chatID: String, tools: PWChatTools)] = [:]
    /// The MCP servers sheet: its host, its model and its view.
    private var serversSheet: (hostID: String, model: McpServersModel, view: McpServersSheet)?
    /// The commands of the servers sheet, one after the other: a secret
    /// goes after the server that it is for.
    private var serversQueue: Task<Void, Never>?
    private var loginRunning = false
    /// The last "Save" of the servers sheet failed: its secrets are not sent.
    private var lastSaveFailed = false
    /// The sub-agents tab of the organization settings that are open.
    private var subAgents: SubAgentsModel?
    /// The device requests of every host. `nil` when the allow list was not read.
    private var devices: DeviceRequests?
    /// The card of each request that shows. `DeviceRequests` refuses a
    /// request ID that shows or runs for another host, so the ID is a key.
    private var devicePanels: [String: DeviceCardPanel] = [:]
    /// "Add a phone" (card A713a): the sheet, fed with each host's connection and `HostState`.
    lazy var pairing: PairingController = {
        let pairing = PairingController(shell: host, notice: { [weak self] text in self?.notice(text) }) { [weak self] hostID in
            self?.hosts[hostID].map { PairingHost(record: $0.record, connection: $0.connection, state: $0.state, isReady: $0.connectionState == .ready) }
        }
        pairing.otherSheetIsOpen = { [weak self] in
            guard let self else { return false }
            return self.work.sheet != nil || self.chat.hasSheet || self.review.hasSheet || self.usage.hasSheet || self.archive.hasSheet
                || self.serversSheet != nil
        }
        return pairing
    }()

    /// The presence of this Mac on each host of protocol 2 (card A713, CONTRACTS-7.md 7.4).
    lazy var presence = MacPresence { [weak self] hostID, presence in self?.sendPresence(presence, toHost: hostID) }
    /// The last `set_presence` of each host: the next one waits for it, so they arrive in order.
    private var presenceSends: [String: Task<Void, Never>] = [:]

    private func sendPresence(_ presence: MacPresence.Presence, toHost hostID: String) {
        guard let host = hosts[hostID] else { return }
        let (connection, name, before) = (host.connection, host.record.name, presenceSends[hostID])
        presenceSends[hostID] = Task {
            await before?.value
            do {
                try await connection.setPresence(active: presence.active, chatID: presence.chatID)
            } catch {
                NSLog("Pitwall: %@ did not take the presence of this Mac: %@", name, "\(error)")
            }
        }
    }

    /// The text of 2.2 for a `reject` `UPDATE_REQUIRED`. The Mac sends
    /// `protocol_min` `Limits.protocolVersionMin`: a host whose highest
    /// version is below it is too old, and so is a host of protocol 1, which
    /// sends no range (`protocol_max` 0). Else this Mac is too old.
    static func updateText(_ reject: PWReject?, hostName: String) -> String {
        guard let highest = reject?.protocolMax, highest >= Limits.protocolVersionMin else { return "Update Pitwall on \(hostName)." }
        return "Update Pitwall on this Mac."
    }

    private func notice(_ text: String) {
        lastNotice = text
        NSLog("Pitwall: %@", text)
    }
}

public enum AppError: Error, Equatable {
    case noSuchHost(String)
    /// The host answered a command with an error. The text is from the host.
    case host(String)
}

extension HostRecord {
    /// True for the Local engine of this Mac.
    public var isLocal: Bool {
        if case .local = endpoint { return true }
        return false
    }
}

// Card A408. The OAuth login of one outside server, from "Log in" of the
// MCP servers sheet (CONTRACTS-4.md 8.5). The browser opens here, in
// MacApp; the catcher is `OAuthCatcher` of PitwallKit.
@MainActor
public enum McpLoginFlow {
    /// One login, in this order:
    /// 1. starts an `OAuthCatcher(wait:)` (`wait`: `Limits.oauthLoginWait`
    ///    in the app, a short one in a test) and takes its port;
    /// 2. sends `begin_mcp_login` with that port on `connection`;
    /// 3. reads `state` from the query of `authorize_url`, and calls `open`
    ///    with that URL only when `OAuthCatcher.mayOpen(_:serverURL:)` says
    ///    yes; else it stops the catcher and throws, and the sheet shows
    ///    "The server gave a login page that Pitwall does not open.";
    /// 4. waits for the redirect of that `state`, then sends
    ///    `finish_mcp_login` with the `flow_id` and the `code`, `state` and
    ///    `error` of the redirect, and returns the server of its result.
    ///
    /// The catcher is stopped on every way out. `open` is
    /// `NSWorkspace.shared.open` in the app.
    public static func run(
        serverID: String, serverURL: URL, on connection: Connection, wait: TimeInterval, open: @escaping @MainActor (URL) -> Void
    ) async throws -> PWMcpServer {
        let catcher = OAuthCatcher(wait: wait)
        defer { catcher.stop() }
        let port = try await catcher.start()
        let login = try await connection.beginMcpLogin(serverID: serverID, redirectPort: port)
        guard let page = URL(string: normalized(login.authorizeURL)), OAuthCatcher.mayOpen(page, serverURL: serverURL) else {
            throw RefusedPage()
        }
        let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        open(page)
        let redirect = try await catcher.redirect(forState: state)
        return try await connection.finishMcpLogin(
            serverID: serverID, flowID: login.flowID, code: redirect.code, state: redirect.state, error: redirect.error)
    }

    /// The URL with each percent-encoded unreserved character (`A-Z`,
    /// `a-z`, `0-9`, `-`, `.`, `_`, `~`) written as itself: the normal form
    /// of RFC 3986 6.2.2.2, the same address for every server. Every other
    /// escape stays as it is.
    static func normalized(_ url: String) -> String {
        var bytes = Array(url.utf8)
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), let value = UInt8(String(decoding: bytes[index + 1...index + 2], as: UTF8.self), radix: 16),
                isUnreserved(value)
            {
                bytes.replaceSubrange(index...index + 2, with: [value])
            }
            index += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): true
        case UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"): true
        default: false
        }
    }

    /// The host gave a login page that the app does not open (8.5 rule 2).
    public struct RefusedPage: Error, CustomStringConvertible {
        public var description: String { "The server gave a login page that Pitwall does not open." }
    }
}

// Card A408. The wiring of part 4 in the window: the Tools drawer of the
// chat, the MCP servers sheet and its login, the "Tools" and "Sub-agents"
// tabs of the organization settings, and the device tool (CONTRACTS-4.md
// 6.1, 8.5, 11, 14.2, 14.4).
extension AppModel {
    // MARK: The Tools drawer

    /// The name of the agent of a chat, for the head of the Tools drawer.
    /// An agent that is not one of the three shows its ID.
    static func agentName(_ agent: String) -> String {
        switch agent {
        case "claude": "Claude Code"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        default: agent
        }
    }

    /// A text for the owner. The error of a host is its message.
    static func text(of error: any Error) -> String {
        (error as? CommandError)?.message ?? "\(error)"
    }

    private func organizationID(ofWorkspace workspaceID: String, onHost hostID: String) -> String? {
        guard let work = hosts[hostID]?.work, let workspace = work.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return nil }
        return work.projects.first { $0.projectID == workspace.projectID }?.organizationID
    }

    private func toolsDrawerModel() -> ToolsDrawerModel? {
        guard let shown = chat.shown, let listed = chatTools, listed.chatID == shown.chatID, let host = hosts[shown.hostID] else { return nil }
        let agent = host.work.chats.first { $0.chatID == shown.chatID }?.agent ?? ""
        var model = ToolsDrawerModel(tools: listed.tools, agentName: Self.agentName(agent), servers: host.tools.servers)
        model.changedKeys = toolsChanged.keys(of: shown.chatID)
        return model
    }

    /// Reads the list of the chat on the screen (11.3).
    private func readChatTools() {
        guard let shown = chat.shown else { return }
        toolsAsked = shown.chatID
        readTools(of: shown.chatID, workspaceID: shown.workspaceID, onHost: shown.hostID)
    }

    /// `list_chat_tools` of one chat. The list is kept for the drawer when
    /// the chat is on the screen, and for the "Tools" tab of its organization.
    private func readTools(of chatID: String, workspaceID: String, onHost hostID: String) {
        guard let connection = hosts[hostID]?.connection else { return }
        guard !toolsReading.contains(chatID) else {
            toolsReadAgain.insert(chatID)
            return
        }
        toolsReading.insert(chatID)
        Task { [weak self] in
            let result: Result<PWChatTools, any Error>
            do {
                result = .success(try await connection.listChatTools(chatID))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.toolsReading.remove(chatID)
            switch result {
            case .success(let tools):
                if self.chat.shown?.chatID == chatID { self.chatTools = (chatID, tools) }
                if let organizationID = self.organizationID(ofWorkspace: workspaceID, onHost: hostID) {
                    self.organizationTools["\(hostID)/\(organizationID)"] = (chatID, tools)
                }
            case .failure(let error):
                self.notice("The tools of the chat were not read: \(Self.text(of: error))")
            }
            if self.toolsReadAgain.remove(chatID) != nil {
                self.readTools(of: chatID, workspaceID: workspaceID, onHost: hostID)
            }
            self.render()
        }
    }

    /// A switch or a menu of the Tools drawer: for the workspace of the chat (11.2).
    private func changeTool(_ action: ToolsDrawerAction) {
        guard case .set(let key, let state) = action, let shown = chat.shown,
            let organizationID = organizationID(ofWorkspace: shown.workspaceID, onHost: shown.hostID)
        else { return }
        let chatID = shown.chatID
        toolsChanged.changed(key, in: chatID)
        setToolState(organizationID: organizationID, workspaceID: shown.workspaceID, key: key, state: state, onHost: shown.hostID) { [weak self] in
            self?.toolsChanged.failed(key, in: chatID)
            self?.render()
        }
        render()
    }

    private func setToolState(
        organizationID: String, workspaceID: String, key: String, state: PWToolState, onHost hostID: String, failed: (@MainActor () -> Void)? = nil
    ) {
        guard let connection = hosts[hostID]?.connection else {
            notice("The tool \(key) was not changed: the host is not connected.")
            failed?()
            return
        }
        Task { [weak self] in
            do {
                try await connection.setToolState(organizationID: organizationID, workspaceID: workspaceID, key: key, state: state)
            } catch {
                self?.notice("The tool \(key) was not changed: \(AppModel.text(of: error))")
                failed?()
            }
        }
    }

    /// `session_started` of a chat.
    private func sessionStarted(_ chatID: String) {
        guard host.shownDrawers.contains(.tools), chat.shown?.chatID == chatID else { return }
        readChatTools()
    }

    /// An event of the `host` stream changed the tools of a host (11.3).
    private func toolsChanged(_ change: ToolsChange, onHost hostID: String) {
        if host.shownDrawers.contains(.tools), let shown = chat.shown, shown.hostID == hostID,
            let organizationID = organizationID(ofWorkspace: shown.workspaceID, onHost: hostID),
            change.asksForChat(organizationID: organizationID, workspaceID: shown.workspaceID)
        {
            readChatTools()
        }
        // The "Tools" tab of the organization settings that are open shows
        // the list of the last chat of that organization: it is read again.
        if let sheet = organizationSheet() {
            let organizationID = sheet.form.organization.organizationID
            let key = "\(hostID)/\(organizationID)"
            if let last = organizationTools[key], change.asksForChat(organizationID: organizationID, workspaceID: ""),
                let chat = hosts[hostID]?.work.chats.first(where: { $0.chatID == last.chatID })
            {
                readTools(of: chat.chatID, workspaceID: chat.workspaceID, onHost: hostID)
            }
        }
    }

    // MARK: The menu of the host chip

    /// The menu of the host chip: "Screen Sharing" for a host on the
    /// tailnet, "MCP servers…", and the two switches of the device tool for
    /// a host on the tailnet (14.2 rule 1).
    private func fullHostChipMenu() -> NSMenu? {
        guard let hostID = host.model.headerHostID, let record = hosts[hostID]?.record else { return nil }
        var menu = HostChipMenu.make(endpoint: record.endpoint) { [weak self] url in self?.openScreenSharing(url) }
        menu = HostChipMenu.addServersItem(to: menu) { [weak self] in self?.openServersSheet(onHost: hostID) }
        if !record.isLocal {
            menu = HostChipMenu.addDeviceItems(to: menu, hostName: record.name, switches: record.deviceTool ?? DeviceToolSwitches()) {
                [weak self] switches in self?.setDeviceSwitches(switches, ofHost: hostID)
            }
        }
        menu = pairing.addItem(to: menu, hostID: hostID)
        return menu
    }

    // MARK: The MCP servers sheet (11.4)

    /// Opens the servers sheet of a host over the window.
    public func openServersSheet(onHost hostID: String) {
        guard hosts[hostID] != nil, serversSheet == nil else { return }
        let view = McpServersSheet(model: McpServersModel())
        view.onAction = { [weak self] action in self?.serversAction(action) }
        let overlay = SheetOverlay(content: view, size: McpServersSheet.size)
        overlay.onCancel = { [weak self] in self?.closeServersSheet() }
        serversSheet = (hostID, McpServersModel(), view)
        host.setSheet(overlay)
        host.window?.makeFirstResponder(overlay)
        renderServersSheet()
    }

    private func closeServersSheet() {
        guard serversSheet != nil else { return }
        serversSheet = nil
        host.setSheet(nil)
        render()
    }

    /// The servers and organizations of the host into the sheet. The view
    /// gets a new model only when it changed: a new model builds the list again.
    private func renderServersSheet() {
        guard let sheet = serversSheet else { return }
        // Another sheet took the place of this one.
        guard let overlay = sheet.view.superview, overlay === self.host.shownSheet, let host = hosts[sheet.hostID] else {
            serversSheet = nil
            return
        }
        var model = sheet.model
        model.servers = host.tools.servers
        model.organizations = host.work.organizations
        // The form of a server takes its new `secrets_set`: "Set" after a save.
        if var form = model.form, !form.isNew, let server = model.servers.first(where: { $0.serverID == form.serverID }) {
            form.secretsSet = server.secretsSet
            model.form = form
        }
        guard model != sheet.model else { return }
        setServersModel { $0 = model }
    }

    private func setServersModel(_ change: (inout McpServersModel) -> Void) {
        guard var sheet = serversSheet else { return }
        change(&sheet.model)
        serversSheet = sheet
        sheet.view.model = sheet.model
    }

    private func serversAction(_ action: McpServersAction) {
        guard let sheet = serversSheet, let host = hosts[sheet.hostID] else { return }
        switch action {
        case .add:
            // "On in": by default the organization of the open chat (6.1).
            let organizations = host.work.organizations.map(\.organizationID)
            let ofChat = chat.shown.flatMap { organizationID(ofWorkspace: $0.workspaceID, onHost: $0.hostID) }
            let onIn = ofChat.flatMap { organizations.contains($0) ? $0 : nil } ?? organizations.first ?? ""
            setServersModel {
                $0.form = McpServerForm(onIn: onIn)
                $0.error = ""
            }
        case .edit(let serverID):
            guard let server = host.tools.servers.first(where: { $0.serverID == serverID }) else { return }
            setServersModel {
                $0.form = McpServerForm(server: server)
                $0.error = ""
            }
        case .cancel:
            guard sheet.model.form != nil else {
                closeServersSheet()
                return
            }
            setServersModel {
                $0.form = nil
                $0.error = ""
            }
        case .upsert(let server):
            serversCommand("The server was not saved", save: true) { _ = try await $0.upsertMcpServer(server) }
        case .setSecret(let serverID, let slot, let value):
            // The value lives in this closure only, until the command is sent (11.4).
            serversCommand("The secret \(slot) was not saved", afterSave: true) { try await $0.setMcpSecret(serverID: serverID, slot: slot, value: value) }
        case .setToolState(let organizationID, let key, let state):
            serversCommand("The server was not turned off in another organization", afterSave: true) {
                try await $0.setToolState(organizationID: organizationID, workspaceID: "", key: key, state: state)
            }
        case .remove(let serverID):
            serversCommand("The server was not removed") { try await $0.removeMcpServer(serverID) }
        case .reconnect(let serverID):
            serversCommand("The server was not connected again") { _ = try await $0.reconnectMcpServer(serverID) }
        case .logIn(let serverID):
            logIn(serverID, onHost: sheet.hostID)
        }
    }

    /// One command of the servers sheet, after the ones before it.
    /// `save`: the upsert of "Save", which closes the form when it worked.
    /// `afterSave`: a secret or a setting that follows it, sent only when
    /// that upsert worked.
    private func serversCommand(
        _ what: String, save: Bool = false, afterSave: Bool = false, _ run: @escaping @MainActor (Connection) async throws -> Void
    ) {
        guard let hostID = serversSheet?.hostID, let connection = hosts[hostID]?.connection else { return }
        let previous = serversQueue
        serversQueue = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if afterSave, self.lastSaveFailed { return }
            do {
                try await run(connection)
                if save {
                    self.lastSaveFailed = false
                    self.setServersModel {
                        $0.form = nil
                        $0.error = ""
                    }
                }
            } catch {
                if save { self.lastSaveFailed = true }
                let text = "\(what): \(Self.text(of: error))"
                self.setServersModel { $0.error = text }
                self.notice(text)
            }
        }
    }

    /// "Log in" of a server (8.5). One login at a time.
    private func logIn(_ serverID: String, onHost hostID: String) {
        guard let host = hosts[hostID], let server = host.tools.servers.first(where: { $0.serverID == serverID }) else { return }
        guard !loginRunning else {
            NSSound.beep()
            return
        }
        guard let serverURL = URL(string: server.url) else {
            setServersModel { $0.error = "The URL of \(server.name) is not a URL." }
            return
        }
        loginRunning = true
        let connection = host.connection
        let open = openLoginPage
        Task { [weak self] in
            do {
                _ = try await McpLoginFlow.run(serverID: serverID, serverURL: serverURL, on: connection, wait: Limits.oauthLoginWait, open: open)
                self?.setServersModel { $0.error = "" }
            } catch {
                let text = AppModel.text(of: error)
                self?.setServersModel { $0.error = text }
                self?.notice("The login of \(server.name) did not finish: \(text)")
            }
            self?.loginRunning = false
        }
    }

    // MARK: The tabs of the organization settings (11.2, 11.7)

    /// The organization settings over the window, when they show.
    private func organizationSheet() -> OrganizationSettingsSheet? {
        (host.shownSheet as? SheetOverlay)?.content as? OrganizationSettingsSheet
    }

    /// Gives the organization settings that show their "Tools" and
    /// "Sub-agents" tabs.
    private func renderOrganizationTabs() {
        guard let sheet = organizationSheet() else {
            subAgents = nil
            organizationToolsAsked = []
            return
        }
        let organizationID = sheet.form.organization.organizationID
        guard let match = hosts.first(where: { $0.value.work.organizations.contains { $0.organizationID == organizationID } }) else { return }
        let hostID = match.key
        var model = subAgents.flatMap { $0.organizationID == organizationID ? $0 : nil } ?? SubAgentsModel(organizationID: organizationID)
        model.subagents = match.value.tools.subagents
        subAgents = model
        if sheet.subAgentsModel != model { sheet.subAgentsModel = model }
        let key = "\(hostID)/\(organizationID)"
        let listed = organizationTools[key]?.tools
        if listed == nil, organizationToolsAsked.insert(key).inserted,
            let chat = match.value.work.chats.first(where: { self.organizationID(ofWorkspace: $0.workspaceID, onHost: hostID) == organizationID })
        {
            readTools(of: chat.chatID, workspaceID: chat.workspaceID, onHost: hostID)
        }
        let tools = Self.organizationToolsModel(listed: listed, servers: match.value.tools.servers)
        if sheet.toolsModel != tools { sheet.toolsModel = tools }
        sheet.onToolsAction = { [weak self] action in
            guard case .set(let key, let state) = action else { return }
            self?.setToolState(organizationID: organizationID, workspaceID: "", key: key, state: state, onHost: hostID)
        }
        sheet.onSubAgentsAction = { [weak self] action in self?.subAgentsAction(action, onHost: hostID) }
    }

    /// The "Tools" tab of an organization (11.2): the keys of the last chat
    /// read for it, at the scope of the organization. A row whose state
    /// came from the workspace of that chat does not show that state, and
    /// does not guess the one of the organization either, which the app
    /// does not know: its key is in `unknownKeys`, so it shows no state and
    /// says why, and its items (on, off, and "Always" for a tool that asks)
    /// still set the organization. Its entry is left as the default (`ON`,
    /// scope `DEFAULT`, `asks` as in 10.4), with no "Use the setting of the
    /// organization". Every known server has its `server:<name>` row, also
    /// when no chat was read, so a new organization can turn a server off (6.1).
    static func organizationToolsModel(listed: PWChatTools?, servers: [PWMcpServer]) -> ToolsDrawerModel {
        var tools = listed ?? PWChatTools()
        tools.chatID = ""
        var unknown: Set<String> = []
        for index in tools.tools.indices where tools.tools[index].scope == .workspace {
            let entry = tools.tools[index]
            unknown.insert(entry.key)
            tools.tools[index].state = .on
            tools.tools[index].scope = .default
            // In state ON, a hub tool of a server and `run_agent` ask (10.4).
            tools.tools[index].asks = (entry.origin == .outside && entry.key.hasPrefix("hub:")) || entry.key == "hub:run_agent"
        }
        for server in servers where !tools.tools.contains(where: { $0.key == "server:\(server.name)" }) {
            var entry = PWToolEntry()
            entry.key = "server:\(server.name)"
            entry.name = server.name
            entry.origin = .outside
            entry.server = server.name
            entry.state = .on
            entry.scope = .default
            entry.offered = true
            tools.tools.append(entry)
        }
        if listed == nil { tools.builtinKnown = true }
        var model = ToolsDrawerModel(tools: tools, agentName: "", servers: servers)
        model.unknownKeys = unknown
        return model
    }

    private func setSubAgents(_ change: (inout SubAgentsModel) -> Void) {
        guard var model = subAgents else { return }
        change(&model)
        subAgents = model
        render()
    }

    private func subAgentsAction(_ action: SubAgentsAction, onHost hostID: String) {
        guard let connection = hosts[hostID]?.connection else { return }
        switch action {
        case .add:
            setSubAgents {
                $0.form = SubAgentForm(organizationID: $0.organizationID)
                $0.error = ""
            }
        case .cancel:
            setSubAgents {
                $0.form = nil
                $0.error = ""
            }
        case .read(let subagentID):
            subAgentsCommand("The sub-agent was not read", on: connection) { connection in
                let subagent = try await connection.readSubAgent(subagentID)
                return { $0.form = SubAgentForm(subagent: subagent) }
            }
        case .upsert(let subagent):
            subAgentsCommand("The sub-agent was not saved", on: connection) { connection in
                _ = try await connection.upsertSubAgent(subagent)
                return { $0.form = nil }
            }
        case .remove(let subagentID):
            subAgentsCommand("The sub-agent was not removed", on: connection) { connection in
                try await connection.removeSubAgent(subagentID)
                return { $0.form = nil }
            }
        }
    }

    /// Runs a command of the sub-agents tab, then changes its model with
    /// what the command gave, or shows the error.
    private func subAgentsCommand(
        _ what: String, on connection: Connection,
        _ run: @escaping @MainActor (Connection) async throws -> @MainActor (inout SubAgentsModel) -> Void
    ) {
        Task { [weak self] in
            do {
                let change = try await run(connection)
                self?.setSubAgents {
                    change(&$0)
                    $0.error = ""
                }
            } catch {
                let text = "\(what): \(AppModel.text(of: error))"
                self?.setSubAgents { $0.error = text }
                self?.notice(text)
            }
        }
    }

    // MARK: The device tool (14.2, 14.4)

    /// The name of this Mac for `register_device`: its computer name, with
    /// no control character, at most `Limits.deviceNameMax` characters.
    static let deviceName: String = {
        let scalars = (Foundation.Host.current().localizedName ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        return String((name.isEmpty ? "Mac" : name).prefix(Limits.deviceNameMax))
    }()

    /// The requests of the device tool, with the allow list of this Mac
    /// beside the host file. With no allow list the device tool stays off.
    private func startDeviceRequests() {
        guard devices == nil else { return }
        let file = config.hostsFile.deletingLastPathComponent().appendingPathComponent("device-allow.json")
        do {
            let requests = DeviceRequests(wait: Limits.deviceApprovalWait, allowList: try DeviceAllowList(file: file), clock: { Date() })
            requests.onTimeout = { [weak self] actions in self?.performTimeout(actions) }
            devices = requests
        } catch {
            notice("The allow list of the device tool was not read (\(file.path)): \(error). The device tool is off.")
        }
    }

    /// The switches that a connection uses: off while there is no allow list.
    private func deviceSwitches(of record: HostRecord) -> DeviceToolSwitches {
        devices == nil ? DeviceToolSwitches() : record.deviceTool ?? DeviceToolSwitches()
    }

    /// The first `welcome` of a record gives its first host ID, which the
    /// records file keeps; every next connection is checked against it (14.2 rule 6).
    private func firstWelcome(_ welcome: PWWelcome, of host: Host) -> HostRecord {
        var record = host.record
        guard !record.isLocal, record.firstHostID == nil, !welcome.hostID.isEmpty else { return record }
        record.firstHostID = welcome.hostID
        saveRecord(record)
        let connection = host.connection
        let switches = deviceSwitches(of: record)
        Task { await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: welcome.hostID) }
        return record
    }

    /// Writes the part 4 fields of a record into the host file. The other
    /// records and fields stay as the file has them.
    private func saveRecord(_ record: HostRecord) {
        let file = HostRecordFile(url: config.hostsFile)
        do {
            var records = try file.load()
            guard let index = records.firstIndex(where: { $0.id == record.id }) else {
                notice("\(record.name) is not in the host file: its device tool settings were not saved.")
                return
            }
            records[index].firstHostID = record.firstHostID
            records[index].deviceTool = record.deviceTool
            try file.save(records)
        } catch {
            notice("The host file was not saved: \(error)")
        }
    }

    /// A switch of the device tool in the menu of a host.
    private func setDeviceSwitches(_ switches: DeviceToolSwitches, ofHost hostID: String) {
        guard var host = hosts[hostID] else { return }
        host.record.deviceTool = switches
        hosts[hostID] = host
        saveRecord(host.record)
        guard let devices else {
            notice("The device tool is off: its allow list was not read.")
            return
        }
        let connection = host.connection
        let expected = host.record.firstHostID ?? ""
        Task { await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: expected) }
        perform(devices.setSwitches(switches, hostRecord: hostID), host: hostID)
    }

    /// What the `device` stream of a host told.
    private func handle(_ event: DeviceStreamEvent, from hostID: String) {
        guard let devices, let record = hosts[hostID]?.record else { return }
        switch event {
        case .reset(let pending, let hostOffset):
            perform(devices.reset(hostRecord: record, pending: pending, hostOffset: hostOffset), host: hostID)
        case .event(let event):
            perform(devices.receive(hostRecord: record, event: event), host: hostID)
        case .disconnected:
            devices.disconnected(hostRecord: hostID)
        case .otherHost(let other):
            notice("\(record.name): This host says it is another host. The device tool is off for it. (It says \(other).)")
            chat.showNotice("This host says it is another host. The device tool is off for it.")
        case .ended(let code, let message):
            notice("\(record.name): the device tool stopped (\(code)): \(message)")
        }
    }

    /// The actions of a wait that passed: they are of the host of the card.
    private func performTimeout(_ actions: [DeviceAction]) {
        for action in actions {
            guard case .remove(let requestID) = action else { continue }
            guard let hostID = devicePanels[requestID]?.card.hostRecord else {
                notice("A device card that timed out has no panel: request \(requestID)")
                return
            }
            perform(actions, host: hostID)
            return
        }
    }

    /// Does the actions of one host: every action of one call of
    /// `DeviceRequests` is of the host that the call was about, and the
    /// answers go to that host only (14.4 rule 11, section 15).
    private func perform(_ actions: [DeviceAction], host hostID: String) {
        for action in actions {
            switch action {
            case .show(let card):
                showCard(card)
            case .remove(let requestID):
                devicePanels.removeValue(forKey: requestID)?.close()
            case .run(let request, let decision):
                runOnThisMac(request, decision, host: hostID)
            case .answer(let requestID, let decision, let result):
                answerDevice(requestID, decision, result, host: hostID)
            case .notify(let text):
                postDeviceNotice(text)
            }
        }
    }

    /// The card: a panel above the other windows, also when the app is not
    /// in front, and a notification (14.4 rule 7). A card that shows again
    /// (its "Always" changed) is made again.
    private func showCard(_ card: DeviceCard) {
        let requestID = card.request.requestID
        let isNew = devicePanels[requestID] == nil
        devicePanels.removeValue(forKey: requestID)?.close()
        let panel = DeviceCardPanel(card: card)
        let hostID = card.hostRecord
        panel.onDecision = { [weak self] decision in
            guard let self, let devices = self.devices else { return }
            self.perform(devices.answer(requestID: requestID, decision: decision), host: hostID)
        }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            // Each card a little lower than the one before, so all show.
            let step = CGFloat(devicePanels.count) * Theme.Sheet.padding
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - Theme.Sheet.padding - step, y: frame.maxY - Theme.Sheet.padding - step))
        }
        panel.orderFrontRegardless()
        devicePanels[requestID] = panel
        if isNew { postDeviceNotice("\(card.hostShortName) asks to run a command on this Mac.") }
    }

    /// `run_device_command` on the Local engine of this Mac (14.4 rule 11).
    private func runOnThisMac(_ request: PWDeviceRunRequest, _ decision: PWDeviceDecision, host hostID: String) {
        let local = hosts.values.first { $0.record.isLocal }?.connection
        Task { [weak self] in
            var result: PWDeviceRunResult?
            if let local {
                do {
                    result = try await local.runDeviceCommand(request.command, cwd: request.cwd, timeoutS: request.timeoutS)
                } catch {
                    // The log never holds the command (14.4, 15).
                    NSLog("Pitwall: the Local engine did not run a device command: %@", AppModel.text(of: error))
                }
            } else {
                NSLog("Pitwall: no Local engine to run a device command")
            }
            guard let self, let devices = self.devices else { return }
            self.perform(devices.ran(requestID: request.requestID, decision: decision, result: result), host: hostID)
        }
    }

    /// `answer_device_run` to the host that sent the request.
    private func answerDevice(_ requestID: String, _ decision: PWDeviceDecision, _ result: PWDeviceRunResult?, host hostID: String) {
        guard let host = hosts[hostID] else {
            notice("An answer of the device tool has no host: request \(requestID)")
            return
        }
        let connection = host.connection
        let name = host.record.name
        Task { [weak self] in
            do {
                try await connection.answerDeviceRun(requestID: requestID, decision: decision, result: result)
            } catch {
                self?.notice("The answer of the device tool was not sent to \(name): \(AppModel.text(of: error))")
            }
        }
    }

    /// A notification of macOS. A program with no bundle identifier
    /// (`swift run`) only logs it: the notification center stops such a
    /// program. The delegate of the center stays the one of `Notifier`.
    static func postSystemNotice(_ text: String) {
        NSLog("Pitwall: %@", text)
        guard let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NSLog("Pitwall notifications: permission error %@", "\(error)")
                return
            }
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
                if let error { NSLog("Pitwall notifications: post error %@", "\(error)") }
            }
        }
    }
}

/// The rows that the owner changed in the Tools drawer since it opened, for
/// one chat: "Counts from the next prompt." (11.1) shows only in the chat
/// where the change was made, and only for a change that the host took.
struct ChangedToolKeys: Equatable {
    private var chatID = ""
    private var keys: Set<String> = []

    /// A change of `key` was sent in `chatID`. A change in another chat
    /// starts the set again.
    mutating func changed(_ key: String, in chatID: String) {
        if self.chatID != chatID { self = ChangedToolKeys(chatID: chatID, keys: []) }
        keys.insert(key)
    }

    /// The change of `key` in `chatID` failed.
    mutating func failed(_ key: String, in chatID: String) {
        guard self.chatID == chatID else { return }
        keys.remove(key)
    }

    /// The changed keys to show in the drawer of `chatID`.
    func keys(of chatID: String) -> Set<String> {
        self.chatID == chatID ? keys : []
    }
}
