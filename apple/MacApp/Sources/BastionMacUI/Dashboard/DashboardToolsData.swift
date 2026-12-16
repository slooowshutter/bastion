import AppKit
import Combine
import BastionKit

// Card A967. What the Dashboard's Tools page knows, from the app's
// controllers:
// - each host's agents (its registry) and what `check_agent` last said of
//   them (`ChatController.part5`);
// - the tools of each organization's chats: the page reads the list of one
//   chat for each organization and agent with `list_chat_tools`, the read
//   that the Tools drawer and the Account page's tools send; it never
//   changes a tool's state;
// - each host's MCP servers, as its `host` stream gives them (card A967b:
//   `host.tools.servers`, what the Agents page lists): their name and
//   origin, never a secret;
// - the commands that "Always" allowed on this Mac for each host (card
//   A967b: `AppModel.alwaysAllow`, what the Approvals page lists), read only;
// - the tool calls of the chat in front, the only chat whose items the app
//   gives a page.
// What the app does not give a page is left out, and the page names it.
// Its links open the Settings pages that change these: Agents (its MCP
// servers too, scrolled to them) and Approvals.

/// One read list: the tools of a chat of `agentID` in `organizationID`, as `list_chat_tools` answered.
struct DashboardToolsList: Equatable {
    let organizationID: String
    let agentID: String
    let tools: BNChatTools
}

/// A tool call the app holds, with the agent of its chat.
struct DashboardToolsCall: Equatable {
    let chatID: String
    let agentID: String
    let item: BNItem
    let atMs: UInt64
    var hostID: String?
    var workspace: String?

    func belongs(to host: WorkHost) -> Bool {
        if let hostID { return hostID.utf8.elementsEqual(host.chip.id.utf8) }
        // Injected samples predate host-scoped calls.
        return host.work.chats.contains { $0.chatID == chatID && $0.agent == agentID }
    }
}

/// Where the Tools page reads and what its links open: the app's controllers, a test's, or the fixture's sample.
@MainActor
final class DashboardToolsSource: ObservableObject {
    let hosts: @MainActor () -> [WorkHost]
    /// What `check_agent` last said of each agent of a host, by agent.
    let statuses: @MainActor (String) -> [String: BNAgentStatus]
    let isReady: @MainActor (String) -> Bool
    var hasCurrentWork: @MainActor (String) -> Bool = { _ in false }
    @Published private(set) var checkMacs: [DashboardCheckMac] = []
    private var watchingChecks = false
    private(set) var setup: DashboardSetupChecks?
    private(set) var hub: DashboardHub?
    private(set) var currentApp: @MainActor (DashboardModel) -> Bool = { _ in true }
    /// The host's MCP servers as its stream gives them; nil: a host the app does not know.
    let servers: @MainActor (String) -> [BNMcpServer]?
    /// Card A967b. What "Always" allowed on this Mac for a host's agents.
    let allowed: @MainActor (String) -> DashboardToolsAllowedList
    /// The tool calls the app holds.
    let calls: @MainActor () -> [DashboardToolsCall]
    /// Asks a host for the tools of a chat (`list_chat_tools`); nil: no connection to it.
    let readTools: (@MainActor (_ hostID: String, _ chatID: String) async -> BNChatTools?)?
    /// Opens the Settings window at a page (Agents, Approvals). A test keeps the pages instead.
    let openSettings: @MainActor (SettingsPageID) -> Void
    /// Opens the MCP servers of a host, as its chip menu's "MCP servers…" does: the Settings window's Agents page,
    /// with that host, scrolled to its servers (card A948).
    let openServers: @MainActor (String) -> Void
    @Published private var cachedLists: [String: [DashboardToolsList]]
    private weak var liveApp: AppModel?
    private var visit: DashboardToolsVisit?

    var lists: [String: [DashboardToolsList]] {
        guard hub != nil else { return cachedLists }
        guard let visit, let id = cachedLists.keys.first, visit.current, current(visit, host: id) else { return [:] }
        return cachedLists
    }

    private func current(_ visit: DashboardToolsVisit, host: String) -> Bool {
        guard self.visit === visit, hasCurrentWork(host) else { return false }
        if let model = hub?.owner, !currentApp(model) || DashboardToolsSource.of(model) !== self { return false }
        return true
    }

