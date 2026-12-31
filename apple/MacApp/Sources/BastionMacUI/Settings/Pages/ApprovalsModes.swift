import AppKit
import Foundation
import BastionKit
import os

// Card A1203. What the section "Agents ask before they act" of the Approvals
// page reads and asks (CONTRACTS-12.md 9.6, 9.8): the approval mode of each
// agent entry of the host chosen, from `list_approval_modes`, changed with
// `set_approval_mode`. The modes are the host's (its engine keeps them), so
// the section reads them each time it shows, and again when the host chosen
// changes, when its connection comes back, and when its registry changes.
// The rules of the Agents page (A948b) hold: the rows are keyed by host and
// agent; a change is sent to the host of the row it began on, never to
// another; a reply that comes for another host than the one shown, or for an
// older showing of it, is dropped.

// Card A1206: the names of the commands in public; the host's words, its name and the agents' private.
private let approvalModesLogger = Logger(subsystem: "bastion", category: "settings.approvals")

/// What the section shows at one moment, for the host chosen.
struct ApprovalModesFacts: Equatable {
    struct Host: Equatable, Identifiable {
        let id: String
        let name: String
    }

    /// One agent entry of the host shown.
    struct Row: Equatable, Identifiable {
        let hostID: String
        let agentID: String
        /// As the Agents page names it.
        let name: String
        /// The mode shown: the one being sent, else the host's (`AUTO` when the host keeps no row for it).
        let mode: BNApprovalMode
        /// Its `set_approval_mode` waits for the host.
        let isSending: Bool
        /// Why the host refused the last change of the row.
        let error: String?
        /// A plain ACP agent (not OpenCode): the mode changes nothing for it (CONTRACTS-12.md 9.6), so the row shows
        /// no control.
        var ownSettings = false
        var supportsApproveAll = false

        var id: String { "\(hostID)/\(agentID)" }
    }

    /// What the section says in place of its rows.
    enum Status: Equatable {
        /// The rows, from the host's answer.
        case shown
        /// The app knows no host.
        case noMachine
        /// The host is not connected: nothing can be read or sent.
        case notConnected
        /// The first answer has not come yet.
        case reading
        /// The host refused to list the modes, in the page's words.
        case failed(String)
    }

    /// Every host the app knows, this Mac first, then the others in the host file's order.
    var hosts: [Host] = []
    /// The host the section shows. Nil: the app knows none.
    var hostID: String?
    var status = Status.noMachine
    /// The connection to the host is ready: a row can change.
    var isReady = false
    var rows: [Row] = []
    /// A read again failed while rows from an earlier answer show.
    var readError: String?

    var hostName: String { hosts.first { $0.id == hostID }?.name ?? "" }
}

/// The approval modes of one app's hosts, as the Approvals page shows and changes them.
@MainActor
final class ApprovalModesFeed: ObservableObject {
    @Published private(set) var facts = ApprovalModesFacts()
    private(set) weak var app: AppModel?

    /// The host the owner chose here, or the one the section first showed.
    private var chosen: String?
    /// Grows at each change of the host shown: a reply of an older showing is dropped.
    private var showing = 0
    /// The host's last answer, by agent, and the order of its entries. Nil: none came yet for this showing.
    private var modes: [String: BNApprovalMode]?
    private var answered: [String] = []
    private var supportsApproveAll: Set<String> = []
    private weak var listedConnection: Connection?
    private var listedGeneration: Int?
    var confirm: @MainActor (NSAlert) -> Bool = { $0.runModal() == .alertSecondButtonReturn }
    /// The mode each row sends now, and why the host refused a row's last change.
    private var sending: [String: BNApprovalMode] = [:]
    private var refusals: [String: String] = [:]
    private var readError: String?
    /// The number of the last command sent, of the last `list_approval_modes`, and of the answer the modes come
    /// from: an answer older than the one shown does not replace it.
    private var sent = 0
    private var lastRead = 0
    private var applied = 0
    /// The registry's entries when the modes were last read: a change reads them again.
    private var readFor: [BNAgent] = []
    private var wasReady = false
    /// The pages that show the section now (the page, the results of a search).
    private var pages = 0

    private static var feeds: [ObjectIdentifier: ApprovalModesFeed] = [:]

    /// The feed of `app`, made at the first ask.
    static func of(_ app: AppModel) -> ApprovalModesFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = ApprovalModesFeed(app: app)
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    private init(app: AppModel) {
        self.app = app
        app.followChanges { [weak self] in self?.refresh() }
    }

    // MARK: What the page asks

