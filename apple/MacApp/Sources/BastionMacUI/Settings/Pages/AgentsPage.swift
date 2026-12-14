import AppKit
import Combine
import BastionKit
import SwiftUI

// Card A931. The Agents page, the web's `AgentsSection` (v11-palette.tsx).
// Card A948: built, from the Mac's agents sheet, its sub-agents and its MCP
// servers sheet, which are gone. For the host chosen (a picker at the top
// when the app knows more than one): "Installed", each agent of its
// registry with its version or "Not installed", what its status says, its
// command in a mono field where it may change, and the sheet's actions;
// "Sub-agents" of one of its organizations, the web's list with the
// editor's actions; "MCP servers", the sheet's list and actions. The web's
// "Stop an idle agent after" is left out: the engine stops an idle agent
// after a fixed time (`AGENT_IDLE_STOP`), which no setting changes.
// Card A1202: "MCP servers" became "What each agent loads" (CONTRACTS-12.md
// 9.7, `AgentLoadsPage.swift`), with Bastion's list as its first group.

extension SettingsPage {
    static let agents = SettingsPage(
        id: .agents, label: "Agents", glyph: .bot, category: "Agents",
        rows: { model in AgentsPageRows.rows(model.app.map { AgentsFeed.of($0).facts }) },
        view: { model in AnyView(AgentsPageView(model: model, feed: model.app.map(AgentsFeed.of))) },
        results: { model, found in
            AnyView(AgentsContent(tokens: model.tokens, feed: model.app.map(AgentsFeed.of), found: Set(found.map(\.id))))
        })
}

/// The rows of the page for the window's search and the command bar ("Agents: Claude Code program").
enum AgentsPageRows {
    static let addAgent = "agents.addAgent"
    static let addSubAgent = "agents.addSubAgent"
    static let addServer = "agents.addServer"
    /// Card A1202: the section "What each agent loads".
    static let loads = "agents.loads"

    static func agent(_ id: String) -> String { "agents.agent.\(id)" }
    static func subAgent(_ id: String) -> String { "agents.subagent.\(id)" }
    static func server(_ id: String) -> String { "agents.server.\(id)" }

    /// Each agent by its program, each sub-agent and server by its name, and the three buttons.
    @MainActor
    static func rows(_ facts: AgentsPageFacts?) -> [SettingsPage.Row] {
        guard let facts else { return [] }
        let agents = AgentEntryShown.entries(facts.installed).map { entry in
            SettingsPage.Row(
                id: agent(entry.id), label: "\(entry.name) program", description: entry.note,
                keywords: "agent installed command path version \(entry.version) \(entry.command)")
        }
        let subagents = (facts.subAgents.map { SubAgentsState.entries(of: $0) } ?? []).map { entry in
            SettingsPage.Row(id: subAgent(entry.id), label: entry.name, description: entry.description, keywords: "sub-agent subagent \(entry.aside)")
        }
        let servers = facts.servers.rows.map { row in
            SettingsPage.Row(id: server(row.serverID), label: row.name, description: row.stateText, keywords: "mcp server tools \(row.detail)")
        }
        return agents + [SettingsPage.Row(id: addAgent, label: "Add an agent", keywords: "new agent acp codex opencode registry")]
            + subagents + [SettingsPage.Row(id: addSubAgent, label: "Add a sub-agent", keywords: "new sub-agent subagent prompt")]
            + [
                SettingsPage.Row(
                    id: loads, label: "What each agent loads", description: AgentsPageRows.loadsNote,
                    keywords: "mcp servers plugins skills hooks claude.ai connectors synced sign in turn off give to every agent")
            ]
            + servers + [SettingsPage.Row(id: addServer, label: "Add an MCP server", keywords: "new mcp server tools stdio http")]
    }

    static let loadsNote = "The MCP servers, plugins, skills and hooks of each agent, for each account and project."
}

/// The page: the host picker, then the three sections.
private struct AgentsPageView: View {
    @ObservedObject var model: SettingsModel
    let feed: AgentsFeed?

