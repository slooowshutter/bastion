import BastionKit
import Foundation
import SwiftUI
import Testing
@testable import BastionPhoneUI

private let end4377: UInt64 = 1_790_000_000_000
private let now4377 = Date(timeIntervalSince1970: Double(end4377) / 1000)

private func row4377(_ record: String, _ state: PhoneAgentState, at ms: UInt64 = end4377,
                     finished: UInt64? = nil) -> PhoneDrawerRow {
    var chat = PhoneDrawerChat(id: "chat", title: "Layout", state: state, age: "", activeMs: ms)
    if let finished {
        chat.outcome = .with { $0.status = .completed; $0.seq = 2; $0.completedMs = finished }
    }
    var workspace = PhoneSample.chatWorkspace
    workspace.id = "space"
    return PhoneDrawerRow(recordID: record, workspace: workspace, projectID: "project",
                          chats: [chat], fromSyncedHost: true)
}

@Test func a4377_filteredHoursUseTheSameLatestStateAndTimeAsTheSummary() {
    let hour = PhoneActivity.hourMs
    let edge = end4377 - hour * UInt64(PhoneActivity.hourCount)
    let fast = row4377("fast", .unread, at: end4377 + 600_000, finished: edge + 600_001)
    let slow = row4377("slow", .idle, at: end4377 - 600_000, finished: edge - 600_000)
    let rows = [fast, slow, fast, row4377("fast", .failed, at: end4377),
                row4377("w2", .needsYou), row4377("w1", .needsYou), row4377("f", .failed, at: end4377 - hour),
                row4377("w3", .needsYou, at: end4377 - hour), row4377("expired", .failed, at: edge),
                row4377("future", .failed, at: end4377 + 1)]
    for order in [rows, Array(rows.reversed())] {
        let report = PhoneActivity(home: .of(rows: order, needsYou: 0, machines: []), now: now4377, clocks: [
            "fast": .init(recordID: "fast", offset: 600), "slow": .init(recordID: "slow", offset: -600)
        ])
        #expect(report.invalidTimes && report.total(nil) == 6)
        #expect(report.hours(matching: nil)[0].summary == "Last hour, 4 chats")
        #expect(report.hours(matching: .completed)[0].updates.map(\.row) == [fast])
        #expect(report.hours(matching: .failed)[1].updates.map(\.row.recordID) == ["f"])
        let waiting = report.hours(matching: .waiting)
        #expect(waiting[0].updates.map(\.row.recordID) == ["w1", "w2"])
        #expect(waiting[1].summary == "1 to 2 hours ago, 1 chat")
        #expect(report.choices(including: nil) == [.completed, .waiting, .failed])
        for status in PhoneActivity.Status.allCases {
            let updates = report.hours(matching: status).flatMap(\.updates)
            #expect(updates.count == report.total(status))
            #expect(updates.allSatisfy { $0.status == status })
        }
    }
}

@Test func a4377_allIncludesUnclassifiedRowsAndAnEmptySelectionDoesNotWiden() {
    var aside = row4377("set-aside", .failed)
    aside.chats[0].failureSetAside = true
    var unknown = row4377("unknown", .needsYou)
    unknown.fromSyncedHost = false
    var home = PhoneHomeValues.of(rows: [
        aside, unknown, row4377("running", .working, finished: end4377), row4377("idle", .idle),
        row4377("offline", .failed), row4377("behind", .needsYou)
    ], needsYou: 0, machines: [.init(recordID: "offline", machine: .work, address: "", link: .connecting)])
    home.syncedRecordIDs = Set(home.rows.dropLast().map(\.recordID))
    let report = PhoneActivity(home: home, now: now4377)
    #expect(report.stale && report.total(nil) == home.rows.count)
    #expect(report.choices(including: nil).isEmpty)
    #expect(report.choices(including: .waiting) == [.waiting])
    #expect(report.hours(matching: .waiting).allSatisfy { $0.updates.isEmpty })
    #expect(report.hours[0].updates.count == home.rows.count)
    #expect(report.hours[0].updates.allSatisfy { $0.status == nil })
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class Activity4377 {
    var rows = [row4377("fast", .needsYou, at: end4377 + 600_000), row4377("other", .failed)]
    var opened: [(PhoneDrawerRow, String?)] = []
    var report: PhoneActivity {
        let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [
            .init(recordID: "away", machine: .home, address: "", link: .connecting)
        ])
        return PhoneActivity(home: home, now: now4377, clocks: ["fast": .init(recordID: "fast", offset: 600)])
    }
}

private struct Activity4377List: View {
    let scene: Activity4377
    let initial: PhoneActivity.Status?

    var body: some View {
        PhoneActivityList(activity: scene.report, selected: initial) { row, id in
            scene.opened.append((row, id))
            return true
        }
        .frame(width: 320, height: 1700)
    }
}

@MainActor @Test func a4377_menuSelectionRoutesTheOriginalRowAndRemainsEmptyOnRefresh() async throws {
    let scene = Activity4377()
    var selected: PhoneActivity.Status?
    // Exercise the menu's own buttons in a hidden view without presenting a system menu.
    let filter = PhoneActivityFilter(activity: scene.report, selected: Binding(get: { selected }, set: { selected = $0 }))
    let (menuWindow, choices) = PhoneSnapshot.laidOutView(of: VStack { filter.choices },
                                                         dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { menuWindow.close() }
    let options = a3012Nodes(choices)
    #expect(!options.contains { $0.id == "activity.filter.completed" })
    #expect(options.contains { $0.id == "activity.filter.all" })
    try #require(options.first { $0.id == "activity.filter.waiting" }?.press() == true)
    try #require(selected == .waiting)
    let (window, root) = PhoneSnapshot.laidOutView(of: Activity4377List(scene: scene, initial: selected),
                                                   dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "activity." + id }
    }
    let waiting = "chat.fast/space.chat"
    let failed = "chat.other/space.chat"
    #expect(node("title") != nil && node("stale") != nil && node("done") != nil)
    #expect(node(failed) == nil && scene.opened.isEmpty)
    let first = try #require(node(waiting))
    #expect(first.object.accessibilityLabel?()?.contains("Layout, Waiting") == true)
    scene.rows.removeFirst()
    await phoneEventually("the selected state has no matches") { node("noMatches") != nil }
    #expect(node(failed) == nil && node(waiting) == nil && node("stale") != nil)
    try #require(node("showAll")?.press() == true)
    await phoneEventually("all latest chats are visible") { node(failed) != nil }
    let expected = row4377("fast", .needsYou, at: end4377 + 600_000)
    scene.rows.append(expected)
    await phoneEventually("the original Mac returns") { node(waiting) != nil }
    try #require(node(waiting)?.press() == true)
    #expect(scene.opened.count == 1 && scene.opened.first?.0 == expected && scene.opened.first?.1 == "chat")
    #expect(!window.isVisible && !menuWindow.isVisible)
}
#endif