    /// A page that shows the section comes on the screen: the modes of its host are read again, since only the
    /// host keeps them.
    func appeared() {
        pages += 1
        guard let app else { return }
        if chosen.map({ id in !app.machineFacts.contains { $0.id == id } }) ?? true {
            // None yet, or the machine went while no page showed the section.
            chosen = Self.host(in: app)
            forgetShowing()
        }
        wasReady = isReady(chosen)
        read()
        publish()
    }

    func disappeared() {
        pages = max(0, pages - 1)
    }

    /// The picker: the section shows the agents of another machine, read from it now. What was sent to the one
    /// before is its own: its answer is dropped.
    func chooseHost(_ hostID: String) {
        guard hostID != facts.hostID, facts.hosts.contains(where: { $0.id == hostID }) else { return }
        chosen = hostID
        forgetShowing()
        wasReady = isReady(hostID)
        read()
        publish()
    }

    /// A row's control: `mode` for the agent `agentID` of the machine `hostID` that the row was drawn for. A row of
    /// a machine that the section no longer shows sends nothing; so does a row that waits for its answer.
    func setMode(_ mode: BNApprovalMode, agentID: String, hostID: String) {
        guard hostID == facts.hostID, sending[agentID] == nil,
            let row = facts.rows.first(where: { $0.agentID == agentID }), row.mode != mode,
            isReady(hostID), let connection = app?.work.connection(hostID),
            connection === listedConnection, let socket = listedGeneration
        else { return }
        if mode == .approveAll {
            let generation = showing
            let machine = facts.hostName
            guard row.supportsApproveAll, !row.ownSettings,
                let agent = readFor.first(where: { $0.agentID == agentID }),
                confirm(ApprovalModeChoice.warning(agent: row.name, host: machine)),
                showing == generation, hostID == facts.hostID, machine == facts.hostName, isReady(hostID),
                listedGeneration == socket, connection === listedConnection,
                registry(of: hostID).first(where: { $0.agentID == agentID }) == agent,
                facts.rows.first(where: { $0.agentID == agentID }) == row,
                app?.work.connection(hostID) === connection
            else { return }
        } else if mode != .auto && mode != .ask {
            return
        }
        refusals[agentID] = nil
        sending[agentID] = mode
        sent += 1
        let (number, showing, name) = (sent, showing, hostName(hostID))
        publish()
        var set = BNSetApprovalMode()
        set.agent = agentID
        set.mode = mode
        Task { @MainActor [weak self] in
            let answer = await Self.run(.setApprovalMode(set), on: connection, generation: socket)
            self?.took(answer, of: agentID, number: number, showing: showing, hostName: name)
        }
    }

    // MARK: The app changed

    /// Reads the app again while a page shows the section: the hosts, the connection, the registry.
    func refresh() {
        guard pages > 0, let app else { return }
        // Read once: the app changes often, and the page follows each change.
        var machines = app.machineFacts
        if chosen.map({ id in !machines.contains { $0.id == id } }) ?? true {
            // The machine went, or the first one came: the section shows another.
            let next = Self.host(in: app)
            if next != chosen {
                chosen = next
                forgetShowing()
                wasReady = false
            }
            machines = app.machineFacts
        }
        let ready = Self.ready(chosen, in: machines)
        if !ready {
            listedGeneration = nil
            supportsApproveAll = []
        }
        if ready, !wasReady {
            // Connected (again): the host is read now.
            read()
        } else if ready, modes != nil, lastRead == 0, registry(of: chosen) != readFor {
            // An entry came or went: the host lists them again.
            read()
        }
        wasReady = ready
        publish(machines)
    }

    // MARK: The search

    /// One row for each agent entry of the host that the section shows, for the window's search and the command bar
    /// ("Approvals: Auto or Ask for Codex").
    func searchRows() -> [SettingsPage.Row] {
        guard let app, let hostID = chosen ?? Self.host(in: app) else { return [] }
        let hostName = app.machineFacts.first { $0.id == hostID }?.name ?? ""
        return app.chat.agents(onHost: hostID).map { agent in
            let name = Self.name(of: agent)
            let mode = (modes?[agent.agentID]).map(ApprovalModeChoice.label) ?? ""
            let all = supportsApproveAll.contains(agent.agentID)
            return SettingsPage.Row(
                id: ApprovalsPageRows.mode(hostID, agent.agentID), label: all ? "Auto, Ask or Approve all for \(name)" : "Auto or Ask for \(name)",
                description: mode.isEmpty ? "On \(hostName)" : "\(mode) on \(hostName)",
                keywords: "agents ask before they act approval mode auto ask permission commands edits tools \(AgentRegistry.kindText(agent))"
                    + (all ? " approve all danger bypass Chief archive push merge" : ""))
        }
    }