    /// The part in front and the Mac chosen at the right; kept while the Dashboard shows another page.
    @Published var part = DashboardToolsPart.agents
    /// Nil: the first host.
    @Published var chosenHost: String? {
        didSet {
            if chosenHost != oldValue, hub != nil { stopReading() }
        }
    }
    /// Counts the reads, so that an answer for a read that a later one replaced changes nothing.
    private var readNumber: [String: Int] = [:]
    /// Card A967b. The reads under way, by host: a newer read of the host, or the page going, stops one.
    private var reading: [String: Task<Void, Never>] = [:]

    init(
        hosts: @escaping @MainActor () -> [WorkHost], statuses: @escaping @MainActor (String) -> [String: BNAgentStatus],
        servers: @escaping @MainActor (String) -> [BNMcpServer]?, allowed: @escaping @MainActor (String) -> DashboardToolsAllowedList,
        calls: @escaping @MainActor () -> [DashboardToolsCall], readTools: (@MainActor (String, String) async -> BNChatTools?)?,
        openSettings: @escaping @MainActor (SettingsPageID) -> Void, openServers: @escaping @MainActor (String) -> Void,
        lists: [String: [DashboardToolsList]] = [:],
        isReady: @escaping @MainActor (String) -> Bool = { _ in false }
    ) {
        self.hosts = hosts
        self.statuses = statuses
        self.isReady = isReady
        self.servers = servers
        self.allowed = allowed
        self.calls = calls
        self.readTools = readTools
        self.openSettings = openSettings
        self.openServers = openServers
        cachedLists = lists
    }

    /// The chats whose lists say what a host's agents may use: for each organization of the host and each agent,
    /// the chat that changed last, in the organizations' order then the agents'. At most `limit`.
    static func chatsToRead(_ work: WorkState, limit: Int = 12) -> [(organizationID: String, agentID: String, chatID: String)] {
        let organizationOf = Dictionary(
            work.workspaces.map { workspace in (workspace.workspaceID, work.projects.first { $0.projectID == workspace.projectID }?.organizationID ?? "") },
            uniquingKeysWith: { first, _ in first })
        var picked: [(organizationID: String, agentID: String, chatID: String, activeMs: UInt64)] = []
        for chat in work.chats {
            guard let organization = organizationOf[chat.workspaceID], !organization.isEmpty else { continue }
            if let index = picked.firstIndex(where: { $0.organizationID == organization && $0.agentID == chat.agent }) {
                if chat.activeMs > picked[index].activeMs { picked[index] = (organization, chat.agent, chat.chatID, chat.activeMs) }
            } else {
                picked.append((organization, chat.agent, chat.chatID, chat.activeMs))
            }
        }
        let order = work.organizations.map(\.organizationID)
        return picked
            .sorted { (order.firstIndex(of: $0.organizationID) ?? .max, $0.agentID) < (order.firstIndex(of: $1.organizationID) ?? .max, $1.agentID) }
            .prefix(limit).map { ($0.organizationID, $0.agentID, $0.chatID) }
    }

    /// Reads the lists of a host again (a visit of the page, a host chosen): one chat for each organization and
    /// agent. An answer that comes after a newer read of the same host, or for a host the app no longer has, is
    /// dropped.
    func read(host hostID: String) {
        let host = hosts().first { $0.chip.id == hostID }
        if hub != nil {
            stopReading()
            guard let liveApp, let host, hasCurrentWork(hostID),
                  let visit = DashboardToolsVisit(host: host, app: liveApp) else { return }
            self.visit = visit
            reading[hostID] = Task { @MainActor [weak self] in
                defer {
                    if self?.visit === visit { self?.reading[hostID] = nil }
                }
                let reply = await visit.read { self?.current(visit, host: hostID) == true }
                guard let self, !Task.isCancelled, current(visit, host: hostID), let reply else { return }
                cachedLists = [hostID: reply]
            }
            return
        }

        // Injected sources have no connection or live inventory.
        guard let readTools, let host else { return }
        let number = (readNumber[hostID] ?? 0) + 1
        readNumber[hostID] = number
        let wanted = Self.chatsToRead(host.work)
        reading[hostID]?.cancel()
        reading[hostID] = Task { @MainActor [weak self] in
            var read: [DashboardToolsList] = []
            for chat in wanted {
                // A read that a newer one replaced, or whose page went, asks no more.
                guard !Task.isCancelled else { return }
                if let tools = await readTools(hostID, chat.chatID) {
                    read.append(DashboardToolsList(organizationID: chat.organizationID, agentID: chat.agentID, tools: tools))
                }
            }
            guard let self, !Task.isCancelled, self.readNumber[hostID] == number, self.hosts().contains(where: { $0.chip.id == hostID }) else { return }
            self.cachedLists[hostID] = read
            self.reading[hostID] = nil
        }
    }

