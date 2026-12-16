import Testing
@testable import BastionKit

@Test func a4353_filteredToolsAndTurnsCheckTheSameContiguousSourceRange() {
    let limit = UInt64(Limits.readEventsMaxBytes)
    let high = UInt64.max - 1
    let cases: [(first: UInt64, through: UInt64, valid: Bool)] = [
        (0, 0, false), (0, .max, false), (1, 0, false), (high, 1, false),
        (1, high, false), (.max, .max, false),
        (1, 1, true), (1, limit, true), (1, limit + 1, false),
        (high - limit, high, false), (high - limit + 1, high, true),
        (high - 1, high, true), (high, high, true)
    ]
    for (first, through, valid) in cases {
        let tools = BNReadRecentTools.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = BastionID.make()
            $0.chatCreatedMs = 1
            $0.throughSeq = through
        }
        let turns = BNReadRecentTurns.with {
            $0.chatID = tools.chatID
            $0.workspaceID = tools.workspaceID
            $0.chatCreatedMs = tools.chatCreatedMs
            $0.throughSeq = through
        }
        let calls = RecentToolHistory(.with { $0.target = tools; $0.firstSeq = first }, target: tools)
        let history = RecentTurnHistory(.with { $0.target = turns; $0.firstSeq = first }, target: turns)
        let earlier: Bool? = valid ? first > 1 : nil
        #expect(calls?.hasEarlierEvents == earlier, "Tools from \(first) through \(through)")
        #expect(history?.hasEarlierEvents == earlier, "Turns from \(first) through \(through)")
    }
}
