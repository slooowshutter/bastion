import Foundation
import BastionKit
import os

// Card A1802 (CONTRACTS-18.md 6.3 and 6.4). Build it and Asks. Build it
// starts work from a post or an idea on the host that holds it: a sheet
// picks a project and an agent of that host (the ones used last there come
// first) and takes a note; Start sends `start_build` with a new ask ID, and
// the item says "Started in <project>", with a link to the Asks page. The
// agent's model and effort are those a new chat of that agent gets on this
// Mac. Asks lists every Build it of every connected host (`list_asks`),
// newest first, read when its page comes forward and on Refresh, each with
// what it became: its workspace, read from the app's own data of that host.

/// What a Build it starts from, on its host.
struct DashboardBuildSource: Equatable {
    let item: DashboardIdeasItem.ID
    /// The post's author and first line, or the idea's title and first line: what the sheet shows at its top.
    let title: String
    /// "@username" of a post's author; empty for an idea.
    let handle: String
    let detail: String

    var hostID: String { item.key.hostID }

    /// The command's source.
    var source: BuildSource {
        switch item {
        case .idea(let key): .idea(key.id)
        case .post(let key): .xPost(key.id)
        }
    }

    init(retrying row: DashboardAskRow) {
        item = row.item
        title = PairSheetModel.shown(row.ask.sourceTitle)
        handle = ""
        detail = row.isPost ? "Bookmarked post" : "Idea"
    }

    init(_ item: DashboardIdeasItem) {
        self.item = item.id
        switch item {
        case .idea(let row):
            title = row.title
            handle = ""
            detail = row.firstLine
        case .post(let row):
            let name = PairSheetModel.shown(row.content.authorName)
            title = name.isEmpty ? "Someone on X" : name
            handle = row.content.username.isEmpty ? "" : "@\(PairSheetModel.shown(row.content.username))"
            detail = DashboardXWords.shown(row.content.segments).split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
                .map(PairSheetModel.shown) ?? ""
        }
    }
}

/// Destination identity while the Build it sheet is open. The app advances
/// the host generation on every welcome, even on the same connection.
fileprivate struct DashboardRetryTarget: Equatable {
    let owner: ObjectIdentifier
    let appGeneration: Int
    let machine: LiveMachineTarget?
    let generation: Int?
    weak var dashboard: DashboardModel?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.owner == rhs.owner && lhs.appGeneration == rhs.appGeneration
            && lhs.machine == rhs.machine && lhs.generation == rhs.generation
    }
}

/// The sheet of Build it as the owner fills it.
struct DashboardBuildDraft: Equatable {
    let source: DashboardBuildSource
    /// The ask's ID, made once with the sheet: a Start sent twice is one build on the host (a retry, 5.1).
    let askID: String
    /// The projects and agents of the source's host, the default agent first.
    let projects: [BNProject]
    let agents: [BNAgent]
    var projectID: String
    var agentID: String
    var note = ""
    var retryOf: DashboardAskRow?
    var suggestedProject: BNProject?
    var connection: ObjectIdentifier?
    fileprivate var retryTarget: DashboardRetryTarget?
    fileprivate var legacyAgents = false

    var reviewDashboard: DashboardModel? { retryTarget?.dashboard }

    mutating func choose(_ project: BNProject) {
        projectID = project.projectID
        suggestedProject = nil
    }

    /// The note's size is within the engine's limit.
    var noteFits: Bool { note.utf8.count <= Limits.buildNoteMaxBytes }

    var canStart: Bool {
        projects.contains { $0.projectID == projectID } && noteFits
            && agents.contains { $0.agentID.utf8.elementsEqual(agentID.utf8) }
    }

    func project(_ id: String) -> String {
        projects.first { $0.projectID == id }.map { PairSheetModel.shown($0.name) } ?? "No project"
    }
}

/// What the item in front says of its last Build it.
enum DashboardBuildState: Equatable {
    /// Sent; the host has not answered yet.
    case starting(project: String)
    /// The host took it: the Asks page shows it.
    case started(project: String)
    case failed(String)
}

/// One ask of the Asks page, on its host.
struct DashboardAskRow: Equatable, Identifiable {
    let id: DashboardRowKey
    let ask: BNAsk

    var isPost: Bool { ask.door == "x_post" }
    /// The item it came from, on the Ideas page.
    var item: DashboardIdeasItem.ID {
        let key = DashboardRowKey(hostID: id.hostID, id: ask.sourceID)
        return isPost ? .post(key) : .idea(key)
    }
}

/// What an ask became, as its row says it.
enum DashboardAskBecame: Equatable {
    case starting
    /// Its workspace by name, what it is doing now, and its chat when the app can open it.
    case workspace(name: String, stage: String, chat: DashboardAgent?)
    /// Started, in a workspace the app no longer knows.
    case gone
    case failed(String)
}

