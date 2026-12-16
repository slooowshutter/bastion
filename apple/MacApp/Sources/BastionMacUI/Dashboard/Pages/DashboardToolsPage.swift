import AppKit
import BastionKit
import SwiftUI

// Card A955. The Dashboard's page "Tools" (pages/tools.tsx in the web).
// Card A967: built, from the app's real data only (`DashboardToolsData.swift`).
// For the Mac chosen at the right: its agents and the tools each may use (the
// built-in tools and its own MCP servers, as their chats' lists say), and its
// MCP servers (card A967b: every host's, as the Agents page lists them) with
// their origin and their state for each organization; beside them, what the
// tools were used for (the calls the app holds) and the commands always
// allowed for it on this Mac (card A967b: the Approvals page's list, read
// only). The web's "Command-line tools" (which program each Mac has) is not
// known to the app or its engine: left out, and named. Nothing here changes a
// tool: its links and buttons open the Settings pages that do, Agents (with
// its MCP servers) and Approvals.

extension DashboardPage {
    static let tools = DashboardPage(id: .tools, title: "Tools") { model in AnyView(DashboardToolsPage(model: model)) }
}

/// The ids and words that the tests and the eye check.
enum DashboardToolsWords {
    static let page = "dashboard.page.tools"
    static func settings(_ page: SettingsPageID) -> String { "dashboard.tools.settings.\(page.rawValue)" }
    static func servers(_ hostID: String) -> String { "dashboard.tools.servers.\(hostID)" }
    static let leftOut =
        "Which command-line programs each Mac has installed is not something Bastion knows, so they are not listed. The tools above come from the lists that the chats' agents report."
    static let noSecret = "Names and addresses only. Never a token, a header or the value of a variable."
    static let callsNote = "Only finished calls loaded for the chat in front on this Mac. Times come from that Mac’s clock."
    /// What the list is, for the Mac whose agents run its commands.
    static func allowedNote(_ name: String) -> String {
        "Agents on \(name) run these on this Mac without asking, since an \u{201C}Always\u{201D}. Remove one on the Approvals page."
    }
    static let allowedNotRead = "Agents on other Macs do not run commands on this one: the list of what they may always run is not read."
    static let allowedLocal = "The commands of this Mac's own engine are its own: none waits for an approval."

    /// The link to a host's MCP servers in Settings.
    static func serversLink(_ name: String) -> String { "MCP servers of \(name) in Settings…" }

    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? "\(one)s")" }

    /// The registry's name of an agent; its id when it has none.
    static func agentName(_ agent: BNAgent) -> String {
        agent.name.isEmpty ? agent.agentID : PairSheetModel.shown(agent.name)
    }

    /// The words of an agent's last check: its version, or that it is not installed or not checked yet.
    static func status(_ status: BNAgentStatus?) -> (word: String, tone: DashboardToolsTone) {
        guard let status else { return ("Not checked yet", .quiet) }
        guard status.found else { return ("Not installed", .warn) }
        let version = DashboardAgentCheck.safeVersion(status.version).map { "Installed, \($0)" } ?? "Installed"
        switch status.login {
        case .loggedOut: return ("\(version), not logged in", .warn)
        default: return (version, .ok)
        }
    }

    /// A server's state, in the Tools drawer's words.
    static func state(_ state: BNMcpServerState?) -> (word: String, tone: DashboardToolsTone) {
        switch state {
        case .ready?: ("Connected", .ok)
        case .connecting?: ("Connecting…", .busy)
        case .needsLogin?: ("Needs a login", .warn)
        case .failed?: ("Failed", .error)
        case .off?: ("Off", .quiet)
        default: ("Not known here", .quiet)
        }
    }
}

enum DashboardToolsTone {
    case ok, busy, warn, error, quiet

    func color(_ look: DashboardLook) -> Color {
        switch self {
        case .ok: look.green
        // The web's "Connecting": the words in ink, as a state that will change by itself.
        case .busy: look.soft
        case .warn: look.amber
        case .error: look.red
        case .quiet: look.soft
        }
    }
}

