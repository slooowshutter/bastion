import BastionKit
import Foundation

/// Keep only an identity between presentations. Chat state and team membership come from the current host stream.
struct PhoneAgentDetails {
    struct Session: Hashable {
        let id: String
        let created: UInt64
        let native: String
        let parent: String
        let agent: String
        let kind: Int
    }

    /// A retryable failed start is its own destination. It cannot inherit
    /// the detail or confirmation of a running turn, or another failure.
    struct Start: Hashable {
        let prompt: String
        let notice: String
        let sequence: UInt64

        init(_ retry: PhoneAgentRetry) {
            prompt = retry.promptID
            notice = retry.noticeID
            sequence = retry.sequence
        }
    }

    struct Target: Hashable {
        let id: PhoneAgentsTreeRow.ID
        let pairing: String
        let connection: ObjectIdentifier
        let epoch: UInt32
        let generation: Int
        let organization: String
        let projectCreated: UInt64
        let workspaceCreated: UInt64
        let branch: String
        let chat: Session
        let parent: Session?
        let start: Start?
        // An ordinary exit still closes a live inspector. Only a separate,
        // verified terminal failure can be opened as an exited destination.
        var exitedFailure: BNChatTurnOutcome?
    }

    struct Agent: Identifiable {
        var id: PhoneAgentsTreeRow.ID { target.id }
        let target: Target
        let row: PhoneDrawerRow
        let chat: PhoneDrawerChat
        let project: String
        let machine: String
        let state: String
        let isWorking: Bool
        let modelID: String
        let approvals: UInt32
        let queued: UInt32
        var turnStarted: Date?
        var lastTurn: BNChatTurnOutcome?
        var failure: PhoneAgentSetAside?

        var pending: String {
            let requests = approvals == 1 ? "1 pending approval" : "\(approvals) pending approvals"
            let messages = queued == 1 ? "1 queued message" : "\(queued) queued messages"
            return requests + " · " + messages
        }
    }

    private var workspaces: [PhoneGitKey: [Agent]] = [:]
    private(set) var activeWorkspaces: [PhoneGitKey: PhoneHomeWorkspace] = [:]
    private(set) var working: [String: [Agent]] = [:]