    var body: some View {
        SettingsPane(model: model, title: "Agents") {
            AgentsContent(tokens: model.tokens, feed: feed, found: nil)
        }
        .onAppear {
            feed?.appeared()
            scroll()
        }
        // "MCP servers…" of a host's menu scrolls to the servers (card A948b), also on a page already open: the
        // value sent, since the publisher sends it before the feed stores it (card A948c).
        .onReceive(feed?.$serversFocus.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { scroll($0) }
        // Card A948b: the window's close closes the page's forms and drops every typed secret. Card A948c: the feed
        // watches the window, also once the owner has left the page.
        .background(AgentsWindowWatcher { [weak feed] in feed?.watch($0) })
    }
}

extension AgentsPageView {
    /// To the servers, once for each "MCP servers…", after the page took its place.
    private func scroll(_ focus: Int? = nil) {
        guard let feed, feed.takeServersFocus(focus) else { return }
        feed.scrollToServersWhenReady()
    }
}

/// The view at the top of the servers' section, which the page scrolls to; it says when it is laid out in its window.
@MainActor
final class AgentsAnchor {
    weak var view: NSView?
    var ready: (@MainActor () -> Void)?
}

private struct AgentsAnchorView: NSViewRepresentable {
    let anchor: AgentsAnchor

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.anchor = anchor
        anchor.view = view
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.anchor = anchor
        anchor.view = view
    }

    final class AnchorView: NSView {
        weak var anchor: AgentsAnchor?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            anchor?.ready?()
        }

        override func layout() {
            super.layout()
            anchor?.ready?()
        }
    }
}