/// The two parts, as the web's segmented control.
enum DashboardToolsPart: String, CaseIterable {
    case agents, servers
}

/// One agent of a host as its card shows it.
struct DashboardToolsAgent: Equatable, Identifiable {
    var id: String { agentID }
    let agentID: String
    let name: String
    let status: BNAgentStatus?
    /// Its built-in tools as its chats' lists say, each with its state there; nil: no list of its chats was read.
    let builtins: [BNToolEntry]?
    /// The MCP servers of its own config (Claude Code), by name.
    let ownServers: [String]
    /// The calls the app holds of its chats.
    let calls: Int

    /// The agents of `host`, in the registry's order, each with what its chats' lists and calls say.
    static func make(_ host: WorkHost, statuses: [String: BNAgentStatus], lists: [DashboardToolsList], calls: [DashboardToolsCall]) -> [DashboardToolsAgent] {
        let local = calls.filter { $0.belongs(to: host) }
        return host.work.agents.map { agent in
            let mine = lists.filter { $0.agentID == agent.agentID }
            var seen = Set<String>()
            let builtins = mine.flatMap(\.tools.tools).filter { $0.origin == .builtIn && seen.insert($0.key).inserted }
            var servers = Set<String>()
            let own = mine.flatMap(\.tools.tools).filter { $0.origin == .agentMcp && !$0.server.isEmpty }.map(\.server).filter { servers.insert($0).inserted }
            return DashboardToolsAgent(
                agentID: agent.agentID, name: DashboardToolsWords.agentName(agent), status: statuses[agent.agentID],
                builtins: mine.contains { $0.tools.builtinKnown } ? builtins : nil, ownServers: own.map(PairSheetModel.shown),
                calls: local.count { $0.agentID == agent.agentID })
        }
    }
}

/// What the tools were used for: each tool of the calls the app holds, with how often and the last call's title.
struct DashboardToolsUse: Equatable, Identifiable {
    var id: String { name }
    let name: String
    let calls: Int
    let last: String
    let lastMs: UInt64
    var workspace: String?

    func detail(zone: TimeZone, locale: Locale) -> String {
        var parts: [String] = []
        if !last.isEmpty, last != name { parts.append(last) }
        if let workspace { parts.append("In \(workspace)") }
        if lastMs > 0 {
            let date = Date(timeIntervalSince1970: Double(lastMs) / 1_000)
            let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: zone)
            parts.append("Last recorded \(date.formatted(format))")
        }
        return parts.joined(separator: " · ")
    }

    static func make(_ calls: [DashboardToolsCall]) -> [DashboardToolsUse] {
        let byName = Dictionary(grouping: calls) { PairSheetModel.shown($0.item.name.isEmpty ? "A tool" : $0.item.name) }
        return byName.map { name, calls in
            let last = calls.max { $0.atMs < $1.atMs }
            let title = last.map { $0.item.title.isEmpty ? $0.item.name : $0.item.title } ?? ""
            return DashboardToolsUse(name: name, calls: calls.count, last: PairSheetModel.shown(title),
                                     lastMs: last?.atMs ?? 0, workspace: last?.workspace)
        }
        .sorted { $0.calls != $1.calls ? $0.calls > $1.calls : $0.name < $1.name }
    }
}

struct DashboardToolsPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if let source = DashboardToolsSource.of(model) {
                DashboardToolsBody(model: model, source: source)
            } else {
                // Card A974: no app yet, and not the fixture: nothing made up.
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardToolsWords.page)
    }
}

/// The page's own lengths, the web's (tools.tsx, tools.css, the Clean blocks).
enum DashboardToolsMetrics {
    static let sideFrom: CGFloat = 1040
    static let side: CGFloat = 380
    static let cardsTwoFrom: CGFloat = 560
    static let pad: CGFloat = 16
    static let gap: CGFloat = 12
    static let segmentHeight: CGFloat = 26
    static let chipHeight: CGFloat = 22
    static let rowHeight: CGFloat = 52
    static let stateColumn: CGFloat = 176
    static let serverColumn: CGFloat = 440
    static let toolsColumn: CGFloat = 52
    static let organizationColumn: CGFloat = 96
    static let actionColumn: CGFloat = 112
    static let mark: CGFloat = 24
}