enum DashboardAskRetry: Equatable {
    case stale
    case sending
    case unconfirmed(BNStartBuild, String)
    case sent
}

@MainActor
final class DashboardAsks: ObservableObject {
    @Published private(set) var retries: [DashboardRowKey: DashboardAskRetry] = [:]
    // A lost reply can outlive the sheet. Keep only the destination the owner chose.
    private struct ReviewedProject: Equatable {
        let id: Data
        let name: Data
        let organization: Data
        let origin: Data
        let kind: BNProjectKind
        let created: UInt64

        init(_ project: BNProject) {
            id = Data(project.projectID.utf8)
            name = Data(project.name.utf8)
            organization = Data(project.organizationID.utf8)
            origin = Data(project.originURL.utf8)
            kind = project.kind
            created = project.createdMs
        }
    }
    private typealias Destination = (project: ReviewedProject, machine: Data?, launch: String, legacy: Bool)
    private var retryProjects: [DashboardRowKey: Destination] = [:]
    @Published private(set) var lists = DashboardHostLists<BNAsk>()
    /// The last Build it of each item, while the page lives.
    @Published private(set) var builds: [DashboardIdeasItem.ID: DashboardBuildState] = [:]
    private var receipts: [DashboardIdeasItem.ID: (identity: DashboardBuildReceipt, destination: Destination)] = [:]
    @Published private var opening: (receipt: DashboardBuildReceipt, visit: UUID, id: UUID, checking: Bool, message: String?)?
    /// Where the project and the agent used last on each host are kept.
    var defaults: UserDefaults = SettingsDefaults.app()
    /// The model and effort a new chat of an agent gets on a host: the Chat settings of this Mac.
    var chatChoices: @MainActor (_ agentID: String, _ hostID: String) -> (model: String, effort: String)

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardAsks>.weakToStrongObjects()

    static func of(_ dashboard: DashboardModel) -> DashboardAsks {
        if let asks = kept.object(forKey: dashboard) { return asks }
        let asks = DashboardAsks(dashboard: dashboard)
        kept.setObject(asks, forKey: dashboard)
        return asks
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        chatChoices = { [weak dashboard] agentID, hostID in
            dashboard?.registeredApp()?.chat.newChatChoices(agent: agentID, onHost: hostID) ?? ("", "")
        }
    }

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    static func projectKey(_ hostID: String) -> String { "bastion.dashboard.build.project.\(hostID)" }
    static func agentKey(_ hostID: String) -> String { "bastion.dashboard.build.agent.\(hostID)" }

    // MARK: Build it

    /// The sheet for `item`: the projects and agents of its host, the ones used last there picked, else the first
    /// project and the default agent (the Chat settings' agent for a new chat, else Claude Code).
    func draft(for item: DashboardIdeasItem) -> DashboardBuildDraft {
        draft(source: DashboardBuildSource(item), matching: item)
    }

    private func work(on hostID: String) -> WorkState? {
        let hosts = commands?.hosts().filter { $0.chip.id == hostID } ?? []
        guard hosts.count == 1, let host = hosts.first, host.chip.id.utf8.elementsEqual(hostID.utf8) else { return nil }
        return host.work
    }

    private func draft(source: DashboardBuildSource, matching item: DashboardIdeasItem? = nil) -> DashboardBuildDraft {
        let work = work(on: source.hostID) ?? WorkState()
        let projects = Self.buildProjects(work)
        let agents = buildAgents(work)
        let lastProject = defaults.string(forKey: Self.projectKey(source.hostID))
        let lastAgent = defaults.string(forKey: Self.agentKey(source.hostID))
        let prior = lastProject.flatMap { id in projects.first { $0.projectID.utf8.elementsEqual(id.utf8) } }
        let named: BNProject?
        if let item, commands?.isReady(source.hostID) == true {
            switch item {
            case .idea(let row): named = BuildProjectMatch.named(in: row.idea.title, projects: projects)
            case .post(let row): named = BuildProjectMatch.named(in: row.content.segments, projects: projects)
            }
        } else {
            named = nil
        }
        return DashboardBuildDraft(
            source: source, askID: BastionID.make(), projects: projects, agents: agents,
            projectID: prior?.projectID ?? named?.projectID ?? projects.first?.projectID ?? "",
            agentID: agents.first { $0.agentID == lastAgent }?.agentID ?? agents.first?.agentID ?? "",
            suggestedProject: prior != nil && prior?.projectID != named?.projectID ? named : nil,
            connection: commands?.connectionID(source.hostID),
            retryTarget: commands.flatMap { retryTarget(source.hostID, commands: $0) }, legacyAgents: work.agents.isEmpty)
    }

