import Foundation

/// A Chief result may be replaced without changing its ID or creation time.
public enum CheckedChiefAnswer {
    /// Protobuf equality verifies all fields and their order, but Swift compares canonically equivalent strings as equal.
    public static func matches(_ a: BNChiefItem, _ b: BNChiefItem) -> Bool {
        func same(_ left: String, _ right: String) -> Bool { left.utf8.elementsEqual(right.utf8) }
        return a == b && same(a.itemID, b.itemID) && same(a.threadID, b.threadID)
            && same(a.workspaceID, b.workspaceID) && same(a.planID, b.planID) && same(a.laneID, b.laneID)
            && same(a.title, b.title) && same(a.body, b.body) && same(a.pullRequestURL, b.pullRequestURL)
            && same(a.cost, b.cost) && same(a.choiceID, b.choiceID) && same(a.note, b.note)
            && zip(a.choices, b.choices).allSatisfy { same($0.choiceID, $1.choiceID) && same($0.label, $1.label) }
            && zip(a.decisions, b.decisions).allSatisfy { same($0.question, $1.question) && same($0.answer, $1.answer) }
    }

    public static func eligible(_ item: BNChiefItem) -> Bool {
        func text(_ value: String, max: Int) -> Bool {
            value.utf8.count <= max && value.unicodeScalars.contains { !$0.properties.isWhitespace }
        }
        guard item.unknownFields.data.isEmpty, ChiefState.isOpen(item), item.choiceID.isEmpty, item.note.isEmpty,
              BastionID.isValid(item.itemID), BastionID.isValid(item.threadID),
              item.workspaceID.isEmpty || BastionID.isValid(item.workspaceID),
              item.createdMs > 0, Int64(exactly: item.createdMs) != nil,
              text(item.title, max: Limits.chiefTextMaxBytes), text(item.body, max: Limits.chiefTextMaxBytes),
              item.choices.count <= Limits.chiefChoicesMax,
              item.decisions.allSatisfy({ $0.unknownFields.data.isEmpty && $0.atMs > 0 && Int64(exactly: $0.atMs) != nil })
        else { return false }
        var ids = Set<String>()
        var labels = Set<String>()
        for choice in item.choices {
            guard choice.unknownFields.data.isEmpty, text(choice.choiceID, max: Limits.eventNameMaxBytes),
                  text(choice.label, max: Limits.eventNameMaxBytes),
                  ids.insert(choice.choiceID).inserted, labels.insert(choice.label).inserted else { return false }
        }
        switch item.kind {
        case .question: return true
        case .result: return ids == ["right", "wrong"]
        case .test: return ids == ["works", "does_not_work"]
        default: return false
        }
    }

    public static func request(_ item: BNChiefItem, choiceID: String, note: String) -> BNAnswerCurrentChiefItem? {
        var request = BNAnswerCurrentChiefItem()
        request.expectedItem = item
        request.answer.itemID = item.itemID
        request.answer.choiceID = choiceID
        // Match Rust str::trim without changing interior or canonically equivalent scalars.
        let scalars = note.unicodeScalars
        if let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
           let last = scalars.lastIndex(where: { !$0.properties.isWhitespace }) {
            request.answer.note = String(scalars[first...last])
        }
        return valid(request) ? request : nil
    }

    static func valid(_ request: BNAnswerCurrentChiefItem) -> Bool {
        let item = request.expectedItem
        let answer = request.answer
        let note = answer.note
        guard request.hasExpectedItem, request.hasAnswer, request.unknownFields.data.isEmpty,
              eligible(item), answer.unknownFields.data.isEmpty, answer.itemID.utf8.elementsEqual(item.itemID.utf8),
              note.utf8.count <= Limits.chiefTextMaxBytes,
              note.unicodeScalars.first?.properties.isWhitespace != true,
              note.unicodeScalars.last?.properties.isWhitespace != true else { return false }
        if answer.choiceID.isEmpty { return item.kind == .question && !note.isEmpty }
        guard item.choices.contains(where: { $0.choiceID.utf8.elementsEqual(answer.choiceID.utf8) }) else { return false }
        switch (item.kind, answer.choiceID) {
        case (.result, "wrong"), (.test, "does_not_work"): return !note.isEmpty
        default: return true
        }
    }

    public static func accepts(_ reply: BNChiefItem, for request: BNAnswerCurrentChiefItem) -> Bool {
        guard valid(request), reply.answeredMs >= request.expectedItem.createdMs,
              Int64(exactly: reply.answeredMs) != nil else { return false }
        var expected = request.expectedItem
        expected.answeredMs = reply.answeredMs
        expected.choiceID = request.answer.choiceID
        expected.note = request.answer.note
        return matches(expected, reply)
    }
}