private struct DashboardToolsBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var source: DashboardToolsSource

    var body: some View {
        let look = model.look
        let hosts = source.hosts()
        let host = hosts.first { $0.chip.id == source.chosenHost } ?? hosts.first
        let lists = host.map { source.lists[$0.chip.id] ?? [] } ?? []
        let calls = source.currentApp(model) ? source.calls() : []
        let agents = host.map { DashboardToolsAgent.make($0, statuses: source.statuses($0.chip.id), lists: lists, calls: calls) } ?? []
        let servers = host.map { DashboardToolsServer.make(servers: source.servers($0.chip.id), lists: lists) } ?? []
        GeometryReader { proxy in
            let inner = min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset
            let wide = inner >= DashboardToolsMetrics.sideFrom
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                    DashboardToolsTop(
                        part: $source.part, agents: agents.count, servers: servers.count, hosts: hosts, host: host?.chip.id,
                        look: look, stacked: inner < DashboardToolsMetrics.cardsTwoFrom
                    ) { chosen in
                        source.chosenHost = chosen
                        source.read(host: chosen)
                    }
                    if let host {
                        if source.part == .agents, source.currentApp(model) {
                            DashboardToolsComparison(source: source, look: look, width: inner)
                        }
                        let main = Group {
                            switch source.part {
                            case .agents:
                                DashboardToolsAgents(agents: agents, host: host, width: wide ? inner - DashboardToolsMetrics.side - DashboardMetrics.gap : inner, look: look, source: source)
                            case .servers:
                                DashboardToolsServers(servers: servers, host: host, lists: lists, look: look, source: source, width: inner)
                                    .onAppear { source.hub?.show(host.chip.id) }
                                    .onChange(of: host.chip.id) { _, id in source.hub?.show(id) }
                                    .onChange(of: model.forward) { _, _ in source.hub?.refresh() }
                                    .onChange(of: model.appGeneration) { _, _ in source.hub?.refresh() }
                                    .onDisappear { source.hub?.show(nil) }
                            }
                        }
                        let used = DashboardToolsUsed(uses: DashboardToolsUse.make(calls.filter { $0.belongs(to: host) }),
                                                      look: look, zone: model.timeZone, locale: model.locale)
                        let allowed = DashboardToolsAllowed(host: host, look: look, source: source)
                        // The agents with what they did beside them; the servers' table on the whole column, as the
                        // web's MCP part.
                        if wide, source.part == .agents {
                            HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                                main.frame(maxWidth: .infinity, alignment: .topLeading)
                                VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                                    used.fixedSize(horizontal: false, vertical: true)
                                    allowed.fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(width: DashboardToolsMetrics.side)
                            }
                        } else {
                            main
                            if inner >= DashboardToolsMetrics.cardsTwoFrom {
                                // Card A967b: each card as high as what it holds; neither stretches empty to the other's height.
                                HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                                    used.frame(maxWidth: .infinity, alignment: .top)
                                    allowed.frame(maxWidth: .infinity, alignment: .top)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            } else {
                                used
                                allowed
                            }
                        }
                    } else {
                        Text("No Mac yet: the tools of a Mac show once Bastion knows one.")
                            .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft).padding(.vertical, 40).frame(maxWidth: .infinity)
                    }
                    Text(DashboardToolsWords.leftOut)
                        .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                }
                .frame(width: max(0, inner), alignment: .leading)
                .padding(.top, DashboardMetrics.pageTop + 4)
                .padding(.bottom, DashboardMetrics.pageBottom)
                .dashboardColumn()
            }
            .scrollIndicators(.automatic)
        }
        .onAppear {
            // A visit reads the chosen Mac's lists again.
            if let id = (source.hosts().first { $0.chip.id == source.chosenHost } ?? source.hosts().first)?.chip.id { source.read(host: id) }
        }
        // Card A967b: the page goes, its reads stop.
        .onDisappear { source.stopReading() }
    }
}

