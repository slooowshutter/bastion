import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A31 for the pure part, beyond the acceptance tests.

private func chat(_ id: String, _ dot: AgentDot, tool: String = "") -> ChatDotInfo {
    ChatDotInfo(id: id, workspaceID: "w1", workspaceName: "Standings tie-break", chatTitle: "Chat \(id)", dot: dot, approvalTool: tool)
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func a31_theGapOfOneChatDoesNotHoldBackAnother() {
    let current = [chat("c1", .unread), chat("c2", .unread), chat("c3", .unread)]
    let previous: [String: AgentDot] = ["c1": .working, "c2": .working, "c3": .working]
    // c1 is inside its gap; c2 and c3 are not and both keep their own gap.
    let last = ["c1": t0.addingTimeInterval(-5), "c2": t0.addingTimeInterval(-31)]
    let out = NotifyRule.notifications(previous: previous, current: current, onScreenChatID: nil, appActive: false, lastNotified: last, now: t0)
    #expect(out.map(\.chatID) == ["c2", "c3"])
}

@Test func a31_nextUnreadDoesNotLoopWithTheSameChatTwice() {
    // The same chat ID twice in the rail: the current chat is never the
    // answer, and the walk must not visit it nor hang.
    let rail = [chat("a", .needsYou), chat("a", .needsYou), chat("b", .unread)]
    #expect(NextUnread.next(rail: rail, currentChatID: "a") == "b")
    // Only the repeated current chat has the dot: there is no answer.
    #expect(NextUnread.next(rail: [chat("a", .unread), chat("a", .unread)], currentChatID: "a") == nil)
    // The current chat is not in the rail: the first of the dot from the top.
    #expect(NextUnread.next(rail: [chat("a", .unread), chat("a", .unread)], currentChatID: "z") == "a")
}
