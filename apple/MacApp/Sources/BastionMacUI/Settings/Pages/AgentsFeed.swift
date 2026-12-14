import AppKit
import Combine
import BastionKit

// Card A948. What the Agents page reads of the app and asks of it. The
// page is drawn from one value (`AgentsPageFacts`), read again after each
// change of the app (its `onChange`) and of the agents (the chat's
// `agentsPageChanged`): the rows of the agents of a host, the sub-agents of
// one of its organizations and its MCP servers, each with the form that is
// open and the reason of the last refusal. Every command is the app's own,
// as the agents sheet and the servers sheet sent them: nothing here sends one.

/// What the Agents page shows at one moment.
struct AgentsPageFacts: Equatable {
    struct Host: Equatable, Identifiable {
        let id: String
        let name: String
    }

    struct Organization: Equatable, Identifiable {
        let id: String
        let name: String
    }

    /// Every host the app knows, this Mac first, then the others in the host file's order.
    var hosts: [Host] = []
    /// The host the page shows. Nil: the app knows none.
    var hostID: String?
    var installed = AgentsSheetModel()
    /// The organizations of the host, for the sub-agents.
    var organizations: [Organization] = []
    /// The sub-agents of one organization. Nil: the host has no organization.
    var subAgents: SubAgentsModel?
    var servers = McpServersModel()

    var hostName: String { hosts.first { $0.id == hostID }?.name ?? "" }
}

/// One row of "Installed" as the page shows it, from the row of the registry: the web's row of an installed
/// agent, with what the agents sheet showed of it.
struct AgentEntryShown: Equatable, Identifiable {
    let id: String
    let name: String
    /// After the name, in `mute`: the version that `check_agent` found, else "Not installed", "No version" or
    /// "Not checked yet".
    let version: String
    /// The name is quiet too: the agent is not installed (the web's `mute` name).
    let isMissing: Bool
    /// Under the name: its kind, "built in", and what its status says besides its version, joined with " · ".
    let note: String
    /// The same parts, each with whether it is the problem of the status ("not logged in", "not tested with
    /// Bastion"), which the page writes in amber.
    let noteParts: [NotePart]
    /// The status blocks the agent, or its version is not the tested one.
    let noteIsProblem: Bool
    /// The command, in a mono field where the owner may change it (an entry that is not built in), else as text.
    let command: String
    let commandIsEditable: Bool
    /// The buttons of 18.1 under a blocked status.
    let buttons: [AgentLineButton]
    let canEdit: Bool
    let canRemove: Bool
    let removeTitle: String
    /// Why the host refused the last command of the row.
    let error: String?

    struct NotePart: Equatable {
        let text: String
        let isProblem: Bool
    }

    /// The parts of a status that are its problem (`AgentRegistry.statusText`).
    static let problems: Set<String> = ["not logged in", "not tested with Bastion"]

    static func entries(_ model: AgentsSheetModel) -> [AgentEntryShown] {
        model.rows.map { row in
            let found = model.versions[row.id]
            let version = found.map { $0.isEmpty ? "No version" : $0 } ?? row.statusText
            // The status after its version: "tested", "not logged in".
            var rest = row.statusText.components(separatedBy: " · ")
            if found != nil { rest.removeFirst() } else { rest = [] }
            let parts = ([row.kindText] + (row.isBuiltIn ? ["built in"] : []) + rest).map { NotePart(text: $0, isProblem: problems.contains($0)) }
            return AgentEntryShown(
                id: row.id, name: row.name, version: version, isMissing: row.statusText == "Not installed",
                note: parts.map(\.text).joined(separator: " · "), noteParts: parts, noteIsProblem: row.statusIsProblem, command: row.commandText, commandIsEditable: !row.isBuiltIn, buttons: row.buttons,
                canEdit: row.canEdit, canRemove: row.canRemove, removeTitle: row.removeTitle, error: model.rowErrors[row.id])
        }
    }
}