// MARK: - The top: the two parts, and the Mac

private struct DashboardToolsTop: View {
    @Binding var part: DashboardToolsPart
    let agents: Int
    let servers: Int
    let hosts: [WorkHost]
    let host: String?
    let look: DashboardLook
    let stacked: Bool
    let choose: (String) -> Void

    var body: some View {
        let controls = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        controls {
            segment(.agents, "Agents and their tools", agents)
            segment(.servers, "MCP servers", servers)
            if !stacked { Spacer(minLength: 12) }
            if hosts.count > 1 {
                Menu {
                    ForEach(hosts, id: \.chip.id) { item in
                        Button {
                            choose(item.chip.id)
                        } label: {
                            if item.chip.id == host { Label(item.chip.name, systemImage: "checkmark") } else { Text(item.chip.name) }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(hosts.first { $0.chip.id == host }?.chip.name ?? "").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.strong)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.card))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: !stacked, vertical: true)
                .accessibilityLabel("Mac")
            } else if let name = hosts.first?.chip.name {
                Text(name).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft)
            }
        }
    }

    private func segment(_ value: DashboardToolsPart, _ title: String, _ count: Int) -> some View {
        let on = part == value
        return Button {
            part = value
        } label: {
            HStack(spacing: 6) {
                Text(title).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(on ? look.strong : look.soft)
                Text("\(count)").font(look.ui(DashboardMetrics.pageCountFont)).monospacedDigit().foregroundStyle(look.muted)
                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
            }
            .padding(.horizontal, 8)
            .frame(height: DashboardToolsMetrics.segmentHeight)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? look.card : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The agents and their tools

private struct DashboardToolsAgents: View {
    let agents: [DashboardToolsAgent]
    let host: WorkHost
    let width: CGFloat
    let look: DashboardLook
    let source: DashboardToolsSource

    var body: some View {
        let columns = width >= DashboardToolsMetrics.cardsTwoFrom ? 2 : 1
        let rows = stride(from: 0, to: agents.count, by: columns).map { Array(agents[$0..<min($0 + columns, agents.count)]) }
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            if agents.isEmpty {
                DashboardToolsEmpty(
                    text: "\(host.chip.name) has sent no agent yet: its agents show once it connects.", link: "Agents settings…",
                    id: DashboardToolsWords.settings(.agents), look: look
                ) { source.openSettings(.agents) }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                    ForEach(row) { agent in
                        DashboardToolsAgentCard(agent: agent, look: look)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if !agents.isEmpty {
                HStack(spacing: 6) {
                    Text("Install an agent, log it in or check it again in").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
                    DashboardToolsLink(title: "Agents settings…", id: DashboardToolsWords.settings(.agents), look: look) { source.openSettings(.agents) }
                }
                .padding(.horizontal, 4)
            }
            DashboardToolsAccounts(accounts: DashboardGitAccounts(host.work), look: look)
        }
    }
}

/// One agent: its check, the built-in tools its chats' lists say, its own servers, its calls.
private struct DashboardToolsAgentCard: View {
    let agent: DashboardToolsAgent
    let look: DashboardLook

    var body: some View {
        let status = DashboardToolsWords.status(agent.status)
        VStack(alignment: .leading, spacing: DashboardToolsMetrics.gap) {
            HStack(alignment: .center, spacing: 10) {
                DashboardAgentMark(id: agent.agentID, look: look, size: DashboardToolsMetrics.mark)
                VStack(alignment: .leading, spacing: 0) {
                    Text(agent.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(status.tone.color(look)).frame(width: 6, height: 6)
                        Text(status.word).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(status.tone == .ok ? look.soft : status.tone.color(look)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Built-in tools").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                if let builtins = agent.builtins {
                    if builtins.isEmpty {
                        Text("Its chats' lists name none.").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.faint)
                    } else {
                        DashboardFlow(spacing: 6, lineSpacing: 6) {
                            ForEach(builtins, id: \.key) { tool in DashboardToolsChip(entry: tool, look: look) }
                        }
                    }
                } else {
                    Text("Not known yet: Bastion learns them from a chat of \(agent.name).").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !agent.ownServers.isEmpty {
                    Text("Its own MCP servers").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).padding(.top, 4)
                    DashboardFlow(spacing: 6, lineSpacing: 6) {
                        ForEach(agent.ownServers, id: \.self) { name in DashboardToolsChip(title: name, mono: false, off: false, look: look) }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            Text(agent.calls == 0 ? "No tool calls loaded" : "\(DashboardToolsWords.count(agent.calls, "tool call")) in the loaded chat")
                .font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.muted)
                .padding(.top, 2)
        }
        .padding(DashboardToolsMetrics.pad)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(agent.name)
    }
}

/// A tool as a chip: its name in the code face, struck through and faint when it is off.
private struct DashboardToolsChip: View {
    let title: String
    let mono: Bool
    let off: Bool
    let look: DashboardLook

    init(entry: BNToolEntry, look: DashboardLook) {
        title = PairSheetModel.shown(entry.name)
        mono = true
        off = entry.state == .off
        self.look = look
    }

    init(title: String, mono: Bool, off: Bool, look: DashboardLook) {
        self.title = title
        self.mono = mono
        self.off = off
        self.look = look
    }

    var body: some View {
        Text(title)
            .font(mono ? look.mono(DashboardMetrics.badgeFont) : look.ui(DashboardMetrics.badgeFont))
            .strikethrough(off, color: look.faint)
            .foregroundStyle(off ? look.faint : look.body)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: DashboardToolsMetrics.chipHeight)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
            .help(off ? "\(title): off" : title)
    }
}

// MARK: - The MCP servers

struct DashboardToolsServers: View {
    let servers: [DashboardToolsServer]
    let host: WorkHost
    let lists: [DashboardToolsList]
    let look: DashboardLook
    @ObservedObject var source: DashboardToolsSource

    let width: CGFloat

    static func fitsColumns(width: CGFloat, organizations: Int, acts: Bool) -> Bool {
        typealias M = DashboardToolsMetrics
        let serverAndStatus = M.serverColumn + M.stateColumn + M.toolsColumn + 2 * M.pad
        let access = CGFloat(organizations) * (M.organizationColumn + M.gap)
        let actions = acts ? M.actionColumn + M.gap : 0
        return width >= serverAndStatus + access + actions + 3 * M.gap
    }

    var body: some View {
        // The organizations whose lists were read: a column each, with the state of each server there.
        let organizations = host.work.organizations.filter { organization in lists.contains { $0.organizationID == organization.organizationID } }
        let compact = !Self.fitsColumns(width: width, organizations: organizations.count, acts: acts)
        VStack(alignment: .leading, spacing: 0) {
            if !compact {
                HStack(spacing: 12) {
                    header("Server").frame(maxWidth: DashboardToolsMetrics.serverColumn, alignment: .leading)
                    header("State").frame(width: DashboardToolsMetrics.stateColumn, alignment: .leading)
                    header("Tools").frame(width: DashboardToolsMetrics.toolsColumn, alignment: .trailing)
                    ForEach(organizations, id: \.organizationID) { organization in
                        header(PairSheetModel.shown(organization.name)).lineLimit(1).frame(width: DashboardToolsMetrics.organizationColumn)
                    }
                    Spacer(minLength: 0)
                    if acts { Color.clear.frame(width: DashboardToolsMetrics.actionColumn, height: 1) }
                }
                .padding(.horizontal, DashboardToolsMetrics.pad)
                .frame(height: 44)
            }
            if servers.isEmpty {
                Text("No MCP server on \(host.chip.name) yet. Add one in Settings, on the Agents page.")
                    .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(DashboardToolsMetrics.pad)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            }
            let hostID = host.chip.id
            let highlighted = source.hub?.highlighted(on: hostID)
            let ordered = servers.filter { $0.name == highlighted } + servers.filter { $0.name != highlighted }
            ForEach(ordered) { server in
                DashboardToolsServerRow(
                    server: server, organizations: organizations, lists: lists, acts: acts, compact: compact, look: look,
                    recovery: source.hub?.row(server, on: hostID)
                ) {
                    source.openServers(hostID)
                }
                .background(server.name == highlighted ? look.accentWash : Color.clear)
                .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    legends
                    Spacer(minLength: 12)
                    note
                }
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 8) { legends }
                    note
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DashboardToolsMetrics.pad)
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            let footer = compact
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 5))
            footer {
                Text("Manage servers in Settings").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
                DashboardToolsLink(title: DashboardToolsWords.serversLink(host.chip.name), id: DashboardToolsWords.servers(hostID), look: look) {
                    source.openServers(hostID)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DashboardToolsMetrics.pad)
            .padding(.bottom, 14)
        }
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MCP servers of \(host.chip.name)")
    }

    /// A row has a button when its server waits for a login or failed: the Agents page's servers have its "Log in" and
    /// its "Reconnect".
    private var acts: Bool { servers.contains { $0.state == .needsLogin || $0.state == .failed } }

    @ViewBuilder private var legends: some View {
        legend("checkmark", "On")
        legend("bolt.fill", "Tools that run without asking")
        legend("circle", "Off")
        legend("minus", "Not in that organization's list")
    }

    private var note: some View {
        Text(DashboardToolsWords.noSecret).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func header(_ text: String) -> some View {
        Text(text).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft)
    }

    private func legend(_ symbol: String, _ word: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(look.soft)
            Text(word).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.soft).fixedSize()
        }
    }
}

