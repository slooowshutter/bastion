import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionMacUI

@MainActor private func days4602(
    created: UInt64, end: UInt64, durations: [UInt64], calendar: Calendar
) throws -> [WorkspaceFeed.Day] {
    let hostID = BastionID.make()
    let workspaceID = BastionID.make()
    let chatID = BastionID.make()
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.name = "Schedule" }
    let space = BNWorkspace.with {
        $0.workspaceID = workspaceID; $0.projectID = project.projectID
        $0.state = .ready; $0.createdMs = created - 1; $0.name = "Reports"
    }
    var state = WorkState()
    state.projects = [project]
    state.workspaces = [space]
    state.chats = [.with {
        $0.workspaceID = workspaceID; $0.chatID = chatID; $0.title = "Weekly update"
        $0.createdMs = created; $0.activeMs = end; $0.agent = "codex"
    }]
    let host = WorkHost(chip: HostChip(id: hostID, name: "Office", shortName: "Office", colorHex: ""), work: state)
    let selection = WorkSelection(hostID: hostID, workspace: space, project: project)
    let feed = try #require(WorkspaceFeed(selection: selection, hosts: [host], agents: []))
    let reply = BNUsageReport.with { report in
        report.rows = durations.enumerated().map { index, ms in
            .with {
                $0.chatID = chatID; $0.turnID = "turn-\(index)"
                $0.keys = [workspaceID, chatID + "/" + $0.turnID]
                $0.turns = 1; $0.tsMs = end; $0.durationMs = ms
            }
        }
    }
    let report = try #require(WorkspaceTurnReport(reply, hostID: hostID, workspaceID: workspaceID,
                                                   fromMs: space.createdMs, toMs: end + 1))
    return feed.recording(report, verifiedHost: hostID).laneDays(calendar: calendar)
}

@MainActor @Test func a4602_turnsAndRoundTicksFollowTheActualCalendarDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let hour: UInt64 = 3_600_000
    for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
        let start = WorkspaceStages.ms(date)
        let end = start + UInt64(hours - 1) * hour
        let days = try days4602(created: start - hour, end: end, durations: [UInt64(hours) * hour], calendar: calendar)
        let selected = try #require(days.first)
        #expect(selected.id == date && selected.events.count == 1)
        let now = Date(timeIntervalSince1970: Double(end + hour) / 1_000)
        let turns = FeedLaneDay.turnSpans(on: selected, in: days, now: now, calendar: calendar)
        #expect(turns == ["recorded/0": start..<end])
        let axis = FeedLaneAxis(day: selected, waits: [:], turns: turns, now: now, calendar: calendar)
        #expect(axis.start == start && axis.end == end && axis.current == nil)
        let ticks = axis.ticks(slots: hours - 1)
        #expect(ticks == (0..<hours).map { start + UInt64($0) * hour })
        let two = ticks.filter { calendar.component(.hour, from: Date(timeIntervalSince1970: Double($0) / 1_000)) == 2 }
        #expect(two.count == (month == 3 ? 0 : 2))
        if let first = two.first, let last = two.last {
            #expect(axis.label(first) != axis.label(last))
        }
    }
}

@MainActor @Test func a4602_onlyMeasuredTurnsSinceOneVerifiedChatStartCanDraw() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let end: UInt64 = 1_792_891_800_000
    let now = Date(timeIntervalSince1970: Double(end) / 1_000 + 60)
    let days = try days4602(created: end - 60_000, end: end, durations: [0, 60_001, 60_000, 30_000], calendar: calendar)
    let day = try #require(days.first)
    let spans = FeedLaneDay.turnSpans(on: day, in: days, now: now, calendar: calendar)
    #expect(spans == ["recorded/2": (end - 60_000)..<end, "recorded/3": (end - 30_000)..<end])
    let axis = FeedLaneAxis(day: day, waits: [:], turns: spans, now: now, calendar: calendar)
    #expect(axis.current == end + 60_000 && axis.end == axis.current)
    #expect(axis.x(end - 30_000, width: 320) < axis.x(end, width: 320))
    let lane = try #require(day.lanes.first { $0.id != nil })
    let marks = lane.marks(from: axis.start, to: axis.end, columns: axis.columns(320))
    #expect(marks.last?.events.count == 4)
    let event = try #require(day.events.first { $0.id == "recorded/2" })
    let start = try #require(day.events.first { $0.id.hasPrefix("start/") })
    var synthetic = event
    synthetic.turn = nil
    var stale = event
    stale.ms -= 1
    var other = event
    other.chatID = BastionID.make()
    for rows in [[event], [start, start, event], [start, synthetic], [start, stale], [start, other]] {
        let bad = WorkspaceFeed.Day(id: day.id, events: rows)
        #expect(FeedLaneDay.turnSpans(on: bad, in: [bad], now: now, calendar: calendar).isEmpty)
    }
    let unknown = WorkspaceFeed.Day(id: nil, events: day.events)
    #expect(FeedLaneDay.turnSpans(on: unknown, in: days, now: now, calendar: calendar).isEmpty)
    #expect(FeedLaneDay.turnSpans(on: day, in: days, now: now.addingTimeInterval(-61), calendar: calendar).isEmpty)
}

@MainActor @Test func a4602_narrowLaneKeepsItsKeyboardAndVoiceOverMark() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let end: UInt64 = 1_792_891_800_000
    let days = try days4602(created: end - 3_600_000, end: end, durations: [1_800_000], calendar: calendar)
    let now = Date(timeIntervalSince1970: Double(end) / 1_000 + 60)
    let view = NSHostingView(rootView: ScrollViewReader { reader in
        ScrollView {
            FeedLanes(days: days, filter: .constant(.all), look: DashboardLook(Theme.style), now: now,
                      reader: reader, show: { _ in Issue.record("Opened a chat") },
                      openPending: { _ in Issue.record("Opened a request") }, calendar: calendar, report: nil)
        }
    })
    let size = NSSize(width: 320, height: 820)
    let window = host(view, size: size)
    defer { window.close() }
    @MainActor func node(_ id: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let current = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(current)).inserted else { continue }
            if current.accessibilityIdentifier?() == id { return current }
            nodes += ((current.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let identifier = "feed.mark.recorded/0"
    try await a35Until("the measured turn") { node(identifier) != nil && node("feed.turn.lane.0") != nil }
    let mark = try #require(node(identifier))
    let words = try #require(mark.accessibilityLabel?() ?? nil)
    #expect(words.contains("Weekly update") && words.contains("Duration") && !words.contains("turn-0"))
    #expect(mark.accessibilityRole?() == NSAccessibility.Role.button)
    try #require(mark.accessibilityPerformPress?() == true)
    #expect(node("feed.turn.lane.0") != nil && !window.isVisible)
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4602-turn.png")
}
