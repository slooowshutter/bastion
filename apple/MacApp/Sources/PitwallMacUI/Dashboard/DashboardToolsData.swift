import AppKit
import Combine
import PitwallKit

// Card A967. What the Dashboard's Tools page knows, from the app's
// controllers as they are today (the Agents and Approvals pages, cards A948
// and A952, are not in this tree yet):
// - each host's agents (its registry) and what `check_agent` last said of
//   them (`ChatController.part5`);
// - the tools of each organization's chats: the page reads the list of one
//   chat for each organization and agent with `list_chat_tools`, the read
//   that the Tools drawer and the organization's Tools tab send; it never
//   changes a tool's state;
// - a host's MCP servers where the app holds them for the page (the Tools
//   drawer's model of the chat in front; the fixture's sample): their name
//   and origin, never a secret;
// - the tool calls of the chat in front, the only chat whose items the app
//   gives a page.
// What the app does not give a page is left out, and the page names it.

/// One read list: the tools of a chat of `agentID` in `organizationID`, as `list_chat_tools` answered.
struct DashboardToolsList: Equatable {
    let organizationID: String
    let agentID: String
    let tools: PWChatTools
}

/// A tool call the app holds, with the agent of its chat.
struct DashboardToolsCall: Equatable {
    let chatID: String
    let agentID: String
    let item: PWItem
    let atMs: UInt64
}

/// Where the Tools page reads and what its links open: the app's controllers, a test's, or the fixture's sample.
@MainActor
final class DashboardToolsSource: ObservableObject {
    let hosts: @MainActor () -> [WorkHost]
    /// What `check_agent` last said of each agent of a host, by agent.
    let statuses: @MainActor (String) -> [String: PWAgentStatus]
    /// The host's MCP servers where the app holds them for the page; nil: not known here.
    let servers: @MainActor (String) -> [PWMcpServer]?
    /// The tool calls the app holds.
    let calls: @MainActor () -> [DashboardToolsCall]
    /// Asks a host for the tools of a chat (`list_chat_tools`); nil: no connection to it.
    let readTools: (@MainActor (_ hostID: String, _ chatID: String) async -> PWChatTools?)?
    /// Opens the Settings window at a page (Agents, Approvals). A test keeps the pages instead.
    let openSettings: @MainActor (SettingsPageID) -> Void
    /// Opens the servers sheet of a host, as its chip menu's "MCP servers…" does.
    let openServers: @MainActor (String) -> Void
    /// The lists read so far, by host. Set by `read(host:)`, or given (the fixture's sample).
    @Published private(set) var lists: [String: [DashboardToolsList]]
    /// The part in front and the Mac chosen at the right; kept while the Dashboard shows another page.
    @Published var part = DashboardToolsPart.agents
    /// Nil: the first host.
    @Published var chosenHost: String?
    /// Counts the reads, so that an answer for a read that a later one replaced changes nothing.
    private var readNumber: [String: Int] = [:]

    init(
        hosts: @escaping @MainActor () -> [WorkHost], statuses: @escaping @MainActor (String) -> [String: PWAgentStatus],
        servers: @escaping @MainActor (String) -> [PWMcpServer]?, calls: @escaping @MainActor () -> [DashboardToolsCall],
        readTools: (@MainActor (String, String) async -> PWChatTools?)?, openSettings: @escaping @MainActor (SettingsPageID) -> Void,
        openServers: @escaping @MainActor (String) -> Void, lists: [String: [DashboardToolsList]] = [:]
    ) {
        self.hosts = hosts
        self.statuses = statuses
        self.servers = servers
        self.calls = calls
        self.readTools = readTools
        self.openSettings = openSettings
        self.openServers = openServers
        self.lists = lists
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
        guard let readTools, let host = hosts().first(where: { $0.chip.id == hostID }) else { return }
        let number = (readNumber[hostID] ?? 0) + 1
        readNumber[hostID] = number
        let wanted = Self.chatsToRead(host.work)
        Task { @MainActor [weak self] in
            var read: [DashboardToolsList] = []
            for chat in wanted {
                if let tools = await readTools(hostID, chat.chatID) {
                    read.append(DashboardToolsList(organizationID: chat.organizationID, agentID: chat.agentID, tools: tools))
                }
            }
            guard let self, self.readNumber[hostID] == number, self.hosts().contains(where: { $0.chip.id == hostID }) else { return }
            self.lists[hostID] = read
        }
    }

