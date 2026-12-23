import AppKit
import Combine
import BastionKit
import os

// Card A1202. The section "What each agent loads" of the Agents page
// (CONTRACTS-12.md 9.7): the pickers (agent, account, folder), the inventory
// that the host read for them, the actions on its rows, and the sign-in of a
// server. The rules of A948b hold: a row is keyed by host, agent, account,
// organization, folder and name; an action goes with the keys it was shown
// for and is refused when the page shows other keys; a reply for other keys
// is dropped; nothing typed survives a change of the pickers, and the
// address pasted for a sign-in (it holds the login's code) is dropped when
// the window closes.

// Card A1206: the names of the commands in public; the host's words, the agents', servers' and hosts' names
// private (a host's error can hold a path or a URL).
private let agentLoadsLogger = Logger(subsystem: "bastion", category: "settings.agents")

/// The section's state for one app, kept by its `AgentsFeed`.
@MainActor
final class AgentLoadsState: ObservableObject {
    /// What the section reads for: a host and the four keys of 9.2.
    struct Keys: Hashable {
        var hostID: String
        var inventory: AgentInventoryKeys

        /// One row of these keys: what SwiftUI keys it by, so that nothing of a row passes to other keys.
        func row(_ name: String) -> String {
            [hostID, inventory.agent, inventory.account, inventory.organizationID, inventory.workspaceID, name].joined(separator: "/")
        }
    }

    /// What the pickers offer on the host the page shows.
    struct Choices: Equatable {
        struct Agent: Equatable {
            let id: String
            let name: String
            let kind: BNAgentKind
        }

        struct Workspace: Equatable {
            let id: String
            let name: String
            let organizationID: String
        }

        struct Organization: Equatable {
            let id: String
            let accounts: [BNAgentAccount]
        }

        var hostID: String
        var hostName: String
        var connected: Bool
        var agents: [Agent]
        var organizations: [Organization]
        var workspaces: [Workspace]

        func agent(_ id: String) -> Agent? { agents.first { $0.id == id } }

        /// "claude", "codex" or "acp": the `agent` of an organization's accounts for that kind (`AgentKinds`).
        /// A kind this build does not know counts as ACP, as before.
        static func accountKind(_ kind: BNAgentKind) -> String {
            AgentKinds.of(kind)?.id ?? AgentKinds.id(.acp)
        }

        /// The aliases of the accounts for the agent, each once, in the organizations' order. None: `[""]`, the
        /// host's default (the first account, else "a", CONTRACTS-3.md 3.2).
        func accounts(of agentID: String) -> [String] {
            guard let agent = agent(agentID) else { return [""] }
            let kind = Self.accountKind(agent.kind)
            var names: [String] = []
            for organization in organizations {
                for account in organization.accounts where account.agent == kind && !names.contains(account.name) {
                    names.append(account.name)
                }
            }
            return names.isEmpty ? [""] : names
        }

        /// The organizations where the account is one of the agent's (every one for the default account).
        func organizations(with account: String, of agentID: String) -> [String] {
            guard !account.isEmpty, let agent = agent(agentID) else { return organizations.map(\.id) }
            let kind = Self.accountKind(agent.kind)
            return organizations.filter { $0.accounts.contains { $0.agent == kind && $0.name == account } }.map(\.id)
        }

        /// The folders the account may be read in: every workspace of its organizations.
        func workspaces(with account: String, of agentID: String) -> [Workspace] {
            let organizations = Set(organizations(with: account, of: agentID))
            return workspaces.filter { organizations.contains($0.organizationID) }
        }

        /// The keys of a choice, made whole: an agent that is gone becomes the first, an account the agent does not
        /// have becomes its first, a folder the account cannot read becomes "All projects".
        func keys(agent: String, account: String, workspaceID: String) -> Keys {
            let agentID = self.agent(agent) != nil ? agent : agents.first?.id ?? ""
            let accounts = accounts(of: agentID)
            let account = accounts.contains(account) ? account : accounts.first ?? ""
            let workspace = workspaces(with: account, of: agentID).first { $0.id == workspaceID }
            let organizationID = workspace?.organizationID ?? organizations(with: account, of: agentID).first ?? ""
            return Keys(
                hostID: hostID,
                inventory: AgentInventoryKeys(agent: agentID, account: account, organizationID: organizationID, workspaceID: workspace?.id ?? ""))
        }
    }

    /// A sign-in that runs: one at a time (the app has one catcher, CONTRACTS-4.md 8.5).
    struct SignIn: Equatable {
        let keys: Keys
        /// The server, as the agent names it.
        let server: String
        /// Counts the sign-ins of the app: a late step of an old one never touches a newer one.
        let number: Int
        var flowID = ""
        /// The host's flow asks for the address of the page that did not load (or the catcher could not listen).
        var paste = false
        /// `finish_agent_sign_in` is on its way.
        var finishing = false
    }