    /// Card A967b. The page goes: its reads stop, so that visits one after the other never run several at once.
    func stopReading() {
        for task in reading.values { task.cancel() }
        reading = [:]
        if visit != nil {
            visit = nil
            if !cachedLists.isEmpty { cachedLists = [:] }
        }
    }

    /// True while a read of a host is under way.
    func isReading(_ hostID: String) -> Bool { reading[hostID] != nil }

    /// The app's: its controllers; its links open the Settings window as the workspace list's gear does, and a host's
    /// MCP servers as its chip menu does (the Agents page, scrolled to them).
    static func app(_ app: AppModel) -> DashboardToolsSource {
        let work = app.work
        let chat = app.chat
        let source = DashboardToolsSource(
            hosts: { [weak work] in work?.hosts() ?? [] },
            statuses: { [weak chat] hostID in chat?.part5.statuses[hostID] ?? [:] },
            // Every host's servers, as its stream gives them: what the Agents page lists.
            servers: { [weak app] hostID in
                guard let app, app.work.hosts().contains(where: { $0.chip.id == hostID }) else { return nil }
                return app.serversModel(onHost: hostID).servers
            },
            allowed: { [weak app] hostID in DashboardToolsAllowedList.of(app?.alwaysAllow, hostID: hostID) },
            calls: { [weak app] in
                guard let app else { return [] }
                return loadedCalls(app)
            },
            readTools: nil,
            // The window's opener of Settings pages, as the workspace list's gear uses it.
            openSettings: { [weak work] page in work?.openSettings(page) },
            openServers: { [weak app] hostID in app?.openServersSheet(onHost: hostID) },
            isReady: { [weak chat] hostID in chat?.isReady(hostID) == true })
        source.liveApp = app
        source.hub = DashboardHub(app: app, source: source)
        source.setup = DashboardSetupChecks(app, source: source)
        source.hasCurrentWork = { [weak app] id in currentHost(id, in: app) != nil }
        app.followChanges { [weak source] in
            source?.refreshChecks()
            // A disconnect or pane handoff can leave every dashboard count unchanged.
            source?.objectWillChange.send()
        }
        return source
    }

    // Work survives a reconnect until this connection's first host snapshot.
    private static func currentHost(_ id: String, in app: AppModel?) -> AppModel.Host? {
        guard let app, let target = LiveMachineTarget.resolve(id, in: app), !target.welcome.isEmpty,
              let generation = app.dashboardGeneration(id), let host = app.hosts[id],
              host.toolSnapshotGeneration == generation, host.state.epoch != nil,
              app.hosts.values.count(where: { $0.welcomeHostID == target.welcome }) == 1 else { return nil }
        return host
    }