/// Tells `shown` each window that the page shows in (card A948c: the feed watches it until it closes).
private struct AgentsWindowWatcher: NSViewRepresentable {
    let shown: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.shown = shown
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.shown = shown
    }

    final class WatcherView: NSView {
        var shown: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { shown?(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The sections; with `found`, only the rows of those ids, as the results of a search show them.
struct AgentsContent: View {
    let tokens: StyleTokens
    let feed: AgentsFeed?
    let found: Set<String>?

    var body: some View {
        if let feed {
            AgentsSections(tokens: tokens, feed: feed, found: found)
        } else if found == nil {
            // A picture of the window, with no app.
            Text("No machine yet.").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                .padding(.vertical, SettingsMetrics.rowPadding)
        }
    }
}

private struct AgentsSections: View {
    let tokens: StyleTokens
    @ObservedObject var feed: AgentsFeed
    let found: Set<String>?

    var body: some View {
        let facts = feed.facts
        VStack(alignment: .leading, spacing: 0) {
            if found == nil, facts.hosts.count > 1, let hostID = facts.hostID {
                AgentsFormRow(label: "Machine", note: "Its agents, sub-agents and MCP servers.", tokens: tokens) {
                    MenuField(choices: facts.hosts.map { ThemeChoice(value: $0.id, label: $0.name) }, value: hostID, label: "Machine", tokens: tokens) {
                        feed.chooseHost($0)
                    }
                }
            }
            // One identity for each machine: a row's field and what was typed in it never pass to another (A948b). Card
            // A948c: the section and its rows hold the machine they were drawn for, never the page's of now.
            InstalledSection(tokens: tokens, feed: feed, hostID: facts.hostID ?? "", found: found, first: found != nil || facts.hosts.count <= 1)
                .id(facts.hostID ?? "")
            if facts.subAgents != nil {
                SubAgentsSection(tokens: tokens, feed: feed, state: feed.subAgents, found: found)
            }
            if found == nil {
                // Card A1202: Bastion's servers are the first group of what each agent loads.
                AgentLoadsSection(tokens: tokens, loads: feed.loads, bastionCount: feed.servers.rows.count) {
                    ServersSection(tokens: tokens, facts: facts, feed: feed, state: feed.servers, found: nil)
                }
                .background(alignment: .top) { AgentsAnchorView(anchor: feed.serversAnchor).frame(height: 1) }
                .onAppear { feed.loads.appeared() }
                .onDisappear { feed.loads.disappeared() }
            } else {
                if found?.contains(AgentsPageRows.loads) == true {
                    AgentsFormRow(label: "What each agent loads", note: AgentsPageRows.loadsNote, tokens: tokens) { EmptyView() }
                }
                ServersSection(tokens: tokens, facts: facts, feed: feed, state: feed.servers, found: found)
            }
        }
        .sheet(item: Binding(get: { feed.headerSession }, set: { if $0 == nil { feed.closeHeaderKeys() } })) { session in
            McpHeaderKeySheet(session: session) {
                if feed.headerSession === session { feed.closeHeaderKeys() }
            }
        }
        .onDisappear { feed.closeHeaderKeys() }
    }
}

/// A section's heading with its quiet aside, as the web's `Heading`.
struct AgentsHeading: View {
    let title: String
    let aside: String
    let tokens: StyleTokens
    var first = false

    var body: some View {
        SettingsHeading(title: title, tokens: tokens, first: first) {
            Text(aside).foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.noteFont)
        }
    }
}

// MARK: - Installed

private struct InstalledSection: View {
    let tokens: StyleTokens
    @ObservedObject var feed: AgentsFeed
    /// The machine that the section was drawn for.
    let hostID: String
    let found: Set<String>?
    let first: Bool

    var body: some View {
        let installed = feed.facts.installed
        let entries = AgentEntryShown.entries(installed).filter { found?.contains(AgentsPageRows.agent($0.id)) ?? true }
        let form = installed.form
        let addShown = found?.contains(AgentsPageRows.addAgent) ?? true
        if !entries.isEmpty || addShown || form != nil {
            VStack(alignment: .leading, spacing: 0) {
                if found == nil {
                    AgentsHeading(title: "Installed", aside: "\(entries.count) on \(feed.facts.hostName)", tokens: tokens, first: first)
                }
                ForEach(entries) { entry in
                    if let form, !form.isNew, form.draft.agentID == entry.id {
                        AgentFormHolder(model: form, feed: feed, tokens: tokens).id("edit-\(entry.id)")
                    } else {
                        AgentRowView(entry: entry, hostID: hostID, formIsOpen: form != nil, feed: feed, tokens: tokens)
                    }
                }
                if let form, form.isNew {
                    AgentFormHolder(model: form, feed: feed, tokens: tokens).id("new")
                }
                // While a form is open, no click can replace it (card A948b).
                if addShown, form == nil {
                    AgentsButton(title: "Add an agent", tokens: tokens) { feed.send(AgentsSheetAction.add) }
                        .padding(.top, AgentsMetrics.listButtonsTop)
                }
            }
        }
    }
}

/// The form of an entry, alive while its form is open.
private struct AgentFormHolder: View {
    let model: AgentEditModel
    let tokens: StyleTokens
    @StateObject private var state: AgentFormState

    init(model: AgentEditModel, feed: AgentsFeed, tokens: StyleTokens) {
        self.model = model
        self.tokens = tokens
        _state = StateObject(wrappedValue: AgentFormState(model: model) { [weak feed] in feed?.send($0) })
    }

    var body: some View {
        AgentFormView(state: state, tokens: tokens)
            .onChange(of: model) { _, now in state.take(now) }
    }
}

/// One agent: its name and version, what its status says, its command, and its actions.
private struct AgentRowView: View {
    let entry: AgentEntryShown
    /// The machine of the row: what is typed in its command is for it only.
    let hostID: String
    /// Card A948c. A form is open on the machine: "Edit…" waits, so that it never replaces that form.
    let formIsOpen: Bool
    let feed: AgentsFeed
    let tokens: StyleTokens

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: AgentsMetrics.nameSpacing) {
                    Text(entry.name)
                        .foregroundStyle(entry.isMissing ? mute : Color(tokens.text))
                        .lineLimit(1)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    Text(entry.version).foregroundStyle(mute).monospacedDigit().lineLimit(1).fixedSize().text(tokens, AgentsMetrics.asideFont)
                }
                AgentNote(parts: entry.noteParts, tokens: tokens)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, SettingsMetrics.descriptionGap)
                if let error = entry.error {
                    AgentsErrorLine(text: error, tokens: tokens)
                }
                if !entry.buttons.isEmpty {
                    HStack(spacing: AgentsMetrics.buttonSpacing) {
                        ForEach(Array(entry.buttons.enumerated()), id: \.offset) { _, button in
                            AgentsButton(title: button.title, small: true, tokens: tokens) {
                                feed.send(AgentsSheetAction.line(agentID: entry.id, button.action))
                            }
                        }
                    }
                    .padding(.top, AgentsMetrics.rowButtonsTop)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if entry.commandIsEditable {
                    AgentCommandField(entry: entry, hostID: hostID, feed: feed, tokens: tokens)
                } else {
                    Text(entry.command)
                        .font(tokens.mono(AgentsMetrics.monoFont))
                        .foregroundStyle(Color(tokens.soft))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, AgentsMetrics.fieldPadding)
                        .frame(width: AgentsMetrics.fieldWidth, height: AgentsMetrics.fieldHeight, alignment: .leading)
                        .help("A built-in agent keeps its command")
                }
            }
            .padding(.top, AgentsMetrics.centered(AgentsMetrics.fieldHeight))
            Group {
                if entry.canEdit {
                    AgentsMoreMenu(label: "Actions for \(entry.name)", tokens: tokens) {
                        Button("Edit…") { feed.send(AgentsSheetAction.edit(agentID: entry.id)) }.disabled(formIsOpen)
                        Button(entry.removeTitle) { feed.send(AgentsSheetAction.remove(agentID: entry.id)) }.disabled(!entry.canRemove)
                    }
                } else {
                    Color.clear.frame(width: AgentsMetrics.more, height: AgentsMetrics.more)
                }
            }
            .padding(.top, AgentsMetrics.centered(AgentsMetrics.more))
            .padding(.leading, AgentsMetrics.buttonSpacing - SettingsMetrics.rowSpacing)
            .padding(.trailing, -AgentsMetrics.moreTuck)
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// The note of an agent: its parts in `mute`, the problem of its status in amber.
private struct AgentNote: View {
    let parts: [AgentEntryShown.NotePart]
    let tokens: StyleTokens

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        parts.enumerated().reduce(Text("")) { text, item in
            let part = Text(item.element.text).foregroundStyle(item.element.isProblem ? Color(AgentsMetrics.amber) : mute)
            return item.offset == 0 ? part : text + Text(" · ").foregroundStyle(mute) + part
        }
        .text(tokens, SettingsMetrics.descriptionFont)
    }
}

