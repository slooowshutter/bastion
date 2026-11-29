import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of the cards A36a and A36b, the pure part:
// `ChatAccounts`. CONTRACTS-6.md section 9.

private func account(_ agent: String, _ name: String) -> BNAgentAccount {
    var account = BNAgentAccount()
    account.accountID = "id-\(agent)-\(name)"
    account.agent = agent
    account.name = name
    return account
}

@Test func a36a_theAccountsOfThePicker() {
    let accounts = [account("claude", "b"), account("codex", "main"), account("claude", "a"), account("claude", "b"), account("acp", "x")]
    #expect(ChatAccounts.names(of: accounts) == ["b", "a"])
    #expect(ChatAccounts.names(of: []) == ["a"])
    #expect(ChatAccounts.names(of: [account("codex", "main")]) == ["a"])
    #expect(ChatAccounts.label("b") == "Account b")
}

@Test func a36a_theWordsOfTheConfirmation() {
    #expect(ChatAccounts.confirmText(from: "a", to: "b") == "Continue this chat on account b? It leaves account a at the end of the turn that runs, or now when none runs.")
    #expect(ChatAccounts.costs.count == 3 && ChatAccounts.costs[0] == "The first request on the new account reads the whole chat again, with no cache.")
}

@Test func a36b_theOtherAccounts() {
    #expect(ChatAccounts.others(["a", "b", "c"], current: "b") == ["a", "c"])
    #expect(ChatAccounts.others(["a"], current: "a").isEmpty)
    #expect(ChatAccounts.others(["a", "b"], current: "z") == ["a", "b"])
}

@Test func a36b_theLineOfAChatAtALimit() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    // 12 Nov 2026 14:00:00 UTC, a Thursday.
    let now = Date(timeIntervalSince1970: 1_794_492_000)
    let sameDay = UInt64((now.timeIntervalSince1970 + 100 * 60) * 1000)
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: sameDay, now: now, timeZone: utc, locale: posix) == "Account a is at its limit. It resets at 3:40 PM.")
    let nextWeek = UInt64((now.timeIntervalSince1970 + 5 * 86_400 + 100 * 60) * 1000)
    #expect(ChatAccounts.limitText(account: "b", resetsAtMs: nextWeek, now: now, timeZone: utc, locale: posix) == "Account b is at its limit. It resets at Tue 3:40 PM.")
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: 0, now: now, timeZone: utc, locale: posix) == "Account a is at its limit. The time of its reset is not known.")
    // The day is the day of the time zone: 23:30 in New York is the day before.
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let late = UInt64((now.timeIntervalSince1970 + 14.5 * 3600) * 1000)
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: late, now: now, timeZone: utc, locale: posix) == "Account a is at its limit. It resets at Fri 4:30 AM.")
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: late, now: now, timeZone: newYork, locale: posix) == "Account a is at its limit. It resets at 11:30 PM.")
}

/// To-do 23: the words of the switch say when the chat goes on by itself.
@Test func t23_theSwitchSaysWhenTheChatGoesOn() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    // 12 Nov 2026 14:00:00 UTC, a Thursday.
    let now = Date(timeIntervalSince1970: 1_794_492_000)
    let reset = UInt64((now.timeIntervalSince1970 + 100 * 60) * 1000)
    // Armed by the engine: its time.
    #expect(ChatAccounts.goOnText(continuesAtMs: reset + 60_000, resetsAtMs: reset, now: now, timeZone: utc, locale: posix) == "Automatically restart at 3:41 PM")
    // Off: a minute after the reset, what turning it on arms.
    #expect(ChatAccounts.goOnText(continuesAtMs: 0, resetsAtMs: reset, now: now, timeZone: utc, locale: posix) == "Automatically restart at 3:41 PM")
    let weekly = UInt64((now.timeIntervalSince1970 + 4 * 86_400) * 1000)
    #expect(ChatAccounts.goOnText(continuesAtMs: weekly + 60_000, resetsAtMs: weekly, now: now, timeZone: utc, locale: posix) == "Automatically restart at Mon 2:01 PM")
    #expect(ChatAccounts.goOnText(continuesAtMs: 0, resetsAtMs: 0, now: now, timeZone: utc, locale: posix) == "Automatically restart")
    // The line itself no longer says it.
    #expect(ChatAccounts.limitText(account: "a", resetsAtMs: reset, now: now, timeZone: utc, locale: posix) == "Account a is at its limit. It resets at 3:40 PM.")
}

@Test func a36b_theSettingOfTheOrganization() {
    #expect(ChatAccounts.Change(field: "manual") == .manual)
    #expect(ChatAccounts.Change(field: "automatic") == .automatic && ChatAccounts.Change(field: "") == .automatic && ChatAccounts.Change(field: "Manual") == .automatic)
    #expect(ChatAccounts.Change.allCases.map(\.title) == ["Automatic", "Manual"] && ChatAccounts.Change.manual.rawValue == "manual")
}

/// To-do 23: the chat's own choice wins; empty follows its organization, which is on unless "off".
@Test func t23_whetherAChatGoesOnByItself() {
    #expect(ChatAccounts.goesOn(chat: "", organization: ""))
    #expect(ChatAccounts.goesOn(chat: "", organization: "on"))
    #expect(!ChatAccounts.goesOn(chat: "", organization: "off"))
    #expect(ChatAccounts.goesOn(chat: "on", organization: "off"))
    #expect(!ChatAccounts.goesOn(chat: "off", organization: "on"))
}
