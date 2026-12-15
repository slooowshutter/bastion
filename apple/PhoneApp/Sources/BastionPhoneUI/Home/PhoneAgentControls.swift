import BastionKit
import SwiftUI

/// The host compares the complete snapshot with the live chat under its turn lock.
struct PhoneAgentTurn: Equatable {
    let source: PhoneDrawerGroups
    let generation: Int
    let expected: BNChat
    let retry: PhoneAgentRetry?
    let workspace: String
    private let project: String
    let projectCreated: UInt64
    let organization: String
    let agentKind: Int?
    private let branch: String
    private let workspaceCreated: UInt64

    var ref: PhoneChatRef { PhoneChatRef(recordID: source.recordID, chatID: expected.chatID) }

    var request: BNCheckedChatAction {
        var request = BNCheckedChatAction()
        request.expected = expected
        if retry != nil {
            request.retry.chatID = expected.chatID
        } else {
            request.interrupt.chatID = expected.chatID
            request.interrupt.cancelQueued = false
        }
        return request
    }

    @MainActor
    init?(_ row: PhoneDrawerRow, chat: PhoneDrawerChat, host: PhoneHost, source: PhoneDrawerGroups, generation: Int, retry: PhoneAgentRetry? = nil) {
        guard row.fromSyncedHost, !row.recordID.isEmpty, !row.workspace.id.isEmpty, !row.projectID.isEmpty,
              host.id == row.recordID, host.state == .ready, host.row == nil, !host.catchingUp,
              source.current, source.connectionID != nil, source.recordID == host.id,
              source.hostID?.isEmpty == false, source.hostID == host.record.firstHostID, source.epoch == host.host.epoch,
              chat.parentID.isEmpty, !chat.id.isEmpty else { return nil }
        let spaces = host.work.workspaces.filter { $0.workspaceID == row.workspace.id }
        let projects = host.work.projects.filter { $0.projectID == row.projectID }
        let chats = host.work.chats.filter { $0.chatID == chat.id }
        guard spaces.count == 1, let space = spaces.first, space.state == .ready, space.projectID == row.projectID,
              space.createdMs == UInt64(exactly: row.workspace.created), space.label == row.workspace.name,
              space.branch == row.workspace.branch, !host.work.isChiefWorkspace(space.workspaceID),
              projects.count == 1, let project = projects.first, !project.chief,
              chats.count == 1, let record = chats.first, record.workspaceID == space.workspaceID, record.parentChatID.isEmpty,
              record.createdMs == chat.createdMs, record.activeMs == chat.activeMs,
              record.agent.utf8.elementsEqual(chat.agentID.utf8),
              (record.title.isEmpty ? "New chat" : record.title) == chat.title,
              record.lastSeq > 0, record.pendingApprovals == 0 else { return nil }
        let matches = host.work.agents.filter { $0.agentID == record.agent }
        guard matches.count <= 1 else { return nil }
        var expected = record
        if let retry {
            guard chat.state != .working, chat.state != .needsYou, retry.published == record,
                  retry.source == source, retry.generation == generation else { return nil }
            expected.lastSeq = retry.sequence
        } else {
            guard chat.state == .working, record.state == .running else { return nil }
        }
        self.retry = retry
        self.source = source
        self.generation = generation
        self.expected = expected
        self.workspace = space.label
        self.project = space.projectID
        self.projectCreated = project.createdMs
        self.organization = project.organizationID
        self.agentKind = matches.first?.kind.rawValue
        self.branch = space.branch
        self.workspaceCreated = space.createdMs
    }
}

@MainActor @Observable
final class PhoneAgentControls {
    private let model: PhoneModel
    private var calls: [PhoneChatRef: Call] = [:]
    struct Acknowledgement {
        let id: PhoneAgentSetAside.ID
        var message: String
        var rejected: BNChat?

        func status(for failure: PhoneAgentSetAside) -> String? {
            guard id == failure.id, rejected == nil || rejected == failure.expected else { return nil }
            return message
        }
    }

    private var acknowledgements: [PhoneChatRef: Acknowledgement] = [:]

    private struct Call {
        let id = UUID()
        let turn: PhoneAgentTurn
        var message: String
    }

    struct Confirmation: Identifiable {
        let turn: PhoneAgentTurn
        let generation: Int
        var id: PhoneChatRef { turn.ref }
    }

    init(_ model: PhoneModel) { self.model = model }

