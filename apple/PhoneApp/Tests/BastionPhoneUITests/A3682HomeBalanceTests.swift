import Foundation
import Testing
@testable import BastionPhoneUI

@Test func a3682_onlyVerifiedWindowsForTheExactAccountCanClaimABalance() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = now.addingTimeInterval(3600)
    func reading(_ name: String, _ used: Double, owner: String = "Other") -> PhoneUsageReport.Limit {
        .init(id: .init(kind: "claude", account: owner, name: name), percent: used, reset: reset, expired: false)
    }
    let five = PhoneAccountWindow.five.rawValue
    let week = PhoneAccountWindow.week.rawValue
    let windows = [reading(five, 85), reading(week, 38), reading("weekly_fable", 100)]
    var account = PhoneHomeUsageAccount(id: .init(kind: "claude", name: "Other"), title: "Other",
                                        organization: "Studio", windows: windows)
    #expect(account.matchedAllowance(for: five, now: now) == .low(15))
    #expect(account.matchedAllowance(for: week, now: now) == .remaining(62))
    #expect(account.matchedAllowance(for: "weekly_fable", now: now) == .reached)
    #expect(account.matchedAllowance(for: week, now: reset) == nil)
    #expect(account.matchedAllowance(for: "missing", now: now) == nil)
    account.usageNote = "Incomplete readings"
    #expect(account.matchedAllowance(for: week, now: now) == nil)
    account.usageNote = nil
    account.windows.append(reading(week, 99))
    #expect(account.matchedAllowance(for: week, now: now) == nil)
    account.windows = [reading(week, 38, owner: "Someone else")]
    #expect(account.matchedAllowance(for: week, now: now) == nil)
}