    func agents(_ row: PhoneDrawerRow) -> [Agent] {
        workspaces[PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)] ?? []
    }

    func current(_ target: Target) -> Agent? {
        let key = PhoneGitKey(recordID: target.id.recordID, workspaceID: target.id.workspaceID)
        return workspaces[key]?.first { $0.target == target }
    }

    init() {}

    @MainActor init(home: PhoneHomeValues, hosts: [PhoneHost], sources: [PhoneDrawerGroups], generations: [String: Int],
                    retries: [PhoneChatRef: PhoneAgentRetry] = [:],
                    turnClock: @MainActor (PhoneToolActivity.Identity) -> PhoneModel.TurnClock? = { _ in nil }) {
        let rows = Dictionary(grouping: home.rows, by: \.recordID)
        let paired = Dictionary(grouping: sources, by: \.recordID)
        for host in hosts {
            guard !host.id.isEmpty, hosts.count(where: { $0.id == host.id }) == 1,
                  let listed = rows[host.id], host.state == .ready, host.row == nil, !host.catchingUp,
                  let pairing = host.record.firstHostID, !pairing.isEmpty, let epoch = host.host.epoch,
                  paired[host.id]?.count == 1, let source = paired[host.id]?.first, source.current,
                  source.hostID == pairing, source.epoch == epoch, let connection = source.connectionID else { continue }
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            let agents = Dictionary(grouping: host.work.agents, by: \.agentID)
            let records = Dictionary(grouping: host.work.chats, by: \.chatID)
            let unique = Dictionary(grouping: listed, by: \.workspace.id)
            let identity = PhoneToolActivity.Identity(recordID: host.id, hostID: pairing, connection: connection,
                                                      generation: generations[host.id, default: 0], epoch: epoch)
            let clock = source.recordGeneration == identity.generation ? turnClock(identity) : nil
            for row in listed where row.fromSyncedHost {
                let id = row.workspace.id
                guard !id.isEmpty, !row.projectID.isEmpty, unique[id]?.count == 1, spaces[id]?.count == 1,
                      let space = spaces[id]?.first, space.state == .ready, !host.work.isChiefWorkspace(id),
                      space.workspaceID.utf8.elementsEqual(id.utf8), space.projectID.utf8.elementsEqual(row.projectID.utf8),
                      space.createdMs > 0, space.createdMs == UInt64(exactly: row.workspace.created), space.branch == row.workspace.branch,
                      space.label == row.workspace.name, projects[row.projectID]?.count == 1,
                      let project = projects[row.projectID]?.first, project.projectID.utf8.elementsEqual(row.projectID.utf8),
                      !project.chief, project.kind == .git || project.kind == .folder else { continue }
                // A workspace can be opened even when it has no chat to inspect.
                if host.id.utf8.elementsEqual(row.recordID.utf8) {
                    let workspace = PhoneHomeWorkspace(row: row, source: identity, machine: source.machine, project: project.name,
                                                       owner: project.organizationID, projectCreated: project.createdMs)
                    activeWorkspaces[workspace.id] = workspace
                }
                let chats = Dictionary(grouping: row.chats, by: \.id)
                let parents = PhoneAgentsTreeRow.parents(in: row.chats)
                func session(_ chat: PhoneDrawerChat, failedExit: Bool = false) -> Session? {
                    guard !chat.id.isEmpty, chats[chat.id]?.count == 1, records[chat.id]?.count == 1,
                          let record = records[chat.id]?.first, record.chatID.utf8.elementsEqual(chat.id.utf8),
                          record.workspaceID.utf8.elementsEqual(id.utf8), record.createdMs > 0, record.createdMs == chat.createdMs,
                          record.parentChatID.utf8.elementsEqual(chat.parentID.utf8),
                          chat.parentID.isEmpty || parents[chat.id]?.id == chat.parentID,
                          (record.title.isEmpty ? "New chat" : record.title) == chat.title,
                          agents[record.agent]?.count == 1, let agent = agents[record.agent]?.first,
                          agent.agentID.utf8.elementsEqual(record.agent.utf8), !agent.agentID.isEmpty,
                          record.agent.utf8.elementsEqual(chat.agentID.utf8), AgentKinds.name(of: agent) == chat.agent,
                          failedExit || Self.status(record.state) != nil else { return nil }
                    return Session(id: chat.id, created: chat.createdMs, native: record.nativeSessionID, parent: chat.parentID,
                                   agent: record.agent, kind: agent.kind.rawValue)
                }
                for chat in row.chats {
                    guard let record = records[chat.id]?.first else { continue }
                    let outcome = host.displayTurn(record, in: space)
                    let flag = record.failureFlag(for: outcome, in: space)
                    let drawn = flag != nil && flag == chat.failureSetAside && chat.outcome == outcome
                        && chat.activeMs == record.activeMs && chat.replySequence == record.lastSeq
                    let state: String
                    var start: Start?
                    var exitedFailure: BNChatTurnOutcome?
                    if let status = Self.status(record.state) {
                        state = drawn && flag == true ? "Failure set aside" : status
                    } else if record.state == .exited, drawn {
                        state = flag == true ? "Failure set aside" : "Exited"
                        exitedFailure = outcome
                    } else if record.state == .exited,
                              let retry = retries[PhoneChatRef(recordID: host.id, chatID: chat.id)],
                              PhoneAgentTurn(row, chat: chat, host: host, source: source,
                                             generation: generations[host.id, default: 0], retry: retry) != nil {
                        state = "Couldn’t start"
                        start = Start(retry)
                    } else { continue }
                    guard let current = session(chat, failedExit: start != nil || exitedFailure != nil) else { continue }
                    let parent = parents[chat.id].flatMap { session($0) }
                    guard chat.parentID.isEmpty || parent != nil else { continue }
                    let key = PhoneAgentsTreeRow.ID(recordID: host.id, projectID: row.projectID, workspaceID: id, chatID: chat.id)
                    let target = Target(id: key, pairing: pairing, connection: connection, epoch: epoch,
                                        generation: generations[host.id, default: 0], organization: project.organizationID,
                                        projectCreated: project.createdMs, workspaceCreated: space.createdMs,
                                        branch: space.branch, chat: current, parent: parent, start: start,
                                        exitedFailure: exitedFailure)
                    let active = AgentDot.of(chat: record, seenSeq: record.lastSeq, lastTurnFailed: false) == .working
                    let timed = active && space.archivedMs == 0 && space.movedMs == 0 && space.moveID.isEmpty
                        && space.movedToHostID.isEmpty && record.createdMs >= space.createdMs
                    let failure = drawn && flag == false && source.recordGeneration == target.generation
                        ? PhoneAgentSetAside(target: target, source: source, expected: record, workspace: space) : nil
                    let agent = Agent(target: target, row: row, chat: chat, project: project.name, machine: source.machine,
                                      state: state, isWorking: active, modelID: record.model,
                                      approvals: record.pendingApprovals, queued: record.queued,
                                      turnStarted: timed ? clock?.start(record) : nil,
                                      lastTurn: start == nil ? outcome : nil, failure: failure)
                    workspaces[PhoneGitKey(recordID: host.id, workspaceID: id), default: []].append(agent)
                    if active { working[host.id, default: []].append(agent) }
                }
            }
        }
    }

    private static func status(_ state: BNSessionState) -> String? {
        switch state {
        case .running: "Running"
        case .starting: "Starting"
        case .idle: "Idle"
        case .requiresAction: "Needs you"
        case .compacting: "Compacting"
        case .limitWait: "Waiting for a limit reset"
        default: nil
        }
    }
}