    @Published private(set) var choices: Choices?
    @Published private(set) var keys: Keys?
    /// The inventory of `keys`, once read.
    @Published private(set) var inventory: BNAgentInventory?
    /// A `list_agent_inventory` of `keys` is on its way.
    @Published private(set) var reading = false
    /// Why the last read of `keys` failed.
    @Published private(set) var readError = ""
    /// The rows with an action on its way, by row ("server:<name>", "plugin:<id>"), with what the row says meanwhile.
    @Published private(set) var busy: [String: String] = [:]
    /// Why the host refused the last action of a row.
    @Published private(set) var rowErrors: [String: String] = [:]
    @Published private(set) var confirmedSwitches: [String: String] = [:]
    var announceSwitch: (String) -> Void = { message in
        guard let window = NSApp?.keyWindow, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }
    /// The plugins whose skills, hooks and servers are open to their names, by ID.
    @Published private(set) var openParts: Set<String> = []
    @Published private(set) var signIn: SignIn?
    /// The address pasted for a sign-in. It holds the login's code: it lives here until it is sent, and never
    /// past a change of the pickers or the window's close.
    @Published private(set) var pasted = ""

    private weak var app: AppModel?
    /// The section is on the screen: it reads what it shows.
    private var shown = false
    /// Every command of the section has a number; a reply older than the one shown is not taken.
    private var sent = 0
    private var taken = 0
    private var readingNumber: Int?
    /// A copy belongs to one displayed inventory, even if the same keys appear again.
    private var copies: [String: UUID] = [:]
    private struct Source {
        let mac: LiveMachineTarget
        let link: Int
        let generation: Int
        var copySource: AgentServerCopySource?
    }
    private var source: Source?
    @Published private(set) var copyVisit = UUID()
    @Published private(set) var copyReview: AgentServerCopyReview?
    @Published private(set) var copyReceipt: (row: String, message: String)?
    private var reviewedHost = false
    private var checkedRows = Set<String>()
    private var reviewableRows = Set<String>()
    private var copyTask: Task<Void, Never>?
    private var copyFlight: (row: String, confirming: Bool)?
    var copyVisible: @MainActor (AppModel) -> Bool = { app in
        guard app.appIsActive(), let window = NSApp?.keyWindow,
              let model = (window.windowController as? SettingsWindowController)?.model else { return false }
        return model.app === app && model.page == .agents && model.query.isEmpty && !model.confirmingRestore
            && window.isVisible && !window.isMiniaturized && window.attachedSheet == nil && !app.stopping
    }
    /// Captured by each menu, including menus still open across a refresh or a new visit.
    private(set) var switchRevision = UUID()
    private var switches: [String: UUID] = [:]
    private var batches: [UUID: Task<Void, Never>] = [:]
    private var signIns = 0
    private var catcher: OAuthCatcher?

    /// Starts the app's catcher for a sign-in and gives its port. A test gives one that cannot listen.
    var startCatcher: @MainActor () async throws -> (OAuthCatcher, UInt16) = {
        let catcher = OAuthCatcher(wait: Limits.agentSignInWait)
        return (catcher, try await catcher.start())
    }

    init(app: AppModel) {
        self.app = app
    }

    static let connectorsPage = URL(string: "https://claude.ai/settings/connectors")

    // MARK: The pickers

    /// The app changed: the choices of the host the page shows, and the keys made whole for them. Another host
    /// starts again from its first agent.
    func follow(hostID: String?) {
        guard let app else { return }
        let now = hostID.flatMap { Self.choices(app, hostID: $0) }
        let wasConnected = choices?.connected ?? false
        if wasConnected, now?.connected != true { endCopies() }
        if let source, !live(source) {
            self.source = nil
            endSwitches()
            endCopies()
        } else if let scope = source?.copySource, let keys, scope != AgentServerCopySource(keys, in: app) {
            source?.copySource = nil
            endCopies()
        }
        if now != choices { choices = now }
        guard let now else {
            if keys != nil { reset(to: nil) }
            return
        }
        let wanted =
            keys.flatMap { $0.hostID == now.hostID ? $0.inventory : nil }
            ?? AgentInventoryKeys(agent: "claude", account: "", organizationID: "", workspaceID: "")
        let whole = now.keys(agent: wanted.agent, account: wanted.account, workspaceID: wanted.workspaceID)
        if whole != keys {
            reset(to: whole)
        } else if now.connected, !wasConnected, inventory == nil {
            // The host came back: what waited for it is read now.
            readError = ""
            readIfShown()
        }
    }