/// The Agents page of one app: its facts, read again after each change, and what the page asks.
@MainActor
final class AgentsFeed: ObservableObject {
    @Published private(set) var facts: AgentsPageFacts
    private(set) weak var app: AppModel?
    /// The MCP servers and the sub-agents as the page draws them: the lists, the confirmation, the form that
    /// is open with what was typed. One for the page, so its window's close reaches them (card A948b).
    let servers: McpServersState
    @Published private(set) var headerSession: McpHeaderSession?

    func openHeaderKeys(_ server: BNMcpServer, on hostID: String) {
        guard headerSession == nil else { return }
        headerSession = McpHeaderSession(feed: self, hostID: hostID, server: server)
    }

    func closeHeaderKeys() {
        guard let session = headerSession else { return }
        session.close()
        headerSession = nil
    }
    let subAgents: SubAgentsState
    /// Card A1202. What each agent loads, for the host the page shows.
    let loads: AgentLoadsState
    /// Grows at each "MCP servers…" of a host's menu: the page scrolls to the servers.
    @Published private(set) var serversFocus = 0
    /// The last `serversFocus` that the page scrolled for.
    private var servedFocus = 0

    /// Card A948b. A command typed in a row and not saved yet: its host, its agent, the text, and the command
    /// it was. A key is "<host>/<agent>", so the same agent on two machines has two.
    struct TypedCommand: Equatable {
        let hostID: String
        let agentID: String
        let text: String
        let original: String
    }

    private(set) var typedCommands: [String: TypedCommand] = [:]

    private static var feeds: [ObjectIdentifier: AgentsFeed] = [:]

    /// The feed of `app`, made at the first ask.
    static func of(_ app: AppModel) -> AgentsFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = AgentsFeed(app: app)
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    private init(app: AppModel) {
        self.app = app
        let facts = Self.read(app)
        self.facts = facts
        // An "MCP servers…" before the page was made scrolls when it first shows.
        serversFocus = app.serversFocus
        // The states send through the feed, once it is made (below).
        servers = McpServersState(model: facts.servers) { _ in }
        subAgents = SubAgentsState(model: facts.subAgents ?? SubAgentsModel(organizationID: "")) { _ in }
        loads = AgentLoadsState(app: app)
        app.followChanges { [weak self] in self?.refresh() }
        app.chat.part5.agentsPageChanged.append { [weak self] in self?.refresh() }
        servers.sender = { [weak self] in self?.send($0) }
        subAgents.sender = { [weak self] in self?.send($0) }
        loads.follow(hostID: facts.hostID)
    }

    /// Reads the app again; the page draws again only when what it shows changed.
    func refresh() {
        guard let app else { return }
        let now = Self.read(app)
        if now.hostID != facts.hostID {
            // Another machine now (an opener, the picker): what was typed in a row of the one before is dropped,
            // with nothing sent; the picker saved it first.
            typedCommands = typedCommands.filter { $0.value.hostID == now.hostID }
        }
        if now != facts { facts = now }
        servers.take(now.servers)
        if let headerSession, !headerSession.current { closeHeaderKeys() }
        subAgents.take(now.subAgents ?? SubAgentsModel(organizationID: ""))
        loads.follow(hostID: now.hostID)
        if app.serversFocus != serversFocus { serversFocus = app.serversFocus }
    }

    /// The page's facts: the host chosen (or the window's), its agents, the sub-agents of an organization, its servers.
    static func read(_ app: AppModel) -> AgentsPageFacts {
        var facts = AgentsPageFacts()
        let machines = app.machineFacts
        facts.hosts = (machines.filter(\.isLocal) + machines.filter { !$0.isLocal }).map { AgentsPageFacts.Host(id: $0.id, name: $0.name) }
        let known = Set(machines.map(\.id))
        let chosen = app.chat.part5.agentsHost.flatMap { known.contains($0) ? $0 : nil }
        guard let hostID = chosen ?? app.work.currentHostID.flatMap({ known.contains($0) ? $0 : nil }) ?? machines.first?.id else { return facts }
        facts.hostID = hostID
        facts.installed = app.chat.agentsSection(onHost: hostID)
        let work = app.work.work(ofHost: hostID)
        facts.organizations = (work?.organizations ?? []).map { AgentsPageFacts.Organization(id: $0.organizationID, name: $0.name) }
        facts.subAgents = app.subAgentsModel(onHost: hostID)
        facts.servers = app.serversModel(onHost: hostID)
        return facts
    }

