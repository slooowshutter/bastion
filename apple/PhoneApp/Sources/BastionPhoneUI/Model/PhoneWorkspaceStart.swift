import BastionKit
import Foundation
import Observation

/// Keep the pairing, project and connection which the owner actually chose.
struct PhoneWorkspaceProject: Equatable, Identifiable {
    struct ID: Hashable {
        let recordID: String
        let pairedID: String
        let deviceID: String
        let projectID: String
        let organizationID: String
        let createdMs: UInt64
        // Git can distinguish paths that Swift compares as the same Unicode string.
        let origin: Data
    }

    let id: ID
    let choice: PhoneProject
    let project: BNProject
    let connection: ObjectIdentifier
    let generation: Int

    @MainActor init?(_ choice: PhoneProject, model: PhoneModel) {
        let hosts = model.hosts.filter { $0.id == choice.recordID }
        guard !choice.recordID.isEmpty, !choice.projectID.isEmpty, hosts.count == 1, let host = hosts.first,
            host.state == .ready, host.row == nil, !host.catchingUp,
            let paired = host.record.firstHostID, !paired.isEmpty,
            choice.machine == PhoneRoot.machine(of: host.record),
            let connection = model.connection(ofRecord: host.id)
        else { return nil }
        let projects = host.work.projects.filter { $0.projectID == choice.projectID }
        guard projects.count == 1, let project = projects.first, project.kind == .git, !project.chief,
            project.name == choice.name else { return nil }
        id = ID(recordID: host.id, pairedID: paired, deviceID: host.record.deviceID,
                projectID: project.projectID, organizationID: project.organizationID,
                createdMs: project.createdMs, origin: Data(project.originURL.utf8))
        self.choice = choice
        self.project = project
        self.connection = ObjectIdentifier(connection)
        generation = model.modelListsConnection[host.id, default: 0]
    }

    @MainActor func current(_ model: PhoneModel) -> PhoneHost? {
        guard Self(choice, model: model) == self else { return nil }
        return model.hosts.first { $0.id == id.recordID }
    }
}

extension PhoneProject {
    @MainActor func workspaceLabel(in projects: [PhoneProject], model: PhoneModel?) -> String {
        func numbered(_ text: String, id: String, among ids: [String]) -> String {
            let peers = Set(ids).sorted()
            guard peers.count > 1, let index = peers.firstIndex(of: id) else { return text }
            return "\(text) (\(index + 1))"
        }
        let mac: String
        if let model {
            mac = PhoneArchiveActions.live(model).machine(recordID, named: machine.name)
        } else {
            // The standalone list has no paired addresses. Count each Mac once, independent of row order.
            let records = projects.filter { $0.machine.name == machine.name }.map(\.recordID)
            mac = numbered(machine.name, id: recordID, among: records)
        }
        let ids = projects.filter { $0.recordID == recordID && $0.name == name }.map(\.projectID)
        return "\(numbered(name, id: projectID, among: ids)) · \(mac)"
    }
}

/// One explicit Create. Home keeps unsubmitted drafts in memory between presentations.
@MainActor @Observable
final class PhoneWorkspaceStart {
    enum Phase {
        case editing, creating, settingUp, creatingChat, waitingForChat, sending, sent, stopped
    }

    let model: PhoneModel
    private(set) var target: PhoneWorkspaceProject?
    private(set) var filter: Mac?
    private(set) var phase = Phase.editing
    private(set) var failure: String?
    private(set) var loading = false
    private(set) var modelNotice: String?
    private(set) var workspace: BNWorkspace?
    private(set) var chat: BNChat?
    var draft = ""
    var choice: NewChatModel?

    private var generation: Int?
    @ObservationIgnored private var drafts: [PhoneWorkspaceProject.ID: String] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    init(model: PhoneModel) {
        self.model = model
    }

    var projects: [PhoneWorkspaceProject] {
        PhoneRoot.projects(of: model.hosts).compactMap { PhoneWorkspaceProject($0, model: model) }
    }

    func projectLabel(_ target: PhoneWorkspaceProject, in projects: [PhoneWorkspaceProject]) -> String {
        target.choice.workspaceLabel(in: projects.map(\.choice), model: model)
    }

    struct Mac: Identifiable, Equatable {
        let id: String
        let label: String
        let connection: ObjectIdentifier
        let generation: Int
        let pairedID: String
        let deviceID: String
    }