/// The command of an entry that is not built in: saved on its own machine when editing ends.
private struct AgentCommandField: View {
    let entry: AgentEntryShown
    let hostID: String
    let feed: AgentsFeed
    let tokens: StyleTokens
    @State private var draft: String

    init(entry: AgentEntryShown, hostID: String, feed: AgentsFeed, tokens: StyleTokens) {
        self.entry = entry
        self.hostID = hostID
        self.feed = feed
        self.tokens = tokens
        _draft = State(initialValue: entry.command)
    }

    var body: some View {
        AgentsTextField(text: $draft, label: "\(entry.name) program", mono: true, tokens: tokens) { text in
            feed.commitCommand(text, original: entry.command, agentID: entry.id, hostID: hostID)
        }
        .onChange(of: draft) { _, now in feed.typeCommand(now, original: entry.command, agentID: entry.id, hostID: hostID) }
        .onChange(of: entry.command) { _, now in draft = now }
        // Card A948c: a field that leaves the page saves what it held then, never later.
        .onDisappear { feed.leaveCommand(agentID: entry.id, hostID: hostID) }
    }
}

// MARK: - Sub-agents

private struct SubAgentsSection: View {
    let tokens: StyleTokens
    @ObservedObject var feed: AgentsFeed
    @ObservedObject var state: SubAgentsState
    let found: Set<String>?

