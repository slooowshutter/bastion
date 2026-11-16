import Foundation
import Testing

@testable import PitwallKit

// Tests of card A42 (round 3 of its review): the usage sheet never merges
// two kinds that share an account name. Account "a" of Claude and account
// "a" of Codex are two accounts (CONTRACTS-5.md 13.1, 12.3), and each limit
// sample carries its kind (`LimitSample.agent`, 12.1). A host of an older
// part sends no kind: its lines are as before.

private let hour: UInt64 = 3_600_000
/// Monday 9 Nov 2026 00:00:00 UTC.
private let monday: UInt64 = 1_794_182_400_000

private func point(_ kind: String, _ account: String, _ window: String, _ percent: Double, at hours: UInt64, trigger: String = "event", turn: String = "")
    -> LimitPoint
{
    LimitPoint(
        tsMs: monday + hours * hour, account: account, window: window, usedPercent: percent, trigger: trigger, chatID: turn.isEmpty ? "" : "c1",
        turnID: turn, kind: kind)
}

private let twoKinds = [
    point("claude", "a", "session", 20, at: 9),
    point("codex", "a", "session", 60, at: 9),
    point("claude", "a", "session", 30, at: 10),
    point("codex", "a", "session", 90, at: 10),
    point("claude", "b", "session", 5, at: 9),
]

@Test func a42_theLinesOfTwoKindsThatShareAnAccountNameAreTwoLines() {
    let lines = UsageBoard.limitLines(points: twoKinds, fromMs: monday, toMs: monday + 24 * hour)
    // By the account, then the kind, then the window.
    #expect(lines.map(\.kind) == ["claude", "codex", "claude"] && lines.map(\.account) == ["a", "a", "b"])
    #expect(lines[0].dots.map(\.percent) == [20, 30] && lines[1].dots.map(\.percent) == [60, 90], "no sample of one kind is on the line of the other")
    #expect(Set(lines.map(\.id)).count == 3)

    // The names: the agent of the kind where two kinds share "a", and the
    // plain name where none does.
    let names = UsageBoard.kindNames(agents: AgentSamples.agents)
    #expect(names == ["claude": "Claude Code", "codex": "Codex", "acp": "OpenCode"], "the built-in entries, not \"Codex local\"")
    #expect(lines.map { UsageBoard.limitName(of: $0, among: lines, kindNames: names) } == ["Claude Code · a · Session", "Codex · a · Session", "b · Session"])
    // A kind with no entry in the registry is named by its word.
    #expect(UsageBoard.limitName(of: lines[1], among: lines, kindNames: [:]) == "codex · a · Session")
}

@Test func a42_aHostOfAnOlderPartWithNoKindIsAsBefore() {
    let old = [
        LimitPoint(tsMs: monday + 9 * hour, account: "a", window: "session", usedPercent: 20),
        LimitPoint(tsMs: monday + 10 * hour, account: "a", window: "session", usedPercent: 30),
        LimitPoint(tsMs: monday + 9 * hour, account: "a", window: "weekly_all", usedPercent: 40),
    ]
    let lines = UsageBoard.limitLines(points: old, fromMs: monday, toMs: monday + 24 * hour)
    #expect(lines.map(\.id) == ["a/session", "a/weekly_all"] && lines.allSatisfy { $0.kind.isEmpty })
    #expect(lines.map { UsageBoard.limitName(of: $0, among: lines, kindNames: ["claude": "Claude Code"]) } == ["a · Session", "a · Week, all models"])
    #expect(UsageBoard.riseGrid(points: old, account: "a", window: "session", utcOffsetMinutes: 0).cells[0][10] == 10)
}

@Test func a42_theIDOfALineGivesItsKindAccountAndWindowBack() {
    let line = LimitLine(account: "Claude Max 1", window: "weekly_all", dots: [], resets: [], kind: "claude")
    let key = UsageBoard.limitKey(ofID: line.id)
    #expect(key?.kind == "claude" && key?.account == "Claude Max 1" && key?.window == "weekly_all")
    let old = UsageBoard.limitKey(ofID: "a/session")
    #expect(old?.kind == "" && old?.account == "a" && old?.window == "session")
    // A native window name can hold "/": the account ends at the first one.
    let native = UsageBoard.limitKey(ofID: LimitLine(account: "work", window: "primary/x", dots: [], resets: [], kind: "codex").id)
    #expect(native?.account == "work" && native?.window == "primary/x" && native?.kind == "codex")
    #expect(UsageBoard.limitKey(ofID: "tokens") == nil)
}

@Test func a42_theRiseOfALimitAndTheChangesOfATurnAreOfOneKind() {
    // The rise of Codex "a" is 30 points at 10, the one of Claude "a" 10.
    #expect(UsageBoard.riseGrid(points: twoKinds, kind: "codex", account: "a", window: "session", utcOffsetMinutes: 0).cells[0][10] == 30)
    #expect(UsageBoard.riseGrid(points: twoKinds, kind: "claude", account: "a", window: "session", utcOffsetMinutes: 0).cells[0][10] == 10)

    // A turn whose samples are of two kinds with one account name has two changes.
    var row = UsageRowValue(keys: ["c1/t1"])
    row.chatID = "c1"
    row.turnID = "t1"
    let points = [
        point("claude", "a", "session", 20, at: 9, trigger: "turn_start", turn: "t1"),
        point("claude", "a", "session", 23, at: 10, trigger: "turn_end", turn: "t1"),
        point("codex", "a", "session", 50, at: 9, trigger: "turn_start", turn: "t1"),
        point("codex", "a", "session", 58, at: 10, trigger: "turn_end", turn: "t1"),
    ]
    #expect(UsageBoard.turnRows(rows: [row], points: points).first?.changes == ["Session +3%", "Session +8%"])
}

@Test func a42_aSampleOfTheHostCarriesItsKind() {
    var sample = PWLimitSample()
    sample.tsMs = 5
    sample.agent = "codex"
    sample.account = "a"
    sample.standardWindow = "session"
    sample.usedPercent = 61
    #expect(LimitPoint(sample).kind == "codex")
    sample.agent = ""
    #expect(LimitPoint(sample) == LimitPoint(tsMs: 5, account: "a", window: "session", usedPercent: 61, trigger: ""), "no kind: as before")
}