    func machines(in projects: [PhoneWorkspaceProject]) -> [Mac] {
        let labels = PhoneArchiveActions.live(model)
        var seen = Set<String>()
        return projects.compactMap { project in
            let id = project.id
            guard seen.insert(id.recordID).inserted else { return nil }
            return Mac(id: id.recordID, label: labels.machine(id.recordID, named: project.choice.machine.name),
                       connection: project.connection, generation: project.generation,
                       pairedID: id.pairedID, deviceID: id.deviceID)
        }
    }

    func applyInitialMachine() {
        guard phase == .editing, target == nil, filter == nil, draft.isEmpty, drafts.values.allSatisfy(\.isEmpty),
              let preferred = PhoneWorkspaceMachineDefault(model)?.selected else { return }
        let source = preferred.link.source
        let options = machines(in: projects)
        guard options.count > 1, let mac = options.first(where: { $0.id == source.recordID }),
              mac.connection == source.connection, mac.generation == source.generation,
              mac.pairedID == source.hostID, mac.deviceID == preferred.link.device else { return }
        filter = mac
    }

    func filterProjects(on mac: Mac?) {
        guard phase == .editing else { return }
        if let mac {
            let options = machines(in: projects)
            guard options.count > 1, options.contains(mac) else { return }
        }
        filter = mac
    }

    var hidesTarget: Bool {
        guard let filter, let target else { return false }
        return target.id.recordID != filter.id
    }

    func visibleProjects(in projects: [PhoneWorkspaceProject]) -> [PhoneWorkspaceProject] {
        guard let filter else { return projects }
        guard machines(in: projects).contains(filter) else { return [] }
        return projects.filter { $0.id.recordID == filter.id }
    }

    func projectTitle(_ project: PhoneWorkspaceProject, in projects: [PhoneWorkspaceProject]) -> String {
        let label = projectLabel(project, in: projects)
        let text = project.id == target?.id ? draft : drafts[project.id] ?? ""
        return text.allSatisfy(\.isWhitespace) ? label : "\(label) · Draft"
    }

    func choose(_ project: PhoneWorkspaceProject, titled title: String, on mac: Mac?) {
        let current = projects
        guard filter == mac, visibleProjects(in: current).contains(project),
              projectTitle(project, in: current) == title else { return }
        select(project)
    }

    var busy: Bool { phase != .editing && phase != .stopped && phase != .sent }

    var destination: PhoneGitKey? {
        guard phase == .sent || phase == .stopped, let target, let workspace, let host = target.current(model) else { return nil }
        let rows = host.work.workspaces.filter { $0.workspaceID == workspace.workspaceID }
        guard rows.count == 1, let space = rows.first, space.projectID == target.id.projectID,
            space.createdMs == workspace.createdMs, space.state == .ready || space.state == .failed,
            workspace.name.isEmpty || workspace.name == space.name, workspace.branch.isEmpty || workspace.branch == space.branch
        else { return nil }
        if let chat {
            let listed = host.work.chats.filter { $0.chatID == chat.chatID }
            guard listed.count == 1, listed.first?.workspaceID == space.workspaceID, listed.first?.createdMs == chat.createdMs else { return nil }
        }
        return PhoneGitKey(recordID: host.id, workspaceID: space.workspaceID)
    }

    func select(_ project: PhoneWorkspaceProject) {
        guard phase == .editing, project.current(model) != nil, target != project else { return }
        if let target { drafts[target.id] = draft }
        draft = drafts[project.id] ?? ""
        target = project
        failure = nil
        choice = nil
        generation = nil
        loading = true
        modelNotice = nil
    }

    var models: [NewChatModel] {
        guard let target, let host = target.current(model) else { return [] }
        var lists: [String: BNModelList] = [:]
        for agent in host.work.agents where Self.entryList(agent) && model.modelLists.isFresh(host: host.id, agent: agent.agentID) {
            lists[agent.agentID] = model.modelLists.list(host: host.id, agent: agent.agentID)
        }
        return NewChatModel.choices(agents: host.work.agents, lists: lists)
    }

    // Providers name their models in the registry. ACP lists require an existing chat.
    private static func entryList(_ agent: BNAgent) -> Bool {
        !agent.hasModelProvider && (agent.kind == .claude || agent.kind == .codex)
    }

