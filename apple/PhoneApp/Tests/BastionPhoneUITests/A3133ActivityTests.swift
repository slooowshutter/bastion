import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

private let a3133End: UInt64 = 1_790_000_000_000
private let a3133Now = Date(timeIntervalSince1970: Double(a3133End) / 1000)

private func a3133Row(_ record: String, _ times: [(String, UInt64)]) -> PhoneDrawerRow {
    var workspace = PhoneSample.chatWorkspace
    workspace.id = "ws"
    workspace.name = "Launch page"
    workspace.machine = record == "home" ? .home : .work
    return PhoneDrawerRow(
        recordID: record, workspace: workspace, projectID: "repo", chats: times.map { id, time in
            PhoneDrawerChat(id: id, title: id, state: .idle, age: "now", activeMs: time)
        })
}

private func a3133Activity(_ rows: [PhoneDrawerRow], now: Date = a3133Now) -> PhoneActivity {
    PhoneActivity(home: .of(rows: rows, needsYou: 0, machines: []), now: now)
}

@Test func a3133_elapsedHoursIncludeNowAndExcludeTheOldBoundaryAndInvalidTimes() {
    let hour = PhoneActivity.hourMs
    let row = a3133Row("home", [
        ("now", a3133End), ("just under", a3133End - hour + 1), ("one hour", a3133End - hour),
        ("oldest", a3133End - 24 * hour + 1), ("expired", a3133End - 24 * hour),
        ("future", a3133End + 1), ("unknown", 0), ("invalid", UInt64.max),
    ])
    let activity = a3133Activity([row])
    #expect(activity.hours.count == 24 && activity.count == 4 && activity.invalidTimes)
    #expect(activity.hours[0].updates.map(\.chat.id) == ["now", "just under"])
    #expect(activity.hours[1].updates.map(\.chat.id) == ["one hour"])
    #expect(activity.hours[23].updates.map(\.chat.id) == ["oldest"])
    #expect(activity.hours.flatMap(\.updates).count == activity.count)
    #expect(a3133Activity([], now: a3133Now).count == 0)
    #expect(a3133Activity([row], now: Date(timeIntervalSince1970: 0)).count == 0)
    let later = a3133Activity([row], now: a3133Now.addingTimeInterval(1))
    #expect(later.hours[0].updates.map(\.chat.id) == ["future", "now"])
    #expect(later.hours[23].updates.isEmpty)
}

@Test func a3133_latestUpdateWinsPerRecordWithStableTiesAndItsOwnWorkspace() throws {
    let older = a3133Row("home", [("one", a3133End - PhoneActivity.hourMs)])
    var moved = a3133Row("home", [("one", a3133End), ("one", a3133End), ("another", a3133End)])
    moved.workspace.id = "ws-new"
    let work = a3133Row("work", [("one", a3133End)])
    for rows in [[older, moved, work], [work, moved, older]] {
        let activity = a3133Activity(rows)
        let updates = activity.hours.flatMap(\.updates)
        #expect(activity.count == 3 && activity.hours[1].updates.isEmpty)
        #expect(updates.map(\.id) == [
            PhoneChatRef(recordID: "home", chatID: "another"),
            PhoneChatRef(recordID: "home", chatID: "one"),
            PhoneChatRef(recordID: "work", chatID: "one")
        ])
        #expect(updates.map(\.row.workspace.id) == ["ws-new", "ws-new", "ws"])
        #expect(!activity.stale && !activity.invalidTimes)
    }
}

@Test func a3133_repeatedLocalHourHasTwoRealTimesAndDifferentLabels() throws {
    let date = try #require(ISO8601DateFormatter().date(from: "2026-10-25T01:30:00Z"))
    let end = UInt64(date.timeIntervalSince1970 * 1000)
    let row = a3133Row("home", [("first", end - PhoneActivity.hourMs), ("second", end)])
    let activity = a3133Activity([row], now: date)
    let first = try #require(activity.hours[1].updates.first)
    let second = try #require(activity.hours[0].updates.first)
    let paris = try #require(TimeZone(identifier: "Europe/Paris"))
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    #expect(first.time(in: paris) != second.time(in: paris))
    #expect(second.time(in: paris) != second.time(in: tokyo))
}

