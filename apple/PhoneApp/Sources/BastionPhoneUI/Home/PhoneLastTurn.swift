import BastionKit

/// The host and the session can deliver the same turn in either order. Keep
/// the latest stored boundary, never the event's message, error or prompt.
struct PhoneLastTurn: Equatable, Sendable {
    let record: String
    let pairing: String
    let epoch: UInt32
    let workspace: String
    let workspaceCreated: UInt64
    let chatID: String
    let created: UInt64
    let seq: UInt64
    let completion: BNChatTurnOutcome?

    init?(_ event: BNAgentEvent, chat: BNChat, on host: PhoneHost) {
        switch event.body {
        case .turnStarted?: completion = nil
        case .turnCompleted(let turn)?:
            var outcome = BNChatTurnOutcome()
            outcome.seq = event.seq
            outcome.status = turn.status
            outcome.completedMs = event.tsMs
            if turn.hasDurationMs { outcome.durationMs = turn.durationMs }
            completion = outcome
        default: return nil
        }
        guard event.seq > 0, let owner = host.record.firstHostID, !owner.isEmpty, let version = host.host.epoch,
              let space = host.work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
              host.work.workspaces.count(where: { $0.workspaceID == chat.workspaceID }) == 1,
              host.work.chats.count(where: { $0.chatID == chat.chatID }) == 1,
              let current = host.work.chats.first(where: { $0.chatID.utf8.elementsEqual(chat.chatID.utf8) }),
              current.createdMs == chat.createdMs, current.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
        else { return nil }
        record = host.id
        pairing = owner
        epoch = version
        workspace = chat.workspaceID
        workspaceCreated = space.createdMs
        chatID = chat.chatID
        created = chat.createdMs
        seq = event.seq
    }

    func matches(_ chat: BNChat, space: BNWorkspace, host: PhoneHost) -> Bool {
        record.utf8.elementsEqual(host.id.utf8) && host.record.firstHostID?.utf8.elementsEqual(pairing.utf8) == true
            && epoch == host.host.epoch && workspace.utf8.elementsEqual(space.workspaceID.utf8)
            && workspaceCreated == space.createdMs && created == chat.createdMs && chatID.utf8.elementsEqual(chat.chatID.utf8)
    }
}

extension PhoneHost {
    func displayTurns() -> [String: BNChatTurnOutcome] {
        guard work.chats.contains(where: \.hasLastTurn) else { return [:] }
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        return Dictionary(grouping: work.chats, by: \.chatID).compactMapValues { matches in
            guard matches.count == 1, let chat = matches.first, let owners = spaces[chat.workspaceID],
                  owners.count == 1, let space = owners.first else { return nil }
            return displayTurn(chat, in: space)
        }
    }

    /// The caller resolves the chat and workspace uniquely on this host.
    func displayTurn(_ chat: BNChat, in space: BNWorkspace) -> BNChatTurnOutcome? {
        guard !id.isEmpty, record.firstHostID?.isEmpty == false, host.epoch != nil,
              PhoneMachineRow.link(of: self) == .connected, !catchingUp,
              space.state == .ready, space.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8),
              space.createdMs <= chat.createdMs, let reported = chat.recordedTurnOutcome else { return nil }
        guard let seen = sessionTurns[chat.chatID], seen.matches(chat, space: space, host: self),
              seen.seq >= reported.seq else { return reported }
        if seen.seq == reported.seq {
            return seen.completion == reported ? reported : nil
        }
        // A later start clears the old outcome immediately, even before the
        // host changes from idle to running. A later completion can stand on its own.
        guard seen.seq > chat.lastSeq, let newer = seen.completion, newer.completedMs >= reported.completedMs else { return nil }
        var copy = chat
        copy.lastSeq = newer.seq
        copy.activeMs = newer.completedMs
        copy.lastTurn = newer
        return copy.recordedTurnOutcome
    }
}

extension BNChat {
    /// Only the exact recorded failure can carry the mark. A newer session
    /// failure may already be visible while the host still reports the old one.
    func failureFlag(for outcome: BNChatTurnOutcome?, in space: BNWorkspace) -> Bool? {
        guard hasFailureSetAside, outcome == lastTurn, space.state == .ready, space.createdMs > 0,
              space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              canSetFailureAside || failureIsSetAside else { return nil }
        return failureSetAside
    }
}

extension PhoneDrawerChat {
    var displayState: PhoneAgentState { outcome?.status == .failed && failureSetAside != true ? .failed : state }
    var outcomeLine: String? { failureSetAside == true ? "Failure set aside" : outcome?.outcomeLine }
}

extension PhoneDrawerRow {
    var displayWorkspace: PhoneWorkspace {
        workspace.displaying(chats.compactMap { $0.failureSetAside == true ? nil : $0.outcome },
                             singleChat: chats.count == 1, hasNextStep: hasNextStep,
                             setAside: chats.first?.failureSetAside == true)
    }
}

extension PhoneWorkspace {
    func displaying(_ outcomes: [BNChatTurnOutcome], singleChat: Bool, hasNextStep: Bool, setAside: Bool = false) -> Self {
        guard state == .idle || state == .unread || state == .failed else { return self }
        var copy = self
        if let failure = outcomes.first(where: { $0.status == .failed }) {
            copy.state = .failed
            copy.detail = singleChat ? failure.outcomeLine ?? "Failed" : "Last turn failed"
        } else if state != .failed, singleChat, !hasNextStep {
            if setAside { copy.detail = "Failure set aside" }
            else if let line = outcomes.first?.outcomeLine { copy.detail = line }
        }
        return copy
    }
}