    /// The agents of a host, the default first: `preferred` when the host has it, else Claude Code. A host of an older
    /// part has no registry: Claude Code alone.
    static func agents(_ registry: [BNAgent], preferred: String?) -> [BNAgent] {
        guard !registry.isEmpty else {
            var claude = BNAgent()
            claude.agentID = "claude"
            claude.kind = .claude
            claude.name = AgentKinds.name(ofKind: "claude")
            return [claude]
        }
        let first = registry.first { $0.agentID == preferred } ?? registry.first { $0.agentID == "claude" } ?? registry[0]
        return [first] + registry.filter { $0.agentID != first.agentID }
    }

    static func agentName(_ agent: BNAgent) -> String {
        let name = PairSheetModel.shown(agent.name)
        return name.isEmpty ? AgentKinds.name(ofAgent: agent.agentID, in: []) : name
    }

    private func live(_ row: DashboardAskRow) -> WorkState? {
        let hostID = row.id.hostID
        guard row.ask.state == "failed", !row.ask.sourceID.isEmpty, !row.ask.askID.isEmpty,
              row.ask.askID.utf8.elementsEqual(row.id.id.utf8),
              row.ask.door == "idea" || row.isPost, let commands, commands.isReady(hostID),
              !lists.waiting.contains(hostID), lists.errors[hostID] == nil,
              let matches = lists.lists[hostID]?.filter({ $0.askID == row.id.id }),
              matches.count == 1, let ask = matches.first, ask == row.ask,
              ask.askID.utf8.elementsEqual(row.ask.askID.utf8),
              ask.sourceID.utf8.elementsEqual(row.ask.sourceID.utf8),
              ask.sourceTitle.utf8.elementsEqual(row.ask.sourceTitle.utf8),
              ask.note.utf8.elementsEqual(row.ask.note.utf8) else { return nil }
        return work(on: hostID)
    }

    private func retryTarget(_ host: String, commands: DashboardCommands) -> DashboardRetryTarget? {
        guard let dashboard else { return nil }
        let owner = ObjectIdentifier(dashboard)
        guard let work = commands.liveWork else {
            // In-memory dashboards have no pairing or host listener.
            return .init(owner: owner, appGeneration: dashboard.appGeneration, machine: nil, generation: nil, dashboard: dashboard)
        }
        guard let app = dashboard.registeredApp(), ObjectIdentifier(app.work) == work,
              let machine = LiveMachineTarget.resolve(host, in: app), !machine.welcome.isEmpty,
              ObjectIdentifier(machine.connection) == commands.connectionID(host),
              let generation = app.dashboardGeneration(host) else { return nil }
        return .init(owner: owner, appGeneration: dashboard.appGeneration, machine: machine, generation: generation, dashboard: dashboard)
    }

    private static func buildProjects(_ work: WorkState) -> [BNProject] {
        // Count identities before filtering. A folder must not hide a duplicate Git ID.
        let projectIDs = Dictionary(grouping: work.projects, by: \.projectID)
        // Only names in the picker can collide. Original snapshots omitted the kind.
        let projects = WorkController.withoutChief(work).projects.filter { $0.kind == .git || $0.kind == .unspecified }
        let projectNames = Dictionary(grouping: projects) { PairSheetModel.shown($0.name) }
        return projects.filter {
            let name = PairSheetModel.shown($0.name)
            return !$0.projectID.isEmpty && !name.isEmpty && projectIDs[$0.projectID]?.count == 1 && projectNames[name]?.count == 1
        }
    }

    private func buildAgents(_ work: WorkState) -> [BNAgent] {
        let preferred = dashboard?.registeredApp()?.chat.chatSettings.newChatAgent
        let agents = Self.agents(work.agents, preferred: preferred)
        let registry = work.agents.isEmpty ? agents : work.agents
        let agentIDs = Dictionary(grouping: registry, by: \.agentID)
        let agentNames = Dictionary(grouping: registry) { Self.agentName($0) }
        return agents.filter {
            !$0.agentID.isEmpty && agentIDs[$0.agentID]?.count == 1 && agentNames[Self.agentName($0)]?.count == 1
        }
    }

    private func reviewedAgent(_ id: String, launch: String, legacy: Bool, in work: WorkState) -> Bool {
        guard work.agents.isEmpty == legacy,
              let agent = buildAgents(work).first(where: { $0.agentID.utf8.elementsEqual(id.utf8) }) else { return false }
        return AgentKinds.launchFingerprint(agent) == launch
    }

