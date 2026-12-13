import BastionKit
import Foundation
import Testing

@testable import BastionPhoneUI

@Test func a3634_theSelectedWindowAloneEmphasizesTheVerifiedClaudeAccount() {
    let now = Date()
    let reset = now.addingTimeInterval(60)
    func window(_ key: PhoneAccountWindow, _ percent: Double?, kind: String = "claude") -> PhoneUsageReport.Limit {
        .init(id: .init(kind: kind, account: "Work", name: key.rawValue), percent: percent, reset: reset, expired: false)
    }
    var row = PhoneHomeUsageAccount(id: .init(kind: "claude", name: "Work"), title: "Work", organization: "Studio",
                                    windows: [window(.week, 80), window(.five, 79.9)])
    #expect(!row.warns(.five, now: now))
    #expect(row.warns(.week, now: now))
    #expect(!row.warns(.week, now: reset))
    row.windows = [window(.five, 100), window(.week, nil)]
    #expect(row.warns(.five, now: now))
    #expect(!row.warns(.week, now: now))
    row.windows.append(window(.five, 85))
    #expect(!row.warns(.five, now: now))
    row.windows = [window(.five, 90, kind: "codex")]
    #expect(!row.warns(.five, now: now))
    row.windows = [window(.five, 95)]
    row.usageNote = "Incomplete readings"
    #expect(!row.warns(.five, now: now))
}