    /// The app's: its controllers; its links open the Settings window as the workspace list's gear does, and a host's
    /// servers sheet as its chip menu does.
    static func app(_ app: AppModel) -> DashboardToolsSource {
        let work = app.work
        let chat = app.chat
        let review = app.review
        return DashboardToolsSource(
            hosts: { [weak work] in work?.hosts() ?? [] },
            statuses: { [weak chat] hostID in chat?.part5.statuses[hostID] ?? [:] },
            servers: { [weak review, weak chat] hostID in
                // The Tools drawer's model holds the servers of the host of the chat in front.
                guard let model = review?.tools(), chat?.shown?.hostID == hostID else { return nil }
                return model.servers
            },
            calls: { [weak chat, weak work] in
                guard let chat, let shown = chat.shown?.chatID else { return [] }
                return calls(of: chat.state, chatID: shown, agent: work?.hosts().flatMap(\.work.chats).first { $0.chatID == shown }?.agent ?? "")
            },
            readTools: { [weak work] hostID, chatID in
                guard let connection = work?.connection(hostID) else { return nil }
                return try? await connection.listChatTools(chatID)
            },
            // The window's opener of Settings pages, as the workspace list's gear uses it.
            openSettings: { [weak work] page in work?.openSettings(page) },
            openServers: { [weak app] hostID in app?.openServersSheet(onHost: hostID) })
    }

    /// The fixture's: its window's hosts and sample chats, and the sample of part 4 (the Tools drawer's list and
    /// the servers of its host "home"). Its links do nothing: the fixture has no Settings window to open.
    static func sample(work: WorkController, chat: ChatController) -> DashboardToolsSource {
        let home = Fixture.workHostID
        let tools = (try? Fixture.chatTools()) ?? PWChatTools()
        let organization = work.hosts().first { $0.chip.id == home }?.work.organizations.first?.organizationID ?? ""
        return DashboardToolsSource(
            hosts: { [weak work] in work?.hosts() ?? [] },
            statuses: { [weak chat] hostID in chat?.part5.statuses[hostID] ?? [:] },
            servers: { hostID in hostID == home ? (try? Fixture.mcpServers()) : nil },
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
        kept[ObjectIdentifier(model)] = Kept(model: model, source: source)
    }

    /// The source of `model`'s page: the one registered for it; else, for the window whose Dashboard it is, the
    /// app's when that window is the real app's (`SettingsWindowController.app`), else the fixture's sample. Nil
    /// until the window has its controllers.
    static func of(_ model: DashboardModel) -> DashboardToolsSource? {
        if let kept = kept[ObjectIdentifier(model)], kept.model === model { return kept.source }
        let owner = NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === model }
        guard let owner, let work = owner.work, let chat = owner.chat else { return nil }
        let source: DashboardToolsSource
        if let app = SettingsWindowController.app, app.work === work {
            source = .app(app)
        } else {
            source = .sample(work: work, chat: chat)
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
    let state: PWMcpServerState?
    /// The host's fixed words of its state (CONTRACTS-4.md 18), when it failed or needs a login.
    let error: String
    /// The tools of its last list; nil: not known.
    let tools: Int?

    /// Where a server runs, origin only: an address's host (no path, no query: a key may hide there), a command's
    /// program and its package (never a path).
    static func origin(_ server: PWMcpServer) -> String? {
        switch server.transport {
        case .http:
            guard let host = URL(string: server.url)?.host, !host.isEmpty else { return nil }
            return "Remote address, \(PairSheetModel.shown(host))"
        case .stdio:
            guard let program = server.command.first.map({ ($0 as NSString).lastPathComponent }), !program.isEmpty else { return nil }
            let package = server.command.dropFirst().first { argument in
                !argument.hasPrefix("-") && !argument.hasPrefix("/") && !argument.hasPrefix("~") && !argument.hasPrefix(".") && !argument.contains(":")
                    && !argument.contains("=")
            }
            return "Local command, " + [program, package].compactMap { $0 }.map(PairSheetModel.shown).joined(separator: " ")
        default:
            return nil
        }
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
    static func make(servers: [PWMcpServer]?, lists: [DashboardToolsList]) -> [DashboardToolsServer] {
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
