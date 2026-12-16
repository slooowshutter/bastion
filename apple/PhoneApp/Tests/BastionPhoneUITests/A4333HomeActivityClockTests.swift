import Foundation
import SwiftUI
import Testing
@testable import BastionPhoneUI

private let end4333: UInt64 = 1_790_000_000_000
private let now4333 = Date(timeIntervalSince1970: Double(end4333) / 1000)

private func row4333(_ host: String, _ ms: UInt64) -> PhoneDrawerRow {
    var space = PhoneSample.chatWorkspace
    space.id = "same"
    let chat = PhoneDrawerChat(id: "chat", title: "Check changes", state: .working, age: "now", activeMs: ms)
    return PhoneDrawerRow(recordID: host, workspace: space, projectID: "project", chats: [chat])
}

@Test func a4333_activityAndRecentCompareTheSameInstantAcrossMacs() throws {
    let hour = PhoneActivity.hourMs
    let day = UInt64(PhoneActivity.hourCount) * hour
    let rows = [row4333("fast", end4333 + 300_000), row4333("slow", end4333 - hour - 599_999),
                row4333("tie", end4333 - 300_000), row4333("boundary", end4333 - hour + 600_000),
                row4333("old", end4333 - day + 1), row4333("fast", end4333 - 1)]
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let report = PhoneActivity(home: home, now: now4333, clocks: [
        "fast": .init(recordID: "fast", offset: 600), "slow": .init(recordID: "slow", offset: -600),
        "boundary": .init(recordID: "boundary", offset: 600), "old": .init(recordID: "old", offset: 600)
    ])
    #expect(report.count == 4 && !report.invalidTimes)
    #expect(report.hours[0].updates.map(\.row.recordID) == ["fast", "tie", "slow"])
    #expect(report.hours[1].updates.map(\.row.recordID) == ["boundary"])
    let recent = report.recent
    #expect(recent.map(\.row.recordID) == ["fast", "tie", "slow", "boundary"])
    #expect(recent[0].chat.activeMs == end4333 + 300_000)
    #expect(recent[0].localMs == end4333 - 300_000)
    #expect(recent[0].time(in: .current) == recent[1].time(in: .current))
}

@Test func a4333_activityOmitsFutureAndUnusableTimesAndNeverBorrowsAnotherClock() {
    let rows = [row4333("future", end4333 - 1), row4333("wrong", end4333 + 1),
                row4333("empty", 0), row4333("invalid", 100), row4333("local", end4333)]
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [
        .init(recordID: "local", machine: .work, address: "local", link: .connecting)
    ])
    let report = PhoneActivity(home: home, now: now4333, clocks: [
        "future": .init(recordID: "future", offset: -1), "wrong": .init(recordID: "retired", offset: 1),
        "invalid": .init(recordID: "invalid", offset: .infinity)
    ])
    #expect(report.stale && report.invalidTimes)
    #expect(report.recent.map(\.row.recordID) == ["local"])
}

#if os(macOS)
import AppKit

@MainActor @Test func a4333_correctedRecentStillOpensTheOriginalChat() throws {
    let first = row4333("fast", end4333 + 300_000)
    let home = PhoneHomeValues.of(rows: [first], needsYou: 0, machines: [])
    let report = PhoneActivity(home: home, now: now4333, clocks: ["fast": .init(recordID: "fast", offset: 600)])
    var opened: UInt64?
    let screen = PhoneRecent(updates: report.recent, now: now4333) { row, id in
        opened = row.chats.first { $0.id == id }?.activeMs
        return true
    }.frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let button = try #require(a3012Nodes(view).first { $0.id == "home.recent.fast/same.chat" })
    try #require(button.press())
    #expect(opened == end4333 + 300_000)
}
#endif