    // MARK: Inside

    /// The host the section shows first: the one the Agents page shows, else the window's, else this Mac.
    private static func host(in app: AppModel) -> String? {
        let machines = app.machineFacts
        let known = Set(machines.map(\.id))
        let shown = [app.chat.part5.agentsHost, app.work.currentHostID].compactMap { $0 }.first { known.contains($0) }
        return shown ?? machines.first(where: \.isLocal)?.id ?? machines.first?.id
    }

    /// The name of an entry, as the Agents page writes it.
    private static func name(of agent: BNAgent) -> String { agent.name.isEmpty ? agent.agentID : agent.name }

    private func hostName(_ hostID: String) -> String {
        app?.machineFacts.first { $0.id == hostID }?.name ?? hostID
    }

    private func isReady(_ hostID: String?) -> Bool {
        Self.ready(hostID, in: app?.machineFacts ?? [])
    }

    private static func ready(_ hostID: String?, in machines: [AppModel.MachineFacts]) -> Bool {
        guard let hostID else { return false }
        return machines.first { $0.id == hostID }?.connection == .ready
    }

    private func registry(of hostID: String?) -> [BNAgent] {
        guard let app, let hostID else { return [] }
        return app.chat.agents(onHost: hostID)
    }

    /// Everything of the host shown before: a reply for it is dropped from now on.
    private func forgetShowing() {
        showing += 1
        modes = nil
        answered = []
        supportsApproveAll = []
        listedConnection = nil
        listedGeneration = nil
        sending = [:]
        refusals = [:]
        readError = nil
        readFor = []
        lastRead = 0
        applied = 0
    }

    /// Sends `list_approval_modes` to the host shown, once it is connected.
    private func read() {
        guard let hostID = chosen, isReady(hostID), let connection = app?.work.connection(hostID) else { return }
        sent += 1
        lastRead = sent
        let agents = registry(of: hostID)
        if agents != readFor || connection !== listedConnection {
            supportsApproveAll = []
        }
        readFor = agents
        let (number, showing, name) = (sent, showing, hostName(hostID))
        Task { @MainActor [weak self] in
            let socket = await connection.chatActionGeneration
            let answer = await Self.run(.listApprovalModes(BNListApprovalModes()), on: connection, generation: socket)
            if let self, showing == self.showing, number == self.lastRead, case .success = answer {
                self.listedConnection = connection
                self.listedGeneration = socket
            }
            self?.read(answer, number: number, showing: showing, hostName: name)
        }
    }

    private func read(_ answer: Result<[BNAgentApprovalMode], ApprovalModesFailure>, number: Int, showing: Int, hostName: String) {
        // A reply for another host, or for an older showing of this one.
        guard showing == self.showing else { return }
        switch answer {
        case .success(let list):
            if number > applied { take(list, number: number) }
            if number == lastRead { readError = nil }
        case .failure(let failure):
            approvalModesLogger.error("list_approval_modes failed on \(hostName, privacy: .private): \(failure.message, privacy: .private)")
            if number == lastRead { readError = failure.text(hostName: hostName, reading: true) }
        }
        if number == lastRead { lastRead = 0 }
        publish()
    }

    private func took(_ answer: Result<[BNAgentApprovalMode], ApprovalModesFailure>, of agentID: String, number: Int, showing: Int, hostName: String) {
        guard showing == self.showing else { return }
        sending[agentID] = nil
        switch answer {
        case .success(let list):
            if number > applied {
                take(list, number: number)
            } else {
                // A later answer is shown already; this row's own mode is the one this answer gives.
                modes?[agentID] = list.first { $0.agent == agentID }?.mode ?? .auto
            }
        case .failure(let failure):
            approvalModesLogger.error(
                "set_approval_mode of \(agentID, privacy: .private) failed on \(hostName, privacy: .private): \(failure.message, privacy: .private)")
            refusals[agentID] = failure.text(hostName: hostName, reading: false)
        }
        publish()
    }

    private func take(_ list: [BNAgentApprovalMode], number: Int) {
        applied = number
        modes = Dictionary(list.map { ($0.agent, $0.mode) }, uniquingKeysWith: { _, last in last })
        answered = list.map(\.agent)
        supportsApproveAll = Set(list.filter(\.supportsApproveAll).map(\.agent))
    }

