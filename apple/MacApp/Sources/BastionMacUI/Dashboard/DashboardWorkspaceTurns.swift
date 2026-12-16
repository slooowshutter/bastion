import BastionKit
import SwiftUI

/// One expanded row of the Usage page. Bind the chat detail to the source of
/// the workspace report, independently of any Claude account on the Mac.
struct DashboardWorkspaceTurns: View {
    struct Origin {
        let visit: DashboardUsageMove.Visit
        let targets: [String: DashboardAgentTarget]
    }

    struct Source {
        let origin: Origin
        let connection: Connection
        let work: WorkState
        var verifiedOffset: TimeInterval? = nil

        @MainActor func allows(_ id: String, from loaded: Origin, through end: UInt64, chat: ChatController) -> Bool {
            let host = origin.visit.host.id
            let matches = work.workspaces.filter { $0.workspaceID == id }
            guard BastionID.isValid(id), matches.count == 1, let space = matches.first,
                  space.state == .ready, space.archivedMs == 0, space.createdMs > 0,
                  space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                  BastionID.isValid(space.projectID) else { return false }
            for record in work.chats where record.workspaceID == id && record.createdMs < end {
                guard let target = origin.targets[record.chatID], loaded.targets[record.chatID] == target,
                      target.shown.hostID == host, target.project.projectID == space.projectID,
                      target.projectCreated > 0, target.workspaceCreated == space.createdMs,
                      target.connection == ObjectIdentifier(connection), target.matches(record),
                      !chat.isBehind(ofChat: record.chatID, onHost: host) else { return false }
                if let held = chat.heldState(ofChat: record.chatID, onHost: host), !target.matches(held.chat) {
                    return false
                }
            }
            return true
        }

        /// A current host record is sufficient for an unopened chat. A pane or
        /// background watch also has to agree with it, including its cursor.
        @MainActor func allowsActivity(_ record: BNChat, from loaded: Origin, chat: ChatController) -> Bool {
            let id = record.chatID
            let host = origin.visit.host.id
            let key = ChatKey(hostID: host, chatID: id)
            guard let target = origin.targets[id], loaded.targets[id] == target,
                  target.shown.hostID == host, target.connection == ObjectIdentifier(connection),
                  target.matches(record), !chat.isBehind(ofChat: id, onHost: host),
                  chat.sampleState(id) == nil, !chat.follows.failed.contains(key) else { return false }
            let held: ChatState
            if let slot = chat.slots[id] {
                guard slot.chat == target.shown, let model = slot.model, model.holdsCurrentTranscript(on: connection),
                      chat.follows.chats[key] == nil else { return false }
                held = model.state
            } else if let watch = chat.follows.chats[key] {
                guard watch.chat == target.shown, watch.connection === connection,
                      watch.model.holdsCurrentTranscript(on: connection) else { return false }
                held = watch.model.state
            } else {
                return true
            }
            guard held.chat == record, held.lastSeq == record.lastSeq, held.sessionState == record.state,
                  held.approvals.isEmpty, held.retry == nil, held.queue.isEmpty, held.startSteps == nil,
                  let row = held.entries.last(where: { if case .turn = $0.body { true } else { false } }),
                  case .turn(let turn) = row.body else { return false }
            if record.state == .running { return turn.completed == nil }
            guard let outcome = record.recordedTurnOutcome, let end = turn.completed else { return false }
            return end.status == outcome.status && end.hasDurationMs == outcome.hasDurationMs && end.durationMs == outcome.durationMs
        }

        func running(in workspace: String) -> Set<String> {
            Set(work.chats.compactMap { chat in
                guard chat.workspaceID == workspace, chat.state == .running, chat.pendingApprovals == 0 else { return nil }
                return chat.chatID
            })
        }
    }

    let usage: DashboardUsage
    let row: DashboardUsageShare
    let period: DashboardUsage.SpendRequest
    let expanded: @MainActor () -> Bool
    @State private var visible = false
    @State private var revision = UUID()

    var body: some View {
        let source = usage.workspaceTurns(row, period: period, checkCover: false)
        VStack(alignment: .leading) {
            if let source { detail(source, visit: revision) }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            revision = UUID()
        }
        .onReceive(usage.turnsChanged) {
            // A disconnect and reconnect can both arrive before a redraw.
            let now = usage.workspaceTurns(row, period: period, checkCover: false)
            if source?.origin.visit != now?.origin.visit { revision = UUID() }
        }
    }

    private func detail(_ source: Source, visit: UUID) -> some View {
        let host = source.origin.visit
        return WorkspaceUsageTurns(
            visit: visit, hostID: host.welcome, workspaceID: row.id, interval: period.interval,
            chats: source.work.chats, running: source.running(in: row.id),
            hostNow: source.verifiedOffset.map { Date().addingTimeInterval($0) },
            current: { request in
                guard visible, revision == visit, expanded(), request.workspaceID == row.id,
                      let fresh = usage.workspaceTurns(row, period: period, checkCover: true),
                      fresh.origin.visit == host, fresh.connection === source.connection,
                      let record = fresh.work.chats.first(where: { $0.chatID == request.chatID }),
                      let target = source.origin.targets[request.chatID],
                      fresh.origin.targets[request.chatID] == target, target.matches(record)
                else { return false }
                return AgentTurnReport.Request(chat: record, fromMs: period.interval.lowerBound,
                                               toMs: period.interval.upperBound) == request
            },
            readTurns: { request in
                try await source.connection.agentTurns(request, generation: host.generation, expectedHostID: host.welcome)
            },
            readCalls: { request in
                try await source.connection.agentTurnCalls(request, generation: host.generation, expectedHostID: host.welcome)
            },
            readPreview: { request in
                try await source.connection.agentTurnPreview(request, generation: host.generation, expectedHostID: host.welcome)
            })
            .environment(\.timeZone, period.timeZone)
    }
}