    var chiefRoots: [PhoneChiefAgents] {
        let hosts = model.hosts
        return PhoneChiefAgents.roots(hosts, facts: model.chatFacts, now: Date()) { host in
            guard let connection = model.connection(ofRecord: host.id) else { return nil }
            return PhoneMachineLink(host.id, hosts: hosts, connection: connection,
                                    generation: model.modelListsConnection[host.id, default: 0])?.id
        }
    }

    func chiefCurrent(_ target: PhoneChiefAgents.Target) -> Bool {
        chiefRoots.contains { $0.contains(target) }
    }

    func chiefActivity(_ target: PhoneChiefAgents.Activity, now: Date, calendar: Calendar,
                       visible: @MainActor () -> Bool) async -> Result<ChiefActivity, PhoneCreateError>? {
        func current() -> Bool {
            guard !Task.isCancelled, visible(), calendar.isDate(now, inSameDayAs: Date()),
                  let latest = chiefRoots.first(where: { $0.id == target.recordID })?.activity else { return false }
            return latest == target && latest.projectID.utf8.elementsEqual(target.projectID.utf8)
                && latest.workspaceID.utf8.elementsEqual(target.workspaceID.utf8)
        }
        guard current(), let connection = model.connection(ofRecord: target.recordID),
              ObjectIdentifier(connection) == target.link.source.connection else { return nil }
        let link = target.link
        let result: Result<ChiefActivity, PhoneCreateError>
        do {
            let report = try await ChiefActivity.read(on: connection, workspaceID: target.workspaceID, createdMs: target.createdMs,
                                                      generation: link.commandGeneration, expectedHostID: link.source.hostID,
                                                      now: now, calendar: calendar)
            guard report.isCurrent(now: Date(), calendar: calendar) else { return nil }
            result = .success(report)
        } catch {
            result = .failure(.init(message: "This Mac couldn’t provide a verified activity report."))
        }
        guard current(), model.connection(ofRecord: target.recordID) === connection else { return nil }
        return result
    }

    func chiefCalls(_ target: PhoneChiefAgents.Target, visible: @MainActor () -> Bool) async -> Result<RecentToolHistory, PhoneCreateError>? {
        func valid() -> Bool { !Task.isCancelled && visible() && chiefCurrent(target) }
        guard target.canRead, valid(), let connection = model.connection(ofRecord: target.recordID),
              ObjectIdentifier(connection) == target.link.source.connection else { return nil }
        let answer: Result<RecentToolHistory, PhoneCreateError>
        do {
            answer = .success(try await connection.recentToolHistory(target.chat, generation: target.link.commandGeneration,
                                                                     expectedHostID: target.link.source.hostID))
        } catch {
            let message = (error as? CommandError)?.code == .invalidArgument
                ? "Update this Mac to check recent tool calls." : "This Mac couldn’t provide the recorded calls."
            answer = .failure(.init(message: message))
        }
        return valid() ? answer : nil
    }

    func currentDashboardRow(_ row: PhoneDrawerRow, in home: PhoneHomeValues) -> Bool {
        let hosts = model.hosts
        guard home.organizations.current(row, in: hosts), PhoneRoot.canOpenAgent(row, chatID: nil, in: hosts),
              let host = hosts.first(where: { $0.id == row.recordID }), !host.catchingUp,
              PhoneMachineRow.link(of: host) == .connected,
              let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
              space.label == row.workspace.name, space.branch == row.workspace.branch else { return false }
        guard let progress = host.work.progress[space.workspaceID] else { return row.stage == nil }
        return progress.workspaceID.utf8.elementsEqual(space.workspaceID.utf8) && progress.stage == row.stage
    }

    func details(in home: PhoneHomeValues) -> PhoneAgentDetails {
        var retries = model.previousStarts
        if let id = model.chatRecordID, let chat = model.chat?.chatID {
            retries[PhoneChatRef(recordID: id, chatID: chat)] = model.watchedRetry()
        }
        return PhoneAgentDetails(home: home, hosts: model.hosts, sources: PhoneDrawerGroups.live(model),
                                 generations: model.modelListsConnection, retries: retries, turnClock: model.turnClock(on:))
    }

    func toolAccess(_ id: PhoneAgentFamily.ID, in home: PhoneHomeValues,
                    selected: @escaping @MainActor () -> Bool) -> PhoneToolAccess.Source? {
        guard id.target.start == nil, let connection = model.connection(ofRecord: id.target.id.recordID),
              ObjectIdentifier(connection) == id.target.connection else { return nil }
        return PhoneToolAccess.Source(agent: id, connection: connection, history: { [weak model] in
            let chat = id.target.id
            guard let model, model.chatRecordID == chat.recordID, model.chat?.chatID == chat.chatID,
                  let values = PhoneRoot.chatValues(of: model, recordID: chat.recordID, workspaceID: chat.workspaceID)
            else { return nil }
            return PhoneAgentCalls(model, values: values)
        }) { [weak self] in
            guard selected(), let self else { return false }
            return PhoneAgentFamily(id.target, in: details(in: home))?.id == id
        }
    }

