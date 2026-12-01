import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A710: the rule of 7.1 on the phone (`PhoneNotifyRule`), on every row of
// `tests/fixtures/notify/rule.json`, and the four rules decided after the
// check of E707a, with a clock that the test moves (the `now` of each call).

private let a710r_t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let a710r_gap = Limits.notifyMinGap

private func a710r_chat(
    _ dot: AgentDot, id: String = "c", followed: Bool = true, held: Bool = false, ended: Bool = false, archived: Bool = false, tool: String = ""
) -> PhoneNotifyChat {
    PhoneNotifyChat(
        info: ChatDotInfo(id: id, workspaceID: "w", workspaceName: "caracas", chatTitle: "Tie-break rule", dot: dot, approvalTool: tool),
        followed: followed, held: held, endedBeforeFirstTurn: ended, archived: archived)
}

private func a710r_step(_ memory: inout PhoneNotifyMemory, _ chats: [PhoneNotifyChat], at seconds: TimeInterval, onScreen: String? = nil, active: Bool = false) -> [ChatNotification.Kind] {
    PhoneNotifyRule.step(&memory, chats: chats, onScreenChatID: onScreen, appActive: active, now: a710r_t0.addingTimeInterval(seconds)).map(\.kind)
}

/// The rows of the table, read from the repository.
private func a710r_rows() throws -> [[String: Any]] {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("tests/fixtures/notify/rule.json"))
    guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw PhoneTestFailure("rule.json is not a list") }
    return rows
}

@Test func a710_ruleVectors() throws {
    let rows = try a710r_rows()
    #expect(rows.count == 240)
    for row in rows {
        guard let afterName = row["after"] as? String, let after = AgentDot(rawValue: afterName), let onScreen = row["on_screen"] as? Bool,
            let active = row["active"] as? Bool, let gapOK = row["gap_ok"] as? Bool
        else { throw PhoneTestFailure("a row that does not read: \(row)") }
        let before = (row["before"] as? String).flatMap(AgentDot.init(rawValue:))
        let expect = (row["expect"] as? String).flatMap(ChatNotification.Kind.init(rawValue:))
        var memory = PhoneNotifyMemory(previous: before.map { ["c": $0] } ?? [:])
        // The gap is not over: the last notification was a second ago.
        if !gapOK { memory.lastShown["c"] = a710r_t0.addingTimeInterval(-1) }
        let got = a710r_step(&memory, [a710r_chat(after)], at: 0, onScreen: onScreen ? "c" : nil, active: active)
        #expect(got == (expect.map { [$0] } ?? []), "\(row)")
        #expect(memory.previous?["c"] == after, "the dot is kept: \(row)")
    }
}

@Test func a710_firstStateGivesNothing() {
    var memory = PhoneNotifyMemory()
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 0).isEmpty)
    #expect(memory.previous == ["c": .needsYou])
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 2) == [.needsYou])
    // A connection that drops: no before again.
    memory.forgetBefore()
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 3).isEmpty)
}

/// Rule 1: a "needs you" inside the gap is shown when the gap ends, if the
/// chat still needs the owner; a "finished" or "failed" inside it is dropped.
@Test func a710_needsYouInsideTheGapComesAtItsEnd() {
    var memory = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 0) == [.needsYou])
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 2).isEmpty, "inside the gap")
    #expect(PhoneNotifyRule.nextDue(memory) == a710r_t0.addingTimeInterval(a710r_gap))
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: a710r_gap - 0.001).isEmpty, "not yet")
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: a710r_gap) == [.needsYou], "at the end of the gap")
    #expect(PhoneNotifyRule.nextDue(memory) == nil)

    // One that no longer needs the owner when the gap ends: nothing.
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: a710r_gap + 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: a710r_gap + 2).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: a710r_gap + 3).isEmpty)
    #expect(PhoneNotifyRule.nextDue(memory) == nil, "left needs you: nothing waits")

    // The owner looks at it when the gap ends: nothing.
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: a710r_gap + 4).isEmpty)
    #expect(PhoneNotifyRule.nextDue(memory) == a710r_t0.addingTimeInterval(2 * a710r_gap))
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 2 * a710r_gap, onScreen: "c", active: true).isEmpty)
    #expect(PhoneNotifyRule.nextDue(memory) == nil)

    // A "finished" inside the gap is dropped, and never comes later.
    var other = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&other, [a710r_chat(.unread)], at: 0) == [.finished])
    #expect(a710r_step(&other, [a710r_chat(.working)], at: 1).isEmpty)
    #expect(a710r_step(&other, [a710r_chat(.error)], at: 2).isEmpty)
    #expect(PhoneNotifyRule.nextDue(other) == nil)
    #expect(a710r_step(&other, [a710r_chat(.error)], at: a710r_gap + 1).isEmpty)
}