    // What the page asks.

    /// The picker: what was typed in a row of this machine is saved on it first, then the page shows the agents
    /// of the other machine, with a `check_agent` for each.
    func chooseHost(_ hostID: String) {
        guard hostID != facts.hostID else { return }
        commitTypedCommands()
        app?.chat.showAgents(onHost: hostID)
    }

    /// The page comes on the screen: the agents of its host are checked, when no opener did it.
    func appeared() {
        guard let app, app.chat.part5.agentsHost == nil, let hostID = facts.hostID else { return }
        app.chat.showAgents(onHost: hostID)
    }

    /// The host the page shows is the chat's: an action of the page goes there.
    private func follow() -> AppModel? {
        guard let app, let hostID = facts.hostID else { return nil }
        if app.chat.part5.agentsHost != hostID { app.chat.showAgents(onHost: hostID) }
        return app
    }

    func send(_ action: AgentsSheetAction) {
        // "Edit…" saves what was typed in the row first: the form opens with it (card A948b).
        if case .edit(let agentID) = action { commitTypedCommands(agentID: agentID) }
        follow()?.chat.send(action)
    }

    func send(_ action: AgentEditAction) {
        app?.chat.send(action)
    }

    func send(_ action: McpServersAction) {
        guard let hostID = facts.hostID else { return }
        follow()?.serversAction(action, onHost: hostID)
    }

    func send(_ action: SubAgentsAction) {
        guard let hostID = facts.hostID else { return }
        follow()?.subAgentsPageAction(action, onHost: hostID)
    }

    func chooseOrganization(_ organizationID: String) {
        guard let hostID = facts.hostID else { return }
        follow()?.chooseSubAgentsOrganization(organizationID, onHost: hostID)
    }

    // The command of a row (card A948b).

    private static func key(_ hostID: String, _ agentID: String) -> String { "\(hostID)/\(agentID)" }

    /// The text of a row's command field changed. Card A948c: a key of a row of a machine that the page no longer
    /// shows (it came in the same update as the change of machine) is dropped: the row's machine is its own, never
    /// the page's of now.
    func typeCommand(_ text: String, original: String, agentID: String, hostID: String) {
        guard hostID == facts.hostID else { return }
        let key = Self.key(hostID, agentID)
        typedCommands[key] = text == original ? nil : TypedCommand(hostID: hostID, agentID: agentID, text: text, original: original)
    }

    /// Editing of a row's command ended: what was typed is saved on the row's host, never another (the app
    /// refuses a row of a host that the page no longer shows). The command put back as it was clears the row's
    /// error. Nothing typed since the last save: nothing is sent again.
    func commitCommand(_ text: String, original: String, agentID: String, hostID: String) {
        let key = Self.key(hostID, agentID)
        guard typedCommands.removeValue(forKey: key) != nil || text == original else { return }
        app?.chat.send(AgentsSheetAction.setCommand(hostID: hostID, agentID: agentID, command: text))
    }

    /// Card A948c. A row's field left the page (another page, the search, the window's close) while it held text
    /// that was not saved: that text is saved then, as when the keyboard leaves the field, on the row's machine
    /// while the page still shows it. A field of another machine has nothing left to save: its text went with the
    /// change of machine.
    func leaveCommand(agentID: String, hostID: String) {
        guard let typed = typedCommands[Self.key(hostID, agentID)] else { return }
        guard hostID == facts.hostID else {
            typedCommands[Self.key(hostID, agentID)] = nil
            return
        }
        commitCommand(typed.text, original: typed.original, agentID: agentID, hostID: hostID)
    }

