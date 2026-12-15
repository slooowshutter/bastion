import Foundation

extension BNChatPreview {
    static func request(for chat: BNChat) -> BNReadChatPreview? {
        guard let source = RecentToolHistory.target(chat) else { return nil }
        var target = BNReadChatPreview()
        target.workspaceID = source.workspaceID
        target.chatID = source.chatID
        target.chatCreatedMs = source.chatCreatedMs
        target.throughSeq = source.throughSeq
        return target
    }

    /// Missing text is legitimate. Reject a mismatched or unsafe response
    /// so the caller can distinguish it from a chat without a reply.
    func verifiedLine(for request: BNReadChatPreview) throws -> String? {
        let invalid = CommandError(code: .failedPrecondition, message: "The recorded reply could not be verified.")
        guard hasTarget, target == request else { throw invalid }
        if replySeq == 0 && line.isEmpty { return nil }
        guard replySeq > 0, replySeq <= request.throughSeq, !line.isEmpty,
              line.utf8.count <= Limits.titleMaxBytes,
              line == line.trimmingCharacters(in: .whitespacesAndNewlines),
              !line.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || $0.properties.generalCategory == .control
                      || CharacterSet.newlines.contains($0)
              }),
              !ToolCallText.sensitive(line), !ToolCallText.unsafeForChat(line), !ToolCallText.hasPrivateContent(line),
              !line.contains(/(?i)\b(?:www\.|mailto:|data:|file:)/) else { throw invalid }
        return line
    }
}