    private func reviewedProject(_ id: String, agent: String, destination: Destination, in work: WorkState) -> BNProject? {
        guard let project = Self.buildProjects(work).first(where: { $0.projectID.utf8.elementsEqual(id.utf8) }),
              ReviewedProject(project) == destination.project,
              reviewedAgent(agent, launch: destination.launch, legacy: destination.legacy, in: work) else { return nil }
        return project
    }

    /// A sheet can remain open across a reconnect or a registry edit. Only
    /// describe the destination Start would still accept on the source Mac.
    func buildSummary(_ draft: DashboardBuildDraft, hostName: String) -> String? {
        let host = draft.source.hostID
        guard draft.retryOf == nil, let dashboard, let commands, commands.isReady(host),
              commands.connectionID(host) == draft.connection, let target = draft.retryTarget,
              retryTarget(host, commands: commands) == target,
              let item = DashboardIdeas.existing(dashboard)?.frontItem, DashboardBuildSource(item) == draft.source,
              !deleting(draft.source.item), let work = work(on: host),
              let project = draft.projects.first(where: { $0.projectID.utf8.elementsEqual(draft.projectID.utf8) }),
              let agent = draft.agents.first(where: { $0.agentID.utf8.elementsEqual(draft.agentID.utf8) }),
              let launch = AgentKinds.launchFingerprint(agent) else { return nil }
        let destination: Destination = (ReviewedProject(project), target.machine.map { Data($0.welcome.utf8) },
                                        launch, draft.legacyAgents)
        guard reviewedProject(draft.projectID, agent: draft.agentID, destination: destination, in: work) != nil else { return nil }
        let matches = commands.hosts().filter { $0.chip.name == hostName }
        let agentName = Self.agentName(agent)
        guard matches.count == 1, matches.first?.chip.id == host, hostName != host, hostName != target.machine?.welcome,
              project.name != project.projectID, agentName != agent.agentID,
              [hostName, project.name, agentName].allSatisfy({
                  OrganizationAccounts.display($0) == $0 && UUID(uuidString: $0) == nil && !ToolCallText.sensitive($0)
              }) else { return nil }
        let source = switch draft.source.item {
        case .idea: "this idea"
        case .post: "this post"
        }
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " with your note"
        return "\(hostName) will create a workspace in \(project.name), save \(source) in .context/ and start \(agentName)\(note)."
    }

    func retryDraft(for row: DashboardAskRow) -> DashboardBuildDraft? {
        guard retries[row.id] == nil || retries[row.id] == .stale else { return nil }
        guard let work = live(row), let commands, let target = retryTarget(row.id.hostID, commands: commands) else {
            retries[row.id] = .stale
            return nil
        }
        let projects = Self.buildProjects(work)
        let selected = projects.first { $0.projectID.utf8.elementsEqual(row.ask.projectID.utf8) }
        return DashboardBuildDraft(
            source: DashboardBuildSource(retrying: row), askID: BastionID.make(), projects: projects, agents: buildAgents(work),
            projectID: selected?.projectID ?? "", agentID: row.ask.agent.isEmpty ? "claude" : row.ask.agent,
            note: row.ask.note, retryOf: row, connection: commands.connectionID(row.id.hostID), retryTarget: target,
            legacyAgents: work.agents.isEmpty)
    }

    private func reviewed(_ draft: DashboardBuildDraft, for row: DashboardAskRow) -> Bool {
        guard draft.source == DashboardBuildSource(retrying: row),
              draft.source.hostID.utf8.elementsEqual(row.id.hostID.utf8),
              draft.source.item.key.id.utf8.elementsEqual(row.ask.sourceID.utf8),
              let commands, commands.connectionID(row.id.hostID) == draft.connection,
              let target = draft.retryTarget, retryTarget(row.id.hostID, commands: commands) == target,
              let work = live(row) else { return false }
        guard let project = Self.buildProjects(work).first(where: { $0.projectID.utf8.elementsEqual(draft.projectID.utf8) }),
              let previous = draft.projects.first(where: { $0.projectID.utf8.elementsEqual(draft.projectID.utf8) }),
              ReviewedProject(project) == ReviewedProject(previous),
              let original = draft.agents.first(where: { $0.agentID.utf8.elementsEqual(draft.agentID.utf8) }),
              let launch = AgentKinds.launchFingerprint(original)
        else { return false }
        return reviewedAgent(draft.agentID, launch: launch, legacy: draft.legacyAgents, in: work)
    }

    func resend(_ row: DashboardAskRow) {
        guard case .unconfirmed(let start, _) = retries[row.id], let commands else { return }
        guard let saved = retryProjects[row.id], let work = live(row),
              let target = retryTarget(row.id.hostID, commands: commands), target.machine.map({ Data($0.welcome.utf8) }) == saved.machine,
              let project = reviewedProject(start.projectID, agent: start.agent, destination: saved, in: work) else {
            retries[row.id] = .unconfirmed(start, "Check the Mac, project and agent. Refresh before retrying.")
            return
        }
        send(start, source: DashboardBuildSource(retrying: row), project: PairSheetModel.shown(project.name), retry: row,
             commands: commands, target: target, destination: saved)
    }

