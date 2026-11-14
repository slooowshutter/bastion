import AppKit
import PitwallKit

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

/// The app behind the window. It owns the shell view and changes its model.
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
    }

    public let shell: FocusShellView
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
    /// position and the draft of each chat.
    public init(config: AppConfig, tokens: any TokenStore, defaults: UserDefaults = .standard) {
        self.config = config
        self.tokens = tokens
        self.engine = LocalEngine(
            config: LocalEngineConfig(enginePath: config.enginePath, toolPath: config.toolPath, root: config.localRoot),
            tokens: tokens)
        self.shell = FocusShellView(
            model: ShellModel(
                title: "Pitwall", subtitle: "", hosts: [], headerHostID: nil, rail: [], railButtonLabel: "P", tabs: [],
                selectedTabID: nil, drawer: nil))
        self.work = WorkController(shell: shell)
        self.chat = ChatController(shell: shell, defaults: defaults)
        self.review = ReviewController(shell: shell)
        self.usage = UsageController(shell: shell)
        self.archive = ArchiveController(shell: shell)
        shell.onAction = { [weak self] action in self?.handle(action) }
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
                || (self?.archive.hasSheet ?? false)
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
                || self?.archive.hasSheet == true
        }
        chat.turnEdited = { [weak self] hostID, workspaceID in self?.review.turnEdited(hostID: hostID, workspaceID: workspaceID) }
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
            guard let self, !self.work.isListOpen else { return }
            self.work.toggleList()
        }
        review.openDrawer = { [weak self] kind in
            self?.drawer = kind
            self?.render()
        }
        review.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.chat.hasSheet == true || self?.usage.hasSheet == true || self?.archive.hasSheet == true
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
        shell.onHostChip = { [weak self] chip in self?.showHostChipMenu(at: chip) }
        wireNotifier()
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
            self?.shell.window?.makeKeyAndOrderFront(nil)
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
        guard let hostID = hostID ?? shell.model.headerHostID, let record = hosts[hostID]?.record else { return nil }
        return HostChipMenu.make(endpoint: record.endpoint) { [weak self] url in self?.openScreenSharing(url) }
    }

    private func showHostChipMenu(at chip: NSView) {
        guard let menu = hostChipMenu() else { return }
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
            shell.window?.makeFirstResponder(view)
        } else {
            chat.focusComposer()
        }
    }

    /// The app as people run it: the tokens of its hosts are in the Keychain.
    /// With `tokensFile`, for a try: the tokens are in that file.
    public convenience init(config: AppConfig, tokensFile: URL? = nil) {
        if let tokensFile {
            // A try keeps what it remembers of its chats away from the
            // settings of the installed app.
            self.init(
                config: config, tokens: FileTokenStore(url: tokensFile), defaults: UserDefaults(suiteName: "dev.pitwall.try") ?? .standard)
        } else {
            self.init(config: config, tokens: KeychainTokenStore(service: AppModel.keychainService))
        }
    }

    // MARK: - Start and stop

    /// Starts the Local engine and connects to every host of the host file.
    public func start() async throws {
        let file = HostRecordFile(url: config.hostsFile)
        var records = try file.load()
        let local = try await startLocalEngine(records.first { $0.isLocal })
        if let index = records.firstIndex(where: { $0.id == local.id }) {
            records[index] = local
        } else {
            records.insert(local, at: 0)
            try file.save(records)
        }
        order = records.map(\.id)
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
        for id in order {
            guard let host = hosts[id] else { continue }
            await host.connection.stop()
            host.listener.cancel()
            host.chatListener.cancel()
            host.gitListener.cancel()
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

    private func connect(_ record: HostRecord) async throws {
        guard let token = try tokens.token(forHost: record.id) else {
            notice("\(record.name) has no token on this Mac. Pair it again.")
            return
        }
        let dialer: any TransportDialer
        switch record.endpoint {
        case .local(let socketPath): dialer = LocalSocketDialer(path: socketPath)
        case .webSocket(let url): dialer = WebSocketDialer(url: url)
        }
        // A host takes only a client of its own build. The Local engine is
        // the one of this app. A remote host gets the same programs from the
        // same deploy, so its build is the build of this engine too.
        let build = await engine.build ?? ""
        let connection = Connection(dialer: dialer, credentials: Credentials(deviceID: record.deviceID, token: token, build: build))
        let id = record.id
        let listener = Task { [weak self] in
            for await event in connection.events {
                self?.handle(event, from: id)
            }
        }
        let chatListener = Task { [weak self] in
            for await event in connection.chatEvents {
                self?.chat.receive(event, from: id)
            }
        }
        let gitListener = Task { [weak self] in
            for await event in connection.gitEvents {
                self?.review.receive(event, from: id)
            }
        }
        hosts[id] = Host(record: record, connection: connection, listener: listener, chatListener: chatListener, gitListener: gitListener)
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
                // The reason of the last failure, for the "+" menu.
                let connection = host.connection
                Task { [weak self] in
                    let failure = await connection.lastFailure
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
        case .welcome:
            break
        case .host(let message):
            if HostStore.reduce(&host.state, message) == .subscribeAgain {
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
        case .terminalReset(let terminalID, let cols, let rows):
            views.surface(for: terminalID).reset(cols: cols, rows: rows)
        case .terminalOutput(let terminalID, let bytes):
            views.surface(for: terminalID).feed(bytes)
            return
        case .terminalCatchingUp(let terminalID, let behind):
            if behind {
                host.catchingUp.insert(terminalID)
                hosts[hostID] = host
            } else {
                // The snapshot was drawn at the size of the host. Now the
                // view takes the size of its frame. It does that while the
                // terminal still counts as behind, so its own report is not
                // sent: the size goes out one time, below.
                let surface = views.surface(for: terminalID)
                surface.fit()
                host.catchingUp.remove(terminalID)
                hosts[hostID] = host
                // Always, not only when the view saw a change: the view may
                // have changed its size while the connection was down
                // (CONTRACTS.md section 12).
                resize(terminalID, cols: surface.cols, rows: surface.rows)
            }
        case .terminalClosed(let terminalID):
            host.watched.remove(terminalID)
            host.catchingUp.remove(terminalID)
            hosts[hostID] = host
        case .terminalStreamFailed(let terminalID, _, let message):
            notice("\(host.record.name): the stream of terminal \(terminalID.prefix(8)) stopped: \(message)")
        case .notice(_, let text):
            notice(text)
        }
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
            surface.onResize = { [weak self] cols, rows in self?.resize(terminalID, cols: cols, rows: rows) }
            host.catchingUp.insert(terminalID)
            Task { await connection.watchTerminal(terminalID) }
        }
        for terminalID in host.watched.subtracting(now) {
            host.catchingUp.remove(terminalID)
            Task { await connection.unwatchTerminal(terminalID) }
        }
        host.watched = now
        hosts[hostID] = host
        views.keep(only: Set(hosts.values.flatMap(\.watched)))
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
            notice("\(host.record.name) refused this Mac: \(code)")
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
        let place = shell.window.map { shell.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        menu.popUp(positioning: nil, at: place, in: shell)
    }

    /// Opens a terminal on a host and selects its tab. Returns its ID. With
    /// `workspaceID`, the terminal starts in the folder of that workspace,
    /// with its environment (CONTRACTS-2.md section 3.4).
    @discardableResult
    public func newTerminal(onHost hostID: String, folder: String = "", workspaceID: String = "") async throws -> String {
        guard let host = hosts[hostID] else { throw AppError.noSuchHost(hostID) }
        var open = PWOpenTerminal()
        open.folder = folder
        open.workspaceID = workspaceID
        let result = try await host.connection.run(.openTerminal(open))
        switch result.result {
        case .terminal(let info):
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
        let tabs = shell.model.tabs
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

    // MARK: - The model of the shell

    private func workHosts() -> [WorkHost] {
        order.compactMap { id in
            guard let host = hosts[id] else { return nil }
            let record = host.record
            return WorkHost(
                chip: HostChip(id: record.id, name: record.name, shortName: record.shortName, colorHex: record.colorHex), work: host.work)
        }
    }

    private func tabInputs() -> [HostTabsInput] {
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
        let inputs = tabInputs()
        // The tab bar shows the terminals of the selected workspace. With no
        // workspace: the terminals that belong to none.
        let workspace = work.selected
        let workspaceID = workspace?.workspace.workspaceID ?? ""
        // The chat of the workspace fills the middle (card A23): its
        // terminals are in the Terminal drawer then.
        chat.follow()
        review.follow()
        let shown = inputs.map { input in
            var input = input
            input.state.terminals.removeAll { $0.workspaceID != workspaceID }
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
        let hadKeyboard = shownView.map { (shell.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } ?? false
        if shell.model != model {
            shell.model = model
        }
        work.render()
        chat.render()
        review.render()
        usage.render()
        archive.render()
        // The count of the rail and the notifications, from the dots of now.
        let dots = chat.railDots()
        shell.unreadCount = NextUnread.count(rail: dots)
        notifier.update(current: dots, onScreenChatID: chat.shown?.chatID, appActive: appIsActive(), now: Date())
        if hadKeyboard, let shownView, shownView.window != nil {
            shell.window?.makeFirstResponder(shownView)
        }
        let view = selected.flatMap { surface(of: $0.id) }
        if shownTerminalID != selected?.id {
            shownTerminalID = selected?.id
            shell.setTerminalView(view)
            // Under an open sheet the keyboard stays with the sheet. A
            // terminal in a closed drawer is not on the screen.
            if let view, view.window != nil, work.sheet == nil, !chat.hasSheet {
                shell.window?.makeFirstResponder(view)
            }
        }
        onChange?()
    }

    /// The "Setup" terminals that showed by themselves already.
    private var setupsShown: Set<String> = []
    private var shownTerminalID: String?
    /// The tab that was selected last in each workspace. The key "" is for
    /// the terminals of no workspace.
    private var lastTabs: [String: String] = [:]

    /// Called after each change of the model. For tests.
    public var onChange: (@MainActor () -> Void)?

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
        notBuilt("A408")
    }
}
