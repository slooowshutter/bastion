import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3936Scene(_ starts: [UInt64]) throws -> (FixtureDock, A959States, WorkspaceFeed) {
    let box = A959States()
    let (window, _) = try a959Window(box) { chips, states in
        let hosts = a959Hosts(chips, states)
        var home = hosts[0].work
        for (index, id) in ["c-ask", "c-wait"].enumerated() {
            guard let row = home.chats.firstIndex(where: { $0.chatID == id }) else { continue }
            home.chats[row].createdMs = 1_790_000_000_000
            home.chats[row].activeMs = starts[index]
            var state = a959Asking(home.chats[row], said: "", [a959Request(id)])
            state.lastSeq = 10
            let item = BNItem.with {
                $0.kind = .toolCall; $0.itemID = state.approvals[0].itemID
                $0.toolKind = .read; $0.status = .awaitingApproval
            }
            state.entries.append(ChatEntry(id: item.itemID, turnID: "turn", tsMs: starts[index], body: .item(item)))
            states.states[id] = state
        }
        return [WorkHost(chip: hosts[0].chip, work: home), hosts[1]]
    }
    let host = try #require(window.work.hosts().first)
    window.work.show(workspaceID: "w-alpha", onHost: host.chip.id)
    window.chat.show("c-wait", inWorkspace: "w-alpha")
    window.refresh()
    window.dock.controller.feed.open()
    let feed = try #require(window.dock.controller.feed.feed)
    return (window, box, feed)
}

@MainActor @Test func a3936_overlapIsCountedOnceAndClippedToEachRealCalendarDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let hour: UInt64 = 3_600_000
    let repeated: UInt64 = 1_792_891_800_000
    let now = Date(timeIntervalSince1970: Double(repeated) / 1_000)
    let interval = try #require(calendar.dateInterval(of: .day, for: now))
    let start = WorkspaceStages.ms(interval.start)
    let (window, box, feed) = try a3936Scene([start - hour, repeated - hour])
    defer { window.dock.controller.close() }
    let days = feed.laneDays(calendar: calendar)
    try #require(feed.waiting.compactMap(\.request).count == 2)
    let choices = FeedLaneDay.choices(days, now: now, calendar: calendar)
    try #require(choices.map(\.title) == ["Yesterday", "Today"])
    let yesterday = choices[0].date, today = choices[1].date
    #expect(FeedLaneDay.waiting(on: yesterday, in: days, now: now, calendar: calendar) == hour)
    #expect(FeedLaneDay.waiting(on: today, in: days, now: now, calendar: calendar) == repeated - start)
    #expect(FeedLaneDay.waiting(on: today, in: days, now: interval.end, calendar: calendar) == 25 * hour)
    #expect(FeedLaneDay.waiting(on: nil, in: days, now: now, calendar: calendar) == nil)
    #expect(FeedLaneDay.waiting(on: today, in: days, now: yesterday, calendar: calendar) == nil)
    a959Resolve(box, "c-ask")
    let panel = window.dock.controller.feed
    panel.follow()
    let remaining = try #require(panel.feed?.laneDays(calendar: calendar))
    #expect(FeedLaneDay.waiting(on: today, in: remaining, now: now, calendar: calendar) == hour)
    a959Resolve(box, "c-wait")
    panel.follow()
    let cleared = try #require(panel.feed?.laneDays(calendar: calendar))
    #expect(FeedLaneDay.waiting(on: today, in: cleared, now: now, calendar: calendar) == nil)
}

@MainActor @Test func a3936_unverifiedTimesTestsAndFailuresDoNotCreateWaitTotalsOrDayChoices() throws {
    let (window, _, feed) = try a3936Scene([0, 0])
    defer { window.dock.controller.close() }
    let now = a959Now
    var source = feed
    source.waiting += [
        WorkspaceFeed.Event(id: "test", ms: a959NowMs - 5_000, filter: .checks, symbol: "checklist", title: "Test", pending: true),
        WorkspaceFeed.Event(id: "failed", ms: a959NowMs - 4_000, filter: .agents, symbol: "xmark", title: "Failed", pending: true),
    ]
    let days = source.laneDays()
    let unknown = try #require(days.first { $0.id == nil })
    #expect(unknown.events.contains { $0.request?.since == 0 })
    #expect(FeedLaneDay.choices([unknown], now: now, calendar: .current).isEmpty)
    #expect(FeedLaneDay.choices(days, now: now, calendar: .current).map(\.title) == ["Today"])
    #expect(FeedLaneDay.waiting(on: now, in: days, now: now, calendar: .current) == nil)
}

@MainActor @Test func a3936_directDayChoiceKeepsTheOriginalRequestAndShowsTheClippedWait() async throws {
    let now = a959Now
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let midnight = WorkspaceStages.ms(calendar.startOfDay(for: now))
    let (window, _, feed) = try a3936Scene([midnight - 60_000, a959NowMs - 1_000])
    defer { window.dock.controller.close() }
    let days = feed.laneDays(calendar: calendar)
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    for width in [720, 280] {
        let view = NSHostingView(rootView: ScrollViewReader { reader in
            ScrollView {
                FeedLanes(days: days, filter: .constant(.agents), look: DashboardLook(Theme.style), now: now,
                          reader: reader, show: { _ in Issue.record("Opened a chat") }, openPending: { _ in Issue.record("Opened a request") },
                          calendar: calendar, report: nil)
                    .padding(16)
            }
        })
        let size = NSSize(width: width, height: 750)
        let owner = host(view, size: size)
        defer { owner.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes = [view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("current approval duration") { node("feed.wait.day") != nil }
        if width == 720 {
            try #require(node("feed.day.yesterday")?.accessibilityPerformPress?() == true)
            try await a35Until("yesterday’s approval on the same filter") {
                node("feed.answer.wait/c-ask") != nil && node("feed.answer.wait/c-wait") == nil
            }
            try #require(node("feed.day.today")?.accessibilityPerformPress?() == true)
            try await a35Until("today’s pending request") {
                node("feed.answer.wait/c-wait") != nil && node("feed.answer.wait/c-ask") == nil
            }
        } else {
            #expect(node("feed.day") != nil && node("feed.day.yesterday") == nil)
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3936-days-\(width).png")
    }
}
