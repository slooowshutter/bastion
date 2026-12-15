import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4259Feed(since: UInt64, active: UInt64, box: A959States) throws -> FixtureDock {
    let (window, _) = try a959Window(box) { chips, states in
        let hosts = a959Hosts(chips, states)
        var home = hosts[0].work
        if let index = home.chats.firstIndex(where: { $0.chatID == "c-ask" }) {
            home.chats[index].createdMs = since - 1
            home.chats[index].activeMs = active
            var state = a959Asking(home.chats[index], said: "", [a959Request("ask")])
            state.lastSeq = 10
            let item = BNItem.with {
                $0.kind = .toolCall
                $0.itemID = state.approvals[0].itemID
                $0.toolKind = .read
                $0.status = .awaitingApproval
            }
            state.entries.append(ChatEntry(id: item.itemID, turnID: "t1", tsMs: since, body: .item(item)))
            states.states["c-ask"] = state
        }
        return [WorkHost(chip: hosts[0].chip, work: home), hosts[1]]
    }
    let host = try #require(window.work.hosts().first)
    window.work.show(workspaceID: "w-alpha", onHost: host.chip.id)
    window.chat.show("c-wait", inWorkspace: "w-alpha")
    window.refresh()
    window.dock.controller.feed.open()
    return window
}

@MainActor @Test func a4259_currentRequestSpansOnlyItsOwnLaneAndClipsAtBothLocalMidnights() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let hour: UInt64 = 3_600_000
    for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
        let start = WorkspaceStages.ms(date)
        let end = start + UInt64(hours) * hour
        let now = Date(timeIntervalSince1970: Double(end + hour) / 1000)
        let window = try a4259Feed(since: start - hour, active: start + hour, box: A959States())
        defer { window.dock.controller.close() }
        let days = try #require(window.dock.controller.feed.feed?.laneDays(calendar: calendar))
        let yesterday = try #require(days.first { $0.events.contains { $0.request != nil } })
        let selected = try #require(days.first { $0.id == date })
        let before = FeedLaneDay.Waits(on: yesterday.id, in: days, now: now, calendar: calendar, filter: .all)
        #expect(before.visible(in: yesterday.lanes) == ["c-ask": (start - hour)..<start])
        let current = FeedLaneDay.Waits(on: date, in: days, now: now, calendar: calendar, filter: .agents)
        #expect(current.visible(in: selected.lanes) == ["c-ask": start..<end])
        #expect(current.duration == UInt64(hours) * hour)
        #expect(!selected.events.contains { $0.request != nil })
    }
}

@MainActor @Test func a4259_barsFollowTheVerifiedTimeFilterAndResolution() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let box = A959States()
    let since = a959NowMs - 1_800_000
    let window = try a4259Feed(since: since, active: since, box: box)
    defer { window.dock.controller.close() }
    let panel = window.dock.controller.feed
    let days = try #require(panel.feed?.laneDays(calendar: calendar))
    let selected = try #require(days.first { $0.id == calendar.startOfDay(for: a959Now) })
    let request = try #require(selected.events.first { $0.request != nil })
    let bars = FeedLaneDay.Waits(on: selected.id, in: days, now: a959Now, calendar: calendar, filter: .all)
    #expect(selected.lanes.contains { $0.id == "c-wait" })
    #expect(bars.visible(in: selected.lanes) == ["c-ask": since..<a959NowMs])
    for filter in [WorkspaceFeed.Filter.checks, .code] {
        let hidden = FeedLaneDay.Waits(on: selected.id, in: days, now: a959Now, calendar: calendar, filter: filter)
        #expect(hidden.duration == nil && hidden.visible(in: selected.lanes).isEmpty)
    }
    let earlier = a959Now.addingTimeInterval(-3600)
    #expect(FeedLaneDay.Waits(on: selected.id, in: days, now: earlier, calendar: calendar, filter: .all).duration == nil)
    #expect(FeedLaneDay.Waits(on: nil, in: days, now: a959Now, calendar: calendar, filter: .all).duration == nil)
    var unknown = request
    unknown.ms = 0
    var swapped = request
    swapped.chatID = "c-wait"
    let invalid = WorkspaceFeed.Day(id: selected.id, events: [unknown, swapped])
    #expect(FeedLaneDay.Waits(on: selected.id, in: [invalid], now: a959Now, calendar: calendar, filter: .all).duration == nil)
    let view = NSHostingView(rootView: ScrollViewReader { reader in
        ScrollView {
            FeedLanes(days: days, filter: .constant(.agents), look: DashboardLook(Theme.style), now: a959Now,
                      reader: reader, show: { _ in Issue.record("Opened a chat") }, openPending: { _ in Issue.record("Opened a request") },
                      calendar: calendar, report: nil)
        }
    })
    let size = NSSize(width: 720, height: 720)
    let owner = host(view, size: size)
    defer { owner.close() }
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4259-pending.png")
    a959Resolve(box, "c-ask")
    panel.follow()
    let after = try #require(panel.feed?.laneDays(calendar: calendar))
    #expect(FeedLaneDay.Waits(on: selected.id, in: after, now: a959Now, calendar: calendar, filter: .all).duration == nil)
}