    private static func loadedCalls(_ app: AppModel) -> [DashboardToolsCall] {
        let chat = app.chat
        guard let shown = chat.shown else { return [] }
        let key = ChatKey(hostID: shown.hostID, chatID: shown.chatID)
        guard let host = currentHost(shown.hostID, in: app), BastionID.isValid(host.welcomeHostID),
              BastionID.isValid(shown.workspaceID), BastionID.isValid(shown.chatID),
              let selected = app.work.selected, selected.hostID.utf8.elementsEqual(shown.hostID.utf8),
              selected.workspace.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8),
              !chat.isBehind(ofChat: shown.chatID, onHost: shown.hostID), chat.sampleState(shown.chatID) == nil,
              !chat.follows.failed.contains(key), chat.follows.chats[key] == nil,
              let slot = chat.slots[shown.chatID], slot.chat == shown, let watch = slot.model,
              !chat.failedToolsWatch(watch), watch.holdsCurrentTranscript(on: host.connection) else { return [] }
        let state = watch.state
        // Validate uniqueness on this Mac. A different Mac can legitimately have the same chat ID.
        let machines = app.work.hosts().filter { $0.chip.id == shown.hostID }
        guard machines.count == 1, let machine = machines.first,
              let target = DashboardAgentTarget.targets(machines, chat: chat, fixture: false)[shown.chatID],
              target.shown == shown, target.matches(state.chat), target.projectCreated > 0,
              target.projectCreated <= target.workspaceCreated, target.project.projectID == selected.workspace.projectID,
              target.workspaceCreated == selected.workspace.createdMs, target.chatCreated >= target.workspaceCreated,
              !selected.workspace.hasError, selected.workspace.moveID.isEmpty, selected.workspace.movedToHostID.isEmpty, selected.workspace.movedMs == 0,
              let record = machine.work.chats.first(where: { $0.chatID == shown.chatID }),
              record.chatID.utf8.elementsEqual(shown.chatID.utf8), record.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8),
              record.nativeSessionID.utf8.elementsEqual(state.chat.nativeSessionID.utf8),
              record.parentChatID.utf8.elementsEqual(state.chat.parentChatID.utf8),
              !record.agent.isEmpty, machine.work.agents.count(where: { $0.agentID == record.agent }) == 1,
              state.lastSeq > 0, state.lastSeq >= record.lastSeq, state.lastSeq >= state.chat.lastSeq else { return [] }
        let label = [selected.workspace.title, selected.workspace.name].compactMap(OrganizationAccounts.display).first {
            !$0.contains("@") && !ToolCallText.sensitive($0) && !BastionID.isValid($0)
        }
        return summaries(in: state, hostID: shown.hostID, workspace: label)
    }

    /// Agent titles can be commands or file paths. Only pass fixed categories and verified
    /// hub names to this page, without parsing arguments or rendering the chat's prose.
    static func summaries(in state: ChatState, hostID: String, workspace: String?) -> [DashboardToolsCall] {
        let waiting = Set(state.approvals.map(\.itemID))
        var metadata = ChatState()
        metadata.entries = state.entries.compactMap { entry in
            guard case .item(let item) = entry.body, item.kind == .toolCall, !item.redacted, !item.synthetic,
                  !entry.isStreaming, !entry.turnID.isEmpty, !waiting.contains(entry.id),
                  item.status == .completed || item.status == .failed else { return nil }
            var safe = BNItem()
            safe.itemID = item.itemID
            safe.kind = .toolCall
            safe.status = item.status
            safe.toolKind = item.toolKind
            switch item.toolKind {
            case .read: safe.title = "File read"
            case .edit: safe.title = "File edit"
            case .search: safe.title = "Search"
            case .execute: safe.title = "Command"
            case .fetch: safe.title = "Web request"
            case .agent: safe.title = "Agent request"
            case .question: safe.title = "Question"
            case .planExit: safe.title = "Plan review"
            case .mcp:
                safe.title = "MCP tool"
                if !item.inputCut, !item.outputCut, !item.textCut, item.inputJson != #"{"cut":true}"# {
                    safe.name = item.name
                }
            case .other: safe.title = "Other tool"
            default: return nil
            }
            return ChatEntry(id: entry.id, turnID: entry.turnID, tsMs: entry.tsMs, body: .item(safe))
        }
        let rows = ChatRows.make(metadata, timeZone: .current, locale: .current)
        // Observe the original transcript so hidden rows still invalidate duplicate IDs.
        return LoadedToolCall.history(in: state, rows: rows).map { call in
            var summary = BNItem()
            summary.kind = .toolCall
            summary.name = call.line.hubCall.map { "\($0.server) · \($0.tool)" } ?? call.line.name
            let valid = call.when >= state.chat.createdMs && call.when <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000)
            return DashboardToolsCall(chatID: state.chat.chatID, agentID: state.chat.agent, item: summary,
                                      atMs: valid ? call.when : 0, hostID: hostID, workspace: workspace)
        }
    }

    func calls(on host: WorkHost, in model: DashboardModel) -> [DashboardToolsCall] {
        guard currentApp(model), hub == nil || liveApp?.chat.shown?.hostID == host.chip.id else { return [] }
        return calls().filter { $0.belongs(to: host) }
    }

    func watchChecks(_ active: Bool) {
        watchingChecks = active
        if !active { setup?.select(nil) }
        if active {
            refreshChecks()
        } else if !checkMacs.isEmpty {
            checkMacs.removeAll()
        }
    }

    /// Connection changes can leave every count in DashboardState unchanged.
    func refreshChecks() {
        guard watchingChecks else { return }
        let current = DashboardCheckMac.connected(in: self)
        if current != checkMacs { checkMacs = current }
        setup?.refresh()
    }

    /// The fixture's: its window's hosts and sample chats, and the sample of part 4 (the Tools drawer's list and
    /// the servers of its host "home"). Its links do nothing: the fixture has no Settings window to open.
    static func sample(work: WorkController, chat: ChatController) -> DashboardToolsSource {
        let home = Fixture.workHostID
        let tools = (try? Fixture.chatTools()) ?? BNChatTools()
        let organization = work.work(ofHost: home)?.organizations.first?.organizationID ?? ""
        return DashboardToolsSource(
            hosts: { [weak work] in work?.hosts() ?? [] },
            statuses: { [weak chat] hostID in chat?.part5.statuses[hostID] ?? [:] },
            servers: { hostID in hostID == home ? (try? Fixture.mcpServers()) : nil },
            allowed: { hostID in hostID == home ? .entries(DashboardToolsAllowedList.sample(hostID: home)) : .local },
            calls: { [weak chat, weak work] in
                guard let chat, let work else { return [] }
                return work.hosts().flatMap(\.work.chats).flatMap { record -> [DashboardToolsCall] in
                    guard let state = chat.sampleState(record.chatID) else { return [] }
                    return calls(of: state, chatID: record.chatID, agent: record.agent)
                }
            },
            readTools: nil, openSettings: { _ in }, openServers: { _ in },
            lists: [home: [DashboardToolsList(organizationID: organization, agentID: "claude", tools: tools)]])
    }

    /// The tool calls of a chat's state.
    static func calls(of state: ChatState, chatID: String, agent: String) -> [DashboardToolsCall] {
        state.entries.compactMap { entry in
            guard case .item(let item) = entry.body, item.kind == .toolCall else { return nil }
            return DashboardToolsCall(chatID: chatID, agentID: agent, item: item, atMs: entry.tsMs)
        }
    }

    // Which source a Dashboard reads.

    private struct Kept {
        weak var model: DashboardModel?
        let source: DashboardToolsSource
    }

    private static var kept: [ObjectIdentifier: Kept] = [:]

    /// A test's source for `model`'s page.
    static func register(_ source: DashboardToolsSource, for model: DashboardModel) {
        kept = kept.filter { $0.value.model != nil }
        source.hub?.owner = model
        kept[ObjectIdentifier(model)] = Kept(model: model, source: source)
    }

    /// The source of `model`'s page: the one registered for it; else, for the window whose Dashboard it is, the
    /// app's when that window is the real app's (`DashboardModel.registeredApp`); else the fixture's sample, only
    /// where the model says it is the fixture's (card A974). Nil until then, never kept.
    static func of(_ model: DashboardModel) -> DashboardToolsSource? {
        if let kept = kept[ObjectIdentifier(model)], kept.model === model { return kept.source }
        let owner = NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === model }
        guard let owner, let work = owner.work, let chat = owner.chat else { return nil }
        let source: DashboardToolsSource
        if let app = model.registeredApp(), app.work === work {
            source = .app(app)
            source.currentApp = { [weak app] model in
                guard let app else { return false }
                return model.registeredApp() === app
            }
        } else if model.isFixture {
            // Card A974: the fixture's sample only where the model says it is the fixture's.
            source = .sample(work: work, chat: chat)
        } else {
            // No app yet: "Not connected yet", and nothing kept, so that the app is read once it comes.
            return nil
        }
        register(source, for: model)
        return source
    }
}