extension PhoneAgentDetails.Agent {
    /// A finished turn has no diff of its own. Only show current totals for the exact workspace on screen.
    @MainActor func workspaceChanges(_ access: PhoneToolAccess.Source, route: PhoneAgentApproval.Route) -> String? {
        let model = route.notifier.model
        guard let turn = lastTurn, turn.status == .completed, chat.outcome == turn,
              route.visible(), model.presence.active, case .agent(let selected) = access.id,
              selected.target == target, access.current(), row.fromSyncedHost,
              model.connection(ofRecord: id.recordID) === access.connection,
              model.modelListsConnection[id.recordID] == target.generation,
              let link = PhoneMachineLink(id.recordID, hosts: model.hosts, connection: access.connection, generation: target.generation),
              link.id.source.connection == target.connection, link.id.epoch == target.epoch,
              link.id.source.hostID.utf8.elementsEqual(target.pairing.utf8),
              let owner = NeedsYouTestTarget.project(on: link.host, workspace: id.workspaceID, created: target.workspaceCreated,
                                                     branch: target.branch, projectID: id.projectID),
              owner.createdMs > 0, owner.createdMs == target.projectCreated,
              owner.organizationID.utf8.elementsEqual(target.organization.utf8), owner.name.utf8.elementsEqual(project.utf8)
        else { return nil }

        let work = link.host.work
        let chats = work.chats(ofWorkspace: id.workspaceID)
        guard let space = work.workspaces.first(where: { $0.workspaceID == id.workspaceID }), !space.hasError,
              chats.count == row.chats.count, chats.allSatisfy({ $0.pendingApprovals == 0 && $0.state != .requiresAction }),
              let record = chats.first(where: { $0.chatID.utf8.elementsEqual(id.chatID.utf8) }),
              record.lastSeq == chat.replySequence, record.activeMs == chat.activeMs,
              record.recordedTurnOutcome == turn, link.host.displayTurn(record, in: space) == turn,
              let report = work.progress[id.workspaceID], report.stage == row.stage, report.updatedMs >= turn.completedMs,
              Date(timeIntervalSince1970: Double(report.updatedMs) / 1000) <= model.hostNow(of: id.recordID),
              Int(report.linesAdded) == row.workspace.added, Int(report.linesRemoved) == row.workspace.removed
        else { return nil }
        if let watched = model.chat, chats.contains(where: { $0.chatID == watched.chatID }) {
            guard model.chatRecordID == id.recordID, !model.chatCatchingUp, watched.holdsCurrentTranscript(on: access.connection),
                  watched.state.approvals.isEmpty, watched.state.sessionState != .requiresAction,
                  chats.contains(where: { $0.chatID == watched.chatID && $0.lastSeq == watched.state.lastSeq })
            else { return nil }
        }
        let key = PhoneGitKey(recordID: id.recordID, workspaceID: id.workspaceID)
        let watching = model.gitWatchers[key] != nil
        let git = watching ? model.gits[key] : nil
        guard !watching || git?.state != nil,
              let progress = PhoneWorkspaceFacts.Progress(report, space: space, chats: chats, watched: git),
              progress.waits != nil else { return nil }
        return progress.changes
    }
}