    /// Start: `start_build` to the source's host with the sheet's ask ID; the project and agent are kept as the ones
    /// used last on that host. The item says how it went. Nothing is sent while a Build it of the item is on its way.
    func start(_ draft: DashboardBuildDraft) {
        guard !deleting(draft.source.item) else { return }
        if let row = draft.retryOf {
            guard retries[row.id] == nil || retries[row.id] == .stale else { return }
            guard reviewed(draft, for: row) else {
                retries[row.id] = .stale
                return
            }
        }
        guard draft.canStart, let commands else { return }
        if case .starting? = builds[draft.source.item] { return }
        let askID = draft.askID
        let hostID = draft.source.hostID
        guard let previous = draft.projects.first(where: { $0.projectID.utf8.elementsEqual(draft.projectID.utf8) }),
              let agent = draft.agents.first(where: { $0.agentID.utf8.elementsEqual(draft.agentID.utf8) }),
              let launch = AgentKinds.launchFingerprint(agent) else { return }
        let destination: Destination = (ReviewedProject(previous), draft.retryTarget?.machine.map { Data($0.welcome.utf8) },
                                        launch, draft.legacyAgents)
        if let retry = draft.retryOf {
            retryProjects[retry.id] = destination
        } else {
            guard commands.isReady(hostID), commands.connectionID(hostID) == draft.connection,
                  let target = draft.retryTarget, retryTarget(hostID, commands: commands) == target,
                  let work = work(on: hostID),
                  reviewedProject(draft.projectID, agent: draft.agentID, destination: destination, in: work) != nil else {
                builds[draft.source.item] = .failed("The Mac, project or agent changed. Reopen Build it.")
                return
            }
        }
        defaults.set(draft.projectID, forKey: Self.projectKey(hostID))
        defaults.set(draft.agentID, forKey: Self.agentKey(hostID))
        let project = draft.project(draft.projectID)
        let choices = chatChoices(draft.agentID, hostID)
        var start = BNStartBuild()
        start.askID = askID
        switch draft.source.source {
        case .idea(let id): start.ideaID = id
        case .xPost(let id): start.xPostID = id
        }
        start.projectID = draft.projectID
        start.agent = draft.agentID
        start.model = choices.model
        start.effort = choices.effort
        start.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        send(start, source: draft.source, project: project, retry: draft.retryOf, commands: commands,
             target: draft.retryTarget, destination: destination)
    }

    private static func confirms(_ start: BNStartBuild, _ ask: BNAsk) -> Bool {
        guard ask.askID == start.askID, ask.projectID == start.projectID, ask.agent == start.agent,
              !ask.sourceID.isEmpty else { return false }
        switch ask.door {
        case "x_post": return ask.sourceID == start.xPostID
        case "idea": return ask.sourceID == start.ideaID
        default: return false
        }
    }

    private func deleting(_ item: DashboardIdeasItem.ID) -> Bool {
        guard case .idea(let key) = item, let dashboard else { return false }
        return DashboardIdeas.existing(dashboard)?.deleting == key
    }

