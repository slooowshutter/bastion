import Foundation

/// A single recorded page, detached from the watched chat and its unread cursor.
public struct RecentToolHistory: Sendable {
    public let calls: [LoadedToolCall]
    public let hasEarlierEvents: Bool

    static func target(_ chat: BNChat) -> BNReadRecentTools? {
        guard BastionID.isValid(chat.workspaceID), BastionID.isValid(chat.chatID),
              chat.createdMs > 0, chat.createdMs <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000),
              chat.lastSeq > 0, chat.lastSeq < UInt64.max else { return nil }
        var target = BNReadRecentTools()
        target.workspaceID = chat.workspaceID
        target.chatID = chat.chatID
        target.chatCreatedMs = chat.createdMs
        target.throughSeq = chat.lastSeq
        return target
    }

    // Before filtering, each sequence number needs at least one byte of the journal page.
    static func validPage(first: UInt64, through: UInt64) -> Bool {
        first > 0 && first <= through && through < .max && through - first < UInt64(Limits.readEventsMaxBytes)
    }

    private struct Observation {
        let id: String
        let turn: String
        let kind: BNToolKind
        var cut = false
        var end: UInt64?
    }

    init?(_ page: BNRecentTools, target: BNReadRecentTools) {
        guard page.hasTarget, page.target == target,
              page.target.workspaceID.utf8.elementsEqual(target.workspaceID.utf8),
              page.target.chatID.utf8.elementsEqual(target.chatID.utf8),
              Self.validPage(first: page.firstSeq, through: target.throughSeq) else { return nil }

        // Filtering on the host leaves gaps. Sequence numbers must still
        // advance and each item must belong to one and only one turn.
        var last = page.firstSeq - 1
        var observed: [String: Observation] = [:]
        var state = ChatState()
        for event in page.events {
            guard event.seq > last, event.seq <= target.throughSeq,
                  event.tsMs > 0, event.tsMs <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000),
                  !event.hasRawRef, Self.valid(event.turnID), Self.valid(event.itemID),
                  let item = Self.tool(event) else { return nil }
            last = event.seq
            var call = observed[item.itemID] ?? Observation(id: item.itemID, turn: event.turnID, kind: item.toolKind)
            guard call.end == nil, call.id.utf8.elementsEqual(item.itemID.utf8),
                  call.turn.utf8.elementsEqual(event.turnID.utf8), call.kind == item.toolKind else { return nil }
            if case .itemStarted = event.body, observed[item.itemID] != nil { return nil }
            call.cut = call.cut || item.inputCut
            if [.completed, .failed, .cancelled, .declined].contains(item.status) {
                guard case .itemCompleted = event.body else { return nil }
                call.end = event.seq
            } else if !item.output.isEmpty || item.outputCut { return nil }
            observed[item.itemID] = call
            ChatStore.apply(&state, event)
        }

        let rows = ChatRows.make(state, timeZone: .current, locale: .current)
        var finished: [(UInt64, LoadedToolCall)] = []
        for call in LoadedToolCall.history(in: state, rows: rows) {
            guard let record = observed[call.id], let end = record.end else { continue }
            finished.append((end, call.recorded(at: end, hideInput: record.cut)))
        }
        guard finished.count == observed.values.filter({ $0.end != nil }).count else { return nil }
        calls = finished.sorted { $0.0 > $1.0 }.map(\.1)
        hasEarlierEvents = page.firstSeq > 1
    }

    private static func valid(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= Limits.eventNameMaxBytes &&
            !value.unicodeScalars.contains {
                $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
            }
    }

    private static func tool(_ event: BNAgentEvent) -> BNItem? {
        let item: BNItem
        switch event.body {
        case .itemStarted(let body): item = body.item
        case .itemUpdated(let body): item = body.item
        case .itemCompleted(let body): item = body.item
        default: return nil
        }
        guard item.kind == .toolCall, event.itemID.utf8.elementsEqual(item.itemID.utf8),
              item.toolKind != .unspecified, item.status != .unspecified,
              !item.redacted, item.blocks.isEmpty, !item.synthetic, item.text.isEmpty, !item.textCut,
              item.model.isEmpty, !item.hasEstimatedTokens, item.name.isEmpty, item.title.isEmpty,
              item.parentItemID.isEmpty, item.inputJson.utf8.count <= Limits.toolInputEventMaxBytes,
              item.output.utf8.count <= Limits.toolOutputEventMaxBytes,
              !item.inputCut || item.inputJson.isEmpty, !item.outputCut || item.output.isEmpty else { return nil }
        if case .UNRECOGNIZED = item.toolKind { return nil }
        if case .UNRECOGNIZED = item.status { return nil }
        return item
    }
}