/// An MCP server as the page shows it: its name and where it runs, never a secret.
struct DashboardToolsServer: Equatable, Identifiable {
    var id: String { name }
    let name: String
    /// "Remote address, mcp.notion.com", "Local command, npx @acme/archive-mcp"; nil: only its name is known.
    let origin: String?
    let state: BNMcpServerState?
    /// The host's fixed words of its state (CONTRACTS-4.md 18), when it failed or needs a login.
    let error: String
    /// The tools of its last list; nil: not known.
    let tools: Int?

    /// Where a server runs, origin only: an address's host (no path, no query: a key may hide there), a command's
    /// program (never its path), as the servers sheet showed it (`command.first`). Card A967b: an argument shows only
    /// when it clearly is a package (`@scope/name`, `name@version`): any other may be a token.
    static func origin(_ server: BNMcpServer) -> String? {
        switch server.transport {
        case .http:
            guard let host = URL(string: server.url)?.host, !host.isEmpty else { return nil }
            return "Remote address, \(PairSheetModel.shown(host))"
        case .stdio:
            guard let program = server.command.first.map({ ($0 as NSString).lastPathComponent }), !program.isEmpty else { return nil }
            let package = server.command.dropFirst().first(where: isPackage)
            return "Local command, " + [program, package].compactMap { $0 }.map(PairSheetModel.shown).joined(separator: " ")
        default:
            return nil
        }
    }