    var body: some View {
        let facts = feed.facts
        let entries = state.entries.filter { found?.contains(AgentsPageRows.subAgent($0.id)) ?? true }
        let addShown = found?.contains(AgentsPageRows.addSubAgent) ?? true
        let organization = facts.organizations.first { $0.id == state.model.organizationID }?.name ?? ""
        if !entries.isEmpty || addShown {
            VStack(alignment: .leading, spacing: 0) {
                if found == nil {
                    AgentsHeading(title: "Sub-agents", aside: "\(state.entries.count) in \(organization)", tokens: tokens)
                    if facts.organizations.count > 1 {
                        AgentsFormRow(label: "Organization", note: "Each organization has its own.", tokens: tokens) {
                            MenuField(
                                choices: facts.organizations.map { ThemeChoice(value: $0.id, label: $0.name) }, value: state.model.organizationID,
                                label: "Organization", tokens: tokens
                            ) { feed.chooseOrganization($0) }
                        }
                    }
                    if entries.isEmpty, state.form == nil {
                        Text("No sub-agent in \(organization) yet.").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.vertical, AgentsMetrics.formRowPadding)
                    }
                }
                ForEach(entries) { entry in
                    if let form = state.form, !form.isNew, form.subagentID == entry.id {
                        SubAgentFormView(state: state, tokens: tokens)
                    } else {
                        SubAgentRow(entry: entry, tokens: tokens) { state.open(entry.id) }
                            // Card A948c: while a form is open, a click on another sub-agent never replaces it.
                            .disabled(state.form != nil)
                    }
                }
                if let form = state.form, form.isNew {
                    SubAgentFormView(state: state, tokens: tokens)
                }
                if state.form == nil, !state.model.error.isEmpty {
                    AgentsErrorLine(text: state.model.error, tokens: tokens)
                }
                if addShown, state.form == nil {
                    AgentsButton(title: "Add a sub-agent", tokens: tokens) { state.add() }
                        .padding(.top, AgentsMetrics.listButtonsTop)
                }
            }
        }
    }
}

/// One sub-agent, as the web's row: its name in mono, what it is for, its family and model at the right. A click
/// opens its form, with its prompt read from the host.
private struct SubAgentRow: View {
    let entry: SubAgentsState.Entry
    let tokens: StyleTokens
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.name)
                        .font(tokens.mono(AgentsMetrics.monoFont))
                        .foregroundStyle(Color(tokens.text))
                        .frame(height: SettingsMetrics.labelLeading)
                    Text(entry.description)
                        .foregroundStyle(AgentsMetrics.mute(tokens))
                        .lineLimit(2)
                        .text(tokens, SettingsMetrics.descriptionFont, leading: 18)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.aside).foregroundStyle(Color(tokens.soft)).lineLimit(1).fixedSize().text(tokens, AgentsMetrics.asideFont)
            }
            .padding(.vertical, AgentsMetrics.formRowPadding)
            .padding(.horizontal, AgentsMetrics.formInset)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(hovered ? tokens.tintShade : .clear))
            .padding(.horizontal, -AgentsMetrics.formInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Edit \(entry.name)")
    }
}

// MARK: - MCP servers

/// Bastion's own servers. Card A1202: the first group of "What each agent loads" ("Bastion", given to every agent),
/// its list and actions unchanged.
private struct ServersSection: View {
    let tokens: StyleTokens
    let facts: AgentsPageFacts
    let feed: AgentsFeed
    @ObservedObject var state: McpServersState
    let found: Set<String>?

    var body: some View {
        let rows = state.rows.filter { found?.contains(AgentsPageRows.server($0.serverID)) ?? true }
        let addShown = found?.contains(AgentsPageRows.addServer) ?? true
        if !rows.isEmpty || addShown {
            VStack(alignment: .leading, spacing: 0) {
                if found == nil {
                    AgentLoadsGroupHeader(title: "Bastion", note: "Given to every agent", tokens: tokens) {
                        Text("\(state.rows.count) on \(facts.hostName)").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.noteFont)
                    }
                    if state.rows.isEmpty, state.form == nil {
                        Text("No MCP server on \(facts.hostName) yet.").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.vertical, AgentsMetrics.formRowPadding)
                    }
                }
                ForEach(rows, id: \.serverID) { row in
                    if let form = state.form, !form.isNew, form.serverID == row.serverID {
                        McpServerFormView(state: state, tokens: tokens)
                    } else {
                        let item = facts.servers.servers.first { $0.serverID == row.serverID && $0.auth == .header && $0.transport == .http }
                        ServerRow(row: row, state: state, tokens: tokens, feed: feed, hostID: facts.hostID, header: item)
                    }
                }
                if let form = state.form, form.isNew {
                    McpServerFormView(state: state, tokens: tokens)
                }
                if !state.model.error.isEmpty {
                    AgentsErrorLine(text: state.model.error, tokens: tokens)
                }
                if addShown, state.form == nil {
                    AgentsButton(title: "Add an MCP server", tokens: tokens) { state.add() }
                        .padding(.top, AgentsMetrics.listButtonsTop)
                }
            }
        }
    }
}

