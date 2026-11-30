import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A36b. They cover what A36ChatAccountsTests.swift leaves
// open: the line of a chat at a limit when the reset is exactly midnight, and
// the values of the setting that the host does not write.

@Test func a36b_limitTextAtMidnightIsTheNextDay() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    // 12 Nov 2026 23:30 UTC, a Thursday.
    let now = Date(timeIntervalSince1970: 1_794_526_200)
    // 13 Nov 2026 00:00 UTC exactly, the next calendar day.
    let midnight = UInt64(1_794_528_000_000)
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: midnight, now: now, timeZone: utc, locale: posix) == "Account a is at its limit. It resets at Fri 12:00 AM.")
}

@Test func a36b_limitTextTheSameDayAtNoon() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    let now = Date(timeIntervalSince1970: 1_794_526_200)
    // 13 Nov 2026 00:00 in New York (UTC-5), the same afternoon as `now` there.
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let midnight = UInt64(1_794_528_000_000)
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: midnight, now: now, timeZone: newYork, locale: posix) == "Account a is at its limit. It resets at 7:00 PM.")
}

@Test func a36b_changeTreatsEveryOtherTextAsAutomatic() {
    #expect(ChatAccounts.Change(field: "manual") == .manual)
    #expect(ChatAccounts.Change(field: "Manual") == .automatic)
    #expect(ChatAccounts.Change(field: "MANUAL") == .automatic)
    #expect(ChatAccounts.Change(field: "anything") == .automatic)
    #expect(ChatAccounts.Change(field: "") == .automatic)
}
