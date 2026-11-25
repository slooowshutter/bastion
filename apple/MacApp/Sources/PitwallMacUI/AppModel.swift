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
    /// Card A940. The first start with no workspace opens the tab "Get
    /// started". On for the app (`standard`); a test that starts an app
    /// turns it on when it looks at that tab, so the others see the dock
    /// of their card.
    public var opensGetStarted = false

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
        var config = AppConfig(
            enginePath: bin.appendingPathComponent("pitwalld"),
            toolPath: bin.appendingPathComponent("pitwall"),
            hostsFile: support.appendingPathComponent("hosts.json"),
            localRoot: support.appendingPathComponent("local"))
        config.opensGetStarted = true
        return config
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
    /// Card A976b. One queue for this store and its copies: two changes of
    /// the file never cross.
    public let tokenQueue = TokenQueue()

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
        /// `Welcome.features` of the last connection (card A806, CONTRACTS-8.md 3.4).
        var features: [String] = []
        /// `Welcome.host_id` of the last connection: the Local engine keeps
        /// none in the host file (`firstWelcome`).
        var welcomeHostID = ""
        /// Card A947. `Welcome.build` and `Welcome.os` of the last
        /// connection, for the Machines page: kept, never sent anywhere.
        var welcomeBuild = ""
        var welcomeOS = ""
        /// Card A976. The token that `connect` read for this connection: a
        /// forward to the host carries it (CONTRACTS-6.md 11.2), and the
        /// Keychain is not asked again on the main thread.
        var token: String
        /// Card A977. The next try of a host that refused this app with
        /// `UPDATE_REQUIRED`; `nil` for every other host.
        var updateRetry: Task<Void, Never>? = nil
    }

    /// The window of the app: the dock (cards A911 and A920).
    public let host: any AppHost
    /// The same dock, for what only the dock has: its tab Workspaces, its
    /// "+" and the views of its terminals.
    private let dock: DockAppHost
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
    /// Card A806. The one runner of the moves of the app (one move at a
    /// time, CONTRACTS-8.md section 9), and the one move sheet.
    let moveRunner: MoveRunner
    let moves: MoveController
    /// Card A940. The onboarding's tab "Get started".
    public let getStarted: GetStartedController
    /// The notifications of the chats (card A31). A test gives its own.
    public var notifier = Notifier(bundleIdentifier: Bundle.main.bundleIdentifier, makePoster: { SystemNotificationPoster() }) {
        didSet { wireNotifier() }
    }
    /// Card A924. The dot of each chat that the notifier got last.
    private var notifiedDots: [String: AgentDot] = [:]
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
    /// Card A725. The hosts that sent what this build does not know
    /// (CONTRACTS-7.md 2.6), and the banners that the owner closed.
    private var newerHosts: NewerHosts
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
    /// position and the draft of each chat. `dock`: the window of the app
    /// (card A911; since card A920 the only one).
    public init(config: AppConfig, tokens: any TokenStore, defaults: UserDefaults = .standard, dock: DockAppHost) {
        self.config = config
        self.tokens = tokens
        self.engine = LocalEngine(
            config: LocalEngineConfig(enginePath: config.enginePath, toolPath: config.toolPath, root: config.localRoot),
            tokens: tokens)
        let host: any AppHost = dock
        self.host = host
        self.dock = dock
        self.work = WorkController(shell: host)
        self.chat = ChatController(shell: host, defaults: defaults)
        self.review = ReviewController(shell: host)
        self.usage = UsageController(shell: host)
        self.archive = ArchiveController(shell: host)
        // The log of a move names commands, files and sizes: never the bytes of a chunk, never a token.
        self.moveRunner = MoveRunner(log: { line in NSLog("Pitwall: move: %@", line) })
        self.moves = MoveController(runner: moveRunner)
        self.getStarted = GetStartedController(defaults: defaults)
        // The build is the engine's, known once it started (`attach`).
        self.newerHosts = NewerHosts(build: "", defaults: defaults)
        host.onAction = { [weak self] action in self?.handle(action) }
        work.hosts = { [weak self] in self?.workHosts() ?? [] }
        work.connection = { [weak self] hostID in self?.hosts[hostID]?.connection }
        work.changed = { [weak self] in self?.render() }
        work.notice = { [weak self] text in self?.notice(text) }
        // Part 17 (CONTRACTS-17.md 3.4, 4.2): the machines that answer, and the live steps of a clone.
        work.isConnected = { [weak self] hostID in self?.hosts[hostID]?.connectionState == .ready }
        work.commandSteps = { [weak self] hostID in self?.hosts[hostID]?.state.commandSteps ?? [:] }
        work.showTerminal = { [weak self] terminalID in
            self?.openedTabID = terminalID
            self?.render()
        }
        work.focusTerminal = { [weak self] in self?.focusContent() }
        // Card A949: "New login" of the Account page opened its terminal in the window, which comes in front.
        work.bringForward = { [weak self] in self?.bringAppForward(self?.host.window) }
        work.chatSheetIsOpen = { [weak self] in
            (self?.chat.hasSheet ?? false) || (self?.review.hasSheet ?? false) || (self?.usage.hasSheet ?? false)
                || (self?.archive.hasSheet ?? false) || (self?.pairing.hasSheet ?? false)
                || (self?.moveSheetIsOpen ?? false)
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
                || self?.pairing.hasSheet == true || self?.moveSheetIsOpen == true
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
        // Card A948: the agents of a host are the Settings window's Agents page.
        chat.part5.openAgentsPage = { [weak self] _ in self?.openSettings(.agents) }
        // Card A1201: "MCP servers…" of a slow start, as the one of the host's menu.
        chat.openServers = { [weak self] hostID in self?.openServersSheet(onHost: hostID) }
        // Card A1205: "Full log" of a start reaches the hosts as the page "Files and logs" does.
        chat.logFiles = .app(self)
        chat.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.review.hasSheet == true || self?.usage.hasSheet == true
                || self?.archive.hasSheet == true || self?.pairing.hasSheet == true || self?.moveSheetIsOpen == true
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
        // Card A949: the Settings window's Account page, with the organization of the workspace on the screen.
        review.openOrganizationSettings = { [weak self] organizationID in
            guard let self, let hostID = self.work.selected?.hostID ?? self.work.currentHostID else { return }
            self.work.openOrganizationSettings(organizationID, onHost: hostID)
        }
        // The dock's list is always open: its tab comes forward.
        review.showWorkspaces = { [weak self] in self?.dock.showWorkspaces() }
        review.openDrawer = { [weak self] kind in
            self?.drawer = kind
            self?.render()
        }
        review.otherSheetIsOpen = { [weak self] in
            self?.work.sheet != nil || self?.chat.hasSheet == true || self?.usage.hasSheet == true || self?.archive.hasSheet == true
                || self?.pairing.hasSheet == true || self?.moveSheetIsOpen == true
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
        dock.plusSource = DockPlusSource(
            agents: { [weak self] in self?.plusAgents() },
            newChat: { [weak self] agent in self?.plusNewChat(agent) },
            machines: { [weak self] in self?.plusMachines() },
            newTerminal: { [weak self] hostID in self?.plusNewTerminal(onHost: hostID) },
            newTerminalSized: { [weak self] hostID, room in self?.plusNewTerminal(onHost: hostID, room: room) })
        // Card A911: each terminal of the dock is a tab with its own view,
        // and closing that tab closes the terminal.
        dock.join(
            work: work, chat: chat, review: review,
            terminalView: { [weak self] terminalID in self?.terminalView(terminalID, self?.surface(of: terminalID)) },
            closeTerminal: { [weak self] terminalID in
                Task { await self?.closeTerminal(terminalID) }
            })
        wireMoves()
        wireGetStarted()
    }

    /// Where a forward to a port of a workspace goes (CONTRACTS-6.md
    /// 11.2): the address of the host with this device and its token.
    /// `nil` for the Local engine: its ports are on this Mac already.
    private func forwardTarget(_ hostID: String, _ workspaceID: String, _ port: UInt16) -> ForwardTarget? {
        guard let record = hosts[hostID]?.record, case .webSocket(let url) = record.endpoint else { return nil }
        // `forwardProblem` refused a host with no token before this is asked.
        guard let token = hosts[hostID]?.token, !token.isEmpty else { return nil }
        return ForwardTarget(socketURL: url, deviceID: record.deviceID, token: token, workspaceID: workspaceID, port: port)
    }

    /// Why no forward can go to a host: it is on the tailnet and has no
    /// token on this Mac (a forward with an empty token would open a dead
    /// page). `nil` for the Local engine and for a host with its token.
    func forwardProblem(_ hostID: String) -> String? {
        guard let host = hosts[hostID], case .webSocket = host.record.endpoint, host.token.isEmpty else { return nil }
        return "\(host.record.name) has no token on this Mac. Pair it again."
    }

    // MARK: - Notifications, "Next Unread" and the host chip (cards A31 and A34)

    private func wireNotifier() {
        notifier.onOpen = { [weak self] chatID, workspaceID in
            guard let self else { return }
            self.showChat(chatID, inWorkspace: workspaceID)
            self.bringAppForward(self.host.window)
        }
    }

    /// Card A963. Brings the app in front with its window, after a click on
    /// a notification: the app takes the focus and its window comes in
    /// front. A test gives its own: it must never take the owner's focus.
    public var bringAppForward: @MainActor (NSWindow?) -> Void = { window in
        NSApp?.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shows a chat: its workspace is selected, and the chat in it.
    public func showChat(_ chatID: String, inWorkspace workspaceID: String) {
        guard let hostID = chat.hostID(ofWorkspace: workspaceID) else { return }
        chat.show(chatID, inWorkspace: workspaceID)
        work.show(workspaceID: workspaceID, onHost: hostID)
        chat.focusComposer()
    }

    /// Card A924. The notifications of the dots of now. Every chat with a
    /// pane on the screen counts as looked at, not only the chat in front.
    /// `NotifyRule` takes one chat on the screen, so the notifier first
    /// gets the other chats on the screen with the dots it got last (no
    /// change, no notification), then each of them with its new dot, as
    /// the chat on the screen of its own pass.
    private func notify(_ dots: [ChatDotInfo]) {
        let active = appIsActive()
        let now = Date()
        let screen = chat.chatsOnScreen
        let others = active ? Array(screen.dropFirst()) : []
        var current = dots.map { info -> ChatDotInfo in
            var info = info
            if others.contains(info.id), let before = notifiedDots[info.id] { info.dot = before }
            return info
        }
        notifier.update(current: current, onScreenChatID: screen.first, appActive: active, now: now)
        for chatID in others {
            guard let index = current.firstIndex(where: { $0.id == chatID }), let info = dots.first(where: { $0.id == chatID }), current[index].dot != info.dot
            else { continue }
            current[index].dot = info.dot
            notifier.update(current: current, onScreenChatID: chatID, appActive: active, now: now)
        }
        notifiedDots = Dictionary(dots.map { ($0.id, $0.dot) }, uniquingKeysWith: { first, _ in first })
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
    /// With `tokensFile`, for a try: the tokens are in that file. `dock`:
    /// the window of the app (card A911).
    public convenience init(config: AppConfig, tokensFile: URL? = nil, dock: DockAppHost) {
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
        // Card A976c: that start may wait for a Keychain prompt while the app
        // quits; `stop` may have looked at the engine before it ran (A976d).
        guard !stopping else {
            await engine.stop()
            return
        }
        if let index = records.firstIndex(where: { $0.id == local.id }) {
            records[index] = local
        } else {
            records.insert(local, at: 0)
            try file.save(records)
        }
        // Card A976b: the reads of the start may wait for a Keychain prompt; a
        // host added in that time keeps its place, after those of the file.
        let ids = records.map(\.id)
        order = ids + order.filter { !ids.contains($0) }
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
        endMachineRun()
        presence.stop()
        for id in order {
            guard let host = hosts[id] else { continue }
            host.updateRetry?.cancel()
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
        switch AppModel.quitAlert(files).runModal() {
        case .alertSecondButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .keepEditing
        }
    }

    /// The question of `confirmQuit`: "Keep editing", "Save and quit", and "Quit without saving", which loses the
    /// text (card A963b: marked so).
    static func quitAlert(_ files: [(path: String, workspace: String)]) -> NSAlert {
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
        alert.addButton(withTitle: "Quit without saving").hasDestructiveAction = true
        return alert
    }

    /// Card A963. Asks the owner about the editors whose text cannot be
    /// saved here, when the app quits: their workspace moves or moved, so a
    /// save is refused (card A945c). Two answers: "Keep editing" (that
    /// editor shows, read-only, with its text to copy) or going on without
    /// them (`.discard`). Card A963b: `more` is true when other editors are
    /// asked about next, so this answer does not quit yet. A test sets its own.
    public var confirmQuitMoved: @MainActor (_ files: [(path: String, workspace: String, reason: String)], _ more: Bool) -> QuitChoice = {
        files, more in
        AppModel.quitMovedAlert(files, more: more).runModal() == .alertSecondButtonReturn ? .discard : .keepEditing
    }

    /// The question of `confirmQuitMoved`: each file with its workspace and why it cannot be saved here; "Keep
    /// editing", and "Quit without saving" (or "Go on without saving" when `more` questions follow), which loses
    /// the text and is marked so.
    static func quitMovedAlert(_ files: [(path: String, workspace: String, reason: String)], more: Bool) -> NSAlert {
        let names = files.map { ($0.path as NSString).lastPathComponent }
        let what = files.count == 1 ? names[0] : "\(files.count) files"
        let alert = NSAlert()
        alert.messageText = more ? "Go on without saving \(what)?" : "Quit without saving \(what)?"
        let lines = files.map { AppModel.cannotBeSaved($0.path, workspace: $0.workspace, reason: $0.reason) }
        alert.informativeText = (lines + (more ? ["The other files that are not saved are asked about next."] : [])).joined(separator: "\n")
        alert.addButton(withTitle: "Keep editing")
        alert.addButton(withTitle: more ? "Go on without saving" : "Quit without saving").hasDestructiveAction = true
        return alert
    }

    /// Card A963. Why the text of an editor cannot be saved at a quit, in the
    /// move's words, with its workspace (card A963b): "notes.txt in Standings
    /// tie-break cannot be saved here: the workspace moved to Studio. Copy its
    /// text first."
    static func cannotBeSaved(_ path: String, workspace: String, reason: String) -> String {
        let lower = reason.prefix(1).lowercased() + reason.dropFirst()
        let move = reason.hasPrefix("Moving") ? "is \(lower)" : lower
        return "\((path as NSString).lastPathComponent) in \(workspace) cannot be saved here: the workspace \(move). Copy its text first."
    }

    /// Card A963. The editors of a moving or moved workspace that the owner
    /// chose to quit without, while the saves of the others run: the quit
    /// that the saves ask for again does not ask about them a second time.
    private var quitLeaves: Set<String> = []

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
        func title(_ key: ReviewController.Key) -> String {
            let workspace = workspaces.first { $0.0 == key.hostID && $0.1.workspaceID == key.workspaceID }?.1
            return workspace.map(WorkspaceHeader.title) ?? "another workspace"
        }
        func identity(_ item: (key: ReviewController.Key, path: String)) -> String { "\(item.key.hostID)/\(item.key.workspaceID)/\(item.path)" }
        // Card A963: the text of an editor of a workspace that moves or moved cannot be saved here (A945c). The
        // owner keeps editing (that editor shows, read-only, to copy its text), or goes on without it. Card A963b:
        // moved and not moved are told apart once, before any question: the app goes on while a question is up, and
        // an editor whose workspace starts to move then is still asked about, never left out of both.
        let reasons = unsaved.map { review.movedReason($0.key) }
        let moved = zip(unsaved, reasons).compactMap { item, reason in reason.map { (item: item, reason: $0) } }
        let rest = zip(unsaved, reasons).compactMap { item, reason in reason == nil ? item : nil }
        let asked = moved.filter { !quitLeaves.contains(identity($0.item)) }
        if !asked.isEmpty {
            let files = asked.map { (path: $0.item.path, workspace: title($0.item.key), reason: $0.reason) }
            guard confirmQuitMoved(files, !rest.isEmpty) == .discard else {
                quitLeaves = []
                work.show(workspaceID: asked[0].item.key.workspaceID, onHost: asked[0].item.key.hostID)
                return false
            }
            quitLeaves.formUnion(asked.map { identity($0.item) })
        }
        guard !rest.isEmpty else { return true }
        switch confirmQuit(rest.map { (path: $0.path, workspace: title($0.key)) }) {
        case .keepEditing:
            quitLeaves = []
            return false
        case .discard:
            return true
        case .save:
            // The saves of an earlier question quit the app when they are done.
            guard quitSaves == nil else { return false }
            quitSaves = Task {
                let failed = await review.saveUnsavedEditors()
                quitSaves = nil
                // An editor of a workspace that moves or moved is no failure: the owner chose to quit without it.
                let left = failed.flatMap { review.movedReason($0.key) == nil ? $0 : nil }
                    ?? review.unsavedEditors.first { review.movedReason($0.key) == nil }
                guard let left else {
                    quitAgain()
                    return
                }
                quitLeaves = []
                notice("Bastion did not quit: \((left.path as NSString).lastPathComponent) was not saved")
                work.show(workspaceID: left.key.workspaceID, onHost: left.key.hostID)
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
        // Card A976: the token reads of the engine show as the app's own. The
        // main queue keeps the order of their two calls.
        await engine.onTokenRead { [weak self] record, waiting in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.tokenRead(record, waiting) }
            }
        }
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
        guard let token = try await tokenToConnect(record) else { return }
        await attach(record, token: token)
    }

    /// The token of `record` for a connection, or `nil` after the notice
    /// "… Pair it again." The read may wait for a Keychain prompt: `nil`
    /// too when the app quits in that time (card A976b).
    private func tokenToConnect(_ record: HostRecord) async throws -> String? {
        let read: String?
        do {
            read = try await readToken(of: record)
        } catch let error where !record.isLocal {
            // The owner denied the Keychain's prompt, or the Keychain failed:
            // the host waits for a pairing, as with no token (card A976).
            NSLog("Pitwall: the token of %@ was not read: %@", record.name, "\(error)")
            read = nil
        }
        guard let token = read else {
            notice("\(record.name) has no token on this Mac. Pair it again.")
            return nil
        }
        return stopping ? nil : token
    }

    /// The connection of `record` with `token`, its listeners, and its place
    /// in `hosts`, in place of any host of that ID.
    private func attach(_ record: HostRecord, token: String) async {
        let dialer = dialer(record)
        // A host takes only a client of its own build. The Local engine is
        // the one of this app. A remote host gets the same programs from the
        // same deploy, so its build is the build of this engine too.
        let build = await engine.build ?? ""
        if !build.isEmpty { newerHosts.build = build }
        let connection = makeConnection?(record) ?? Connection(dialer: dialer, credentials: Credentials(deviceID: record.deviceID, token: token, build: build))
        let id = record.id
        let listener = Task { [weak self] in
            for await event in connection.events {
                self?.handle(event, from: id)
            }
        }
        let chatListener = Task { [weak self] in
            for await event in connection.chatEvents {
                self?.newer(event, from: id)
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
            record: record, connection: connection, listener: listener, chatListener: chatListener, gitListener: gitListener, tools: ToolsStore(),
            token: token)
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
        // Card A976b: one live connection for an ID. A host of that ID (a
        // second connect while the read waited, "Connect again", a machine
        // added again) ends first; no wait between the last look and the insert.
        while let old = hosts.removeValue(forKey: id) {
            await end(old)
        }
        guard !stopping else {
            await end(host)
            return
        }
        hosts[id] = host
        await connection.start()
        // Card A976c: another connect of this ID came while this one started,
        // or the app quits (A976d).
        if hosts[id]?.connection !== connection || stopping {
            await connection.stop()
            return
        }
        if !record.isLocal {
            warnWhenUnreachable(id)
        }
    }

    /// Card A976b. A host that leaves the app: its timer and its listeners
    /// first, so that the end of its connection reaches no other host of its
    /// ID, then its connection.
    private func end(_ host: Host) async {
        host.updateRetry?.cancel()
        host.listener.cancel()
        host.chatListener.cancel()
        host.gitListener.cancel()
        host.deviceListener?.cancel()
        await host.connection.stop()
    }

    // MARK: - The Keychain (card A976)

    /// The hosts whose token the app reads now, in the order the reads
    /// began. The Keychain holds a read until the owner answers its prompt,
    /// and the status bar's machine item says so in that time.
    private(set) var keychainWaits: [HostRecord] = []

    /// The token of `record`, read off the main thread: the window draws and
    /// its menus open while the Keychain waits.
    private func readToken(of record: HostRecord) async throws -> String? {
        tokenRead(record, true)
        defer { tokenRead(record, false) }
        return try await tokens.readToken(forHost: record.id)
    }

    /// A token read begins (`waiting`) or ends.
    private func tokenRead(_ record: HostRecord, _ waiting: Bool) {
        if waiting {
            keychainWaits.append(record)
        } else if let index = keychainWaits.firstIndex(where: { $0.id == record.id }) {
            keychainWaits.remove(at: index)
        }
        render()
    }

    // MARK: - A refused host, tried again (card A977)

    /// Tests only: how the update retry waits `Limits.updateRetry`. A test
    /// gives a clock that it moves by hand. A cancelled wait throws.
    var waitForUpdateRetry: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// One timer for a host that refused this app with `UPDATE_REQUIRED`:
    /// after `Limits.updateRetry` its connection starts again, one
    /// connection attempt, unless the host connected or left the app in
    /// that time. A new refusal sets the next timer.
    private func retryAfterUpdate(_ hostID: String) {
        guard !stopping, var host = hosts[hostID] else { return }
        host.updateRetry?.cancel()
        let (connection, wait) = (host.connection, waitForUpdateRetry)
        host.updateRetry = Task { [weak self] in
            do {
                try await wait(.seconds(Limits.updateRetry))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, !self.stopping, let current = self.hosts[hostID], current.connection === connection,
                current.connectionState == .rejected(.updateRequired)
            else { return }
            self.hosts[hostID]?.updateRetry = nil
            await connection.start()
        }
        hosts[hostID] = host
    }

    /// "Connect again" is on for a host that is not connected and that no
    /// connection reaches for now: refused, down, or between two tries.
    static func canConnectAgain(_ state: ConnectionState?) -> Bool {
        switch state {
        case .disconnected?, .rejected?, .unverified?, .keyMissing?: true
        case .connecting?, .handshaking?, .ready?, nil: false
        }
    }

    /// "Connect again" of a host's menu, at once, in place of the next timer
    /// or wait, and with no command lost:
    /// - refused with `UPDATE_REQUIRED`, or its key missing: the run loop
    ///   ended at the refusal, so a new one starts, as the timer does;
    /// - refused otherwise (an unknown device, a revoked one): the owner may
    ///   have paired it again, so its token is read again, as at launch. The
    ///   same token starts the same connection again; a new one replaces it;
    /// - down: a run loop that ended starts again, and one that waits tries now.
    /// Nothing happens when the host was replaced or connected in the meantime.
    func connectAgain(_ hostID: String) {
        guard var host = hosts[hostID], Self.canConnectAgain(host.connectionState) else { return }
        host.updateRetry?.cancel()
        host.updateRetry = nil
        hosts[hostID] = host
        let (connection, state) = (host.connection, host.connectionState)
        Task { [weak self] in
            // Card A976c: the same host, on the same connection, still not connected. A976d: and not one
            // that the app ended in place (`rejected` renews the Local engine's token so).
            guard let self, !self.stopping, let current = self.hosts[hostID], current.connection === connection,
                !current.listener.isCancelled, Self.canConnectAgain(current.connectionState)
            else { return }
            switch state {
            case .rejected(.updateRequired), .keyMissing:
                await connection.start()
            case .rejected:
                let token: String?
                do {
                    token = try await self.tokenToConnect(current.record)
                } catch {
                    self.notice("\(current.record.name): the app could not connect to it again: \(error)")
                    return
                }
                // The read may have waited for a prompt: the host must still be the same.
                guard let token, let now = self.hosts[hostID], now.connection === connection, !now.listener.isCancelled,
                    Self.canConnectAgain(now.connectionState)
                else { return }
                guard token == now.token else {
                    await self.attach(now.record, token: token)
                    self.render()
                    return
                }
                await connection.start()
                self.render()
            default:
                await connection.start()
                await connection.dialNow()
            }
            // Card A976d: replaced while it started, or the app quits: this connection is nobody's now.
            if self.hosts[hostID]?.connection !== connection || self.stopping {
                await connection.stop()
            }
        }
    }

    // MARK: - What a connection tells

    private func handle(_ event: ConnectionEvent, from hostID: String) {
        guard var host = hosts[hostID] else { return }
        switch event {
        case .state(let state):
            host.connectionState = state
            if state == .ready {
                host.failure = nil
                host.updateRetry?.cancel()
                host.updateRetry = nil
            }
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
            // A host of an older part has no `move`: it gets no move item (3.4).
            host.features = welcome.features
            host.welcomeHostID = welcome.hostID
            host.welcomeBuild = welcome.build
            host.welcomeOS = welcome.os
            hosts[hostID] = host
            connections[hostID, default: 0] += 1
            presence.hostReady(hostID, version: welcome.protocol)
        case .host(let message):
            // Card A725. Drawn by the `render` at the end.
            newerHosts.received(message, from: hostID)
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
            // Card A977: the update needs nobody on this Mac, so the host is tried again.
            retryAfterUpdate(hostID)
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
                try await self.tokens.writeToken(nil, forHost: record.id)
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
        }
    }

    /// The list of the workspaces (the menu item "Workspaces"). The dock's
    /// list is always open: its tab comes forward (card A911).
    public func toggleWorkspaceList() {
        dock.showWorkspaces()
    }

    /// New Terminal (cmd-T). With a workspace selected: a terminal in that
    /// workspace. Else, with one machine, a terminal there, and with more,
    /// the menu of the machines.
    public func addTab() {
        // A workspace that moves or moved is read-only (CONTRACTS-8.md 7.12).
        if let selected = work.selected, WorkspaceMoveRows.isReadOnly(selected.workspace) {
            NSSound.beep()
            return
        }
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
        // The menu goes into the content of the window.
        guard let view = host.window?.contentView else { return }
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
            guard let self, !self.stopping, let host = self.hosts[hostID], Self.doesNotAnswer(host.connectionState) else { return }
            let failure = await host.connection.lastFailure
            // Card A1704b: the machine may have answered during the read.
            guard !self.stopping, let now = self.hosts[hostID], now.connection === host.connection, Self.doesNotAnswer(now.connectionState)
            else { return }
            let what = "\(host.record.name) does not answer\(failure.map { " (\($0))" } ?? "")."
            // Card A1704b (CONTRACTS-17.md 4.3 rule 3): the line has the button
            // "Connect again". With no chat in front (a first run), it shows at
            // the top of the Workspaces list.
            let notice = UnansweredNotice(
                hostID: hostID, text: "\(what) Check that Tailscale is connected on both Macs.",
                connecting: !Self.canConnectAgain(now.connectionState))
            let shown = self.chat.showNotice(notice)
            self.unanswered[hostID] = (notice, !shown)
            self.notice("\(what) Check that Tailscale is connected on both Macs, and that the engine runs there (pitwall doctor).")
            self.render()
        }
    }

    // MARK: A machine that does not answer (card A1704b)

    /// The notice of each machine that does not answer, by its ID, until it
    /// answers or leaves the app. `onList`: no chat was in front to show it
    /// (a first run), so it shows at the top of the Workspaces list, until
    /// the owner closes it there.
    private var unanswered: [String: (notice: UnansweredNotice, onList: Bool)] = [:]

    /// The states of a machine that its notice "does not answer" is about:
    /// not ready, and not refused (a refusal is an answer, which the
    /// machine's item tells). `nil`: the machine left the app.
    static func doesNotAnswer(_ state: ConnectionState?) -> Bool {
        switch state {
        case .ready?, .rejected?, nil: false
        case .disconnected?, .connecting?, .handshaking?, .unverified?, .keyMissing?: true
        }
    }

    /// The notices of the machines that do not answer, each button as its
    /// machine's state has it now: "Connecting…" while an attempt runs, else
    /// "Connect again", which does what the item of the host chip's menu
    /// does. A machine that answers now, or that left the app, takes its
    /// notice away: above the chat that shows it, and at the top of the
    /// Workspaces list. Called by `render`, before the chat draws its panes.
    private func showUnanswered() {
        unanswered = unanswered.filter { Self.doesNotAnswer(hosts[$0.key]?.connectionState) }
        var notices: [String: UnansweredNotice] = [:]
        for (hostID, shown) in unanswered {
            var notice = shown.notice
            notice.connecting = !Self.canConnectAgain(hosts[hostID]?.connectionState)
            notices[hostID] = notice
        }
        chat.showUnanswered(notices) { [weak self] hostID in self?.connectAgain(hostID) }
        guard let list = (dock.workShell.view.list as? WorkPanelView)?.list else { return }
        let onList = order.compactMap { id in unanswered[id]?.onList == true ? notices[id] : nil }
        if list.unanswered != onList { list.unanswered = onList }
        list.onConnectAgain = { [weak self] hostID in self?.connectAgain(hostID) }
        list.onCloseUnanswered = { [weak self] hostID in
            self?.unanswered[hostID] = nil
            self?.render()
        }
    }

    /// The Keychain service of the tokens of the hosts.
    public static let keychainService = "dev.pitwall.hosts"

    /// The looks a script's wait for a host makes before it may give up, as
    /// well as its 60 seconds: 200 looks of 50 ms are 10 seconds on an idle
    /// Mac, and more than the 60 seconds only on a loaded one.
    static let scriptWaitLooks = 200

    /// For a try by a script: waits until the host of that name is ready (at
    /// most 60 seconds: the lead, train 4: 15 ran out under the whole test
    /// suite) and opens a terminal there.
    @discardableResult
    public func openTerminal(onHostNamed name: String) async throws -> String {
        // The lead, 21 Nov: under a loaded suite 60 seconds pass in a few looks
        // (card A946); the wait also gives the host `scriptWaitLooks` looks.
        let deadline = ContinuousClock.now + .seconds(60)
        var looks = 0
        while ContinuousClock.now < deadline || looks < Self.scriptWaitLooks {
            looks += 1
            if let host = hosts.values.first(where: { $0.record.name == name }), host.connectionState == .ready, host.state.epoch != nil {
                return try await newTerminal(onHost: host.record.id)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AppError.host("\(name) was not ready in 60 seconds")
    }

    /// For a try by a script: adds the folder at `path` as a project of the
    /// Local engine. With `newWorkspace` it also makes one workspace there,
    /// waits until it is ready (at most 60 seconds) and opens a terminal in it.
    public func openProject(atPath path: String, newWorkspace: Bool) async throws {
        // The lead, train 4: 15 seconds ran out under the whole test suite;
        // 21 Nov: 60 seconds too, at load 300, so the wait also counts looks.
        let deadline = ContinuousClock.now + .seconds(60)
        var looks = 0
        while !hosts.values.contains(where: { $0.record.isLocal && $0.connectionState == .ready && $0.state.epoch != nil }) {
            looks += 1
            guard ContinuousClock.now < deadline || looks < Self.scriptWaitLooks else {
                throw AppError.host("the Local engine was not ready in 60 seconds")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let hostID = hosts.values.first(where: { $0.record.isLocal })?.record.id else { return }
        let projectID = try await work.openProject(atPath: path, onHost: hostID)
        guard newWorkspace else { return }
        guard let workspaceID = await work.newWorkspace(projectID: projectID, onHost: hostID) else {
            throw AppError.host(lastNotice ?? "no workspace was made")
        }
        // T1701: at load 150 a new workspace of part 17 (its Setup terminal opens in the step WORKTREE) took longer than
        // 60 seconds, and the error had an empty cause: a workspace that did not fail has no error message. This wait
        // counts looks too, as the one above, and its time limit says so.
        let ready = ContinuousClock.now + .seconds(60)
        looks = 0
        while work.selected?.workspace.state != .ready {
            looks += 1
            if let workspace = work.selected?.workspace, workspace.state == .failed {
                throw AppError.host("the workspace was not ready: \(workspace.error.message)")
            }
            guard ContinuousClock.now < ready || looks < Self.scriptWaitLooks else {
                throw AppError.host("the workspace was not ready: 60 seconds are over")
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

    /// Card A3101. The record of a host of the app, by its record ID: the
    /// address that the status bar's list of machines shows.
    func hostRecord(_ id: String) -> HostRecord? {
        hosts[id]?.record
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
        if !work.isListOpen {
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
        // Card A1704 (CONTRACTS-17.md 4.3 rule 4). The terminal "Setup" of a new workspace shows by itself one time
        // for each workspace, as soon as it appears: the engine opens it at the end of the step WORKTREE for every
        // project (3.3), and the owner sees each step of the setup. A workspace is new when the app saw it being
        // made: an old one does not bring its Setup tab forward again after a launch.
        for state in hosts.values {
            for made in state.work.workspaces where made.state == .creating { workspacesMade.insert(made.workspaceID) }
        }
        if let workspace, workspacesMade.contains(workspaceID), !setupsShown.contains(workspaceID),
            let setup = shown.flatMap(\.state.terminals).first(where: {
                $0.workspaceID == workspaceID && ($0.name == "Setup" || $0.id == workspace.workspace.setupTerminalID)
            }),
            tabs.contains(where: { $0.id == setup.id })
        {
            setupsShown.insert(workspaceID)
            openedTabID = setup.id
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
            title: selected?.title ?? "Bastion",
            subtitle: terminal?.folder ?? "",
            hosts: inputs.map(\.chip),
            headerHostID: selected?.hostID ?? inputs.first?.chip.id,
            tabs: tabs,
            selectedTabID: selected?.id,
            drawer: drawer)
        // The header of the selected workspace, then the branch of a chat.
        let model = chat.decorate(work.decorate(base))
        // The shell builds its views again, and the terminal leaves the
        // window for a moment. It keeps the keyboard when it had it: the
        // steps of a new workspace change the model while the owner types.
        let shownView = shownTerminalID.flatMap { surface(of: $0) }
        let hadKeyboard = shownView.map { (host.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } ?? false
        if host.model != model {
            host.model = model
        }
        // Card A725. The banner of the host of the window, when it is newer than this app.
        let newer = model.headerHostID.flatMap { id in newerHosts.shown.contains(id) ? hosts[id].map { (id: id, name: $0.record.name) } : nil }
        dock.setNewerHost(newer.map { Self.newerText($0.name) }) { [weak self] in
            guard let self, let newer else { return }
            newerHosts.close(newer.id)
            render()
        }
        // The dock has every drawer as a tab: a drawer only brings its tab
        // forward once, and the next ask does it again.
        drawer = nil
        work.render()
        // Card A1704b: the notice of a machine that does not answer, above a chat or at the top of the list.
        showUnanswered()
        chat.render()
        if host.shownDrawers.contains(.tools), let shown = chat.shown, toolsAsked != shown.chatID {
            readChatTools()
        }
        review.render()
        usage.render()
        archive.render()
        renderMoveSheets()
        pairing.render()
        // The count of the rail and the notifications, from the dots of now.
        let dots = chat.railDots()
        host.unreadCount = NextUnread.count(rail: dots)
        notify(dots)
        presence.chatInFront(chat.shown)
        getStarted.refresh()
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
            if let view, view.window != nil, work.sheet == nil, !chat.hasSheet, !pairing.hasSheet, !moveSheetIsOpen {
                host.window?.makeFirstResponder(view)
            }
        }
        onChange?()
    }

    /// The workspaces whose "Setup" terminal showed by itself already (card A1704).
    private var setupsShown: Set<String> = []
    /// Card A1704. The workspaces that the app saw being made (`CREATING`): their Setup tab may show by itself.
    private var workspacesMade: Set<String> = []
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

    /// Card A42. The agents of the host whose work the window shows: the
    /// menu of the app (CONTRACTS-5.md 18.4). Card A948: the Settings
    /// window's Agents page, with that host.
    public func openAgentsSheet() {
        guard let hostID = work.currentHostID ?? order.first else {
            NSSound.beep()
            return
        }
        chat.openAgentsSheet(onHost: hostID)
    }

    /// Card A948. Opens the Settings window at a page. A test sets its own:
    /// the real one puts a window on the screen.
    public var openSettings: @MainActor (SettingsPageID) -> Void = { SettingsWindowController.open(page: $0) }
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
    /// Card A952. Puts a card of the device tool on the screen, above the
    /// other windows. A test sets its own: no window comes on its screen.
    var presentDeviceCard: @MainActor (DeviceCardPanel) -> Void = { $0.orderFrontRegardless() }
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
    /// The last list read for each organization ("<host>/<organization>"),
    /// for the tools of the Account page (11.2, card A949).
    private var organizationTools: [String: (chatID: String, tools: PWChatTools)] = [:]
    /// Card A949b. The organization whose tools the Account page shows now;
    /// nil while it shows none. A change of the host's tools reads them again
    /// only then.
    private(set) var organizationToolsShown: OrganizationRef?
    /// Card A948. The MCP servers of the Agents page: their host, the form
    /// that is open and the error of the last command.
    private var serversPage: (hostID: String, model: McpServersModel)?
    /// The commands of the servers, one after the other: a secret goes after
    /// the server that it is for.
    private var serversQueue: Task<Void, Never>?
    private var loginRunning = false
    /// The last "Save" of a server failed: its secrets are not sent.
    private var lastSaveFailed = false
    /// Card A948c. Grow each time a form of the Agents page's servers or
    /// sub-agents opens or closes: an answer closes or fills its own form,
    /// never a newer one.
    private var serversFormNumber = 0
    private var subAgentsFormNumber = 0
    /// Card A948. The sub-agents of the Agents page: their host, the
    /// organization chosen, the form that is open and the last error.
    private var subAgentsPage: (hostID: String, model: SubAgentsModel)?
    /// Card A948b. Grows at each "MCP servers…" of a host's menu: the
    /// Agents page scrolls to the servers.
    private(set) var serversFocus = 0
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
                || self.moveSheetIsOpen
        }
        return pairing
    }()

    /// The presence of this Mac on each host of protocol 2 (card A713, CONTRACTS-7.md 7.4).
    lazy var presence = MacPresence { [weak self] hostID, presence in self?.sendPresence(presence, toHost: hostID) }
    /// The last `set_presence` of each host: the next one waits for it, so they arrive in order.
    private var presenceSends: [String: Task<Void, Never>] = [:]

    // MARK: Part 8 (card A806)

    /// The moves that this app ran, by workspace ID. In memory only: after
    /// a restart the app no longer knows the target of a source in `MOVING`
    /// (the safe side of CONTRACTS-8.md 7.9).
    fileprivate var moveRuns: [String: MoveRun] = [:]
    /// The workspace of the open move sheet, and its two ends.
    fileprivate var moveSheetFor: (workspaceID: String, source: MoveEnd, target: MoveEnd)?
    /// The workspace whose move runs in this app now (`MoveRunner.running`).
    fileprivate(set) var moveRunning: String?
    fileprivate var moveRunWatched = false
    /// The workspaces whose "Try again" (`move_in_finish`) is on its way.
    fileprivate var finishing: Set<String> = []
    /// "Remove the old copy…" or "Remove the half-made copy…": its host and its model.
    fileprivate var oldCopy: (hostID: String, model: OldCopyModel)?
    /// The move sheet or the old copy sheet over the window, and its height.
    fileprivate var moveOverlay: (view: SheetOverlay, height: CGFloat)?

    // MARK: Part 8 (card A806b): "Add a machine…"

    /// The one tool of the app (`Contents/Helpers/pitwall`). A test gives a script, never a real ssh.
    lazy var machineTool = MachineTool(program: config.toolPath)
    /// The open sheet: its controller, its view, its overlay.
    fileprivate var addMachine: (controller: AddMachineController, view: AddMachineSheet, overlay: SheetOverlay)?
    /// The run of the tool now: one at a time. A closed sheet or a quit app cancels it,
    /// which ends the process (`MachineTool.run`).
    fileprivate var machineRunTask: Task<Void, Never>?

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
        guard let highest = reject?.protocolMax, highest >= Limits.protocolVersionMin else { return "Update Bastion on \(hostName)." }
        return "Update Bastion on this Mac."
    }

    /// Card A725. The words of the banner of a host newer than this app
    /// (CONTRACTS-7.md 2.6): fixed, but for the name of the record by the
    /// name rule.
    static func newerText(_ hostName: String) -> String {
        "Bastion on \(NewerHosts.shownName(hostName)) is newer than this app. Update Bastion on this Mac to see everything."
    }

    /// Card A725. A chat event of `hostID` that this build does not know
    /// shows the banner of that host.
    private func newer(_ event: ChatEvent, from hostID: String) {
        if newerHosts.received(event, from: hostID) { render() }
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
    ///    "The server gave a login page that Bastion does not open.";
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
        // Card A971c. The host may answer `begin_mcp_login` after the catcher's wait (it was offline): then the
        // catcher is closed, and a page opened now would send the owner's login to a port that no longer listens.
        guard catcher.isOpen else { throw LateHost() }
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

    /// Card A971c. The host answered `begin_mcp_login` after the catcher had closed: no page is opened.
    public struct LateHost: Error, CustomStringConvertible {
        public var description: String { "The host answered too late to log in. Try again." }
    }

    /// The host gave a login page that the app does not open (8.5 rule 2).
    public struct RefusedPage: Error, CustomStringConvertible {
        public var description: String { "The server gave a login page that Bastion does not open." }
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
        // The tools of the Account page are the list of the last chat of its
        // organization: it is read again (card A949), while they show (A949b).
        if let page = organizationToolsShown, page.hostID == hostID {
            let key = "\(hostID)/\(page.organizationID)"
            if let last = organizationTools[key], change.asksForChat(organizationID: page.organizationID, workspaceID: ""),
                let chat = hosts[hostID]?.work.chats.first(where: { $0.chatID == last.chatID })
            {
                readTools(of: chat.chatID, workspaceID: chat.workspaceID, onHost: hostID)
            }
        }
    }

    // MARK: The menu of the host chip

    /// The menu of the host chip: "Connect again" (card A977), "Screen
    /// Sharing" for a host on the tailnet, "MCP servers…", and the two
    /// switches of the device tool for a host on the tailnet (14.2 rule 1).
    /// Card A806: the move items of the selected workspace, or the items of
    /// a `MOVED` one.
    ///
    /// Card A926. `hostID`: the machine of a chip at the top of the tab
    /// Workspaces, whose menu is this one too; `nil`, the host of the title
    /// bar's chip.
    func fullHostChipMenu(forHost chosen: String? = nil) -> NSMenu? {
        guard let hostID = chosen ?? host.model.headerHostID, let record = hosts[hostID]?.record else { return nil }
        var menu = HostChipMenu.make(endpoint: record.endpoint) { [weak self] url in self?.openScreenSharing(url) }
        menu = HostChipMenu.addServersItem(to: menu) { [weak self] in self?.openServersSheet(onHost: hostID) }
        if !record.isLocal {
            menu = HostChipMenu.addDeviceItems(to: menu, hostName: record.name, switches: record.deviceTool ?? DeviceToolSwitches()) {
                [weak self] switches in self?.setDeviceSwitches(switches, ofHost: hostID)
            }
        }
        menu = pairing.addItem(to: menu, hostID: hostID)
        // Card A806b: "Add a machine…", always on (it runs the tool of this Mac).
        let full = HostChipMenu.addMachineItem(to: addMoveItems(to: menu, hostID: hostID)) { [weak self] in self?.openAddMachine() }
        // Card A977: "Connect again", first, on while the host is not connected.
        return HostChipMenu.addConnectAgainItem(to: full, enabled: Self.canConnectAgain(hosts[hostID]?.connectionState)) { [weak self] in
            self?.connectAgain(hostID)
        }
    }

    // MARK: The MCP servers of a host (11.4): the Agents page (card A948)

    /// "MCP servers…" of a host's menu: the Settings window's Agents page,
    /// with this host, scrolled to its servers.
    public func openServersSheet(onHost hostID: String) {
        guard hosts[hostID] != nil else { return }
        serversFocus += 1
        chat.openAgentsSheet(onHost: hostID)
    }

    /// The servers and organizations of a host, with the form and the error
    /// of the Agents page when it shows that host.
    func serversModel(onHost hostID: String) -> McpServersModel {
        var model = serversPage.flatMap { $0.hostID == hostID ? $0.model : nil } ?? McpServersModel()
        guard let host = hosts[hostID] else { return model }
        model.servers = host.tools.servers
        model.organizations = host.work.organizations
        // The form of a server takes its new `secrets_set`: "Set" after a save.
        if var form = model.form, !form.isNew, let server = model.servers.first(where: { $0.serverID == form.serverID }) {
            form.secretsSet = server.secretsSet
            model.form = form
        }
        return model
    }

    private func setServersModel(onHost hostID: String, _ change: (inout McpServersModel) -> Void) {
        var model = serversPage.flatMap { $0.hostID == hostID ? $0.model : nil } ?? McpServersModel()
        change(&model)
        serversPage = (hostID, model)
        render()
    }

    /// Card A948b. What a command of the servers gave, once it came back:
    /// dropped when the Agents page shows another host now, so a slow reply
    /// never lands on another machine's page.
    private func serversReply(onHost hostID: String, _ change: (inout McpServersModel) -> Void) {
        guard chat.part5.agentsHost == hostID else { return }
        setServersModel(onHost: hostID, change)
    }

    /// What the owner did to the MCP servers of a host in the Agents page.
    func serversAction(_ action: McpServersAction, onHost hostID: String) {
        guard let host = hosts[hostID] else { return }
        switch action {
        case .add:
            // Card A948c: an open form is never replaced; it is saved or cancelled first.
            guard serversModel(onHost: hostID).form == nil else { return }
            serversFormNumber += 1
            // "On in": by default the organization of the open chat (6.1).
            let organizations = host.work.organizations.map(\.organizationID)
            let ofChat = chat.shown.flatMap { organizationID(ofWorkspace: $0.workspaceID, onHost: $0.hostID) }
            let onIn = ofChat.flatMap { organizations.contains($0) ? $0 : nil } ?? organizations.first ?? ""
            setServersModel(onHost: hostID) {
                $0.form = McpServerForm(onIn: onIn)
                $0.error = ""
            }
        case .edit(let serverID):
            guard serversModel(onHost: hostID).form == nil, let server = host.tools.servers.first(where: { $0.serverID == serverID }) else { return }
            serversFormNumber += 1
            setServersModel(onHost: hostID) {
                $0.form = McpServerForm(server: server)
                $0.error = ""
            }
        case .cancel:
            serversFormNumber += 1
            setServersModel(onHost: hostID) {
                $0.form = nil
                $0.error = ""
            }
        case .upsert(let server):
            serversCommand("The server was not saved", onHost: hostID, save: serversFormNumber) { _ = try await $0.upsertMcpServer(server) }
        case .setSecret(let serverID, let slot, let value):
            // The value lives in this closure only, until the command is sent (11.4).
            serversCommand("The secret \(slot) was not saved", onHost: hostID, afterSave: true) {
                try await $0.setMcpSecret(serverID: serverID, slot: slot, value: value)
            }
        case .setToolState(let organizationID, let key, let state):
            serversCommand("The server was not turned off in another organization", onHost: hostID, afterSave: true) {
                try await $0.setToolState(organizationID: organizationID, workspaceID: "", key: key, state: state)
            }
        case .remove(let serverID):
            serversCommand("The server was not removed", onHost: hostID) { try await $0.removeMcpServer(serverID) }
        case .reconnect(let serverID):
            serversCommand("The server was not connected again", onHost: hostID) { _ = try await $0.reconnectMcpServer(serverID) }
        case .logIn(let serverID):
            logIn(serverID, onHost: hostID)
        }
    }

    /// One command of the servers, after the ones before it. `save`: the
    /// upsert of "Save" of the form of that number, which closes it when it
    /// worked (card A948c: that form only). `afterSave`: a secret or a
    /// setting that follows it, sent only when that upsert worked.
    private func serversCommand(
        _ what: String, onHost hostID: String, save: Int? = nil, afterSave: Bool = false,
        _ run: @escaping @MainActor (Connection) async throws -> Void
    ) {
        guard let connection = hosts[hostID]?.connection else { return }
        let previous = serversQueue
        serversQueue = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if afterSave, self.lastSaveFailed { return }
            do {
                try await run(connection)
                if let save {
                    self.lastSaveFailed = false
                    guard save == self.serversFormNumber else { return }
                    self.serversFormNumber += 1
                    self.serversReply(onHost: hostID) {
                        $0.form = nil
                        $0.error = ""
                    }
                }
            } catch {
                if save != nil { self.lastSaveFailed = true }
                let text = "\(what): \(Self.text(of: error))"
                // The refusal of a form that the owner closed shows in the notice alone.
                if save == nil || save == self.serversFormNumber { self.serversReply(onHost: hostID) { $0.error = text } }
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
            setServersModel(onHost: hostID) { $0.error = "The URL of \(server.name) is not a URL." }
            return
        }
        loginRunning = true
        let connection = host.connection
        let open = openLoginPage
        Task { [weak self] in
            do {
                _ = try await McpLoginFlow.run(serverID: serverID, serverURL: serverURL, on: connection, wait: Limits.oauthLoginWait, open: open)
                self?.serversReply(onHost: hostID) { $0.error = "" }
            } catch {
                let text = AppModel.text(of: error)
                self?.serversReply(onHost: hostID) { $0.error = text }
                self?.notice("The login of \(server.name) did not finish: \(text)")
            }
            self?.loginRunning = false
        }
    }

    // MARK: The tools of an organization: the Account page (11.2, card A949)

    /// The tools of an organization of a host, for the Account page: the list
    /// of the last chat of the organization that was read, at the scope of the
    /// organization (`organizationToolsModel`). Nil for a host the app does
    /// not know.
    func organizationTools(of ref: OrganizationRef) -> ToolsDrawerModel? {
        guard let host = hosts[ref.hostID] else { return nil }
        return Self.organizationToolsModel(listed: organizationTools["\(ref.hostID)/\(ref.organizationID)"]?.tools, servers: host.tools.servers)
    }

    /// The Account page shows the tools of `ref` (nil: none, it left or its
    /// window closed). A new one is read: the list of one of its chats (the
    /// first of the host's list that is in it). With no chat, the page shows
    /// the servers alone.
    func showOrganizationTools(_ ref: OrganizationRef?) {
        guard ref != organizationToolsShown else { return }
        organizationToolsShown = ref
        guard let ref, let host = hosts[ref.hostID],
            let chat = host.work.chats.first(where: { organizationID(ofWorkspace: $0.workspaceID, onHost: ref.hostID) == ref.organizationID })
        else { return }
        readTools(of: chat.chatID, workspaceID: chat.workspaceID, onHost: ref.hostID)
    }

    /// A switch or a menu of the Account page's tools: for the organization,
    /// with no workspace (11.2), as the sheet's "Tools" tab sent it.
    func setOrganizationTool(_ key: String, to state: PWToolState, of ref: OrganizationRef) {
        setToolState(organizationID: ref.organizationID, workspaceID: "", key: key, state: state, onHost: ref.hostID)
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

    /// `expected`: the host, the organization and the form that a command was
    /// sent for (cards A948b, A948c); its reply is dropped when the Agents
    /// page shows another one now, so a slow reply never lands on another
    /// organization's page or form. (Card A949: the organization's sheet,
    /// which had a list of its own, is gone.)
    private func setSubAgents(expected: (hostID: String, organizationID: String, form: Int)? = nil, _ change: (inout SubAgentsModel) -> Void) {
        guard var page = subAgentsPage else { return }
        if let expected,
            page.hostID != expected.hostID || page.model.organizationID != expected.organizationID || chat.part5.agentsHost != expected.hostID
                || subAgentsFormNumber != expected.form
        {
            return
        }
        change(&page.model)
        subAgentsPage = page
        render()
    }

    private func subAgentsAction(_ action: SubAgentsAction, onHost hostID: String) {
        guard let connection = hosts[hostID]?.connection else { return }
        // Card A948c: an open form of the page is never replaced; it is saved or cancelled first.
        let formIsOpen = subAgentsPage?.hostID == hostID && subAgentsPage?.model.form != nil
        switch action {
        case .add:
            guard !formIsOpen else { return }
            subAgentsFormNumber += 1
            setSubAgents {
                $0.form = SubAgentForm(organizationID: $0.organizationID)
                $0.error = ""
            }
        case .cancel:
            subAgentsFormNumber += 1
            setSubAgents {
                $0.form = nil
                $0.error = ""
            }
        case .read(let subagentID):
            guard !formIsOpen else { return }
            subAgentsFormNumber += 1
            subAgentsCommand("The sub-agent was not read", on: connection, onHost: hostID) { connection in
                let subagent = try await connection.readSubAgent(subagentID)
                return { $0.form = SubAgentForm(subagent: subagent) }
            }
        case .upsert(let subagent):
            subAgentsCommand("The sub-agent was not saved", on: connection, onHost: hostID) { connection in
                _ = try await connection.upsertSubAgent(subagent)
                return { $0.form = nil }
            }
        case .remove(let subagentID):
            subAgentsCommand("The sub-agent was not removed", on: connection, onHost: hostID) { connection in
                try await connection.removeSubAgent(subagentID)
                return { $0.form = nil }
            }
        }
    }

    /// Runs a command of a list of sub-agents, then changes its model with
    /// what the command gave, or shows the error.
    private func subAgentsCommand(
        _ what: String, on connection: Connection, onHost hostID: String,
        _ run: @escaping @MainActor (Connection) async throws -> @MainActor (inout SubAgentsModel) -> Void
    ) {
        // The list the command is for: its reply goes there only.
        let expected = subAgentsPage.map { (hostID: hostID, organizationID: $0.model.organizationID, form: subAgentsFormNumber) }
        Task { [weak self] in
            do {
                let change = try await run(connection)
                self?.setSubAgents(expected: expected) {
                    change(&$0)
                    $0.error = ""
                }
            } catch {
                let text = "\(what): \(AppModel.text(of: error))"
                self?.setSubAgents(expected: expected) { $0.error = text }
                self?.notice(text)
            }
        }
    }

    // MARK: The sub-agents of the Agents page (card A948)

    /// The sub-agents of one organization of a host, for the Agents page:
    /// the organization chosen there, else the one of the selected
    /// workspace, else the first, as the organization settings show one.
    /// Nil for a host with no organization.
    func subAgentsModel(onHost hostID: String) -> SubAgentsModel? {
        guard let host = hosts[hostID] else { return nil }
        let organizations = host.work.organizations.map(\.organizationID)
        guard let first = organizations.first else { return nil }
        let chosen = subAgentsPage.flatMap { $0.hostID == hostID && organizations.contains($0.model.organizationID) ? $0.model : nil }
        let ofWorkspace = work.selected.flatMap { $0.hostID == hostID ? organizationID(ofWorkspace: $0.workspace.workspaceID, onHost: hostID) : nil }
        var model = chosen ?? SubAgentsModel(organizationID: ofWorkspace.flatMap { organizations.contains($0) ? $0 : nil } ?? first)
        model.subagents = host.tools.subagents
        return model
    }

    /// The Agents page shows the sub-agents of another organization: its
    /// form closes.
    func chooseSubAgentsOrganization(_ organizationID: String, onHost hostID: String) {
        guard hosts[hostID]?.work.organizations.contains(where: { $0.organizationID == organizationID }) == true else { return }
        subAgentsPage = (hostID, SubAgentsModel(organizationID: organizationID))
        subAgentsFormNumber += 1
        render()
    }

    /// What the owner did to the sub-agents of the Agents page: the same
    /// commands as the tab of the organization settings.
    func subAgentsPageAction(_ action: SubAgentsAction, onHost hostID: String) {
        guard let model = subAgentsModel(onHost: hostID) else { return }
        if subAgentsPage?.hostID != hostID || subAgentsPage?.model.organizationID != model.organizationID {
            subAgentsPage = (hostID, model)
        }
        subAgentsAction(action, onHost: hostID)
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
    /// `start` calls it; a test with hosts in memory calls it itself.
    func startDeviceRequests() {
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
    /// records and fields stay as the file has them. Card A952b: the reason
    /// when it was not written, else nil.
    @discardableResult
    private func saveRecord(_ record: HostRecord) -> String? {
        let file = HostRecordFile(url: config.hostsFile)
        do {
            var records = try file.load()
            guard let index = records.firstIndex(where: { $0.id == record.id }) else {
                let text = "\(record.name) is not in the host file: its device tool settings were not saved."
                notice(text)
                return text
            }
            records[index].firstHostID = record.firstHostID
            records[index].deviceTool = record.deviceTool
            try file.save(records)
            return nil
        } catch {
            let text = "The host file was not saved: \(error)"
            notice(text)
            return text
        }
    }

    /// A switch of the device tool in the menu of a host. Card A952b: the
    /// reason when the host file was not written (the switch holds in this
    /// run of the app), else nil.
    @discardableResult
    private func setDeviceSwitches(_ switches: DeviceToolSwitches, ofHost hostID: String) -> String? {
        guard var host = hosts[hostID] else { return nil }
        host.record.deviceTool = switches
        hosts[hostID] = host
        let saved = saveRecord(host.record)
        guard let devices else {
            notice("The device tool is off: its allow list was not read.")
            return saved ?? "The device tool is off: its allow list was not read."
        }
        let connection = host.connection
        let expected = host.record.firstHostID ?? ""
        Task { await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: expected) }
        perform(devices.setSwitches(switches, hostRecord: hostID), host: hostID)
        // Card A952: the Approvals page shows the switches.
        render()
        return saved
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
            // Card A952: "Always" adds to the list that the Approvals page shows.
            if decision == .always { self.render() }
        }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            // Each card a little lower than the one before, so all show.
            let step = CGFloat(devicePanels.count) * Theme.Sheet.padding
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - Theme.Sheet.padding - step, y: frame.maxY - Theme.Sheet.padding - step))
        }
        presentDeviceCard(panel)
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

// MARK: - Part 8 (card A806)

/// What the app knows of each of its hosts for a move (CONTRACTS-8.md
/// section 9, 3.4): its record, whether it is connected, and the features
/// of its `Welcome`. Plain values, so a test gives them. The wiring makes
/// one from the hosts of the app (`AppModel.moveHosts`), and the menu of
/// the workspace header (card A805), the move sheet (card A804), the rows
/// of a `MOVED` workspace and "Send back" read it.
public struct MoveHosts: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var record: HostRecord
        /// Its connection is ready now.
        public var connected: Bool
        /// `Welcome.features` of its last connection; empty before.
        public var features: [String]

        public init(record: HostRecord, connected: Bool, features: [String]) {
            self.record = record
            self.connected = connected
            self.features = features
        }
    }

    /// In the order of the host file.
    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// The record whose `Welcome.host_id` is `hostID`
    /// (`HostRecord.firstHostID`), or `nil`: the lookup of a
    /// `moved_to_host_id` and a `came_from_host_id`.
    public func record(forHostID hostID: String) -> HostRecord? {
        // A record with no first welcome has no host ID: an empty ID names none.
        guard !hostID.isEmpty else { return nil }
        return entries.first { $0.record.firstHostID == hostID }?.record
    }

    /// The hosts as the move items see them (`MoveMenuHost`): `hostID` is
    /// `firstHostID` (empty while `nil`), `isLocal` from the endpoint,
    /// `hasMove` when `features` holds `move`.
    public var menuHosts: [MoveMenuHost] {
        entries.map { entry in
            MoveMenuHost(
                recordID: entry.record.id, hostID: entry.record.firstHostID ?? "", name: entry.record.name, isLocal: entry.record.isLocal,
                connected: entry.connected, hasMove: entry.hasMove)
        }
    }

    /// The target of "Take offline" for a workspace of the record
    /// `recordID`: the record of the Local engine, when it is not
    /// `recordID`, is connected and has `move`; else `nil` (section 9).
    public func takeOfflineTarget(from recordID: String) -> HostRecord? {
        entries.first { $0.record.isLocal && $0.record.id != recordID && $0.connected && $0.hasMove }?.record
    }

    /// The target of "Send back" for `workspace` of the record `recordID`:
    /// the record whose `firstHostID` is `came_from_host_id`, when it is
    /// another record, connected, with `move`; else `nil` (section 9).
    public func sendBackTarget(of workspace: PWWorkspace, from recordID: String) -> HostRecord? {
        guard let back = record(forHostID: workspace.cameFromHostID), back.id != recordID,
            let entry = entries.first(where: { $0.record.id == back.id }), entry.connected, entry.hasMove
        else { return nil }
        return back
    }
}

extension MoveHosts.Entry {
    /// The feature of a host of part 8 (3.4).
    static let moveFeature = "move"

    var hasMove: Bool { features.contains(Self.moveFeature) }
}

extension AppModel {
    /// The hosts of the app now, for a move (`MoveHosts`): every record of
    /// the host file, connected when its connection is ready, with the
    /// features of its last `welcome` (which the app keeps from then on).
    public var moveHosts: MoveHosts {
        MoveHosts(
            entries: order.compactMap { id in
                guard let host = hosts[id] else { return nil }
                var record = host.record
                // The Local engine keeps no first host ID in the host file: its welcome names it.
                if record.firstHostID == nil, !host.welcomeHostID.isEmpty { record.firstHostID = host.welcomeHostID }
                return MoveHosts.Entry(record: record, connected: host.connectionState == .ready, features: host.features)
            })
    }
}


// MARK: - The wiring of the move (card A806)

/// A move that this app ran: its two ends, the choices of its sheet, and the
/// bytes for the bar (section 9).
private struct MoveRun {
    var source: MoveEnd
    var target: MoveEnd
    var organizationID = ""
    var projectID = ""
    /// Empty until the prepare answered.
    var moveID = ""
    /// The size of each file of the manifest, and what the target holds of it.
    var sizes: [String: UInt64] = [:]
    var received: [String: UInt64] = [:]
    var total: UInt64 = 0

    init(source: MoveEnd, target: MoveEnd) {
        self.source = source
        self.target = target
    }

    /// The bytes that the target holds, as `MoveRunner` counts them.
    var sent: UInt64 {
        sizes.reduce(0) { $0 + min(received[$1.key] ?? 0, $1.value) }
    }
}

/// What a host of a move answered that the bar needs. Never the bytes of a chunk.
private enum MoveSeen: Sendable {
    case prepared(workspaceID: String, moveID: String, sizes: [String: UInt64], total: UInt64)
    case held(moveID: String, received: [String: UInt64])
    case written(moveID: String, file: String, received: UInt64)
}

/// The connection of a host as `MoveRunner` sees it, which also tells the
/// app the sizes of the package and the bytes that the target holds: the
/// bar of a `MOVING` workspace follows a move whose sheet is closed.
private struct WatchedMoveHost: MoveHost {
    let connection: Connection
    let seen: @MainActor @Sendable (MoveSeen) -> Void

    func previewMove(workspaceID: String) async throws -> PWMovePreview {
        try await connection.previewMove(workspaceID: workspaceID)
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        let manifest = try await connection.moveOutPrepare(
            workspaceID: workspaceID, targetHostID: targetHostID, includeShared: includeShared, fullBundle: fullBundle)
        let sizes = Dictionary(manifest.files.map { ($0.name, $0.bytes) }, uniquingKeysWith: { _, last in last })
        await seen(.prepared(workspaceID: workspaceID, moveID: manifest.moveID, sizes: sizes, total: manifest.bytes))
        return manifest
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        try await connection.moveRead(moveID: moveID, file: file, offset: offset)
    }

    func moveOutFinish(moveID: String) async throws -> PWWorkspace {
        try await connection.moveOutFinish(moveID: moveID)
    }

    func moveCancel(moveID: String) async throws {
        try await connection.moveCancel(moveID: moveID)
    }

    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        let status = try await connection.moveInBegin(manifest: manifest, organizationID: organizationID, projectID: projectID, checkOnly: checkOnly)
        if !checkOnly, !status.moveID.isEmpty {
            let received = Dictionary(status.files.map { ($0.name, $0.received) }, uniquingKeysWith: { _, last in last })
            await seen(.held(moveID: status.moveID, received: received))
        }
        return status
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        let written = try await connection.moveWrite(moveID: moveID, file: file, offset: offset, data: data)
        await seen(.written(moveID: moveID, file: file, received: written.received))
        return written
    }

    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        try await connection.moveInFinish(moveID: moveID)
    }
}

/// The receiver of one item of the menu of a `MOVED` workspace. The item
/// keeps it alive: the target of an item is weak.
@MainActor
private final class MovedItemAction: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func pick(_ sender: NSMenuItem) {
        run()
    }
}

extension AppModel {
    /// The move sheet or the old copy sheet is over the window.
    /// Card A806b: the sheet "Add a machine" counts too, so every other sheet waits for it.
    var moveSheetIsOpen: Bool { moves.sheet != nil || oldCopy != nil || addMachine != nil }

    fileprivate func wireMoves() {
        moves.host = { [weak self] recordID in self?.moveHost(recordID) }
        moves.work = { [weak self] recordID in self?.hosts[recordID]?.work }
        moves.changed = { [weak self] in self?.moveSheetChanged() }
        moves.terminalTitle = { [weak self] recordID, terminalID in
            guard let terminal = self?.hosts[recordID]?.state.terminals.first(where: { $0.id == terminalID }) else { return "" }
            return terminal.name.isEmpty ? terminal.title : terminal.name
        }
        moves.showWorkspace = { [weak self] workspaceID, recordID in self?.work.show(workspaceID: workspaceID, onHost: recordID) }
        work.moveBar = { [weak self] selection in self?.moveBar(selection) }
        work.moveBarAction = { [weak self] button, selection in self?.moveBarAction(button, selection) }
        work.hostName = { [weak self] hostID in self?.moveHosts.record(forHostID: hostID)?.name }
        // The lead, A935: the composer of a moving or moved workspace names the other host.
        chat.nameOfHostID = { [weak self] hostID in self?.moveHosts.record(forHostID: hostID)?.name }
        // The lead, A945c's check: the review and the archive name the other host as the chat does.
        review.nameOfHostID = { [weak self] hostID in self?.moveHosts.record(forHostID: hostID)?.name }
        archive.nameOfHostID = { [weak self] hostID in self?.moveHosts.record(forHostID: hostID)?.name }
        // Card A926. The menu of a machine of the tab Workspaces, and of a row of its list.
        work.hostMenu = { [weak self] hostID in self?.fullHostChipMenu(forHost: hostID) }
        work.rowMenu = { [weak self] workspaceID, hostID in self?.workspaceMenu(workspaceID, onHost: hostID) }
    }

    /// The connection of a record for a move, or `nil` when it is not ready.
    private func moveHost(_ recordID: String) -> (any MoveHost)? {
        guard let host = hosts[recordID], host.connectionState == .ready else { return nil }
        return WatchedMoveHost(connection: host.connection) { [weak self] seen in self?.moveSeen(seen) }
    }

    /// One end of a move, from the hosts of the app now.
    private func moveEnd(_ recordID: String) -> MoveEnd? {
        guard let record = moveHosts.entries.first(where: { $0.record.id == recordID })?.record else { return nil }
        return MoveEnd(recordID: record.id, hostID: record.firstHostID ?? "", name: record.name)
    }

    private func isReady(_ recordID: String) -> Bool {
        hosts[recordID]?.connectionState == .ready
    }

    /// A move runs in this app: every move item is off (section 9).
    private var aMoveRuns: Bool {
        moveRunning != nil || moves.sheet?.phase == .moving
    }

    private func moveNotice(_ text: String) {
        notice(text)
        chat.showNotice(text)
    }

    private static func moveText(_ error: any Error) -> String {
        switch error {
        case let error as CommandError: return error.message
        case MoveRunnerError.unreachable(let text): return text
        case MoveRunnerError.busy: return "Another move runs in this app."
        default: return "\(error)"
        }
    }

    // MARK: The menu of the host chip

    /// The move items of the selected workspace of `hostID` (card A805): for
    /// a `MOVED` one "Show on <host>" and "Remove the old copy…", else
    /// "Move to ▸", "Take offline" and "Send back to <host>".
    fileprivate func addMoveItems(to menu: NSMenu?, hostID: String) -> NSMenu? {
        guard let selected = work.selected, selected.hostID == hostID else { return menu }
        return addMoveItems(to: menu, workspace: selected.workspace, hostID: hostID)
    }

    /// Card A926. The menu of a row of the tab Workspaces: the move items of
    /// its workspace, as the machine's menu has them for the selected one.
    /// `nil` when it has none.
    fileprivate func workspaceMenu(_ workspaceID: String, onHost hostID: String) -> NSMenu? {
        guard let workspace = hosts[hostID]?.work.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return nil }
        let menu = addMoveItems(to: nil, workspace: workspace, hostID: hostID)
        return menu?.items.isEmpty == false ? menu : nil
    }

    /// Card A926. The places that the selected workspace can move to now,
    /// for the command bar: the items of the machine's menu that are on,
    /// in their order, each opening the move sheet as its pick does.
    func moveTargets() -> [PaletteActions.Target] {
        guard let selected = work.selected, !aMoveRuns, !moveSheetIsOpen else { return [] }
        let workspace = selected.workspace
        let hostID = selected.hostID
        return WorkspaceMoveMenu.items(for: workspace, on: hostID, hosts: moveHosts.menuHosts, moveRuns: aMoveRuns).filter(\.isOn).map { item in
            PaletteActions.Target(title: item.title) { [weak self] in self?.openMove(item, workspace, from: hostID) }
        }
    }

    /// The move items of `workspace` on `hostID`, added to `menu`.
    private func addMoveItems(to menu: NSMenu?, workspace: PWWorkspace, hostID: String) -> NSMenu? {
        let all = moveHosts
        guard workspace.state == .moved else {
            let items = WorkspaceMoveMenu.items(for: workspace, on: hostID, hosts: all.menuHosts, moveRuns: aMoveRuns)
            guard !items.isEmpty else { return menu }
            return WorkspaceMoveMenu.add(items, to: menu) { [weak self] item in self?.openMove(item, workspace, from: hostID) }
        }
        let there = all.record(forHostID: workspace.movedToHostID)
        let items = WorkspaceMoveRows.movedItems(workspace, hostName: there?.name, connected: there.map { isReady($0.id) } ?? false)
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for item in items {
            let action = MovedItemAction { [weak self] in
                guard item.isOn, let self else { return }
                switch item.kind {
                case .showOn:
                    if let there { self.work.show(workspaceID: workspace.workspaceID, onHost: there.id) }
                case .removeOldCopy:
                    self.openOldCopy(.oldCopy, workspace, on: hostID)
                }
            }
            let entry = NSMenuItem(title: item.title, action: #selector(MovedItemAction.pick(_:)), keyEquivalent: "")
            entry.target = action
            entry.representedObject = action
            entry.isEnabled = item.isOn
            menu.addItem(entry)
        }
        return menu
    }

    /// A pick of a move item: the move sheet, from the host of the workspace to the target.
    private func openMove(_ item: MoveMenuItem, _ workspace: PWWorkspace, from hostID: String) {
        guard item.isOn, !aMoveRuns, !moveSheetIsOpen, let source = moveEnd(hostID), let target = moveEnd(item.targetRecordID) else {
            NSSound.beep()
            return
        }
        moveSheetFor = (workspace.workspaceID, source, target)
        moves.open(workspaceID: workspace.workspaceID, workspaceName: WorkspaceHeader.title(workspace), source: source, target: target)
    }

    /// After each change of the move sheet: a move that starts is kept with
    /// its ends and its choices, for the bar, "Go on" and "Cancel the move".
    private func moveSheetChanged() {
        if let sheet = moves.sheet, let open = moveSheetFor {
            if sheet.phase == .moving {
                var run = moveRuns[open.workspaceID] ?? MoveRun(source: open.source, target: open.target)
                if run.source != open.source || run.target != open.target { run = MoveRun(source: open.source, target: open.target) }
                run.organizationID = sheet.organizationID
                run.projectID = sheet.projectID
                moveRuns[open.workspaceID] = run
            }
        } else if moves.sheet == nil {
            moveSheetFor = nil
        }
        watchMoveRun()
        render()
    }

    // MARK: The bar of a workspace in `MOVING`

    /// What the host of a move answered: the bar of the bytes moves on.
    private func moveSeen(_ seen: MoveSeen) {
        let before = moveRunning.flatMap { moveRuns[$0] }.map { Self.percent($0) }
        switch seen {
        case .prepared(let workspaceID, let moveID, let sizes, let total):
            guard var run = moveRuns[workspaceID] else { break }
            if run.moveID != moveID { run.received = [:] }
            run.moveID = moveID
            run.sizes = sizes
            run.total = total
            moveRuns[workspaceID] = run
        case .held(let moveID, let received):
            guard let id = moveRuns.first(where: { $0.value.moveID == moveID })?.key else { break }
            moveRuns[id]?.received = received
        case .written(let moveID, let file, let received):
            guard let id = moveRuns.first(where: { $0.value.moveID == moveID })?.key else { break }
            moveRuns[id]?.received[file] = received
        }
        watchMoveRun()
        // A new whole percent draws the bar again; a chunk alone does not.
        let after = moveRunning.flatMap { moveRuns[$0] }.map { Self.percent($0) }
        if before != after { render() }
    }

    /// How often the app looks whether the move still runs: the runner tells
    /// no end to a sheet that is closed, and a quarter second is a bar that
    /// looks live without work for the main actor. Not a limit of the contract.
    private static let moveRunLook = Duration.milliseconds(250)

    private static func percent(_ run: MoveRun) -> Int {
        run.total == 0 ? 0 : Int(min(1, Double(run.sent) / Double(run.total)) * 100)
    }

    /// Follows `MoveRunner.running` while a move runs: it ends in the
    /// runner, also for a move whose sheet is closed, and the bar then shows
    /// what the host says.
    private func watchMoveRun() {
        guard !moveRunWatched else { return }
        moveRunWatched = true
        let runner = moveRunner
        Task { [weak self] in
            while true {
                let running = await runner.running
                guard let self else { return }
                if self.moveRunning != running {
                    self.moveRunning = running
                    self.render()
                }
                guard running != nil, !self.stopping else {
                    self.moveRunWatched = false
                    return
                }
                try? await Task.sleep(for: Self.moveRunLook)
            }
        }
    }

    /// The two ends of the move of `workspace` on `hostID`, when this app
    /// knows them: a move that it ran, a source row, which names its target
    /// from the prepare on (`moved_to_host_id`, 7.3 step 1), or a target row,
    /// which names its source (`came_from_host_id`).
    private func moveEnds(of workspace: PWWorkspace, on hostID: String) -> (source: MoveEnd, target: MoveEnd)? {
        if let run = moveRuns[workspace.workspaceID], run.source.recordID == hostID || run.target.recordID == hostID,
            run.moveID.isEmpty || workspace.moveID.isEmpty || run.moveID == workspace.moveID
        {
            return (run.source, run.target)
        }
        if workspace.step == .moveOut, let there = moveHosts.record(forHostID: workspace.movedToHostID), there.id != hostID,
            let here = moveEnd(hostID), let to = moveEnd(there.id)
        {
            return (here, to)
        }
        guard workspace.step == .moveIn, let source = moveHosts.record(forHostID: workspace.cameFromHostID), source.id != hostID,
            let from = moveEnd(source.id), let here = moveEnd(hostID)
        else { return nil }
        return (from, here)
    }

    fileprivate func moveBar(_ selection: WorkSelection) -> MoveBarModel? {
        let workspace = selection.workspace
        guard workspace.state == .moving else { return nil }
        let ends = moveEnds(of: workspace, on: selection.hostID)
        var running: MoveProgress?
        var targetName = ends?.target.name ?? ""
        if moveRunning == workspace.workspaceID {
            let run = moveRuns[workspace.workspaceID]
            running = MoveProgress(moveID: run?.moveID ?? "", phase: .carrying, sent: run?.sent ?? 0, total: run?.total ?? 0)
            targetName = run?.target.name ?? targetName
        }
        // One move at a time (9): no button while another runs here, or while "Try again" is out.
        let both = ends.map { isReady($0.source.recordID) && isReady($0.target.recordID) } ?? false
            && moveRunning == nil && !finishing.contains(workspace.workspaceID)
        return MoveBarModel.make(workspace, running: running, targetName: targetName, bothConnected: both)
    }

    fileprivate func moveBarAction(_ button: MoveBarButton, _ selection: WorkSelection) {
        let workspace = selection.workspace
        switch button {
        case .goOn:
            goOn(workspace, on: selection.hostID)
        case .cancelMove:
            cancelMove(workspace, on: selection.hostID)
        case .tryAgain:
            finishAgain(workspace, on: selection.hostID)
        case .removeHalfMade:
            openOldCopy(.halfMade, workspace, on: selection.hostID)
        }
    }

    /// "Go on" (7.1): `MoveRunner.goOn`, from where the move stands.
    private func goOn(_ workspace: PWWorkspace, on hostID: String) {
        guard let ends = moveEnds(of: workspace, on: hostID), let source = moveHost(ends.source.recordID),
            let target = moveHost(ends.target.recordID)
        else {
            notice("The move of \(WorkspaceHeader.title(workspace)) did not go on: its two hosts are not both connected")
            return
        }
        let id = workspace.workspaceID
        var run = moveRuns[id] ?? MoveRun(source: ends.source, target: ends.target)
        if run.source != ends.source || run.target != ends.target { run = MoveRun(source: ends.source, target: ends.target) }
        moveRuns[id] = run
        let plan = MovePlan(
            workspaceID: id, targetHostID: ends.target.hostID, targetName: ends.target.name, organizationID: run.organizationID,
            projectID: run.projectID)
        let runner = moveRunner
        Task {
            do {
                if try await runner.goOn(plan, source: source, target: target, progress: { _ in }) == .moved {
                    self.work.show(workspaceID: id, onHost: ends.target.recordID)
                }
            } catch is CancellationError {
                // A cancel stopped it: the cancel says what comes next.
            } catch {
                self.moveNotice(Self.moveText(error))
            }
            self.watchMoveRun()
        }
        watchMoveRun()
    }

    /// "Cancel the move" (7.9): the target first, through `MoveRunner`.
    private func cancelMove(_ workspace: PWWorkspace, on hostID: String) {
        guard let ends = moveEnds(of: workspace, on: hostID), let source = moveHost(ends.source.recordID) else {
            notice("The move of \(WorkspaceHeader.title(workspace)) was not cancelled: its source is not connected")
            return
        }
        let id = workspace.workspaceID
        let target = moveHost(ends.target.recordID)
        let runner = moveRunner
        Task {
            do {
                let outcome = try await runner.cancel(
                    moveID: workspace.moveID, workspaceID: id, source: source, target: target, targetName: ends.target.name)
                // The target had finished it: the workspace is there.
                if outcome == .moved { self.work.show(workspaceID: id, onHost: ends.target.recordID) }
            } catch {
                self.moveNotice(Self.moveText(error))
            }
            self.watchMoveRun()
        }
        watchMoveRun()
    }

    /// "Try again" of a target that stopped at a step (7.8): `move_in_finish`
    /// again, a new command. Once the target is `READY`, "Go on" finishes the
    /// source when it is connected (`move_out_finish` only after `READY`).
    private func finishAgain(_ workspace: PWWorkspace, on hostID: String) {
        guard !finishing.contains(workspace.workspaceID), moveRunning == nil else { return }
        guard let connection = hosts[hostID]?.connection, isReady(hostID) else {
            notice("The move of \(WorkspaceHeader.title(workspace)) was not tried again: no connection to this host")
            return
        }
        finishing.insert(workspace.workspaceID)
        render()
        Task {
            defer {
                self.finishing.remove(workspace.workspaceID)
                self.render()
            }
            do {
                let finished = try await connection.moveInFinish(moveID: workspace.moveID)
                if finished.state == .ready, let ends = self.moveEnds(of: workspace, on: hostID), self.isReady(ends.source.recordID) {
                    self.goOn(workspace, on: hostID)
                }
            } catch {
                self.moveNotice(Self.moveText(error))
            }
        }
    }

    // MARK: The old copy sheet

    private func openOldCopy(_ kind: OldCopyModel.Kind, _ workspace: PWWorkspace, on hostID: String) {
        let otherSheet = work.sheet != nil || chat.hasSheet || review.hasSheet || usage.hasSheet || archive.hasSheet
        guard !moveSheetIsOpen, !otherSheet, !pairing.hasSheet else {
            NSSound.beep()
            return
        }
        let model = OldCopyModel(
            kind: kind, workspaceID: workspace.workspaceID, workspaceName: workspace.name, hostName: hosts[hostID]?.record.name ?? "")
        oldCopy = (hostID, model)
        render()
    }

    /// The actions of the old copy sheet: "Remove" sends `delete_workspace`
    /// with the name as typed (`Connection.removeCopy`), a new command each
    /// time; a refusal of a changed old copy asks for the name again, then
    /// sends with `even_if_changed` (7.12).
    private func oldCopyAction(_ action: OldCopyAction) {
        guard var sheet = oldCopy else { return }
        switch action {
        case .typed(let text):
            sheet.model.typed = text
        case .typedAgain(let text):
            sheet.model.typedAgain = text
        case .cancel:
            guard !sheet.model.isRemoving else { return }
            oldCopy = nil
            render()
            return
        case .remove(let name, let evenIfChanged):
            guard sheet.model.canRemove else { return }
            guard let connection = hosts[sheet.hostID]?.connection, isReady(sheet.hostID) else {
                sheet.model.error = "No connection to \(sheet.model.hostName)."
                break
            }
            sheet.model.isRemoving = true
            sheet.model.error = ""
            let id = sheet.model.workspaceID
            Task {
                do {
                    try await connection.removeCopy(workspaceID: id, name: name, evenIfChanged: evenIfChanged)
                    if self.oldCopy?.model.workspaceID == id { self.oldCopy = nil }
                } catch let refusal as CommandError {
                    self.oldCopy?.model.refused(refusal)
                } catch {
                    self.oldCopy?.model.isRemoving = false
                    self.oldCopy?.model.error = Self.moveText(error)
                }
                self.render()
            }
        }
        oldCopy = sheet
        render()
    }

    // MARK: The sheets over the window

    /// Puts the move sheet or the old copy sheet into the shell, as the state says now.
    fileprivate func renderMoveSheets() {
        if let model = moves.sheet {
            if let view = moveOverlay?.view.content as? MoveSheet {
                if view.model != model { view.model = model }
            } else {
                let view = MoveSheet(model: model)
                view.onAction = { [weak self] action in self?.moves.send(action) }
                presentMoveSheet(view, size: MoveSheet.size) { [weak self] in self?.moves.send(.close) }
            }
        } else if let sheet = oldCopy {
            if let view = moveOverlay?.view.content as? OldCopyView {
                if view.model != sheet.model { view.model = sheet.model }
                // The second question makes the sheet taller.
                if moveOverlay?.height != view.neededHeight {
                    presentMoveSheet(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight)) { [weak self] in
                        self?.oldCopyAction(.cancel)
                    }
                    focusOldCopyField()
                }
            } else {
                let view = OldCopyView(model: sheet.model)
                view.onAction = { [weak self] action in self?.oldCopyAction(action) }
                presentMoveSheet(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight)) { [weak self] in
                    self?.oldCopyAction(.cancel)
                }
                focusOldCopyField()
            }
        } else if let overlay = moveOverlay {
            moveOverlay = nil
            if host.shownSheet === overlay.view { host.setSheet(nil) }
        }
    }

    private func presentMoveSheet(_ content: NSView, size: NSSize, cancel: @escaping @MainActor () -> Void) {
        // Card A926: a dialog in the web's look, over the scrim of the dock's other sheets.
        let view = SheetOverlay(dialog: content, size: size)
        view.onCancel = cancel
        moveOverlay = (view, size.height)
        host.setSheet(view)
        host.window?.makeFirstResponder(view)
    }

    /// The keys go to the field of the name that the sheet asks for now.
    private func focusOldCopyField() {
        guard let sheet = oldCopy, let overlay = moveOverlay?.view, let window = host.window else { return }
        let id = sheet.model.changedFiles == nil ? OldCopyID.name : OldCopyID.nameAgain
        guard let field = Self.moveView(in: overlay, withID: id) else { return }
        window.makeFirstResponder(field)
    }

    private static func moveView(in root: NSView, withID id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = moveView(in: child, withID: id) { return hit }
        }
        return nil
    }
}

// Card A806b. "Add a machine…" (CONTRACTS-8.md 5.5): the sheet of card A802
// over the window, the tool of card A808, and the record that an install
// adds or updates, which the app connects to. The credential reaches only
// `Pairing.addMachine` inside the controller: nothing here reads, keeps or
// logs a token.
extension AppModel {
    /// The sheet "Add a machine" is over the window.
    var addMachineSheetIsOpen: Bool { addMachine != nil }

    /// Opens the sheet, unless another sheet is over the window.
    func openAddMachine() {
        guard addMachine == nil, !moveSheetIsOpen, work.sheet == nil, !chat.hasSheet, !review.hasSheet, !usage.hasSheet, !archive.hasSheet,
            !pairing.hasSheet
        else { return }
        let controller = AddMachineController(hostsFile: config.hostsFile, tokens: tokens, deviceName: Self.deviceName) { [weak self] command in
            guard let self else { return AsyncThrowingStream { $0.finish() } }
            return self.startMachineRun(command)
        }
        let view = AddMachineSheet(model: controller.model)
        // Card A926: a dialog in the web's look, as high as what it shows.
        let overlay = SheetOverlay(dialog: view, size: AddMachineSheet.size)
        overlay.onCancel = { [weak self] in self?.closeAddMachine() }
        view.onAction = { [weak self, weak controller] action in
            switch action {
            case .close: self?.closeAddMachine()
            case .openTerminal: self?.openTerminalOfAddedMachine()
            default: controller?.send(action)
            }
        }
        controller.changed = { [weak view, weak controller] in
            guard let view, let controller else { return }
            if view.model != controller.model { view.model = controller.model }
        }
        controller.added = { [weak self] record in
            Task { await self?.machineAdded(record) }
        }
        addMachine = (controller, view, overlay)
        host.setSheet(overlay)
        host.window?.makeFirstResponder(Self.moveView(in: overlay, withID: AddMachineID.name) ?? overlay)
    }

    /// Closes the sheet and ends the tool. The controller of a closed sheet
    /// keeps its `added`: a record that was written reaches the host list.
    func closeAddMachine() {
        guard let open = addMachine else { return }
        addMachine = nil
        endMachineRun()
        open.controller.changed = {}
        if host.shownSheet === open.overlay { host.setSheet(nil) }
        render()
    }

    /// One run of the tool, one at a time: the controller reads the lines
    /// from here. Cancelling `machineRunTask` ends the process and the stream.
    func startMachineRun(_ command: MachineCommand) -> AsyncThrowingStream<MachineLine, any Error> {
        // A sheet that closed, or a quit, starts no new process.
        guard !stopping, addMachine != nil else { return AsyncThrowingStream { $0.finish() } }
        endMachineRun()
        let source = machineTool.run(command)
        let (stream, continuation) = AsyncThrowingStream<MachineLine, any Error>.makeStream()
        let task = Task {
            do {
                for try await line in source { continuation.yield(line) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        machineRunTask = task
        return stream
    }

    fileprivate func endMachineRun() {
        machineRunTask?.cancel()
        machineRunTask = nil
    }

    /// The record of an install: a new host is connected, a known one is
    /// connected again (its engine restarted, and it may have a new token).
    fileprivate func machineAdded(_ record: HostRecord) async {
        guard !stopping else { return }
        // The record of the app, not the one read at Check time: its switches may be newer.
        let current = hosts[record.id]?.record ?? record
        if let old = hosts[record.id] {
            hosts[record.id] = nil
            old.updateRetry?.cancel()
            await old.connection.stop()
            old.listener.cancel()
            old.chatListener.cancel()
            old.gitListener.cancel()
            old.deviceListener?.cancel()
        }
        do {
            try await connect(current)
        } catch {
            notice("\(record.name) was added, but the app could not connect to it: \(error)")
        }
        render()
    }

    /// The button of the login hint: a terminal on the new host, when it is ready.
    private func openTerminalOfAddedMachine() {
        guard let record = addMachine?.controller.model.record else { return }
        closeAddMachine()
        Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                guard let self, !self.stopping else { return }
                if let host = self.hosts[record.id], host.connectionState == .ready, host.state.epoch != nil {
                    do {
                        _ = try await self.newTerminal(onHost: record.id)
                    } catch {
                        self.notice("No terminal was opened on \(record.name): \(error)")
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            self?.notice("\(record.name) was not ready in 15 seconds: no terminal was opened.")
        }
    }
}

// MARK: - Card A940: the tab "Get started"

extension AppModel {
    /// Help → Get Started: the onboarding's tab comes back, in front.
    public func showGetStarted() {
        getStarted.show()
    }

    /// Card A940b. "Log in" of Get started: `open_agent_login` for the
    /// account that its check asked about, and the terminal shows with its
    /// line, as the agent menu does it (`ChatController.openAgentTerminal`).
    /// The menu takes the account of a workspace; the tab has none, so it
    /// names the account itself. The terminal is a login of the chat's
    /// wiring: when it closes, the chat checks that account again too.
    fileprivate func openGetStartedLogin(_ agentID: String, account: String, onHost hostID: String) async -> GetStartedFailure? {
        guard let connection = hosts[hostID]?.connection else {
            return GetStartedFailure(code: .unspecified, message: "no connection to this host")
        }
        do {
            let terminal = try await connection.openAgentLogin(agentID, account: account)
            let line = NoticeActions.loginLine(agent: chat.agentEntry(agentID, onHost: hostID), status: chat.part5.statuses[hostID]?[agentID])
            chat.part5.logins[terminal.terminalID] = AgentTerminal(hostID: hostID, agentID: agentID, account: account, line: line, chatID: nil, isLogin: true)
            chat.showTerminal(hostID, terminal.terminalID)
            return nil
        } catch {
            let failure = GetStartedFailure(code: (error as? CommandError)?.code ?? .unspecified, message: GetStartedController.text(of: error))
            notice("The login of \(agentID) did not open: \(failure.message)")
            return failure
        }
    }

    /// The tab reads the hosts of the app and uses its own flows: "Add a
    /// machine…", the agent's login as the agent menu does it, a GitHub
    /// login, and the sheet "Add a project".
    fileprivate func wireGetStarted() {
        var source = GetStartedSource()
        source.machines = { [weak self] in
            guard let self else { return [] }
            return self.order.compactMap { id in
                guard let host = self.hosts[id] else { return nil }
                return GetStartedFacts.Machine(
                    id: id, name: host.record.name, isLocal: host.record.isLocal, isReady: host.connectionState == .ready && host.state.epoch != nil)
            }
        }
        // The first start is about This Mac: its engine sent its first state.
        source.loaded = { [weak self] in
            self?.hosts.values.contains { $0.record.isLocal && $0.connectionState == .ready && $0.state.epoch != nil } ?? false
        }
        source.work = { [weak self] hostID in self?.hosts[hostID]?.work }
        source.checkAgent = { [weak self] hostID, agentID, account in
            guard let connection = self?.hosts[hostID]?.connection else {
                throw GetStartedFailure(code: .unspecified, message: "no connection to this host")
            }
            let status = try await connection.checkAgent(agentID, account: account)
            // The agent menu reads the same answer.
            self?.chat.part5.statuses[hostID, default: [:]][agentID] = status
            return status
        }
        source.run = { [weak self] hostID, command in
            guard let connection = self?.hosts[hostID]?.connection else {
                return .failure(GetStartedFailure(code: .unspecified, message: "no connection to this host"))
            }
            do {
                switch try await connection.run(command).result {
                case .error(let error)?: return .failure(GetStartedFailure(code: error.code, message: error.message))
                case let result?: return .success(result)
                case nil: return .failure(GetStartedFailure(code: .unspecified, message: "an answer with no result"))
                }
            } catch {
                return .failure(GetStartedFailure(code: .unspecified, message: "\(error)"))
            }
        }
        source.agentTerminals = { [weak self] in Set(self?.chat.part5.logins.keys.map { $0 } ?? []) }
        source.addMachine = { [weak self] in self?.openAddMachine() }
        source.logIn = { [weak self] hostID, agentID, account in
            guard let self else { return GetStartedFailure(code: .unspecified, message: "the app is gone") }
            return await self.openGetStartedLogin(agentID, account: account, onHost: hostID)
        }
        source.showTerminal = { [weak self] terminalID in self?.work.showTerminal(terminalID) }
        source.addProject = { [weak self] hostID, clone in
            guard let self else { return }
            self.work.selectHost(hostID)
            self.work.send(WorkspaceListAction.addProject)
            if clone { self.work.send(AddProjectAction.setMode(.clone)) }
        }
        source.copy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        getStarted.opensAtFirstStart = config.opensGetStarted
        getStarted.source = source
        getStarted.dock = dock
    }
}

// MARK: - Card A947: the Machines page of the Settings window

extension AppModel {
    /// What the app knows of one host, for the Machines page: its words and
    /// its state, read from what the app keeps. Never its token, never its
    /// address.
    struct MachineFacts: Equatable, Sendable {
        var id: String
        var name: String
        /// The Local engine: this Mac.
        var isLocal: Bool
        var connection: ConnectionState
        /// Why it is not connected, in the words of the "+" menu
        /// (`TerminalTabs.reason`); empty while ready.
        var reason: String
        /// A try to connect failed, and none worked since.
        var failed: Bool
        /// `Welcome.build` and `Welcome.os` of its last connection; empty
        /// before one.
        var build: String
        var os: String
        /// Its workspaces that are neither archived nor moved away; nil
        /// before its first snapshot.
        var workspaces: Int?
        /// It can take a phone now, as its "Add a phone…" in the chip menu:
        /// another host, ready on version 2 or more (CONTRACTS-7.md 4.5).
        var canApprove: Bool
    }

    /// Every host of the app, in the order of the host file: the chip
    /// menu's order.
    var machineFacts: [MachineFacts] {
        let inputs = Dictionary(tabInputs().map { ($0.chip.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { id in
            guard let host = hosts[id], let input = inputs[id] else { return nil }
            let record = host.record
            let ready = host.connectionState == .ready
            let workspaces = host.state.epoch == nil
                ? nil : host.work.workspaces.filter { !WorkController.isArchived($0) && $0.state != .moved }.count
            return MachineFacts(
                id: id, name: record.name, isLocal: record.isLocal, connection: host.connectionState, reason: TerminalTabs.reason(for: input),
                failed: host.failure != nil, build: host.welcomeBuild, os: host.welcomeOS, workspaces: workspaces,
                canApprove: !record.isLocal && ready && (pairing.protocolVersion(ofHost: id) ?? 0) > 1)
        }
    }
}

// MARK: - Card A952: the Approvals page of the Settings window

extension AppModel {
    /// What the Approvals page shows of the device tool of one host
    /// (CONTRACTS-4.md 14.2, 14.6): its two switches, and the commands that
    /// "Always" allowed on this Mac. The list is this Mac's; the host never
    /// sees it.
    struct AlwaysAllowFacts: Equatable {
        var hostID: String
        var name: String
        /// "Let agents on <host> run commands on this Mac".
        var enabled: Bool
        /// "Allow 'Always' for <host>": a card offers "Always", and the list
        /// is used.
        var allowAlways: Bool
        /// The commands of the list for this host, in the order they were added.
        var entries: [DeviceAllowList.Entry]
        var isFull: Bool
    }

    /// The device tool of every host but the Local engine (whose own
    /// commands need no card), in the host file's order. Nil while the allow
    /// list was not read: the device tool is off then.
    var alwaysAllow: [AlwaysAllowFacts]? {
        guard let devices else { return nil }
        let list = devices.allowList
        return order.compactMap { id in
            guard let host = hosts[id], !host.record.isLocal else { return nil }
            let switches = deviceSwitches(of: host.record)
            return AlwaysAllowFacts(
                hostID: id, name: host.record.name, enabled: switches.enabled, allowAlways: switches.allowAlways, entries: list.entries(hostRecord: id),
                isFull: list.isFull(hostRecord: id))
        }
    }

    /// "Allow 'Always'" of a host, as its menu sets it: the cards of that
    /// host that show change at once. Card A952b: off at any time; on only
    /// while the device tool of that host is on, as its menu allows. The
    /// reason when it did not change or was not saved, else nil.
    @discardableResult
    func setAllowAlways(_ on: Bool, ofHost hostID: String) -> String? {
        guard let record = hosts[hostID]?.record, !record.isLocal else { return nil }
        var switches = record.deviceTool ?? DeviceToolSwitches()
        guard switches.allowAlways != on else { return nil }
        guard !on || switches.enabled else {
            return "Agents on \(record.name) do not run commands on this Mac: turn that on in the menu of \(record.name) first."
        }
        switches.allowAlways = on
        return setDeviceSwitches(switches, ofHost: hostID)
    }

    /// "Remove" of a command of the list: the next time, that command asks
    /// first. The reason when the file was not written, else nil.
    func removeAllowed(_ entry: DeviceAllowList.Entry) -> String? {
        guard let devices else { return "The device tool is off: its allow list was not read." }
        do {
            try devices.removeAllowed(hostRecord: entry.hostRecord, command: entry.command, cwd: entry.cwd)
        } catch {
            return "The command was not removed: \(AppModel.text(of: error))"
        }
        render()
        return nil
    }

    /// The cards of the device tool of a host that show now.
    func deviceCards(ofHost hostID: String) -> [DeviceCard] {
        devices?.cards(hostRecord: hostID) ?? []
    }
}