/// One server: its dot, name and origin (or program), its state and error, "Log in" for OAuth, and its menu.
/// "Remove…" asks first, in the row.
private struct ServerRow: View {
    let row: McpServerRow
    @ObservedObject var state: McpServersState
    let tokens: StyleTokens
    let feed: AgentsFeed
    let hostID: String?
    let header: BNMcpServer?

    private var dot: Color {
        switch row.dot {
        case .ok: Color(nsColor: StatusBarLook.toneColor(.ok))
        case .warn: Color(AgentsMetrics.amber)
        case .del: Color(AgentsMetrics.red)
        case .faint: Color(tokens.faint)
        }
    }

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: AgentsMetrics.dotSpacing) {
                        Circle().fill(dot).frame(width: AgentsMetrics.dot, height: AgentsMetrics.dot)
                        Text(row.name)
                            .foregroundStyle(Color(tokens.text))
                            .fixedSize()
                            .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                        Text(row.detail)
                            .font(tokens.mono(AgentsMetrics.asideFont - 0.5))
                            .foregroundStyle(mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: AgentsMetrics.nameSpacing) {
                        Text(row.stateText).foregroundStyle(Color(tokens.soft)).fixedSize().text(tokens, SettingsMetrics.descriptionFont)
                        // The text of a login state is its error too: one line is enough.
                        if !row.error.isEmpty, row.error != row.stateText {
                            Text(row.error).foregroundStyle(AgentsMetrics.red(tokens)).lineLimit(2).text(tokens, SettingsMetrics.descriptionFont)
                        }
                    }
                    .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                    .padding(.top, SettingsMetrics.descriptionGap)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // "Log in" shows on the row while the server asks for it; else it is in the menu.
                if row.canLogIn, row.dot == .warn, row.error == row.stateText {
                    AgentsButton(title: "Log in", small: true, tokens: tokens) { state.logIn(row.serverID) }
                        .padding(.top, AgentsMetrics.centered(AgentsMetrics.smallButtonHeight))
                }
                AgentsMoreMenu(label: "Actions for \(row.name)", tokens: tokens) {
                    Button("Edit…") { state.edit(row.serverID) }.disabled(state.form != nil)
                    if let header, let hostID {
                        if feed.app?.hosts[hostID]?.record.isLocal == true {
                            Button("Manage header keys…") { feed.openHeaderKeys(header, on: hostID) }
                                .disabled(state.form != nil)
                                .accessibilityIdentifier("mcp.keys.manage")
                        } else {
                            Text("Manage header keys on the host Mac")
                        }
                    }
                    Button("Reconnect") { state.reconnect(row.serverID) }
                    if row.canLogIn {
                        Button("Log in") { state.logIn(row.serverID) }
                    }
                    Divider()
                    Button("Remove…") { state.askRemove(row.serverID) }
                }
                .padding(.top, AgentsMetrics.centered(AgentsMetrics.more))
                .padding(.leading, AgentsMetrics.buttonSpacing - SettingsMetrics.rowSpacing)
                .padding(.trailing, -AgentsMetrics.moreTuck)
            }
            if state.confirming == row.serverID {
                HStack(spacing: AgentsMetrics.buttonSpacing) {
                    Text(McpServersState.confirmText(row.name)).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.descriptionFont)
                    Spacer(minLength: 0)
                    AgentsButton(title: "Keep", small: true, tokens: tokens) { state.keep() }
                    AgentsButton(title: "Remove", kind: .destructive, small: true, tokens: tokens) { state.confirmRemove(row.serverID) }
                }
                .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                .padding(.top, AgentsMetrics.rowButtonsTop)
            }
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}