    func loadModels() async {
        guard let target, let host = target.current(model), let link = model.connection(ofRecord: host.id) else { return }
        defer { if self.target == target && !Task.isCancelled { loading = false } }
        guard let ready = await link.chatActionGeneration else { return }
        for agent in AgentChoices.ordered(host.work.agents) where Self.entryList(agent) {
            guard self.target == target, target.current(model) != nil, !Task.isCancelled else { return }
            if model.modelLists.isFresh(host: host.id, agent: agent.agentID) { continue }
            do {
                _ = try await model.agentList(agent, on: host.id, connection: link)
            } catch {
                guard self.target == target, !Task.isCancelled else { return }
                modelNotice = "\(AgentKinds.name(of: agent)) models unavailable. \(model.failure(error, on: host.id).message)"
            }
        }
        guard self.target == target, target.current(model) != nil, !Task.isCancelled else { return }
        generation = ready
        let options = models
        if let saved = model.defaultNewChatModel {
            choice = options.first { $0.agent == saved.agent && $0.model == saved.model }
        }
        if choice == nil { choice = options.first }
    }

    var draftProblem: String? {
        guard let target else { return nil }
        if target.current(model) == nil { return "The Mac or project changed. Select a connected project again." }
        if hidesTarget { return "Your selection is outside this filter. Choose a project or show all Macs to continue." }
        if draft.utf8.count > Limits.promptTextMaxBytes { return "Shorten your first message before creating the workspace." }
        return nil
    }

    var canReview: Bool {
        phase == .editing && target != nil && draftProblem == nil && !draft.allSatisfy(\.isWhitespace)
    }

    /// A completed or uncertain attempt cannot be submitted again. Keep drafts
    /// for the other projects the owner visited before pressing Create.
    func nextHomeStart() -> PhoneWorkspaceStart {
        guard phase == .stopped || phase == .sent else { return self }
        let next = PhoneWorkspaceStart(model: model)
        next.drafts = drafts
        if let target { next.drafts[target.id] = nil }
        return next
    }

    var validation: String? {
        guard target != nil else { return nil }
        if let draftProblem { return draftProblem }
        if loading { return nil }
        if generation == nil { return "The Mac is not ready. Select a connected project again." }
        if choice.map({ !models.contains($0) }) ?? !models.isEmpty { return "Choose a model available on this Mac." }
        return nil
    }

    var canCreate: Bool {
        phase == .editing && target != nil && !loading && validation == nil && !draft.allSatisfy(\.isWhitespace)
    }

    func create() {
        guard canCreate, let target, let generation, let host = target.current(model),
            let link = model.connection(ofRecord: host.id) else { return }
        phase = .creating
        failure = nil
        let knownSpaces = Set(host.work.workspaces.map(\.workspaceID))
        let knownChats = Set(host.work.chats.map(\.chatID))
        let choice = choice
        let draft = draft
        task = Task {
            defer { task = nil }
            do {
                try await run(target, link, generation, knownSpaces, knownChats, choice, draft)
                try Task.checkCancellation()
                phase = .sent
            } catch {
                guard phase != .stopped else { return }
                if let reason = error as? PhoneCreateError {
                    failure = reason.message
                } else if let refusal = error as? CommandError {
                    failure = "The Mac refused this step. \(refusal.message)"
                } else {
                    failure = interrupted
                }
                phase = .stopped
            }
        }
    }

    private var interrupted: String {
        switch phase {
        case .creating: "Creation was not confirmed. Check the Mac before creating another workspace. Your message was not sent."
        case .sending: "Delivery was not confirmed. Check the chat before sending again."
        default: "Stopped before sending your message. Check the workspace on the Mac."
        }
    }

    func stop() {
        guard busy else { return }
        failure = interrupted
        phase = .stopped
        task?.cancel()
    }

    static let changed = PhoneCreateError(message: "The Mac, project or workspace changed. Your message was not sent.")

    private func checkedHost(_ target: PhoneWorkspaceProject, _ selected: NewChatModel?) throws -> PhoneHost {
        try Task.checkCancellation()
        guard let host = target.current(model), target == self.target, selected == choice, validation == nil else { throw Self.changed }
        return host
    }

    /// The command reply and host stream can arrive in either order. Wake only
    /// on a host change or cancellation, and re-check the snapshot on each wake.
    private func waitForHost<T>(_ read: () throws -> T?) async throws -> T {
        while true {
            try Task.checkCancellation()
            let signal = AsyncStream<Void>.makeStream()
            let result = withObservationTracking {
                Result { try read() }
            } onChange: {
                signal.continuation.finish()
            }
            if let value = try result.get() { return value }
            for await _ in signal.stream {}
        }
    }