/// Rule 2: an agent that ends before its first turn completes is "failed".
@Test func a710_endBeforeFirstTurnIsFailed() {
    var memory = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&memory, [a710r_chat(.unread, ended: true)], at: 0) == [.failed])
    var idle = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&idle, [a710r_chat(.idle, ended: true)], at: 0) == [.failed])
    var normal = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&normal, [a710r_chat(.unread)], at: 0) == [.finished])
}

/// Rule 3: a notification that was not shown starts no gap.
@Test func a710_notShownStartsNoGap() {
    var memory = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 0) == [.needsYou])
    PhoneNotifyRule.notShown(&memory, chatID: "c", at: a710r_t0)
    #expect(memory.lastShown["c"] == nil)
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 2) == [.needsYou], "no gap: at once")

    // One inside the gap of a shown one, then that one not shown: the
    // "needs you" that waits comes at once.
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 3).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 4).isEmpty)
    PhoneNotifyRule.notShown(&memory, chatID: "c", at: a710r_t0.addingTimeInterval(2))
    #expect(PhoneNotifyRule.nextDue(memory) == a710r_t0.addingTimeInterval(2))
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 5) == [.needsYou])
    // Another time changes nothing.
    PhoneNotifyRule.notShown(&memory, chatID: "c", at: a710r_t0)
    #expect(memory.lastShown["c"] == a710r_t0.addingTimeInterval(5))
}

/// Rule 4: nothing for a chat of an archived workspace, also at the end of a gap.
@Test func a710_nothingForAnArchivedWorkspace() {
    var memory = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&memory, [a710r_chat(.needsYou, archived: true)], at: 0).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.working, archived: true)], at: 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.unread, archived: true)], at: 2).isEmpty)
    // A "needs you" that waits, and the archive starts.
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 3) == [.needsYou])
    #expect(a710r_step(&memory, [a710r_chat(.working)], at: 4).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou)], at: 5).isEmpty)
    #expect(PhoneNotifyRule.nextDue(memory) != nil)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou, archived: true)], at: 3 + a710r_gap).isEmpty)
    #expect(PhoneNotifyRule.nextDue(memory) == nil)
}

/// 7.1, the phone: no "finished" or "failed" for a chat whose stream it does
/// not read; a held chat keeps its dot and gives nothing until it catches up;
/// a chat that is gone is forgotten.
@Test func a710_unfollowedHeldAndGone() {
    var memory = PhoneNotifyMemory(previous: ["c": .working, "d": .working])
    let got = a710r_step(&memory, [a710r_chat(.unread, followed: false), a710r_chat(.error, id: "d", followed: false)], at: 0)
    #expect(got.isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.working, followed: false)], at: 1).isEmpty)
    #expect(a710r_step(&memory, [a710r_chat(.needsYou, followed: false)], at: 2) == [.needsYou], "needs you comes from the host stream")
    #expect(memory.lastShown["d"] == nil && memory.previous?["d"] == nil, "d is gone")

    var held = PhoneNotifyMemory(previous: ["c": .working])
    #expect(a710r_step(&held, [a710r_chat(.unread, held: true)], at: 0).isEmpty)
    #expect(held.previous?["c"] == .working)
    #expect(a710r_step(&held, [a710r_chat(.error)], at: 1) == [.failed], "caught up: the failure is known")
}
