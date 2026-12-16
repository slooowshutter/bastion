#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4354_shortRecordedTimesDoNotRoundToZero() throws {
    var chat = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 4).chats[0]
    chat.createdMs = 1
    let target = try #require(RecentTurnHistory.target(chat))
    let clock = try #require(PhoneModel.HostClock.verified("mac", hostTimeMs: 15_000, now: Date(timeIntervalSince1970: 15)))
    for ms: UInt64? in [nil, 0, 321] {
        var page = BNRecentTurns()
        page.target = target
        page.firstSeq = 1
        page.turns = [.with {
            $0.startedSeq = 1
            $0.startedMs = 10_000
            $0.outcome.seq = 3
            $0.outcome.completedMs = 10_500
            $0.outcome.status = .completed
            if let ms { $0.outcome.durationMs = ms }
        }]
        let history = try #require(RecentTurnHistory(page, target: target))
        let view = PhoneAgentTurnHistory(report: history, clock: clock, close: {})
            .frame(width: PhoneTheme.Drawer.width)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let row = try #require(a3012Nodes(root).first { $0.id == "inspect.history.turn" })
        let line: String? = row.object.accessibilityLabel?() ?? nil
        let label = try #require(line)
        #expect(label.contains("Elapsed 500 ms including waits"))
        let expected = ms == nil ? "Duration not reported" : ms == 0 ? "Reported 0s" : "Reported 321 ms"
        #expect(label.contains(expected))
    }
}
#endif
