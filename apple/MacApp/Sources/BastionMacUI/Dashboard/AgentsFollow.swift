import BastionKit
import Foundation

/// Just the one question on an existing background watch. Never build rows for its transcript.
struct AgentsFollow: Equatable, Sendable {
    let row: ApprovalRow
    private let route: DashboardAgentTarget
    private let visit: UUID
    private let seq: UInt64
    private let question: BNApprovalRequested

    @MainActor init?(_ agent: DashboardAgent, in chat: ChatController) {
        let shown = AgentsLink.shown(agent)
        let key = ChatKey(hostID: shown.hostID, chatID: shown.chatID)
        guard agent.status == .needsYou, chat.followsInBackground, chat.sampleState(agent.id) == nil,
              chat.slots[agent.id] == nil, let watch = chat.follows.chats[key], watch.chat == shown,
              watch.connection === chat.connection(agent.hostID), watch.model.holdsCurrentApproval(on: watch.connection),
              !chat.isBehind(ofChat: agent.id, onHost: agent.hostID), chat.movedReason(of: shown) == nil else { return nil }

        let hosts = chat.hosts()
        let state = watch.model.state
        guard let route = DashboardAgentTarget.targets(hosts, chat: chat, fixture: false)[agent.id],
              route.shown == shown, route.parent == (agent.parentID ?? ""), route.project == agent.project?.id,
              route.matches(state.chat), let host = hosts.first(where: { $0.chip.id == agent.hostID }),
              let record = host.work.chats.first(where: { $0.chatID == agent.id }),
              record.chatID.utf8.elementsEqual(shown.chatID.utf8), record.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8),
              record.chatID.utf8.elementsEqual(state.chat.chatID.utf8),
              record.workspaceID.utf8.elementsEqual(state.chat.workspaceID.utf8),
              record.agent.utf8.elementsEqual(state.chat.agent.utf8),
              record.parentChatID.utf8.elementsEqual(state.chat.parentChatID.utf8),
              record.nativeSessionID.utf8.elementsEqual(state.chat.nativeSessionID.utf8),
              record.pendingApprovals == 1, record.state == state.sessionState,
              record.state == .requiresAction || record.state == .running,
              state.lastSeq > 0, state.lastSeq >= record.lastSeq, state.lastSeq >= state.chat.lastSeq,
              state.approvals.count == 1, let approval = state.approvals.first,
              approval.id.utf8.elementsEqual(approval.request.requestID.utf8), Self.supported(approval.request)
        else { return nil }

        var only = ChatState()
        only.approvals = [approval]
        guard case .approval(let row)? = ChatRows.make(only, timeZone: .gmt, locale: Locale(identifier: "en_US")).first,
              !AgentsRequest(row: row, moved: nil, atMs: nil).readOnly else { return nil }
        self.row = row
        self.route = route
        visit = watch.approvalVisit
        seq = state.lastSeq
        question = approval.request
    }

    /// Keep the contract's distinct engine, ACP, Codex and part-3 routes. In particular,
    /// never let an unrecognized or contradictory option set fall back to Allow/Deny.
    private static func supported(_ request: BNApprovalRequested) -> Bool {
        let options = Set(request.options)
        guard !request.requestID.isEmpty, !request.toolName.isEmpty, !request.inputJson.isEmpty,
              !ApprovalChoices.needsNewerApp(request), options.count == request.options.count else { return false }
        // The host routes by request ID. The chat card routes by the server field.
        if request.requestID.hasPrefix("hub-") {
            return !request.server.isEmpty && request.choices.isEmpty && options == [.allowOnce, .allowAlways, .deny]
        }
        guard request.server.isEmpty else { return false }
        if request.choices.isEmpty {
            return options == [.allowOnce, .deny] || options == [.allowOnce, .deny, .denyAndStop] || options == [.deny]
        }
        return request.choices.count <= Limits.approvalChoicesMax
            && request.choices.allSatisfy { !$0.id.isEmpty }
            && Set(request.choices.map(\.id)).count == request.choices.count
            && Set(request.choices.map(\.kind)) == options && options.isSubset(of: [.allowOnce, .allowSession, .deny])
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        let a = lhs.question, b = rhs.question
        // Swift's canonical equivalence is too broad for a path, command or choice ID.
        return lhs.visit == rhs.visit && lhs.seq == rhs.seq && lhs.route == rhs.route && lhs.row == rhs.row && a == b
            && lhs.row.itemID.utf8.elementsEqual(rhs.row.itemID.utf8)
            && a.requestID.utf8.elementsEqual(b.requestID.utf8) && a.inputJson.utf8.elementsEqual(b.inputJson.utf8)
            && a.toolName.utf8.elementsEqual(b.toolName.utf8) && a.server.utf8.elementsEqual(b.server.utf8)
            && a.title.utf8.elementsEqual(b.title.utf8) && a.description_p.utf8.elementsEqual(b.description_p.utf8)
            && zip(a.choices, b.choices).allSatisfy { $0.id.utf8.elementsEqual($1.id.utf8) && $0.label.utf8.elementsEqual($1.label.utf8) }
    }

    /// Check the selected page and question both at the click and when this command
    /// reaches the head of the host queue. The connection binds it to the displayed generation.
    @MainActor func enqueue(
        _ answer: ApprovalAnswer, generation: Int, for agent: DashboardAgent, in chat: ChatController,
        checking current: @escaping @MainActor () -> Bool
    ) -> Task<Void, any Error>? {
        guard current(), Self(agent, in: chat) == self,
              let connection = chat.connection(agent.hostID),
              ChatController.offeredAnswers(question).contains(where: { $0.isOn && $0.answer == answer })
        else { return nil }
        let decision: BNApprovalOption
        let choice: String
        switch answer {
        case .decision(let option): (decision, choice) = (option, "")
        case .choice(let id, let kind):
            guard question.choices.contains(where: { $0.kind == kind && $0.id.utf8.elementsEqual(id.utf8) }) else { return nil }
            (decision, choice) = (kind, id)
        }
        let requestID = question.requestID
        let chatID = route.shown.chatID
        let sequence = seq
        return chat.enqueue(on: connection, ofHost: agent.hostID, checking: { [weak chat] in
            guard let chat else { return false }
            return current() && Self(agent, in: chat) == self
        }) { connection in
            guard connection.chatActionGeneration == generation else { throw ChatController.Unsent() }
            try await connection.answerApproval(requestID, in: chatID, decision: decision, choiceID: choice,
                                                generation: generation, sequence: sequence)
        }
    }
}