extension DashboardToolsServer {
    /// An agent can list a name that this host has never reported as a hub server.
    var inHub: Bool { state != nil }
}

struct DashboardToolsServerRow: View {
    let server: DashboardToolsServer
    let organizations: [BNOrganization]
    let lists: [DashboardToolsList]
    let acts: Bool
    let compact: Bool
    let look: DashboardLook
    var recovery: DashboardHub.Row? = nil
    let openServers: () -> Void

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: DashboardToolsMetrics.gap) {
                    identity
                    status
                    if let tools = server.tools {
                        Text(DashboardToolsWords.count(tools, "tool"))
                            .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                    }
                    ForEach(organizations, id: \.organizationID) { organization in
                        HStack(spacing: DashboardToolsMetrics.gap) {
                            cell(organization)
                            Text(verbatim: PairSheetModel.shown(organization.name))
                                .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    action
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                columns
            }
        }
        .padding(.horizontal, DashboardToolsMetrics.pad)
        .padding(.vertical, 8)
        .frame(minHeight: DashboardToolsMetrics.rowHeight)
        .accessibilityElement(children: .contain)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(verbatim: server.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    .fixedSize(horizontal: false, vertical: true)
                if server.inHub {
                    Text("Hub").font(look.ui(DashboardMetrics.badgeFont, .medium)).foregroundStyle(look.soft)
                        .padding(.horizontal, 7).frame(height: DashboardToolsMetrics.chipHeight)
                        .background(look.wash, in: Capsule())
                        .fixedSize()
                }
            }
            Text(verbatim: server.origin ?? "Its origin is not known here")
                .font(server.origin == nil ? look.ui(DashboardMetrics.smallFont) : look.mono(DashboardMetrics.badgeFont))
                .foregroundStyle(server.origin == nil ? look.faint : look.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: some View {
        let state = DashboardToolsWords.state(server.state)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                if recovery?.progress != nil || server.state == .connecting {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Circle().fill(state.tone.color(look)).frame(width: 6, height: 6)
                }
                Text(recovery?.progress ?? state.word).font(look.ui(DashboardMetrics.bodyFont))
                    .foregroundStyle([.ok, .busy, .quiet].contains(state.tone) ? look.ink : state.tone.color(look))
            }
            let error = recovery?.problem ?? server.error
            if !error.isEmpty && recovery?.progress == nil {
                Text(verbatim: error).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var action: some View {
        if let recovery {
            if let title = recovery.title {
                let waiting = recovery.browserVisit != nil
                let action = waiting ? "cancel" : "recover"
                let label = waiting ? "Cancel login for \(server.name)" : "\(title) for \(server.name)"
                DashboardToolsLink(title: title, id: "dashboard.tools.\(action).\(server.name)", look: look,
                                   label: label, action: recovery.run)
                    .id(recovery.browserVisit)
                    .fixedSize()
            }
        } else {
            switch server.state {
            case .needsLogin?: DashboardSmallButton(title: "Log in…", look: look, action: openServers).fixedSize()
            case .failed?: DashboardSmallButton(title: "Reconnect…", look: look, action: openServers).fixedSize()
            default: EmptyView()
            }
        }
    }

    private var columns: some View {
        HStack(spacing: DashboardToolsMetrics.gap) {
            identity.frame(maxWidth: DashboardToolsMetrics.serverColumn, alignment: .leading)
            status.frame(width: DashboardToolsMetrics.stateColumn, alignment: .leading)
            Text(server.tools.map(String.init) ?? "").font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.ink)
                .frame(width: DashboardToolsMetrics.toolsColumn, alignment: .trailing)
            if organizations.count > 1,
                organizations.allSatisfy({ DashboardToolsServer.cell(server.name, organizationID: $0.organizationID, lists: lists) == .on(always: 0) })
            {
                Text("On in every organization").font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.soft)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                    .frame(width: CGFloat(organizations.count) * DashboardToolsMetrics.organizationColumn + CGFloat(organizations.count - 1) * 12)
            } else {
                ForEach(organizations, id: \.organizationID) { organization in
                    cell(organization).frame(width: DashboardToolsMetrics.organizationColumn)
                }
            }
            Spacer(minLength: 0)
            if acts {
                ZStack { action }
                    .frame(width: DashboardToolsMetrics.actionColumn, alignment: .trailing)
            }
        }
    }

    /// The server in an organization: on, off, or always for some of its tools, as that organization's list says.
    @ViewBuilder private func cell(_ organization: BNOrganization) -> some View {
        switch DashboardToolsServer.cell(server.name, organizationID: organization.organizationID, lists: lists) {
        case .notListed:
            Image(systemName: "minus").font(.system(size: 9, weight: .medium)).foregroundStyle(look.faint)
                .frame(width: 26, height: 24)
                .accessibilityLabel("Not in the list of \(organization.name)")
        case .off:
            Image(systemName: "circle").font(.system(size: 8, weight: .medium)).foregroundStyle(look.soft)
                .frame(width: 26, height: 24)
                .accessibilityLabel("Off in \(organization.name)")
        case .on(let always):
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.strong)
                if always > 0 {
                    Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(look.amber)
                    Text("\(always)").font(look.ui(DashboardMetrics.badgeFont)).monospacedDigit().foregroundStyle(look.amber)
                }
            }
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(always > 0 ? "On in \(organization.name), \(always) without asking" : "On in \(organization.name)")
        }
    }
}

