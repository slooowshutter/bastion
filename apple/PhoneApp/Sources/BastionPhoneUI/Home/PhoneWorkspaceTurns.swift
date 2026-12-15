import BastionKit
import SwiftUI

/// Captured with the workspace spend query. Merely expanding a row consults
/// the current host stream and never starts a chat or a second subscription.
struct PhoneWorkspaceTurnsSource: Sendable {
    let link: PhoneMachineLink.ID
    let projects: [BNProject]
    let current: @MainActor @Sendable (PhoneMachineRow) -> (work: WorkState, now: Date)?
    let turns: @Sendable (AgentTurnReport.Request) async throws -> AgentTurnReport
    let calls: @Sendable (AgentTurnCalls.Request) async throws -> AgentTurnCalls
    let preview: @Sendable (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    var turnClock: (@MainActor @Sendable () -> PhoneModel.TurnClock?)?

    @MainActor static func live(_ model: PhoneModel, recordID: String) -> Self? {
        let active: @MainActor @Sendable () -> PhoneMachineLink? = { [weak model] in
            guard let model, let connection = model.connection(ofRecord: recordID) else { return nil }
            return PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                    generation: model.modelListsConnection[recordID, default: 0])
        }
        guard let machine = active(), machine.id.epoch != nil else { return nil }
        let link = machine.id
        let connection = machine.connection
        return Self(link: link, projects: machine.host.work.projects, current: { [weak model] row in
            guard let model, let fresh = active(), fresh.id == link, fresh.connection === connection,
                  fresh.matches(row), fresh.host.state == .ready, !fresh.host.catchingUp else { return nil }
            return (fresh.host.work, model.hostNow(of: recordID))
        }, turns: { request in
            try await connection.agentTurns(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, calls: { request in
            try await connection.agentTurnCalls(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, preview: { request in
            try await connection.agentTurnPreview(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }, turnClock: { [weak model] in
            var source = link.source
            source.epoch = link.epoch
            return model?.turnClock(on: source)
        })
    }
}

@MainActor
struct PhoneWorkspaceTurns {
    let source: PhoneWorkspaceTurnsSource
    let request: PhoneModelSpendSource.Request
    let workspaces: [String: BNWorkspace]
    let selected: @MainActor () -> PhoneMachineRow?

    private func live(_ id: String) -> (work: WorkState, now: Date)? {
        guard let row = selected(), row.recordID == source.link.source.recordID,
              source.link.source == request.id.machine, let epoch = source.link.epoch, epoch == request.id.epoch,
              request.range.tokensFromMs < request.range.toMs,
              let original = workspaces[id], original.workspaceID.utf8.elementsEqual(id.utf8),
              BastionID.isValid(id), BastionID.isValid(original.projectID),
              let (work, now) = source.current(row), request.contains(now: now)
        else { return nil }
        let spaces = work.workspaces.filter { $0.workspaceID == id }
        let before = source.projects.filter { $0.projectID == original.projectID }
        let projects = work.projects.filter { $0.projectID == original.projectID }
        guard spaces.count == 1, let space = spaces.first, space.workspaceID.utf8.elementsEqual(id.utf8),
              original.state == .ready, space.state == .ready, space.createdMs == original.createdMs,
              space.createdMs > 0, space.createdMs < request.range.toMs, space.archivedMs == 0,
              space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              space.projectID.utf8.elementsEqual(original.projectID.utf8), space.label.utf8.elementsEqual(original.label.utf8),
              before.count == 1, let prior = before.first, projects.count == 1, let project = projects.first,
              !prior.chief, !project.chief, project.projectID.utf8.elementsEqual(original.projectID.utf8),
              project.createdMs > 0, project.createdMs == prior.createdMs, project.createdMs <= space.createdMs,
              project.organizationID.utf8.elementsEqual(prior.organizationID.utf8) else { return nil }
        return (work, now)
    }

    /// The shared reader calls this before and after the report, calls and
    /// preview. Its selection also binds each detail to one recorded turn.
    func current(_ query: AgentTurnReport.Request, in id: String) -> Bool {
        guard query.workspaceID.utf8.elementsEqual(id.utf8), let work = live(id)?.work,
              let space = workspaces[id], query.createdMs >= space.createdMs else { return false }
        let chats = work.chats.filter { $0.chatID == query.chatID }
        guard chats.count == 1, let chat = chats.first else { return false }
        return AgentTurnReport.Request(chat: chat, fromMs: request.range.tokensFromMs, toMs: request.range.toMs) == query
    }

    func view(_ id: String, visit: UUID, expanded: @escaping @MainActor () -> Bool) -> WorkspaceUsageTurns<UUID>? {
        guard expanded(), let work = live(id)?.work else { return nil }
        let clock = source.turnClock?()
        var chats = work.chats
        if let clock {
            for index in chats.indices where chats[index].hasTurnStartedMs && !clock.allows(chats[index]) {
                chats[index].clearTurnStartedMs()
            }
        }
        let running = Set(work.chats.compactMap { chat -> String? in
            guard chat.workspaceID == id, chat.state == .running,
                  AgentDot.of(chat: chat, seenSeq: chat.lastSeq, lastTurnFailed: false) == .working else { return nil }
            return chat.chatID
        })
        return WorkspaceUsageTurns(
            visit: visit, hostID: source.link.source.hostID, workspaceID: id,
            interval: request.range.tokensFromMs..<request.range.toMs, chats: chats, running: running, hostNow: clock?.host.now(),
            current: { expanded() && current($0, in: id) },
            readTurns: { try await source.turns($0) },
            readCalls: { try await source.calls($0) },
            readPreview: { try await source.preview($0) })
    }
}