    /// The facts again, from the app and what the host answered; drawn again only when they changed.
    private func publish(_ known: [AppModel.MachineFacts]? = nil) {
        guard let app else { return }
        var now = ApprovalModesFacts()
        let machines = known ?? app.machineFacts
        now.hosts = (machines.filter(\.isLocal) + machines.filter { !$0.isLocal }).map { ApprovalModesFacts.Host(id: $0.id, name: $0.name) }
        now.hostID = chosen.flatMap { id in now.hosts.contains { $0.id == id } ? id : nil }
        if let hostID = now.hostID {
            let ready = Self.ready(hostID, in: machines)
            now.isReady = ready
            now.readError = readError
            if let modes {
                // The registry's order, with its names; an entry that only the host's answer holds goes after them.
                let agents = app.chat.agents(onHost: hostID)
                let names = Dictionary(agents.map { ($0.agentID, Self.name(of: $0)) }, uniquingKeysWith: { first, _ in first })
                let plain = Set(agents.filter { $0.kind == .acp && $0.flavor != "opencode" }.map(\.agentID))
                let ids = agents.map(\.agentID)
                let order = ids + answered.filter { !ids.contains($0) }
                now.rows = order.map { id in
                    ApprovalModesFacts.Row(
                        hostID: hostID, agentID: id, name: names[id] ?? id, mode: sending[id] ?? modes[id] ?? .auto, isSending: sending[id] != nil,
                        error: refusals[id], ownSettings: plain.contains(id), supportsApproveAll: supportsApproveAll.contains(id) && names[id] != nil)
                }
                now.status = .shown
            } else if let readError {
                now.status = .failed(readError)
                now.readError = nil
            } else {
                now.status = ready ? .reading : .notConnected
            }
        }
        if now != facts { facts = now }
    }

    /// One command on a connection: the list of modes of its answer, or why there is none.
    private static func run(
        _ command: BNCommand.OneOf_Body, on connection: Connection, generation: Int?
    ) async -> Result<[BNAgentApprovalMode], ApprovalModesFailure> {
        do {
            guard let generation else { throw ConnectionError.stopped }
            switch try await connection.runApprovalModes(command, generation: generation).result {
            case .approvalModes(let answer)?: return .success(answer.modes)
            case .error(let error)?: return .failure(ApprovalModesFailure(code: error.code, message: error.message))
            default: return .failure(ApprovalModesFailure(code: .internal, message: "an answer of another kind"))
            }
        } catch {
            return .failure(ApprovalModesFailure(code: .unspecified, message: AppModel.text(of: error)))
        }
    }
}

/// Why a host gave no list of modes.
struct ApprovalModesFailure: Error, Equatable {
    let code: BNErrorCode
    let message: String

    /// The page's words. The app sends only an agent of the host's list and a mode that is not `UNSPECIFIED`, so
    /// `INVALID_ARGUMENT` is an engine older than these commands, or a connection of protocol 1 (CONTRACTS-12.md,
    /// protocol rules): the owner updates it.
    func text(hostName: String, reading: Bool) -> String {
        if code == .invalidArgument { return "\(hostName) does not know this setting yet: update Bastion on \(hostName)." }
        return reading ? "The modes of \(hostName) were not read: \(message)" : "\(hostName) did not change it: \(message)"
    }
}

/// Older hosts only understand the original two choices.
enum ApprovalModeChoice {
    static let auto = "auto"
    static let ask = "ask"
    static let approveAll = "approveAll"
    static let choices = [ThemeChoice(value: auto, label: "Auto"), ThemeChoice(value: ask, label: "Ask")]
    static let allChoices = choices + [ThemeChoice(value: approveAll, label: "Approve all")]

    static func value(_ mode: BNApprovalMode) -> String {
        switch mode {
        case .ask: ask
        case .approveAll: approveAll
        default: auto
        }
    }

    static func mode(_ value: String) -> BNApprovalMode {
        switch value {
        case ask: .ask
        case approveAll: .approveAll
        default: .auto
        }
    }

    static func label(_ mode: BNApprovalMode) -> String {
        allChoices.first { $0.value == value(mode) }?.label ?? "Auto"
    }

    @MainActor static func warning(agent: String, host: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Approve all actions for \(agent) on \(host)?"
        alert.informativeText = """
            From the next prompt, \(agent) can run commands, edit files and use enabled tools without asking in any workspace on \(host).

            Chief can also archive workspaces, push branches, and open or merge pull requests without confirmation. These actions can remove files or publish changes.

            This stays on until you select Auto or Ask. Device permissions and project trust still apply.
            """
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Approve all").hasDestructiveAction = true
        return alert
    }
}