    private func send(
        _ start: BNStartBuild, source: DashboardBuildSource, project: String, retry: DashboardAskRow?,
        commands: DashboardCommands, target: DashboardRetryTarget?, destination: Destination
    ) {
        let item = source.item
        guard !deleting(item) else { return }
        let hostID = source.hostID
        let askID = start.askID
        if case .starting? = builds[item] { return }
        if let retry {
            retries[retry.id] = .sending
        }
        receipts[item] = nil
        if opening?.receipt.source == item { opening = nil }
        let connection = commands.connectionID(hostID)
        let generation = dashboard?.registeredApp()?.dashboardGeneration(hostID)
        builds[item] = .starting(project: project)
        let finish: @MainActor (DashboardCommands.Answer) -> Void = { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.ask(let ask)) where ask.askID == askID && (retry == nil || Self.confirms(start, ask)):
                if let retry {
                    self.retryProjects[retry.id] = nil
                    self.retries[retry.id] = .sent
                }
                if Self.confirms(start, ask), ask.createdMs > 0,
                   ask.state == "starting" || ask.state == "started" {
                    let receipt = DashboardBuildReceipt(
                        source: item, askID: askID, created: ask.createdMs, project: start.projectID,
                        projectCreated: destination.project.created, agent: start.agent, workspace: ask.workspaceID,
                        chat: ask.chatID, connection: connection, generation: generation)
                    self.receipts[item] = (receipt, destination)
                }
                self.builds[item] = ask.state == "failed" ? .failed(PairSheetModel.shown(ask.problem)) : .started(project: project)
                if self.lists.asked { self.refresh(again: true) }
            case .success:
                if let retry { self.retries[retry.id] = .unconfirmed(start, DashboardCommandFailure.unexpected.text) }
                self.builds[item] = .failed(DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                let reason = PairSheetModel.shown(failure.text)
                if let retry { self.retries[retry.id] = .unconfirmed(start, reason) }
                self.builds[item] = .failed(reason)
            }
        }
        guard commands.liveWork != nil else {
            commands.send(hostID, .startBuild(start), finish)
            return
        }
        let changed = DashboardCommandFailure("The Mac, project or agent changed. Check Asks.")
        guard let target, let machine = target.machine else { return finish(.failure(changed)) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            @MainActor func current() -> Bool {
                guard let active = self.commands, active.isReady(hostID),
                      self.retryTarget(hostID, commands: active) == target, !self.deleting(item),
                      let work = self.work(on: hostID) else { return false }
                return self.reviewedProject(start.projectID, agent: start.agent, destination: destination, in: work) != nil
            }
            // The Dashboard counts welcomes. Only the connection can identify the socket for this command.
            guard let live = await machine.connection.chatActionGeneration, current() else { return finish(.failure(changed)) }
            if let retry, self.live(retry) == nil { return finish(.failure(changed)) }
            do {
                let reply = try await machine.connection.runReviewedBuild(start, generation: live, expectedHostID: machine.welcome)
                guard current() else { return finish(.failure(changed)) }
                switch reply.result {
                case .ask(let ask) where Self.confirms(start, ask): finish(.success(.ask(ask)))
                case .error(let error): finish(.failure(DashboardCommandFailure("The Mac refused the build (\(error.code)). Check Asks.")))
                default: finish(.failure(.unexpected))
                }
            } catch {
                finish(.failure(DashboardCommandFailure(AppModel.text(of: error))))
            }
        }
    }

    func receipt(for item: DashboardIdeasItem.ID) -> DashboardBuildReceipt.Action? {
        let host = item.key.hostID
        guard let dashboard, case .started? = builds[item], let receipt = receipts[item]?.identity,
              let ideas = DashboardIdeas.existing(dashboard), let commands,
              let original = ideas.frontItem, original.id == item else { return nil }
        let placement = ideas.placement
        let visit = ideas.buildVisit
        let front = dashboard.forward
        let app = dashboard.appGeneration
        let selected = opening?.receipt == receipt && opening?.visit == visit
        @MainActor func current() -> Bool {
            guard let active = self.commands, dashboard.appGeneration == app, dashboard.forward == front,
                  ideas.buildVisit == visit, ideas.placement == placement, ideas.canOpenBuild,
                  let saved = self.receipts[item], saved.identity == receipt, ideas.frontItem == original, !self.deleting(item),
                  active.connectionID(host) == receipt.connection,
                  dashboard.registeredApp()?.dashboardGeneration(host) == receipt.generation,
                  active.isReady(host), let work = self.work(on: host) else { return false }
            guard let target = self.retryTarget(host, commands: active),
                  target.machine.map({ Data($0.welcome.utf8) }) == saved.destination.machine,
                  self.reviewedProject(receipt.project, agent: receipt.agent, destination: saved.destination, in: work) != nil,
                  receipt.acceptsWorkspace(in: work) else {
                self.receipts[item] = nil
                return false
            }
            return true
        }
        let check = selected && opening?.checking == true
        let message = selected ? opening?.message : nil
        return .init(checking: check, message: message, open: { [weak self] in
            guard let self, receipts[item]?.identity == receipt, ideas.buildVisit == visit,
                  opening?.receipt != receipt || opening?.visit != visit || opening?.checking != true else { return }
            let id = UUID()
            opening = (receipt, visit, id, true, nil)
            guard current() else {
                opening = (receipt, visit, id, false, "The Mac, project or agent changed. Check Asks.")
                return
            }
            let finish: @MainActor (DashboardCommands.Answer) -> Void = { [weak self] result in
                guard let self, opening?.id == id else { return }
                guard current() else { opening = nil; return }
                let problem: String?
                switch result {
                case .success(.asks(let list)):
                    problem = openBuild(receipt, in: list, dashboard: dashboard)
                case .success: problem = "Unexpected answer. Check Asks."
                case .failure(let error):
                    Logger(subsystem: "com.marclamy.bastion", category: "ideas")
                        .error("Build chat check failed: \(error.text, privacy: .private)")
                    problem = "Couldn’t check the chat. Open Asks."
                }
                if opening?.id == id {
                    opening = receipts[item].map { ($0.identity, visit, id, false, problem) }
                }
            }
            if dashboard.isFixture {
                commands.send(host, .listAsks(BNListAsks()), finish)
                return
            }
            Task { @MainActor in
                do {
                    guard let app = dashboard.registeredApp() else { throw ConnectionError.stopped }
                    let list = try await receipt.lookup(in: app) {
                        self.opening?.id == id && current()
                    }
                    finish(.success(.asks(list)))
                } catch {
                    finish(.failure(DashboardCommandFailure(AppModel.text(of: error))))
                }
            }
        }, leave: { [weak self] in
            if self?.opening?.receipt == receipt, self?.opening?.visit == visit { self?.opening = nil }
        })
    }

    private func openBuild(_ receipt: DashboardBuildReceipt, in list: BNAsks, dashboard: DashboardModel) -> String? {
        let host = receipt.source.key.hostID
        let records = list.asks.filter { $0.askID == receipt.askID }
        let unavailable = "The chat isn’t available. Check Asks."
        guard records.count == 1, let ask = records.first, receipt.matches(ask) else { return unavailable }
        if ask.state == "starting" { return "Still starting. Click Open chat again in a moment or check Asks." }
        guard ask.state == "started", !ask.workspaceID.isEmpty, !ask.chatID.isEmpty, let work = work(on: host) else { return unavailable }
        var bound = receipt
        bound.workspace = ask.workspaceID
        bound.chat = ask.chatID
        guard bound.acceptsWorkspace(in: work) else {
            receipts[receipt.source] = nil
            return unavailable
        }
        // The completed Ask can arrive before the new workspace's first chat.
        // Remember that pair only when no local record contradicts it.
        let space = work.workspaces.first { $0.workspaceID == ask.workspaceID }
        let matches = work.chats.filter { $0.chatID == ask.chatID }
        if matches.isEmpty && !work.chats.contains(where: { $0.workspaceID == ask.workspaceID }) {
            bound.workspaceCreated = space?.createdMs
            receipts[receipt.source]?.identity = bound
            return "The chat is still arriving. Click Open chat again in a moment or check Asks."
        }
        let row = DashboardAskRow(id: .init(hostID: host, id: ask.askID), ask: ask)
        guard let space, matches.count == 1, let record = matches.first,
              record.chatID.utf8.elementsEqual(ask.chatID.utf8), record.workspaceID.utf8.elementsEqual(ask.workspaceID.utf8),
              record.agent.utf8.elementsEqual(receipt.agent.utf8), record.parentChatID.isEmpty,
              case .workspace(_, _, let chat?) = became(row), let target = dashboard.destination(for: chat),
              target.workspaceCreated == space.createdMs, target.matches(record),
              target.parent.isEmpty, target.project.projectID.utf8.elementsEqual(receipt.project.utf8),
              target.projectCreated == receipt.projectCreated, target.kind.utf8.elementsEqual(receipt.agent.utf8),
              target.shown.chatID.utf8.elementsEqual(ask.chatID.utf8),
              target.shown.workspaceID.utf8.elementsEqual(ask.workspaceID.utf8),
              let (_, _, live, _) = dashboard.currentAgent(chat, target: target) else { return unavailable }
        openChat(live)
        return nil
    }

    /// The Asks page, from "Started in …".
    func openAsks() {
        dashboard?.page = .asks
    }

    // MARK: Asks

    /// Reads the asks of every connected host. A visit does nothing while a read is on its way; Refresh starts anew.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if lists.isLoading && !again { return }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        for hostID in ask {
            commands.send(hostID, .listAsks(BNListAsks())) { [weak self] answer in
                guard let self else { return }
                let asks = answer.flatMap { result -> Result<[BNAsk], DashboardCommandFailure> in
                    if case .asks(let list) = result { return .success(list.asks) }
                    return .failure(.unexpected)
                }
                guard self.lists.take(hostID, read: number, asks), case .success(let rows) = asks else { return }
                // A refresh can settle a lost reply without sending a command again.
                for (id, state) in self.retries where id.hostID == hostID {
                    if case .unconfirmed(let start, _) = state, rows.contains(where: { Self.confirms(start, $0) }) {
                        self.retryProjects[id] = nil
                        self.retries[id] = .sent
                    }
                }
            }
        }
    }

    /// Every ask, newest first.
    var rows: [DashboardAskRow] {
        lists.all.map { DashboardAskRow(id: DashboardRowKey(hostID: $0.hostID, id: $0.item.askID), ask: $0.item) }
            .sorted { ($0.ask.createdMs, $0.id.id) > ($1.ask.createdMs, $1.id.id) }
    }

    /// What an ask became: its workspace on its host as the app knows it, and its chat.
    func became(_ row: DashboardAskRow) -> DashboardAskBecame {
        switch row.ask.state {
        case "starting": return .starting
        case "failed": return .failed(PairSheetModel.shown(row.ask.problem).isEmpty ? "the host gave no cause" : PairSheetModel.shown(row.ask.problem))
        default: break
        }
        let hostID = row.id.hostID
        guard let work = work(on: hostID), !row.ask.workspaceID.isEmpty, !row.ask.projectID.isEmpty else { return .gone }
        let spaces = work.workspaces.filter { $0.workspaceID == row.ask.workspaceID }
        guard spaces.count == 1, let workspace = spaces.first, workspace.projectID == row.ask.projectID else { return .gone }
        let matches = dashboard?.state.all.filter { $0.id == row.ask.chatID && $0.hostID == hostID } ?? []
        let chat: DashboardAgent?
        if row.ask.state == "started", !row.ask.chatID.isEmpty, workspace.state == .ready, workspace.archivedMs == 0,
            workspace.moveID.isEmpty, workspace.movedToHostID.isEmpty, matches.count == 1,
            let match = matches.first, match.workspaceID == workspace.workspaceID,
            commands?.isReady(hostID) == true, !lists.waiting.contains(hostID), lists.errors[hostID] == nil
        {
            chat = match
        } else {
            chat = nil
        }
        return .workspace(name: PairSheetModel.shown(workspace.label), stage: Self.stage(workspace, chat: chat), chat: chat)
    }

    /// Where a workspace is: its setup, its archive or its move; ready, what its agent does.
    static func stage(_ workspace: BNWorkspace, chat: DashboardAgent?) -> String {
        switch workspace.state {
        case .creating: return "Setting up"
        case .failed: return "Setup failed"
        case .archiving, .archived: return "Archived"
        case .restoring: return "Restoring"
        case .moving, .moved: return "Moved"
        case .ready, .unspecified, .UNRECOGNIZED: return chat?.status.word ?? "Ready"
        }
    }

    /// The name of a project of an ask's host.
    func project(_ row: DashboardAskRow) -> String {
        let projects = commands?.hosts().first { $0.chip.id == row.id.hostID }?.work.projects ?? []
        return projects.first { $0.projectID == row.ask.projectID }.map { PairSheetModel.shown($0.name) } ?? "A removed project"
    }

    /// The agent of an ask, as its host's registry names it.
    func agent(_ row: DashboardAskRow) -> String {
        let id = row.ask.agent.isEmpty ? "claude" : row.ask.agent
        let registry = commands?.hosts().first { $0.chip.id == row.id.hostID }?.work.agents ?? []
        return registry.first { $0.agentID == id }.map(Self.agentName) ?? AgentKinds.name(ofAgent: id, in: registry)
    }

    /// The name of a host the app knows.
    func hostName(_ hostID: String) -> String {
        commands?.hosts().first { $0.chip.id == hostID }?.chip.name ?? lists.names[hostID] ?? "A Mac"
    }

    /// Opens the item an ask came from on the Ideas page.
    func openSource(_ row: DashboardAskRow) {
        guard let dashboard else { return }
        let ideas = DashboardIdeas.of(dashboard)
        switch row.item {
        case .idea(let key): ideas.show(key)
        case .post(let key): ideas.showPost(key)
        }
        dashboard.page = .ideas
    }

    /// A refresh or a new connection can replace the record behind an open row.
    func openAction(for row: DashboardAskRow, chat: DashboardAgent?) -> (@MainActor () -> Void)? {
        let host = row.id.hostID
        guard let dashboard, let chat, let target = dashboard.destination(for: chat),
              target.project.projectID == row.ask.projectID, target.parent.isEmpty,
              !row.id.id.isEmpty, row.ask.askID == row.id.id,
              lists.lists[host]?.filter({ $0.askID == row.id.id }) == [row.ask] else { return nil }
        let forward = dashboard.forward
        let generation = dashboard.appGeneration
        let placement = dashboard.owner?.dashboard?.placement
        let read = lists.read
        return { [weak self, weak dashboard] in
            guard let self, let dashboard, dashboard.page == .asks, dashboard.forward == forward,
                  dashboard.appGeneration == generation, dashboard.owner?.dashboard?.placement == placement,
                  lists.read == read, lists.lists[host]?.filter({ $0.askID == row.id.id }) == [row.ask],
                  case .workspace(_, _, let current?) = became(row), dashboard.destination(for: current) == target,
                  let (_, _, live, _) = dashboard.currentAgent(current, target: target) else { return }
            openChat(live)
        }
    }

    /// Opens the chat of an ask in its workspace.
    func openChat(_ chat: DashboardAgent) {
        dashboard?.openChat(chat)
    }
}