// MARK: - Beside: what the tools were used for, and what is always allowed

private struct DashboardToolsUsed: View {
    let uses: [DashboardToolsUse]
    let look: DashboardLook
    let zone: TimeZone
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Tool calls in the loaded chat").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                Spacer(minLength: 8)
                Text(uses.isEmpty ? "" : DashboardToolsWords.count(uses.reduce(0) { $0 + $1.calls }, "call")).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
            }
            if uses.isEmpty {
                Text("No finished calls loaded. Open a chat on this Mac to see its calls.").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft)
            } else {
                VStack(spacing: 0) {
                    ForEach(uses.prefix(8)) { use in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(use.name).font(look.mono(DashboardMetrics.smallFont)).foregroundStyle(look.ink).lineLimit(1)
                                let detail = use.detail(zone: zone, locale: locale)
                                if !detail.isEmpty {
                                    Text(verbatim: detail).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(use.calls)×").font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().foregroundStyle(look.ink)
                        }
                        .accessibilityElement(children: .combine)
                        .padding(.vertical, 6)
                    }
                }
            }
            Text(DashboardToolsWords.callsNote).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(DashboardToolsMetrics.pad)
        .dashboardCard(look)
    }
}

/// Card A967b. The commands that "Always" allowed on this Mac for the chosen Mac's agents, read only (the Approvals
/// page's list); the link opens that page, where one is removed.
private struct DashboardToolsAllowed: View {
    let host: WorkHost
    let look: DashboardLook
    let source: DashboardToolsSource