@Test @MainActor func a3133_realDrawerTimeChiefStalenessAndRouting() throws {
    var host = NeedsYouChiefSample.host
    host.work.chief = ChiefState()
    let snapshot = phoneSnapshot()
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    host.work.chats[0].activeMs = a3133End - PhoneActivity.hourMs
    host.work.chats[0].createdMs = a3133End
    var needs = NeedsYouChiefSample.values()
    needs.stale = true
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: a3133Now)
    let activity = PhoneActivity(home: .of(rows: rows, needsYou: needs, machines: []), now: a3133Now)
    #expect(activity.stale && activity.count == 1)
    let update = try #require(activity.hours[1].updates.first)
    #expect(PhoneRoot.canOpenAgent(update.row, chatID: update.chat.id, in: [host]))
    var offline = PhoneSample.charlot
    offline.link = .problem(.unreachable)
    #expect(PhoneActivity(home: .of(rows: rows, needsYou: 0, machines: [offline]), now: a3133Now).stale)
    host.work.projects[0].chief = true
    #expect(!PhoneRoot.canOpenAgent(update.row, chatID: update.chat.id, in: [host]))
    #expect(a3133Activity(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: a3133Now)).count == 0)
}

#if os(macOS)
import AppKit

@MainActor
@Test func a3133_cardAccessibleHourlyCountsAndOpeningTheRightChat() async throws {
    let hour = PhoneActivity.hourMs
    let rows = [
        a3133Row("home", [("Check the mobile layout", a3133End), ("Review the copy", a3133End - hour)]),
        a3133Row("work", [("Check the mobile layout", a3133End - hour), ("Review the copy", a3133End - 12 * hour)])
    ]
    let activity = a3133Activity(rows)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var show = false
        var selected: [PhoneChatRef] = []
        let width: CGFloat = size == .large ? PhoneSnapshot.points.width : 320
        let card = PhoneActivityCard(activity: activity) { show = true }
            .padding(PhoneTheme.Metric.side)
            .frame(width: width)
        let list = PhoneActivityList(activity: activity) { row, id in
            if let id { selected.append(PhoneChatRef(recordID: row.recordID, chatID: id)) }
            return true
        }
        .frame(width: width)
        let (window, view) = PhoneSnapshot.laidOutView(of: card, dynamicTypeSize: size)
        let (sheet, content) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: size)
        defer { withExtendedLifetime((window, sheet)) {} }
        func chart() -> A3012Node? {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).first { $0.id == "home.activity.hours" }
        }
        func spokenValue() -> String? {
            chart()?.object.accessibilityValueDescription?()
        }
        if let folder = ProcessInfo.processInfo.environment["A3133_SHOTS"], !folder.isEmpty {
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            let name = size == .large ? "normal" : "large"
            for (root, kind) in [(view, "card"), (content, "list")] {
                let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                root.cacheDisplay(in: root.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: path.appendingPathComponent("\(kind)-\(name).png"))
            }
        }
        let spoken = try #require(chart())
        try #require(spokenValue() == "Last hour, 1 chat")
        try #require(spoken.object.accessibilityPerformIncrement?() == true)
        await phoneEventually("VoiceOver reads the earlier hour") {
            spokenValue() == "1 to 2 hours ago, 2 chats"
        }
        try #require(a3012Nodes(view).first { $0.id == "home.activity.chats" }?.press() == true)
        #expect(show && selected.isEmpty)
        let chat = try #require(a3012Nodes(content).first { $0.id == "activity.chat.home/ws.Check the mobile layout" })
        try #require(chat.press())
        #expect(selected == [PhoneChatRef(recordID: "home", chatID: "Check the mobile layout")])
    }
}
#endif
