import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionMacUI

@MainActor private struct A4224Feed {
    let a = BastionID.make(), b = BastionID.make(), c = BastionID.make()
    let midnight: UInt64 = 1_767_225_600_000

    func snapshot() throws -> WorkspaceFeed {
        let project = BNProject.with { $0.projectID = BastionID.make() }
        let space = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.state = .ready
            $0.createdMs = midnight
        }
        let chip = HostChip(id: "home", name: "Desktop", shortName: "Desk", colorHex: "")
        var work = WorkState()
        work.projects = [project]
        work.workspaces = [space]
        work.chats = [a, b, c].map { id in
            .with {
                $0.workspaceID = space.workspaceID
                $0.chatID = id
                $0.title = "Same title"
                $0.createdMs = midnight
            }
        }
        let selected = WorkSelection(hostID: chip.id, workspace: space, project: project)
        var feed = try #require(WorkspaceFeed(selection: selected, hosts: [WorkHost(chip: chip, work: work)], agents: []))
        let end = midnight + 60_000
        feed.history.append(.init(id: "commit/0", ms: end, filter: .code, symbol: "diamond", title: "Edit", commit: true))
        feed.history.append(.init(id: "test", ms: 0, filter: .checks, symbol: "checkmark", title: "Test"))
        func row(_ chat: String, _ ms: UInt64, _ price: Double, nextDay: Bool = false) -> BNUsageRow {
            .with {
                $0.chatID = chat
                $0.turnID = BastionID.make()
                $0.keys = [space.workspaceID, chat + "/" + $0.turnID]
                $0.turns = 1
                $0.tsMs = nextDay ? end + 86_400_000 : end
                $0.durationMs = ms
                $0.costReportedUsd = price
            }
        }
        let raw = BNUsageReport.with {
            $0.rows = [row(a, 6000, 1), row(a, 0, 0), row(a, 4000, 0.5, nextDay: true),
                       row(b, 321, 0.001), row(c, 0, 0), row(BastionID.make(), 1000, 50)]
        }
        let report = try #require(WorkspaceTurnReport(raw, hostID: chip.id, workspaceID: space.workspaceID,
                                                      fromMs: midnight, toMs: end + 86_400_001))
        return feed.recording(report, verifiedHost: chip.id)
    }
}

@MainActor @Test func a4224_dayCountsOnlyDisplayedTurnsAcrossFiltersAndTies() throws {
    let feed = try A4224Feed().snapshot()
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    let days = feed.readingDays(.all, layout: .log, calendar: utc)
    #expect(days.map(\.events.count) == [9, 1, 1])
    #expect(days.map(FeedHeadingFacts.day) == ["4 turns shown", "1 turn shown", nil])
    #expect(days.last?.id == nil)
    #expect(feed.days(.agents, calendar: utc).compactMap(FeedHeadingFacts.day) == ["1 turn shown", "4 turns shown"])
    for filter in [WorkspaceFeed.Filter.checks, .code] {
        #expect(feed.days(filter, calendar: utc).compactMap(FeedHeadingFacts.day).isEmpty)
    }
}

@MainActor @Test func a4224_chatTotalsStaySeparateAndRetainMissingAmounts() throws {
    let fixture = A4224Feed()
    let feed = try fixture.snapshot()
    let groups = feed.groups(.all)
    func facts(_ id: String?) -> String? {
        groups.first { $0.id == id }.flatMap(FeedHeadingFacts.group)
    }
    #expect(facts(fixture.a) == "3 turns shown · Agent time 10s (partial) · Cost $1.50 (partial)")
    #expect(facts(fixture.b) == "1 turn shown · Agent time 321 ms · Cost <$0.01")
    #expect(facts(fixture.c) == "1 turn shown · Time not reported · Cost not reported")
    #expect(facts(nil) == "1 commit shown")
    #expect(feed.groups(.checks).compactMap(FeedHeadingFacts.group).isEmpty)
    #expect(feed.groups(.code).compactMap(FeedHeadingFacts.group) == ["1 commit shown"])
}

@MainActor @Test func a4224_narrowOutlineSpeaksGroupAndFullDayEventCount() async throws {
    let fixture = A4224Feed()
    let feed = try fixture.snapshot()
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    let group = try #require(feed.groups(.agents, calendar: utc).first { $0.id == fixture.a })
    let view = FeedOutline(group: group, look: DashboardLook(Theme.style), now: .now,
                           show: { _ in Issue.record("Unexpected navigation") },
                           openPending: { _ in Issue.record("Unexpected reply") })
    let root = NSHostingView(rootView: view.frame(width: 290))
    let size = NSSize(width: 290, height: 760)
    let window = host(root, size: size)
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    @MainActor func headings() -> [String] {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var words = [String]()
        while let child = pending.popLast() {
            guard seen.insert(ObjectIdentifier(child)).inserted else { continue }
            let value: (() -> Any?)? = child.accessibilityValue
            words += [child.accessibilityLabel?(), child.accessibilityValueDescription?(), value?() as? String].compactMap { $0 }
            pending += ((child.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return words
    }
    try await a35Until("the chat summary and both event and turn counts") {
        let words = headings()
        return words.contains { $0.contains("3 turns shown") && $0.contains("$1.50 (partial)") }
            && words.contains { $0.contains("3 events") && $0.contains("2 turns shown") }
    }
    #expect(!window.isVisible)
    let image = try Snapshotter.png(of: root, size: size, scale: 1)
    #expect(!image.isEmpty)
    Attachment.record(image, named: "a4224-narrow.png")
}
