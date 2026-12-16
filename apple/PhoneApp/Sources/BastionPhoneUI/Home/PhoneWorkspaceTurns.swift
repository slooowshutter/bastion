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
    var branch: (chats: [BNChat], verified: @MainActor @Sendable (BNChat) -> Bool,
                 read: @Sendable (AgentBranchReport.Request) async throws -> AgentBranchReport)?
    var turnClock: (@MainActor @Sendable () -> PhoneModel.TurnClock?)?
    var sessionTurns: @MainActor @Sendable () -> [String: PhoneLastTurn] = { [:] }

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
        }, branch: (chats: machine.host.work.chats, verified: { [weak model] chat in
            guard let model else { return false }
            guard let watch = model.chat, watch.chatID == chat.chatID else { return true }
            return model.chatRecordID == recordID && !model.chatCatchingUp && watch.holdsCurrentTranscript(on: connection)
                && watch.state.lastSeq == chat.lastSeq && watch.state.chat.createdMs == chat.createdMs
                && watch.state.chat.workspaceID == chat.workspaceID && watch.state.chat.parentChatID == chat.parentChatID
                && watch.state.chat.nativeSessionID.utf8.elementsEqual(chat.nativeSessionID.utf8)
                && watch.state.chat.agent.utf8.elementsEqual(chat.agent.utf8)
        }, read: { request in
            try await connection.agentBranch(request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
        }), turnClock: { [weak model] in
            var source = link.source
            source.epoch = link.epoch
            return model?.turnClock(on: source)
        }, sessionTurns: { active()?.host.sessionTurns ?? [:] })
    }
}

@MainActor
struct PhoneWorkspaceTurns {
    let source: PhoneWorkspaceTurnsSource
    let request: PhoneModelSpendSource.Request
    let workspaces: [String: BNWorkspace]
    let selected: @MainActor () -> PhoneMachineRow?

    private func snapshot() -> (work: WorkState, now: Date)? {
        guard let row = selected(), row.recordID == source.link.source.recordID,
              source.link.source == request.id.machine, let epoch = source.link.epoch, epoch == request.id.epoch,
              request.range.tokensFromMs < request.range.toMs,
              let current = source.current(row), request.contains(now: current.now) else { return nil }
        return current
    }

    private func matches(
        _ id: String, space: BNWorkspace, before: [BNProject], projects: [BNProject]
    ) -> Bool {
        guard let original = workspaces[id], original.workspaceID.utf8.elementsEqual(id.utf8),
              BastionID.isValid(id), BastionID.isValid(original.projectID), space.workspaceID.utf8.elementsEqual(id.utf8),
              original.state == .ready, space.state == .ready, space.createdMs == original.createdMs,
              space.createdMs > 0, space.createdMs < request.range.toMs, space.archivedMs == 0,
              space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              space.projectID.utf8.elementsEqual(original.projectID.utf8), space.label.utf8.elementsEqual(original.label.utf8),
              before.count == 1, let prior = before.first, projects.count == 1, let project = projects.first,
              !prior.chief, !project.chief, project.projectID.utf8.elementsEqual(original.projectID.utf8),
              project.createdMs > 0, project.createdMs == prior.createdMs, project.createdMs <= space.createdMs,
              project.organizationID.utf8.elementsEqual(prior.organizationID.utf8) else { return false }
        return true
    }

    private func live(_ id: String) -> (work: WorkState, now: Date)? {
        guard let current = snapshot() else { return nil }
        let spaces = current.work.workspaces.filter { $0.workspaceID == id }
        guard spaces.count == 1, let space = spaces.first,
              matches(id, space: space, before: source.projects.filter { $0.projectID == space.projectID },
                      projects: current.work.projects.filter { $0.projectID == space.projectID }) else { return nil }
        return current
    }

