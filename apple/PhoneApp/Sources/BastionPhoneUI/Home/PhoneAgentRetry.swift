import BastionKit

/// Store identities only. Retry starts the accepted prompt already on the Mac.
struct PhoneAgentRetry: Equatable {
    let published: BNChat
    let sequence: UInt64
    let promptID: String
    let noticeID: String
    let source: PhoneDrawerGroups
    let generation: Int

    init?(_ state: ChatState, record: BNChat, source: PhoneDrawerGroups, generation: Int) {
        var seen = state.chat
        seen.lastSeq = record.lastSeq
        seen.activeMs = record.activeMs
        guard record.state == .exited, record.parentChatID.isEmpty, record.pendingApprovals == 0,
              !record.hasRetry, record.continuesAtMs == 0, record.lastSeq > 0, seen == record,
              state.lastSeq >= record.lastSeq, state.approvals.isEmpty, state.startSteps == nil,
              state.retry == nil, state.queue.count == Int(record.queued),
              let head = state.queue.first, !head.id.isEmpty, head.state == .accepted else { return nil }

        for entry in state.entries.reversed() {
            switch entry.body {
            case .turn, .item, .start: return nil
            case .notice(let notice) where notice.level == .error:
                guard notice.action == "retry", !entry.id.isEmpty, entry.turnID.isEmpty,
                      NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text,
                                            context: NoticeContext(agentID: record.agent, hostName: source.machine))
                        .contains(where: { $0.action == .retry }) else { return nil }
                self.published = record
                self.sequence = state.lastSeq
                self.promptID = head.id
                self.noticeID = entry.id
                self.source = source
                self.generation = generation
                return
            default: continue
            }
        }
        return nil
    }
}

extension PhoneModel {
    // Details, the watched failure and its confirmation must refer to the same pairing and generation.
    func agentSource(on id: String) -> (PhoneHost, PhoneDrawerGroups, Int)? {
        guard hosts.count(where: { $0.id == id }) == 1, let host = hosts.first(where: { $0.id == id }),
              let connection = connection(ofRecord: id), let generation = modelListsConnection[id],
              let source = PhoneDrawerGroups.live(self).first(where: { $0.recordID.utf8.elementsEqual(id.utf8) }),
              source.current, source.recordGeneration == generation, source.isLive(on: host, connection: connection)
        else { return nil }
        return (host, source, generation)
    }

    func watchedRetry() -> PhoneAgentRetry? {
        guard !chatCatchingUp, let chat, let id = chatRecordID,
              let (host, source, generation) = agentSource(on: id),
              let record = host.work.chats.first(where: { $0.chatID == chat.chatID }),
              record.state == .exited else { return nil }
        return PhoneAgentRetry(chat.state, record: record, source: source, generation: generation)
    }
}