    func recordedTurns(_ access: PhoneToolAccess.Source) -> PhoneAgentTurnsSource? {
        guard case .agent(let agent) = access.id, agent.target.start == nil, agent.target.projectCreated > 0,
              BastionID.isValid(agent.target.id.workspaceID), BastionID.isValid(agent.target.id.chatID)
        else { return nil }
        let target = agent.target
        let connection = access.connection
        let recordID = target.id.recordID
        let active: @MainActor () -> PhoneMachineLink? = { [weak model] in
            guard let model, model.connection(ofRecord: recordID) === connection else { return nil }
            return PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                    generation: model.modelListsConnection[recordID, default: 0])
        }
        guard let link = active()?.id, link.source.hostID == target.pairing, link.epoch == target.epoch,
              link.source.connection == target.connection, link.source.generation == target.generation else { return nil }
        return PhoneAgentTurnsSource(agent: agent, machine: link, current: { [weak model] in
            // The same exact selected family as Tool access. No tool or chat read is necessary.
            guard let model, access.current(), let machine = active(), machine.id == link,
                  let chat = machine.host.work.chats.first(where: { $0.chatID == target.id.chatID }) else { return nil }
            return (chat, model.hostNow(of: recordID))
        }, query: { request in
            try await connection.agentTurns(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, callQuery: { request in
            try await connection.agentTurnCalls(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, previewQuery: { request in
            try await connection.agentTurnPreview(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, recentQuery: { chat in
            try await connection.recentToolHistory(chat, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, replyQuery: { chat in
            try await connection.chatPreview(chat, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, turnQuery: { chat in
            try await connection.recentTurnHistory(chat, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, turnClock: { [weak model] in
            var source = link.source
            source.epoch = link.epoch
            return model?.turnClock(on: source)?.host
        }, historyHeld: { [weak model] in
            guard let model else { return true }
            return model.chatRecordID == recordID && model.chat?.chatID == target.id.chatID
        })
    }

    func modelLabel(_ agent: PhoneAgentDetails.Agent) -> String {
        let label = model.modelLists.name(of: agent.modelID, agent: agent.target.chat.agent, host: agent.id.recordID)
        guard !ToolCallText.sensitive(label), !label.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0.properties.isBidiControl
        }) else { return "Unavailable" }
        return label
    }

    /// Only search labels we can show. A detail's fallback for a missing list is not a verified model.
    func treeModels(in home: PhoneHomeValues, details: PhoneAgentDetails) -> [PhoneAgentsTreeRow.ID: String] {
        guard model.presence.active else { return [:] }
        var labels: [PhoneAgentsTreeRow.ID: String] = [:]
        for (record, rows) in Dictionary(grouping: home.rows, by: \.recordID) {
            guard let (host, source, generation) = model.agentSource(on: record) else { continue }
            let chats = Dictionary(grouping: host.work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for row in rows {
                guard let group = spaces[row.workspace.id], group.count == 1, let space = group.first,
                      space.state == .ready, space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty,
                      space.movedToHostID.isEmpty, space.projectID.utf8.elementsEqual(row.projectID.utf8) else { continue }
                for agent in details.agents(row) {
                    let target = agent.target
                    guard target.generation == generation, target.connection == source.connectionID,
                          target.pairing == source.hostID, target.epoch == source.epoch,
                          target.workspaceCreated == space.createdMs, target.branch.utf8.elementsEqual(space.branch.utf8),
                          let matches = chats[agent.id.chatID], matches.count == 1, let chat = matches.first,
                          chat.chatID.utf8.elementsEqual(agent.id.chatID.utf8),
                          chat.parentChatID.utf8.elementsEqual(target.chat.parent.utf8),
                          chat.nativeSessionID.utf8.elementsEqual(target.chat.native.utf8),
                          chat.workspaceID.utf8.elementsEqual(agent.id.workspaceID.utf8), chat.createdMs == target.chat.created,
                          chat.agent.utf8.elementsEqual(target.chat.agent.utf8), chat.model.utf8.elementsEqual(agent.modelID.utf8),
                          PhoneRoot.pickerLabel(chat.model),
                          PhoneRoot.agentWithListedModel(chat, on: host, lists: model.modelLists) != nil else { continue }
                    labels[agent.id] = modelLabel(agent)
                }
            }
        }
        return labels
    }

    func action(_ agent: PhoneAgentDetails.Agent) -> (item: PhoneAgentsTreeRow, turn: PhoneAgentTurn)? {
        let identity = agent.target
        guard let item = PhoneAgentsTreeRow.tree(in: agent.row, matches: [agent.chat], folded: [:]).first,
              item.id == identity.id, let turn = target(item),
              turn.source.hostID == identity.pairing, turn.source.connectionID == identity.connection,
              turn.source.epoch == identity.epoch, turn.generation == identity.generation,
              turn.projectCreated == identity.projectCreated, turn.organization == identity.organization,
              turn.agentKind == identity.chat.kind,
              turn.source.machine == agent.machine, turn.expected.nativeSessionID == identity.chat.native,
              turn.expected.agent.utf8.elementsEqual(identity.chat.agent.utf8),
              turn.expected.queued == agent.queued, turn.expected.pendingApprovals == agent.approvals,
              turn.expected.model == agent.modelID, turn.retry.map(PhoneAgentDetails.Start.init) == identity.start
        else { return nil }
        return (item, turn)
    }

    func target(_ item: PhoneAgentsTreeRow) -> PhoneAgentTurn? {
        let row = item.workspace
        guard item.parent == nil, item.chat.parentID.isEmpty,
              let (host, source, generation) = model.agentSource(on: row.recordID) else { return nil }
        let ref = PhoneChatRef(recordID: host.id, chatID: item.chat.id)
        let retry = self.retry(for: ref)
        guard item.chat.state == .working || retry != nil else { return nil }
        return PhoneAgentTurn(row, chat: item.chat, host: host, source: source, generation: generation, retry: retry)
    }

    private func retry(for ref: PhoneChatRef) -> PhoneAgentRetry? {
        model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID
            ? model.watchedRetry() : model.previousStarts[ref]
    }

    private func published(_ turn: PhoneAgentTurn) -> Bool {
        guard let (host, source, generation) = model.agentSource(on: turn.ref.recordID),
              source == turn.source, generation == turn.generation else { return false }
        // A retry sends the latest session sequence, which can be ahead of the host snapshot.
        return host.work.chats.contains(turn.retry?.published ?? turn.expected)
    }

    func status(_ turn: PhoneAgentTurn) -> String? {
        guard let call = calls[turn.ref], call.turn == turn, published(turn),
              turn.retry == nil || retry(for: turn.ref) == turn.retry else { return nil }
        return call.message
    }

    func status(_ failure: PhoneAgentSetAside) -> String? {
        acknowledgements[failure.ref]?.status(for: failure)
    }

    func canSetAside(_ failure: PhoneAgentSetAside, access: PhoneToolAccess.Source, route: PhoneAgentApproval.Route) -> Bool {
        failure.current(in: model, access: access, route: route)
    }

    func setAside(_ failure: PhoneAgentSetAside, access: PhoneToolAccess.Source, route: PhoneAgentApproval.Route) async -> Bool {
        guard !Task.isCancelled, status(failure) == nil,
              canSetAside(failure, access: access, route: route) else { return false }
        let ref = failure.ref
        var call = Acknowledgement(id: failure.id, message: "Sending request…")
        acknowledgements[ref] = call
        do {
            try await access.connection.setFailureAside(failure.expected, generation: failure.source.commandGeneration,
                                                        expectedHostID: failure.target.pairing)
            call.message = "Waiting for the Mac to confirm."
        } catch {
            if let rejection = error as? CommandError,
               [.failedPrecondition, .staleEpoch, .notFound].contains(rejection.code) {
                call.rejected = failure.expected
            }
            call.message = PhoneAgentSetAside.failure(error)
        }
        // A receipt can arrive after a later turn's request. Never overwrite it.
        if acknowledgements[ref]?.id == failure.id { acknowledgements[ref] = call }
        return true
    }

    func prepare(_ turn: PhoneAgentTurn, item: PhoneAgentsTreeRow) async -> Confirmation? {
        guard let connection = model.connection(ofRecord: turn.ref.recordID),
              let generation = await connection.chatActionGeneration,
              !Task.isCancelled, target(item) == turn, status(turn) == nil else { return nil }
        return Confirmation(turn: turn, generation: generation)
    }

    @discardableResult
    func stop(_ confirmation: Confirmation, item: PhoneAgentsTreeRow) async -> Bool {
        guard confirmation.turn.retry == nil else { return false }
        return await perform(confirmation, item: item)
    }

    @discardableResult
    func perform(_ confirmation: Confirmation, item: PhoneAgentsTreeRow) async -> Bool {
        let turn = confirmation.turn
        guard status(turn) == nil, target(item) == turn, !Task.isCancelled,
              let connection = model.connection(ofRecord: turn.ref.recordID) else { return false }
        calls = calls.filter { published($0.value.turn) }
        let call = Call(turn: turn, message: turn.retry == nil ? "Requesting stop…" : "Requesting retry…")
        calls[turn.ref] = call
        let message: String
        do {
            try await connection.checkedChatAction(turn.request, generation: confirmation.generation)
            message = turn.retry == nil ? "Stop requested. Waiting for the Mac." : "Retry requested. Waiting for the Mac."
        } catch {
            // Host messages can contain command text. A lost reply must never cause a replay.
            message = Self.failure(error, retry: turn.retry != nil)
        }
        guard calls[turn.ref]?.id == call.id else { return true }
        if target(item) == turn { calls[turn.ref]?.message = message }
        else { calls[turn.ref] = nil }
        return true
    }

    static func failure(_ error: any Error, retry: Bool = false) -> String {
        switch (error as? CommandError)?.code {
        case .invalidArgument, .unspecified, .badFrame:
            retry ? "Update Bastion on the Mac to retry here." : "Update Bastion on the Mac to stop agents here."
        case .failedPrecondition, .notFound, .staleEpoch: "This turn changed. Open the chat to check it."
        default:
            retry ? "Retry unconfirmed. Open the chat to check it." : "Stop unconfirmed. Open the chat to check whether the agent is still running."
        }
    }
}

struct PhoneAgentControl: View {
    let controls: PhoneAgentControls
    let item: PhoneAgentsTreeRow
    let turn: PhoneAgentTurn
    var presented: @MainActor () -> Bool = { true }
    @Environment(\.scenePhase) private var phase
    @State private var confirmation: PhoneAgentControls.Confirmation?
    @State private var preparing = false
    @State private var stale = false

    private var retry: Bool { turn.retry != nil }
    private var name: String { retry ? "Try again" : "Stop current turn" }
    private var identifier: String { retry ? "agent.retry." : "agent.stop." }

    var body: some View {
        Group {
            if retry {
                Label("The agent couldn’t start. The first message is still queued.", systemImage: "exclamationmark.circle")
            }
            if let message = controls.status(turn) {
                Text(verbatim: message)
            } else {
                Button(name, role: retry ? nil : .destructive) {
                    guard phase == .active, presented() else { return }
                    preparing = true
                }
                .disabled(preparing || phase != .active)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityLabel(Text(verbatim: "\(name) in \(item.chat.title) on \(turn.source.machine)"))
                .accessibilityIdentifier(identifier + item.workspace.id + "." + item.chat.id)
                .task(id: preparing) {
                    guard preparing else { return }
                    guard phase == .active, presented() else { preparing = false; return }
                    let ready = await controls.prepare(turn, item: item)
                    guard !Task.isCancelled else { return }
                    preparing = false
                    guard phase == .active, presented() else { return }
                    confirmation = ready
                    stale = ready == nil
                }
                .alert(retry ? "Try the first queued message again?" : "Stop the current turn?", isPresented: Binding(
                    get: { confirmation != nil },
                    set: { if !$0 { confirmation = nil } }
                ), presenting: confirmation) { action in
                    Button(retry ? "Try again" : "Stop", role: retry ? nil : .destructive) {
                        guard phase == .active, presented(), action.turn == turn else { stale = true; return }
                        Task {
                            guard phase == .active, presented() else { return }
                            stale = !(await controls.perform(action, item: item))
                        }
                    }
                    .accessibilityIdentifier(identifier + "confirm")
                    Button("Cancel", role: .cancel) {}
                } message: { action in
                    let detail = retry ? "The Mac will try to start the agent with that message." : "Queued messages will stay in the chat."
                    Text(verbatim: "\(item.chat.title) · \(action.turn.workspace) on \(action.turn.source.machine). \(detail)")
                }
                if stale { Text("The turn or connection changed. Open the chat to check it.").foregroundStyle(.secondary) }
            }
        }
        .phoneFont(PhoneTheme.Home.detailSize, .medium)
        .onChange(of: turn) { clear() }
        .onChange(of: phase) { if phase != .active { clear() } }
        .onDisappear { clear() }
    }

    private func clear() {
        preparing = false
        confirmation = nil
        stale = false
    }
}