    static func confirmed(_ expected: BNWorkspace, in host: PhoneHost) throws -> BNWorkspace? {
        let rows = host.work.workspaces.filter { $0.workspaceID == expected.workspaceID }
        guard let row = rows.first else { return nil }
        guard rows.count == 1, !host.work.isChiefWorkspace(row.workspaceID), row.projectID == expected.projectID,
            row.createdMs == expected.createdMs,
            expected.name.isEmpty || row.name == expected.name,
            expected.branch.isEmpty || row.branch == expected.branch
        else { throw changed }
        switch row.state {
        case .creating: return row
        case .ready where !row.name.isEmpty && !row.branch.isEmpty: return row
        case .failed: throw PhoneCreateError(message: "Setup failed. \(row.error.message) Your message was not sent.")
        default: throw changed
        }
    }

    static func firstChat(_ expected: BNChat, in host: PhoneHost) throws -> BNChat? {
        let rows = host.work.chats.filter { $0.workspaceID == expected.workspaceID || $0.chatID == expected.chatID }
        guard let chat = rows.first else { return nil }
        guard rows.count == 1, chat == expected, !chat.chatID.isEmpty, chat.parentChatID.isEmpty,
            chat.state == .idle || chat.state == .exited, chat.lastSeq == 0, chat.queued == 0, chat.pendingApprovals == 0,
            chat.nativeSessionID.isEmpty, chat.title.isEmpty, !chat.hasRetry
        else { throw changed }
        return chat
    }

    private func run(
        _ target: PhoneWorkspaceProject, _ link: Connection, _ generation: Int,
        _ knownSpaces: Set<String>, _ knownChats: Set<String>, _ selected: NewChatModel?, _ text: String
    ) async throws {
        func host() throws -> PhoneHost { try checkedHost(target, selected) }
        func request(_ body: BNCommand.OneOf_Body) async throws -> BNCommandResult.OneOf_Result? {
            let answer = try await link.runWorkspaceStart(body, generation: generation)
            try Task.checkCancellation()
            if case .error(let error) = answer.result { throw CommandError(code: error.code, message: error.message) }
            return answer.result
        }

        _ = try host()
        var create = BNCreateWorkspace()
        create.projectID = target.id.projectID
        guard case .workspace(let made) = try await request(.createWorkspace(create)),
            !made.workspaceID.isEmpty, !knownSpaces.contains(made.workspaceID), made.projectID == target.id.projectID,
            made.state == .creating || made.state == .ready else { throw PhoneCreateError(message: interrupted) }
        workspace = made
        phase = .settingUp
        var observed: BNWorkspace?
        let ready: BNWorkspace = try await waitForHost {
            let current = try host()
            guard let listed = try Self.confirmed(observed ?? made, in: current) else {
                if observed != nil { throw Self.changed }
                return nil
            }
            observed = listed
            self.workspace = listed
            return listed.state == .ready ? listed : nil
        }
        let current = try host()
        guard try Self.confirmed(ready, in: current)?.state == .ready,
            !current.work.chats.contains(where: { $0.workspaceID == ready.workspaceID })
        else { throw Self.changed }
        phase = .creatingChat
        var createChat = BNCreateChat()
        createChat.workspaceID = ready.workspaceID
        createChat.agent = selected?.agent ?? ""
        createChat.model = selected?.model ?? ""
        guard case .chat(let first) = try await request(.createChat(createChat)), first.workspaceID == ready.workspaceID,
            !first.chatID.isEmpty, !knownChats.contains(first.chatID),
            AgentKinds.orClaude(first.agent) == AgentKinds.orClaude(createChat.agent), first.model == createChat.model
        else { throw Self.changed }
        phase = .waitingForChat
        func firstOnMac() throws -> BNChat? {
            let current = try host()
            guard try Self.confirmed(ready, in: current)?.state == .ready else { throw Self.changed }
            return try Self.firstChat(first, in: current)
        }
        chat = try await waitForHost(firstOnMac)
        guard try firstOnMac() != nil else { throw Self.changed }
        phase = .sending
        var send = BNSendPrompt()
        send.chatID = first.chatID
        send.promptID = BastionID.make()
        var block = BNPromptBlock()
        block.text = text
        send.blocks = [block]
        guard case .prompt(let status) = try await request(.sendPrompt(send)), status.promptID == send.promptID,
            status.state == .accepted || status.state == .delivered else { throw PhoneCreateError(message: interrupted) }
    }
}