    /// The choices of `hostID`: its agents in the registry's order, its organizations' accounts, its workspaces.
    static func choices(_ app: AppModel, hostID: String) -> Choices? {
        guard let machine = app.machineFacts.first(where: { $0.id == hostID }) else { return nil }
        let work = app.work.work(ofHost: hostID)
        let agents = app.chat.agents(onHost: hostID).map { agent in
            Choices.Agent(id: agent.agentID, name: agent.name.isEmpty ? agent.agentID : agent.name, kind: agent.kind)
        }
        let organizations = (work?.organizations ?? []).map { Choices.Organization(id: $0.organizationID, accounts: $0.accounts) }
        let projects = Dictionary((work?.projects ?? []).map { ($0.projectID, $0.organizationID) }, uniquingKeysWith: { first, _ in first })
        let workspaces = (work?.workspaces ?? []).filter { !WorkController.isArchived($0) && $0.state != .moved }.compactMap { workspace in
            projects[workspace.projectID].map { Choices.Workspace(id: workspace.workspaceID, name: workspace.label, organizationID: $0) }
        }
        return Choices(
            hostID: hostID, hostName: machine.name, connected: machine.connection == .ready, agents: agents, organizations: organizations,
            workspaces: workspaces.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) })
    }

    func chooseAgent(_ agentID: String) {
        guard let choices, let keys, agentID != keys.inventory.agent else { return }
        reset(to: choices.keys(agent: agentID, account: keys.inventory.account, workspaceID: keys.inventory.workspaceID))
    }

    func chooseAccount(_ account: String) {
        guard let choices, let keys, account != keys.inventory.account else { return }
        reset(to: choices.keys(agent: keys.inventory.agent, account: account, workspaceID: keys.inventory.workspaceID))
    }

    /// Empty: "All projects", the home folder of the host user.
    func chooseWorkspace(_ workspaceID: String) {
        guard let choices, let keys, workspaceID != keys.inventory.workspaceID else { return }
        reset(to: choices.keys(agent: keys.inventory.agent, account: keys.inventory.account, workspaceID: workspaceID))
    }

    /// Other keys: what the section showed of the keys before goes, a sign-in that ran stops, and what was
    /// pasted is dropped, unsent. A reply of the keys before is dropped when it comes.
    private func reset(to next: Keys?) {
        endSwitches()
        endCopies()
        source = nil
        stopSignIn()
        keys = next
        reviewedHost = false
        checkedRows.removeAll()
        reviewableRows.removeAll()
        inventory = nil
        reading = false
        readingNumber = nil
        readError = ""
        busy = [:]
        copies.removeAll()
        rowErrors = [:]
        openParts = []
        readIfShown()
    }

    /// A plugin's counts, clicked: its names open, or close.
    func toggleParts(_ pluginID: String) {
        if openParts.remove(pluginID) == nil { openParts.insert(pluginID) }
    }

    // MARK: Reading

    /// The section came on the screen: it reads its keys, once.
    func appeared() {
        shown = true
        readIfShown()
    }

    func disappeared() {
        shown = false
        endSwitches()
        endCopies()
    }

    private func readIfShown() {
        guard shown, inventory == nil, !reading, readError.isEmpty, choices?.connected == true else { return }
        read(refresh: false)
    }

    /// "Refresh": the host reads the agent again (`refresh` true), however young its last inventory.
    func refresh() {
        guard keys != nil, !reading else { return }
        retireCopy()
        read(refresh: true)
    }

    private func read(refresh: Bool) {
        guard let keys, let connection = app?.chat.connection(keys.hostID) else { return }
        sent += 1
        let number = sent
        readingNumber = number
        reading = true
        readError = ""
        let mac = LiveMachineTarget.resolve(keys.hostID, in: app)
        let link = app?.dashboardGeneration(keys.hostID)
        let copySource = AgentServerCopySource(keys, in: app)
        Task { [weak self] in
            do {
                let generation = await connection.chatActionGeneration
                let inventory = try await connection.listAgentInventory(keys.inventory, refresh: refresh)
                var source: Source?
                if let mac, let link, let generation, await connection.chatActionGeneration == generation {
                    source = Source(mac: mac, link: link, generation: generation, copySource: copySource)
                }
                self?.read(inventory, for: keys, number: number, source: source)
            } catch {
                self?.readFailed(error, for: keys, number: number)
            }
        }
    }

    private func read(_ inventory: BNAgentInventory, for shown: Keys, number: Int, source: Source?) {
        guard shown == keys, readingNumber == number else { return }
        readingNumber = nil
        reading = false
        guard number >= taken else { return }
        self.source = source.flatMap { live($0) ? $0 : nil }
        reviewedHost = checkedHost
        if self.source?.copySource != AgentServerCopySource(shown, in: app) { self.source?.copySource = nil }
        take(inventory, number: number)
    }

    private func readFailed(_ error: any Error, for shown: Keys, number: Int) {
        let text = AppModel.text(of: error)
        agentLoadsLogger.error(
            "list_agent_inventory of \(shown.inventory.agent, privacy: .private) failed on \(shown.hostID, privacy: .private): \(text, privacy: .private)")
        guard shown == keys, readingNumber == number else { return }
        readingNumber = nil
        reading = false
        readError = text
    }

    /// An inventory of the keys shown, unless a newer one is shown already.
    private func take(_ inventory: BNAgentInventory, number: Int, switching: Bool = false) {
        guard number >= taken else { return }
        taken = number
        endCopies()
        if switching {
            switchRevision = UUID()
            // A later reply can also change another row in the same batch.
            if !confirmedSwitches.isEmpty, let previous = self.inventory {
                let old = Dictionary(previous.servers.map { (Data($0.name.utf8), $0.off) }, uniquingKeysWith: { first, _ in first })
                let unchanged = Set(inventory.servers.compactMap { server -> String? in
                    guard old[Data(server.name.utf8)] == server.off else { return nil }
                    return "server:\(server.name)"
                })
                confirmedSwitches = confirmedSwitches.filter { unchanged.contains($0.key) }
            }
        } else {
            endSwitches()
        }
        checkedRows = Set(inventory.servers.filter { $0.transport == "http" }.map(\.name))
        reviewableRows.removeAll()
        if let keys, source?.copySource != nil, let owner = app?.hosts[keys.hostID]?.work.organizations.first,
           let first = inventory.servers.first(where: { checkedRows.contains($0.name) && $0.copyable && !$0.inBastion && !$0.off }),
           keys.inventory.containsServer(first.name, off: false, in: inventory) {
            reviewableRows = Set(inventory.servers.compactMap {
                CheckedServerCopy.request(keys.inventory, server: $0, organization: owner)?.name
            })
        }
        self.inventory = inventory
    }

    // MARK: The actions of the rows

    private func endCopies() {
        retireCopy()
        for row in copies.keys { busy[row] = nil }
        copies.removeAll()
    }

    private func live(_ source: Source) -> Bool {
        let id = source.mac.record.id
        return app?.dashboardGeneration(id) == source.link && LiveMachineTarget.resolve(id, in: app) == source.mac
    }

    private func endSwitches() {
        switchRevision = UUID()
        for batch in batches.values { batch.cancel() }
        batches.removeAll()
        for row in switches.keys { busy[row] = nil }
        switches.removeAll()
        if !confirmedSwitches.isEmpty { confirmedSwitches = [:] }
    }

    private static func change(_ action: BNAgentInventoryAction.OneOf_Action) -> (name: String, off: Bool)? {
        switch action {
        case .serverOff(let name): (name, true)
        case .serverOn(let name): (name, false)
        default: nil
        }
    }

    /// Resolve the default account once, to the account the host actually read.
    private func switchTarget(_ shown: Keys, source: Source) -> AgentInventoryKeys? {
        guard self.shown, keys == shown, source.mac.record.id.utf8.elementsEqual(shown.hostID.utf8), live(source),
              let app, let choices = Self.choices(app, hostID: shown.hostID), choices.connected,
              choices.agent(shown.inventory.agent) != nil, let inventory else { return nil }
        let selected = shown.inventory
        let current = choices.keys(agent: selected.agent, account: selected.account, workspaceID: selected.workspaceID)
        guard current == shown, current.inventory.organizationID.utf8.elementsEqual(selected.organizationID.utf8),
              choices.agent(selected.agent)?.id.utf8.elementsEqual(selected.agent.utf8) == true else { return nil }
        var target = selected
        if target.account.isEmpty { target.account = inventory.account }
        return target
    }

    func switchServers(_ actions: [BNAgentInventoryAction.OneOf_Action], shown: Keys, revision: UUID) {
        guard revision == switchRevision, self.shown, shown == keys, let inventory else { return }
        guard copyTask == nil else { return }
        if copyReview != nil { retireCopy() }
        let target = source.flatMap { switchTarget(shown, source: $0) }
        let batch = UUID()
        var pending: [(name: String, off: Bool)] = []
        for action in actions {
            guard let change = Self.change(action) else { continue }
            let row = Self.row(of: action)
            guard busy[row] == nil, !Self.isSigningIn(row, signIn) else { continue }
            confirmedSwitches[row] = nil
            guard let target, target.containsServer(change.name, off: !change.off, in: inventory) else {
                rowErrors[row] = "Refresh to check this server before changing it."
                continue
            }
            switches[row] = batch
            busy[row] = Self.busyText(of: action)
            rowErrors[row] = nil
            pending.append(change)
        }
        guard !pending.isEmpty, let source, let target else { return }
        batches[batch] = Task { [weak self, pending] in
            defer {
                if let self {
                    for row in self.switches.keys where self.switches[row] == batch {
                        self.switches[row] = nil
                        self.busy[row] = nil
                    }
                    self.batches[batch] = nil
                }
            }
            let host = source.mac.record.isLocal ? nil : source.mac.welcome
            for (name, off) in pending {
                let row = "server:\(name)"
                guard let self, self.switches[row] == batch,
                      self.switchTarget(shown, source: source) == target,
                      let before = self.inventory, target.containsServer(name, off: !off, in: before) else { return }
                self.sent += 1
                let number = self.sent
                do {
                    let updated = try await source.mac.connection.switchAgentServer(
                        target, name: name, off: off, generation: source.generation, expectedHostID: host)
                    guard self.switches[row] == batch, number >= self.taken,
                          self.switchTarget(shown, source: source) == target,
                          let choices = self.choices, let agent = choices.agent(target.agent) else { return }
                    self.take(updated, number: number, switching: true)
                    let state = off ? "off" : "on"
                    let message = "\(name) is \(state) for \(agent.name) on \(choices.hostName) from the next prompt, across all accounts and folders."
                    self.confirmedSwitches[row] = message
                    self.announceSwitch(message)
                } catch {
                    guard self.switches[row] == batch, self.live(source) else { return }
                    self.rowErrors[row] = "Couldn’t confirm this change. Refresh to check the server."
                    return
                }
            }
        }
    }

    private func copyIndex(_ name: String, for keys: AgentInventoryKeys) -> Int? {
        guard let inventory, !name.isEmpty,
              inventory.agent.utf8.elementsEqual((keys.agent.isEmpty ? "claude" : keys.agent).utf8),
              keys.account.isEmpty || inventory.account.utf8.elementsEqual(keys.account.utf8),
              inventory.workspaceID.utf8.elementsEqual(keys.workspaceID.utf8) else { return nil }
        // SwiftUI keys can coincide for canonically equivalent spellings. The host compares exact names.
        let matches = inventory.servers.indices.filter { inventory.servers[$0].name == name }
        guard matches.count == 1, let index = matches.first,
              inventory.servers[index].name.utf8.elementsEqual(name.utf8) else { return nil }
        return index
    }

    // MARK: Checked hub copies

    private var checkedHost: Bool {
        guard let id = keys?.hostID else { return false }
        return app?.hosts[id]?.work.supportsCheckedServerCopy == true
    }

    /// A checked home row must never fall back to the old name-only command.
    func needsCheckedCopy(_ name: String, shown: Keys) -> Bool {
        shown.inventory.workspaceID.isEmpty && checkedRows.contains(name) && (reviewedHost || checkedHost)
    }

    private func copyRequest(_ name: String, shown: Keys, visit: UUID) -> BNCheckAgentServerCopy? {
        guard visit == copyVisit, !reading, readError.isEmpty, let source, let scope = source.copySource,
              let app, AgentsFeed.read(app).hostID == shown.hostID,
              let target = switchTarget(shown, source: source), let inventory,
              target.containsServer(name, off: false, in: inventory),
              let at = copyIndex(name, for: target), let owner = app.hosts[shown.hostID]?.work.organizations.first,
              scope == AgentServerCopySource(shown, in: app)
        else { return nil }
        return CheckedServerCopy.request(target, server: inventory.servers[at], organization: owner)
    }

    func canReviewCopy(_ name: String, shown: Keys, visit: UUID) -> Bool {
        visit == copyVisit && shown == keys && source?.copySource != nil && checkedHost && reviewableRows.contains(name)
            && !reading && readError.isEmpty && copyTask == nil && copyReview == nil && busy.isEmpty && signIn == nil
    }

    func reviewCopy(_ name: String, shown: Keys, visit: UUID) {
        guard canReviewCopy(name, shown: shown, visit: visit) else { return }
        submitCopy(name, shown: shown, visit: visit, review: nil)
    }

    func cancelCopy(_ review: AgentServerCopyReview) {
        guard copyReview?.id == review.id else { return }
        retireCopy()
    }

    func confirmCopy(_ review: AgentServerCopyReview) {
        guard let current = copyReview, current.id == review.id, let keys else { return }
        submitCopy(current.checked.request.name, shown: keys, visit: current.id, review: current.checked)
    }

    private func submitCopy(_ name: String, shown: Keys, visit: UUID, review: CheckedServerCopy.Review?) {
        guard let app, copyVisible(app), let source, let scope = source.copySource,
              let request = copyRequest(name, shown: shown, visit: visit), review == nil || review?.request == request
        else {
            retireCopy()
            return
        }
        let row = "server:\(name)"
        copyReview = nil
        rowErrors[row] = nil
        busy[row] = review == nil ? "Checking the server…" : "Adding to the hub…"
        copyFlight = (row, review != nil)
        copyTask = Task { [weak self] in
            guard let self, self.copyVisit == visit else { return }
            @MainActor func current() -> Bool {
                self.copyVisible(app) && self.copyRequest(name, shown: shown, visit: visit) == request
            }
            guard current() else { self.retireCopy(); return }
            let mac = source.mac
            do {
                if let review {
                    _ = try await mac.connection.confirmServerCopy(review, generation: source.generation, expectedHostID: mac.welcome)
                    guard self.copyVisit == visit else { return }
                    guard current() else { self.retireCopy(); return }
                    self.copyFlight = nil
                    self.busy[row] = nil
                    self.reviewableRows.removeAll()
                    self.retireCopy()
                    let message = "Added \(review.hubName) to the hub on \(scope.machine). Refresh to check the list and sign in on Mac."
                    self.copyReceipt = (row, message)
                    self.announceSwitch(message)
                } else {
                    let checked = try await mac.connection.reviewServerCopy(request, generation: source.generation, expectedHostID: mac.welcome)
                    guard self.copyVisit == visit else { return }
                    guard current() else { self.retireCopy(); return }
                    self.copyFlight = nil
                    self.copyTask = nil
                    self.busy[row] = nil
                    self.copyReview = AgentServerCopyReview(id: visit, source: scope, checked: checked)
                }
            } catch {
                guard self.copyVisit == visit else { return }
                self.retireCopy()
                if review == nil {
                    self.rowErrors[row] = "Couldn’t verify this server. Refresh to check its status and eligibility."
                }
            }
        }
    }

    func retireCopy() {
        copyVisit = UUID()
        copyTask?.cancel()
        copyTask = nil
        copyReview = nil
        copyReceipt = nil
        if let flight = copyFlight {
            copyFlight = nil
            busy[flight.row] = nil
            if flight.confirming {
                reviewableRows.removeAll()
                rowErrors[flight.row] = "Bastion couldn’t confirm the copy. Check the hub and refresh before trying again."
            }
        }
    }

    /// The row of an action: "server:<name>" or "plugin:<id>".
    static func row(of action: BNAgentInventoryAction.OneOf_Action) -> String {
        switch action {
        case .serverOff(let name), .serverOn(let name), .reconnect(let name), .signIn(let name), .signOut(let name), .giveToEveryAgent(let name):
            "server:\(name)"
        case .pluginOff(let id), .pluginOn(let id):
            "plugin:\(id)"
        }
    }

    static func busyText(of action: BNAgentInventoryAction.OneOf_Action) -> String {
        switch action {
        case .serverOff, .pluginOff: "Turning off…"
        case .serverOn, .pluginOn: "Turning on…"
        case .reconnect: "Reconnecting…"
        case .signIn: "Signing in…"
        case .signOut: "Signing out…"
        case .giveToEveryAgent: "Giving to every agent…"
        }
    }

    /// An action of a row drawn for `shown`. Refused when the section shows other keys now, or while the row
    /// has one on its way.
    func perform(_ action: BNAgentInventoryAction.OneOf_Action, shown: Keys) {
        perform([action], shown: shown)
    }

    /// Several actions, one after the other ("Turn off the <n> that need sign-in or failed", "Turn off all
    /// synced plugins"). Each reply is taken as it comes; the rest stops when the keys change.
    func perform(_ actions: [BNAgentInventoryAction.OneOf_Action], shown: Keys) {
        if actions.contains(where: { Self.change($0) != nil }) {
            switchServers(actions, shown: shown, revision: switchRevision)
            return
        }
        guard shown == keys, copyTask == nil, let connection = app?.chat.connection(shown.hostID) else { return }
        let batch = UUID()
        var pending: [BNAgentInventoryAction.OneOf_Action] = []
        for action in actions {
            let row = Self.row(of: action)
            guard busy[row] == nil, !Self.isSigningIn(row, signIn) else { continue }
            if case .giveToEveryAgent(let name) = action {
                guard self.shown, choices?.connected == true, !needsCheckedCopy(name, shown: shown) else { continue }
                guard copyIndex(name, for: shown.inventory) != nil else {
                    rowErrors[row] = "Bastion could not identify this server. Refresh to check."
                    continue
                }
                copies[row] = batch
            }
            busy[row] = Self.busyText(of: action)
            rowErrors[row] = nil
            pending.append(action)
        }
        guard !pending.isEmpty else { return }
        if copyReview != nil { retireCopy() }
        Task { [weak self, pending] in
            for action in pending {
                guard let self, self.keys == shown else { return }
                let row = Self.row(of: action)
                @MainActor func current() -> Bool {
                    guard case .giveToEveryAgent(let name) = action else { return true }
                    guard self.copies[row] == batch, !self.needsCheckedCopy(name, shown: shown) else { return false }
                    return self.app?.chat.connection(shown.hostID) === connection
                }
                defer {
                    if self.copies[row] == batch {
                        self.copies[row] = nil
                        if self.busy[row] != nil { self.busy[row] = nil }
                    }
                }
                guard current() else { continue }
                self.sent += 1
                let number = self.sent
                do {
                    let reply = try await connection.agentInventoryAction(shown.inventory, action)
                    guard current() else { continue }
                    self.done(reply, row: row, action: action, shown: shown, number: number)
                } catch {
                    guard current() else { continue }
                    self.failed(error, row: row, action: action, shown: shown)
                }
            }
        }
    }

    private static func isSigningIn(_ row: String, _ signIn: SignIn?) -> Bool {
        signIn.map { "server:\($0.server)" == row } ?? false
    }

    private func done(_ reply: AgentInventoryReply, row: String, action: BNAgentInventoryAction.OneOf_Action, shown: Keys, number: Int) {
        guard shown == keys else { return }
        busy[row] = nil
        switch reply {
        case .inventory(let inventory):
            take(inventory, number: number)
        case .server:
            // Given to every agent: the server is in Bastion's list now (its row comes with the host's stream).
            guard case .giveToEveryAgent(let name) = action, let at = copyIndex(name, for: shown.inventory) else { return }
            inventory?.servers[at].inBastion = true
        case .signIn:
            agentLoadsLogger.error("agent_inventory_action answered a sign-in for \(row, privacy: .private)")
        }
    }

    private func failed(_ error: any Error, row: String, action: BNAgentInventoryAction.OneOf_Action, shown: Keys) {
        let text = AppModel.text(of: error)
        let details: (row: String, cause: String)
        if case .giveToEveryAgent = action {
            details = ("server", "could not confirm a server copy")
        } else {
            details = (row, text)
        }
        agentLoadsLogger.error(
            "agent_inventory_action \(Self.busyText(of: action), privacy: .public) on \(details.row, privacy: .private) failed: \(details.cause, privacy: .private)")
        guard shown == keys else { return }
        busy[row] = nil
        rowErrors[row] = text
    }

    /// "Manage on claude.ai": the connectors of the account, on claude.ai.
    func openConnectorsPage() {
        guard let page = Self.connectorsPage else { return }
        app?.openLoginPage(page)
    }

    // MARK: Sign in (9.3)

    /// "Sign in" of a server that needs it: the catcher listens, the host gives the page, the browser opens it.
    /// The catcher takes the redirect and the app finishes the flow; when the host's flow asks for it, or the
    /// catcher could not listen, the section asks for the address of the page that did not load.
    func beginSignIn(server: String, urlHost: String, shown: Keys) {
        guard shown == keys, signIn == nil, busy["server:\(server)"] == nil, let connection = app?.chat.connection(shown.hostID) else { return }
        guard copyTask == nil else { return }
        if copyReview != nil { retireCopy() }
        signIns += 1
        let number = signIns
        signIn = SignIn(keys: shown, server: server, number: number)
        rowErrors["server:\(server)"] = nil
        pasted = ""
        Task { [weak self] in
            guard let self else { return }
            var catcher: OAuthCatcher?
            var port: UInt16 = 0
            do {
                (catcher, port) = try await self.startCatcher()
            } catch {
                // The address is pasted instead.
                agentLoadsLogger.error("the catcher of a sign-in did not listen: \(String(describing: error), privacy: .private)")
            }
            guard self.isCurrent(number) else {
                catcher?.stop()
                return
            }
            self.catcher = catcher
            let given: BNAgentSignIn
            do {
                guard case .signIn(let reply) = try await connection.agentInventoryAction(shown.inventory, .signIn(server), redirectPort: port) else {
                    throw CommandError(code: .internal, message: "the host answered with a result of another kind")
                }
                given = reply
            } catch {
                catcher?.stop()
                self.signInFailed(AppModel.text(of: error), number: number)
                return
            }
            guard self.isCurrent(number) else {
                catcher?.stop()
                return
            }
            // The page: https, or http on a loopback host for a server on one (CONTRACTS-4.md 8.5 rule 2).
            guard let page = URL(string: McpLoginFlow.normalized(given.authorizeURL)), OAuthCatcher.mayOpen(page, serverURL: Self.serverURL(urlHost)) else {
                catcher?.stop()
                self.signInFailed(McpLoginFlow.RefusedPage().description, number: number)
                return
            }
            self.signIn?.flowID = given.flowID
            guard let listening = catcher, !given.paste else {
                catcher?.stop()
                self.catcher = nil
                self.signIn?.paste = true
                self.app?.openLoginPage(page)
                return
            }
            // Card A971c: a page whose redirect has no catcher left cannot finish.
            guard listening.isOpen else {
                self.signInFailed(McpLoginFlow.LateHost().description, number: number)
                return
            }
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            self.app?.openLoginPage(page)
            do {
                let redirect = try await listening.redirect(forState: state)
                guard self.isCurrent(number) else { return }
                self.finish(callbackURL: Self.callbackURL(port: port, redirect), number: number)
            } catch OAuthCatcherError.stopped {
                // Cancelled, or other keys: nothing to say.
            } catch {
                self.signInFailed(Self.text(of: error), number: number)
            }
        }
    }

    /// The address pasted, as typed. Only while the sign-in asks for it.
    func typePasted(_ text: String) {
        guard signIn?.paste == true, signIn?.finishing == false else { return }
        pasted = text
    }

    /// "Finish": the pasted address goes to the host, and leaves the field at once.
    func finishPasted() {
        guard let signIn, signIn.paste, !signIn.finishing, !signIn.flowID.isEmpty else { return }
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else {
            rowErrors["server:\(signIn.server)"] = Self.pasteHint
            return
        }
        rowErrors["server:\(signIn.server)"] = nil
        pasted = ""
        finish(callbackURL: text, number: signIn.number)
    }

    static let pasteHint = "Paste the whole address of the page, from http to its end."

    private func finish(callbackURL: String, number: Int) {
        guard let signIn, signIn.number == number, let connection = app?.chat.connection(signIn.keys.hostID) else { return }
        self.signIn?.finishing = true
        let shown = signIn.keys
        sent += 1
        let order = sent
        Task { [weak self] in
            do {
                let inventory = try await connection.finishAgentSignIn(flowID: signIn.flowID, callbackURL: callbackURL)
                guard let self, self.isCurrent(number) else { return }
                self.stopSignIn()
                if shown == self.keys { self.take(inventory, number: order) }
            } catch {
                self?.finishFailed(AppModel.text(of: error), number: number)
            }
        }
    }

    /// A finish that the host refused. A pasted address can be pasted again while the flow lives; the catcher's
    /// redirect cannot come twice.
    private func finishFailed(_ text: String, number: Int) {
        guard isCurrent(number), let signIn, signIn.paste else {
            signInFailed(text, number: number)
            return
        }
        agentLoadsLogger.error("finish_agent_sign_in failed: \(text, privacy: .private)")
        self.signIn?.finishing = false
        rowErrors["server:\(signIn.server)"] = text
    }

    /// "Cancel" of a sign-in: the catcher stops, and what was pasted goes.
    func cancelSignIn() {
        stopSignIn()
    }

    private func isCurrent(_ number: Int) -> Bool {
        signIn?.number == number && signIn?.keys == keys
    }

    private func signInFailed(_ text: String, number: Int) {
        agentLoadsLogger.error("a sign-in to a server of an agent failed: \(text, privacy: .private)")
        guard isCurrent(number), let server = signIn?.server else { return }
        stopSignIn()
        rowErrors["server:\(server)"] = text
    }

    private func stopSignIn() {
        catcher?.stop()
        catcher = nil
        signIn = nil
        pasted = ""
    }

    /// The Settings window closes: a sign-in stops and the pasted address goes (card A948b's rule for typed secrets).
    func windowWillClose() {
        endSwitches()
        endCopies()
        stopSignIn()
    }

    private static func text(of error: any Error) -> String {
        switch error as? OAuthCatcherError {
        case .expired?: "The sign-in took too long. Try again."
        case .listen?: "Bastion could not wait for the sign-in. Try again."
        default: AppModel.text(of: error)
        }
    }

    /// The server's address as `mayOpen` reads it: http for a loopback host, else https.
    static func serverURL(_ urlHost: String) -> URL {
        let host: String
        if urlHost.hasPrefix("["), let end = urlHost.firstIndex(of: "]") {
            host = String(urlHost[urlHost.index(after: urlHost.startIndex)..<end])
        } else {
            host = urlHost.split(separator: ":").first.map(String.init) ?? ""
        }
        let loopback = ["127.0.0.1", "localhost", "::1"].contains(host.lowercased())
        return URL(string: "\(loopback ? "http" : "https")://\(urlHost.isEmpty ? "server.invalid" : urlHost)/") ?? URL(fileURLWithPath: "/")
    }

    /// The address the browser was sent to, from what the catcher read of it: its port, `code`, `state` and `error`.
    static func callbackURL(port: UInt16, _ redirect: OAuthRedirect) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func value(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        var query = ["code=\(value(redirect.code))", "state=\(value(redirect.state))"]
        if !redirect.error.isEmpty { query.append("error=\(value(redirect.error))") }
        return "http://127.0.0.1:\(port)/callback?" + query.joined(separator: "&")
    }
}
