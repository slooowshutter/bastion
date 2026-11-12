import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A31, the pure part: `NotifyRule` and
// `NextUnread`. The rules are in the doc comments of `Notify/NotifyRule.swift`.

private func chat(_ id: String, _ dot: AgentDot, workspace: String = "Standings tie-break", title: String = "Tie-break rule", tool: String = "") -> ChatDotInfo {
    ChatDotInfo(id: id, workspaceID: "w-\(workspace)", workspaceName: workspace, chatTitle: title, dot: dot, approvalTool: tool)
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func notes(
    _ previous: [String: AgentDot]?, _ current: [ChatDotInfo], onScreen: String? = nil, active: Bool = true, last: [String: Date] = [:], now: Date = t0
) -> [ChatNotification] {
    NotifyRule.notifications(previous: previous, current: current, onScreenChatID: onScreen, appActive: active, lastNotified: last, now: now)
}

@Test func a31_theThreeChangesThatNotify() {
    let needs = notes(["c1": .working], [chat("c1", .needsYou, tool: "Bash")])
    #expect(
        needs == [
            ChatNotification(
                chatID: "c1", workspaceID: "w-Standings tie-break", kind: .needsYou, title: "Standings tie-break · Tie-break rule needs you", body: "Approve or deny: Bash")
        ])
    let done = notes(["c1": .working], [chat("c1", .unread)])
    #expect(done.map(\.kind) == [.finished] && done.first?.title == "Standings tie-break · Tie-break rule finished" && done.first?.body == "")
    let failed = notes(["c1": .working], [chat("c1", .error)])
    #expect(failed.map(\.kind) == [.failed] && failed.first?.title == "Standings tie-break · Tie-break rule failed" && failed.first?.body == "")
    // A chat at a limit needs the owner and names no tool.
    #expect(notes(["c1": .idle], [chat("c1", .needsYou)]).first?.body == "")
    // To needsYou from any dot.
    for from in [AgentDot.idle, .working, .unread, .error] {
        #expect(notes(["c1": from], [chat("c1", .needsYou)]).count == 1, "\(from)")
    }
}

@Test func a31_theChangesThatDoNotNotify() {
    let quiet: [(AgentDot, AgentDot)] = [
        (.working, .idle), (.idle, .working), (.needsYou, .working), (.needsYou, .unread), (.needsYou, .error), (.unread, .error), (.idle, .unread),
        (.idle, .error), (.error, .unread), (.unread, .idle), (.working, .working), (.needsYou, .needsYou), (.unread, .unread),
    ]
    for (from, to) in quiet {
        #expect(notes(["c1": from], [chat("c1", to)]).isEmpty, "\(from) to \(to)")
    }
}

@Test func a31_onlyAChangeSeenLiveCounts() {
    // The first snapshot after a start or a reconnect.
    #expect(notes(nil, [chat("c1", .needsYou), chat("c2", .unread), chat("c3", .error)]).isEmpty)
    // A chat that was not there before.
    #expect(notes(["c1": .working], [chat("c1", .working), chat("c9", .needsYou)]).isEmpty)
    #expect(notes([:], [chat("c1", .needsYou)]).isEmpty)
}

@Test func a31_notWhileTheOwnerLooksAtTheChat() {
    let change = [chat("c1", .needsYou, tool: "Bash")]
    #expect(notes(["c1": .working], change, onScreen: "c1", active: true).isEmpty)
    #expect(notes(["c1": .working], change, onScreen: "c1", active: false).count == 1, "the app is not active")
    #expect(notes(["c1": .working], change, onScreen: "c2", active: true).count == 1, "another chat is on the screen")
    #expect(notes(["c1": .working], change, onScreen: nil, active: true).count == 1)
}

@Test func a31_atMostOneForAChatInTheGap() {
    #expect(Limits.notifyMinGap == 30)
    let change = [chat("c1", .unread), chat("c2", .unread)]
    let before: [String: AgentDot] = ["c1": .working, "c2": .working]
    let last = ["c1": t0.addingTimeInterval(-29.9)]
    #expect(notes(before, change, last: last).map(\.chatID) == ["c2"])
    #expect(notes(before, change, last: ["c1": t0.addingTimeInterval(-30)]).map(\.chatID) == ["c1", "c2"])
}

@Test func a31_theOrderAndTheNamesOfEmptyTitles() {
    let current = [
        chat("c3", .needsYou, workspace: "", title: "", tool: "Edit"),
        chat("c1", .error, workspace: "Admin charts", title: "Bars"),
        chat("c2", .idle),
    ]
    let out = notes(["c1": .working, "c2": .working, "c3": .working], current)
    #expect(out.map(\.chatID) == ["c3", "c1"])
    #expect(out.map(\.title) == ["New workspace · New chat needs you", "Admin charts · Bars failed"])
    #expect(out.first?.workspaceID == "w-")
}

@Test func a31_nextUnreadGoesByDotThenByTheOrderOfTheRail() {
    let rail = [
        chat("a", .unread), chat("b", .needsYou), chat("c", .idle), chat("d", .error), chat("e", .needsYou), chat("f", .working), chat("g", .unread),
    ]
    // needsYou first, in the order of the rail after the current chat, around the end.
    #expect(NextUnread.next(rail: rail, currentChatID: nil) == "b")
    #expect(NextUnread.next(rail: rail, currentChatID: "a") == "b")
    #expect(NextUnread.next(rail: rail, currentChatID: "b") == "e")
    #expect(NextUnread.next(rail: rail, currentChatID: "e") == "b")
    #expect(NextUnread.next(rail: rail, currentChatID: "f") == "b")
    #expect(NextUnread.next(rail: rail, currentChatID: "not in the rail") == "b")
    #expect(NextUnread.count(rail: rail) == 5)
}

@Test func a31_nextUnreadFallsToUnreadThenToError() {
    let rail = [chat("a", .unread), chat("b", .needsYou), chat("c", .idle), chat("d", .error), chat("g", .unread)]
    // The only chat that needs the owner is on the screen: unread is next.
    #expect(NextUnread.next(rail: rail, currentChatID: "b") == "g")
    let noNeeds = [chat("a", .unread), chat("c", .idle), chat("d", .error), chat("g", .unread)]
    #expect(NextUnread.next(rail: noNeeds, currentChatID: "a") == "g")
    #expect(NextUnread.next(rail: noNeeds, currentChatID: "g") == "a")
    #expect(NextUnread.next(rail: noNeeds, currentChatID: "d") == "g")
    let errors = [chat("a", .idle), chat("d", .error), chat("e", .working), chat("h", .error)]
    #expect(NextUnread.next(rail: errors, currentChatID: "d") == "h")
    #expect(NextUnread.next(rail: errors, currentChatID: "h") == "d")
    #expect(NextUnread.next(rail: [chat("d", .error)], currentChatID: "d") == nil, "the current chat is never the answer")
    #expect(NextUnread.next(rail: [chat("a", .idle), chat("b", .working)], currentChatID: "a") == nil)
    #expect(NextUnread.next(rail: [], currentChatID: nil) == nil)
    #expect(NextUnread.count(rail: [chat("d", .error)]) == 1 && NextUnread.count(rail: [chat("a", .idle), chat("b", .working)]) == 0)
}

@Test func a31_theTextOfTheCount() {
    #expect(NextUnread.countText(1) == "1" && NextUnread.countText(99) == "99" && NextUnread.countText(100) == "99+" && NextUnread.countText(0) == "0")
}