    /// `@scope/name` (with a version or not), or `name@version`: a version is "latest" or starts with a digit.
    static func isPackage(_ argument: String) -> Bool {
        let name = "[a-z0-9][a-z0-9._-]*"
        let version = "@(latest|[0-9][0-9A-Za-z.+-]*)"
        let patterns = ["^@\(name)/\(name)(\(version))?$", "^\(name)\(version)$"]
        return patterns.contains { argument.range(of: $0, options: .regularExpression) != nil }
    }

    /// A server in one organization, as the list read there says.
    enum Cell: Equatable {
        /// The list names it not: the server was added after that chat's list, or is not offered there.
        case notListed
        case off
        /// On, with the number of its tools that run without asking.
        case on(always: Int)
    }

    static func cell(_ name: String, organizationID: String, lists: [DashboardToolsList]) -> Cell {
        let entries = lists.filter { $0.organizationID == organizationID }.flatMap(\.tools.tools)
            .filter { $0.origin == .outside && PairSheetModel.shown($0.server) == name }
        guard !entries.isEmpty else { return .notListed }
        if entries.first(where: { $0.key.hasPrefix("server:") })?.state == .off { return .off }
        return .on(always: entries.filter { $0.state == .always }.count)
    }

    /// The servers of a host: those the app holds, and those its lists name that it does not, by name.
    static func make(servers: [BNMcpServer]?, lists: [DashboardToolsList]) -> [DashboardToolsServer] {
        var out = (servers ?? []).map { server in
            DashboardToolsServer(
                name: PairSheetModel.shown(server.name), origin: origin(server), state: server.state, error: PairSheetModel.shown(server.error),
                tools: server.state == .ready ? Int(server.toolCount) : nil)
        }
        let named = Set((servers ?? []).map(\.name))
        let listed = lists.flatMap(\.tools.tools).filter { $0.origin == .outside && !$0.server.isEmpty }.map(\.server)
        for name in listed where !named.contains(name) && !out.contains(where: { $0.name == PairSheetModel.shown(name) }) {
            out.append(DashboardToolsServer(name: PairSheetModel.shown(name), origin: nil, state: nil, error: "", tools: nil))
        }
        return out.sorted { $0.name < $1.name }
    }
}

/// Card A967b. What "Always" allowed on this Mac for a host's agents, as the Approvals page lists it.
enum DashboardToolsAllowedList: Equatable {
    /// The device tool's allow list was not read: it is off on this Mac.
    case notRead
    /// The Local engine: its commands are this Mac's own, and need no approval.
    case local
    /// The commands of the host's list, in the order they were added.
    case entries([DeviceAllowList.Entry])

    /// The host's, from the app's lists (`AppModel.alwaysAllow`).
    static func of(_ all: [AppModel.AlwaysAllowFacts]?, hostID: String) -> DashboardToolsAllowedList {
        guard let all else { return .notRead }
        guard let facts = all.first(where: { $0.hostID == hostID }) else { return .local }
        return .entries(facts.entries)
    }

    /// The web's sample (v11-settings.ts, `allowList`), for the fixture's pictures.
    static func sample(hostID: String) -> [DeviceAllowList.Entry] {
        let day: UInt64 = 86_400_000
        let start: UInt64 = 1_793_750_400_000
        return [
            ("npm test -- lib/scoring", "standings-tie-break", 0), ("pnpm lint --fix", "admin-charts", 2), ("supabase db reset --local", "strava-tos", 5),
            ("git fetch origin develop", "f1-realtime", 8),
        ].map { DeviceAllowList.Entry(hostRecord: hostID, command: $0.0, cwd: "/Users/marc/conductor/\($0.1)", addedMs: start + UInt64($0.2) * day) }
    }
}
