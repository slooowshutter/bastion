import Foundation

/// Data for the selected recorded turn only. Never feed these strings to the chat renderer.
public struct AgentTurnPreview: Sendable, Equatable {
    public struct Field: Sendable, Equatable {
        public let text: String
        public let cut: Bool

        fileprivate init(_ value: String, cut: Bool) {
            text = ToolCallText.safe(value)
            self.cut = cut
        }
    }

    public let request: AgentTurnCalls.Request
    public let prompt: Field
    public let response: Field
    public let failure: Field?

    static func target(_ item: AgentTurnCalls.Request) -> BNReadTurnPreview? {
        var query = BNReadTurnPreview()
        query.workspaceID = item.request.workspaceID
        query.chatID = item.request.chatID
        query.chatCreatedMs = item.request.createdMs
        query.turnID = item.turn.id
        query.usageMs = item.turn.endMs
        switch item.turn.outcome {
        case .completed: query.outcome = .completed
        case .interrupted: query.outcome = .interrupted
        case .maxTurns: query.outcome = .maxTurns
        case .failed: query.outcome = .failed
        case .unknown: return nil
        }
        return query
    }

    init?(_ raw: BNTurnPreview, request: AgentTurnCalls.Request) {
        guard raw.hasTarget, let expected = Self.target(request),
              raw.target == expected,
              raw.target.turnID.utf8.elementsEqual(expected.turnID.utf8),
              raw.target.chatID.utf8.elementsEqual(expected.chatID.utf8),
              raw.target.workspaceID.utf8.elementsEqual(expected.workspaceID.utf8),
              expected.outcome == .failed || (raw.failure.isEmpty && !raw.failureCut),
              [raw.prompt, raw.response, raw.failure].allSatisfy({ $0.utf8.count <= Limits.promptPreviewMaxBytes })
        else { return nil }

        self.request = request
        prompt = Field(raw.prompt, cut: raw.promptCut)
        response = Field(raw.response, cut: raw.responseCut)
        failure = expected.outcome == .failed ? Field(raw.failure, cut: raw.failureCut) : nil
    }
}