    /// Saves what was typed in the rows of the machine the page shows (of one agent, with `agentID`).
    func commitTypedCommands(agentID: String? = nil) {
        guard let hostID = facts.hostID else { return }
        for typed in typedCommands.values where typed.hostID == hostID && (agentID == nil || typed.agentID == agentID) {
            commitCommand(typed.text, original: typed.original, agentID: typed.agentID, hostID: hostID)
        }
    }

    /// The top of the servers' section in the page.
    let serversAnchor = AgentsAnchor()
    /// A scroll to the servers waits for the section to be laid out in its window.
    private var scrollPending = false

    /// Scrolls to the servers now, or once the section is laid out in its window.
    func scrollToServersWhenReady() {
        scrollPending = true
        serversAnchor.ready = { [weak self] in self?.scrollIfPending() }
        DispatchQueue.main.async { [weak self] in self?.scrollIfPending() }
    }

    /// True while a scroll to the servers waits for the section to be laid out.
    var isScrollPending: Bool { scrollPending }

    private func scrollIfPending() {
        guard scrollPending, scrollToServers() else { return }
        // Card A948c: done, also for a page that fits; a later visit does not jump.
        scrollPending = false
        serversAnchor.ready = nil
    }

    /// Scrolls the page so that its servers' section is at the top (as far as the page goes). False while the
    /// section is not in a laid out window yet; true once it is, also when the whole page fits and nothing moves.
    @discardableResult
    func scrollToServers() -> Bool {
        guard let view = serversAnchor.view, view.window != nil, let scroll = view.enclosingScrollView, let document = scroll.documentView else {
            return false
        }
        document.layoutSubtreeIfNeeded()
        guard document.bounds.height > 0 else { return false }
        guard document.bounds.height > scroll.contentView.bounds.height else { return true }
        let frame = view.convert(view.bounds, to: document)
        let visible = scroll.contentView.bounds.height
        let top = document.isFlipped ? frame.minY : document.bounds.height - frame.maxY
        let most = max(0, document.bounds.height - visible)
        let y = min(most, max(0, top - SettingsMetrics.pageTop))
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: document.isFlipped ? y : most - y))
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }

    /// True once for each "MCP servers…" of a host's menu that the page did not scroll for yet. `value`: the one
    /// that the feed is publishing (card A948c: its publisher sends it before the feed stores it).
    func takeServersFocus(_ value: Int? = nil) -> Bool {
        let focus = value ?? serversFocus
        guard focus != servedFocus else { return false }
        servedFocus = focus
        return true
    }

    // The window.

    /// Card A948c. The Settings windows that showed the page, each watched until it closes: the page's forms live
    /// here, so a window that closes while it shows another page closes them too.
    private final class Watched {
        weak var window: NSWindow?
        var observer: NSObjectProtocol?

        init(_ window: NSWindow) {
            self.window = window
        }
    }

    private var watched: [ObjectIdentifier: Watched] = [:]

    /// Watches `window`, which shows the page now, until it closes.
    func watch(_ window: NSWindow?) {
        watched = watched.filter { $0.value.window != nil }
        guard let window, watched[ObjectIdentifier(window)] == nil else { return }
        let key = ObjectIdentifier(window)
        let entry = Watched(window)
        entry.observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let gone = self.watched.removeValue(forKey: key), let observer = gone.observer {
                    NotificationCenter.default.removeObserver(observer)
                }
                self.windowWillClose()
            }
        }
        watched[key] = entry
    }

    /// The Settings window closes (card A948b): every form of the page closes, and no typed secret stays.
    /// What was typed in a row's command is saved, as when it loses the keyboard.
    func windowWillClose() {
        closeHeaderKeys()
        commitTypedCommands()
        servers.discard()
        // Card A1202: a sign-in stops, and the address pasted for it goes.
        loads.windowWillClose()
        if facts.servers.form != nil { send(McpServersAction.cancel) }
        if facts.subAgents?.form != nil { send(SubAgentsAction.cancel) }
        if facts.installed.form != nil { send(AgentEditAction.cancel) }
        refresh()
    }
}
