import AppKit
import Combine
import PitwallKit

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
    /// Pitwall"), which the page writes in amber.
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
    static let problems: Set<String> = ["not logged in", "not tested with Pitwall"]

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
        facts = Self.read(app)
        // After the app's other followers, as they chain theirs.
        let previous = app.onChange
        app.onChange = { [weak self] in
            previous?()
            self?.refresh()
        }
        let before = app.chat.part5.agentsPageChanged
        app.chat.part5.agentsPageChanged = { [weak self] in
            before?()
            self?.refresh()
        }
    }

    /// Reads the app again; the page draws again only when what it shows changed.
    func refresh() {
        guard let app else { return }
        let now = Self.read(app)
        if now != facts { facts = now }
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
        let work = app.work.hosts().first { $0.chip.id == hostID }?.work
        facts.organizations = (work?.organizations ?? []).map { AgentsPageFacts.Organization(id: $0.organizationID, name: $0.name) }
        facts.subAgents = app.subAgentsModel(onHost: hostID)
        facts.servers = app.serversModel(onHost: hostID)
        return facts
    }

    // What the page asks.

    /// The page shows the agents of another host: `check_agent` for each.
    func chooseHost(_ hostID: String) {
        app?.chat.showAgents(onHost: hostID)
    }

    /// The page comes on the screen: the agents of its host are checked, when no opener did it.
    func appeared() {
        guard let app, app.chat.part5.agentsHost == nil, let hostID = facts.hostID else { return }
        app.chat.showAgents(onHost: hostID)
    }

    func send(_ action: AgentsSheetAction) {
        guard let app, let hostID = facts.hostID else { return }
        if app.chat.part5.agentsHost != hostID { app.chat.showAgents(onHost: hostID) }
        app.chat.send(action)
    }

    func send(_ action: AgentEditAction) {
        app?.chat.send(action)
    }

    func send(_ action: McpServersAction) {
        guard let hostID = facts.hostID else { return }
        app?.serversAction(action, onHost: hostID)
    }

    func send(_ action: SubAgentsAction) {
        guard let hostID = facts.hostID else { return }
        app?.subAgentsPageAction(action, onHost: hostID)
    }

    func chooseOrganization(_ organizationID: String) {
        guard let hostID = facts.hostID else { return }
        app?.chooseSubAgentsOrganization(organizationID, onHost: hostID)
    }
}