    /// The most the card lists; the Approvals page has the rest.
    static let most = 6

    var body: some View {
        let list = source.allowed(host.chip.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Always allowed on \(host.chip.name)").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                Spacer(minLength: 8)
                if case .entries(let entries) = list, !entries.isEmpty {
                    Text(DashboardToolsWords.count(entries.count, "command")).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                }
            }
            switch list {
            case .notRead:
                words(DashboardToolsWords.allowedNotRead)
            case .local:
                words(DashboardToolsWords.allowedLocal)
            case .entries(let entries) where entries.isEmpty:
                words("No command is always allowed: every command of \(host.chip.name)'s agents asks first.")
            case .entries(let entries):
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.prefix(Self.most).enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(DeviceRequests.escaped(entry.command))
                                .font(look.mono(DashboardMetrics.smallFont)).foregroundStyle(look.ink).lineLimit(2).truncationMode(.tail)
                            Text("In \(ApprovalsPageRows.folder(entry.cwd)), since \(Self.since(entry.addedMs))")
                                .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                }
                if entries.count > Self.most {
                    words("And \(entries.count - Self.most) more on the Approvals page.")
                }
                Text(DashboardToolsWords.allowedNote(host.chip.name)).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                DashboardToolsLink(title: "Approvals settings…", id: DashboardToolsWords.settings(.approvals), look: look) { source.openSettings(.approvals) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(DashboardToolsMetrics.pad)
        .dashboardCard(look)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
    }

    /// "3 Nov", or "3 Nov 2025" in another year: the Approvals page's words.
    static func since(_ addedMs: UInt64) -> String {
        let added = Date(timeIntervalSince1970: TimeInterval(addedMs) / 1000)
        let sameYear = Calendar.current.isDate(added, equalTo: Date(), toGranularity: .year)
        return sameYear ? added.formatted(.dateTime.day().month(.abbreviated)) : added.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// An empty part: what it would show and where that comes from.
private struct DashboardToolsEmpty: View {
    let text: String
    let link: String
    let id: String
    let look: DashboardLook
    let action: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            DashboardToolsLink(title: link, id: id, look: look, action: action)
        }
        .padding(DashboardToolsMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
    }
}

/// A Settings link or an action on a specific server.
private struct DashboardToolsLink: NSViewRepresentable {
    let title: String
    let id: String
    let look: DashboardLook
    var label: String? = nil
    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> DashboardToolsLinkButton { DashboardToolsLinkButton() }

    func updateNSView(_ button: DashboardToolsLinkButton, context: Context) {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.run = action
        button.attributedTitle = NSAttributedString(
            string: title, attributes: [.font: look.tokens.font(DashboardMetrics.smallFont), .foregroundColor: look.tokens.accent.color()])
        button.setAccessibilityLabel(label ?? title)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DashboardToolsLinkButton, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

/// The link's button: its words alone, with no inset, so that they sit on the line of the words beside them; underlined
/// under the pointer.
final class DashboardToolsLinkButton: NSButton {
    var run: @MainActor () -> Void = {}
    private var hovering = false {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @objc private func fire() { run() }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHiddenOrHasHiddenAncestor else { return false }
        fire()
        return true
    }

    override var attributedTitle: NSAttributedString {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        let size = attributedTitle.size()
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        let title = NSMutableAttributedString(attributedString: attributedTitle)
        if hovering {
            title.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: title.length))
        }
        title.draw(at: .zero)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }

    override func mouseExited(with event: NSEvent) { hovering = false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