    func activity(names: [String: String]) -> [String: WorkspaceUsageActivity] {
        guard !names.isEmpty, let (work, _) = snapshot(), let clock = source.turnClock?(),
              clock.host.recordID.utf8.elementsEqual(source.link.source.recordID.utf8) else { return [:] }
        let now = clock.host.now()
        guard request.contains(now: now) else { return [:] }
        let before = Dictionary(grouping: source.projects, by: \.projectID)
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        var verified = Set<String>()
        for space in work.workspaces {
            let id = space.workspaceID
            guard let name = names[id], name.utf8.elementsEqual(space.label.utf8),
                  let old = before[space.projectID], let live = projects[space.projectID],
                  matches(id, space: space, before: old, projects: live),
                  let prior = old.first, let current = live.first, prior.kind == current.kind,
                  prior.name.utf8.elementsEqual(current.name.utf8) else { continue }
            verified.insert(id)
        }

        let sessions = source.sessionTurns()
        let interval = request.range.tokensFromMs..<request.range.toMs
        return WorkspaceUsageActivity.index(work: work, interval: interval, hostNow: now) { chat in
            verified.contains(chat.workspaceID) && clock.allows(chat) && Self.currentBoundary(chat, sessions[chat.chatID])
        }
    }

    // An unmounted chat can still have a newer session boundary than the host row.
    private static func currentBoundary(_ chat: BNChat, _ seen: PhoneLastTurn?) -> Bool {
        guard let seen else { return true }
        guard seen.seq <= chat.lastSeq else { return false }
        if chat.hasLastTurn {
            return seen.seq < chat.lastTurn.seq || (seen.seq == chat.lastTurn.seq && seen.completion == chat.lastTurn)
        }
        return seen.seq != chat.lastSeq || seen.completion == nil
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

    func family(_ id: String, expanded: @escaping @MainActor () -> Bool) -> WorkspaceFamilyRead? {
        guard let branch = source.branch, let original = workspaces[id] else { return nil }
        @MainActor func prepare(_ rootID: String) -> AgentBranchReport.Request? {
            guard expanded(), let work = live(id)?.work, let clock = source.turnClock?(),
                  clock.host.recordID == source.link.source.recordID, request.contains(now: clock.host.now()),
                  let space = work.workspaces.first(where: { $0.workspaceID == id }),
                  space.branch.utf8.elementsEqual(original.branch.utf8),
                  let root = work.chats.first(where: { $0.chatID == rootID }), root.parentChatID.isEmpty,
                  let prior = branch.chats.first(where: { $0.chatID == rootID }) else { return nil }
            let interval = request.range.tokensFromMs..<request.range.toMs
            guard let query = AgentBranchReport.Request(root: root, chats: work.chats, workspace: space, interval: interval),
                  query.chatIDs.count > 1,
                  AgentBranchReport.Request(root: prior, chats: branch.chats, workspace: original, interval: interval) == query
            else { return nil }

            // The host query keys do not include the native session, agent or current model.
            let members = Set(query.chatIDs)
            let shown = Dictionary(grouping: branch.chats.filter { members.contains($0.chatID) }, by: \.chatID)
            let sessions = source.sessionTurns()
            for chat in work.chats where members.contains(chat.chatID) {
                guard let before = shown[chat.chatID]?.first, branch.verified(chat),
                      Self.currentBoundary(chat, sessions[chat.chatID]),
                      chat.activeMs == before.activeMs, chat.title.utf8.elementsEqual(before.title.utf8),
                      chat.agent.utf8.elementsEqual(before.agent.utf8), chat.model.utf8.elementsEqual(before.model.utf8),
                      chat.nativeSessionID.utf8.elementsEqual(before.nativeSessionID.utf8) else { return nil }
            }
            return query
        }
        return WorkspaceFamilyRead(prepare: prepare) { query in
            guard !Task.isCancelled, prepare(query.rootID) == query else { throw CancellationError() }
            let report = try await branch.read(query)
            guard !Task.isCancelled, prepare(query.rootID) == query else { throw CancellationError() }
            return report
        }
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
            family: family(id, expanded: expanded),
            current: { expanded() && current($0, in: id) },
            readTurns: { try await source.turns($0) },
            readCalls: { try await source.calls($0) },
            readPreview: { try await source.preview($0) })
    }
}
