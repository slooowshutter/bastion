import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3690Scene() throws -> (FixtureDock, A959States, WorkspaceFeed, WorkspaceFeed.Event) {
    let box = A959States()
    let (window, _) = try a959Window(box)
    var state = try #require(box.states["c-ask"])
    state.lastSeq = 10
    state.approvals[0].request.title = "Private title"
    state.approvals[0].request.inputJson = "Private arguments"
    let item = BNItem.with {
        $0.name = "Private tool"
        $0.title = "Private command"
        $0.kind = .toolCall
        $0.itemID = state.approvals[0].itemID
        $0.toolKind = .execute
        $0.status = .awaitingApproval
    }
    state.entries.append(ChatEntry(id: item.itemID, turnID: "t1", tsMs: a959NowMs, body: .item(item)))
    box.states["c-ask"] = state
    let host = try #require(window.work.hosts().first)
    window.work.show(workspaceID: "w-alpha", onHost: host.chip.id)
    window.chat.show("c-wait", inWorkspace: "w-alpha")
    window.refresh()
    window.dock.controller.feed.open()
    let feed = try #require(window.dock.controller.feed.feed)
    let event = try #require(feed.waiting.first { $0.chatID == "c-ask" })
    try #require(event.request != nil)
    return (window, box, feed, event)
}

@MainActor @Test func a3690_verifiedWaitGivesFixedWordsAndLocalAgeAcrossMidnight() throws {
    let (window, _, feed, event) = try a3690Scene()
    defer { window.dock.controller.close() }
    let ask = try #require(event.request)
    #expect(event.ms == a959NowMs && event.detail == "Run a command")
    #expect(feed.waiting.first { $0.chatID == "c-wait" }?.request == nil)
    #expect(!String(reflecting: ask).contains("Private"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let same = ask.age(now: a959Now.addingTimeInterval(60), calendar: calendar)
    let later = ask.age(now: a959Now.addingTimeInterval(44_000), calendar: calendar)
    #expect(same.hasPrefix("Waits on you since ") && same.hasSuffix(" · 1 min"))
    #expect(later.count > same.count)
    #expect(ask.age(now: a959Now.addingTimeInterval(-1)) == "Waits on you")
    let day = try #require(feed.laneDays(calendar: calendar).first { $0.events.contains(event) })
    #expect(day.id == calendar.startOfDay(for: a959Now))
    #expect(day.revealing(event, under: .checks) == .all)
}

@MainActor @Test func a3690_ambiguousOrStaleEntriesNeverSupplyTimingOrApprovalWords() throws {
    let (window, box, _, event) = try a3690Scene()
    defer { window.dock.controller.close() }
    let panel = window.dock.controller.feed
    let original = try #require(box.states["c-ask"])
    let entry = try #require(original.entries.last)
    @MainActor func projected(_ edit: (inout ChatState) -> Void) throws -> WorkspaceFeed.Event {
        var changed = original
        edit(&changed)
        box.states["c-ask"] = changed
        panel.follow()
        return try #require(panel.feed?.waiting.first { $0.id == event.id })
    }
    for ms: UInt64 in [0, UInt64.max] {
        let missing = try projected { $0.entries[1].tsMs = ms }
        #expect(missing.request != nil && missing.date == nil)
    }
    #expect(try projected { $0.entries.append(entry) }.request == nil)
    #expect(try projected { $0.entries[1].id = "elsewhere" }.request == nil)
    #expect(try projected { $0.entries[1].isStreaming = true }.request == nil)
    #expect(try projected { $0.entries[1].turnID = "" }.request == nil)
    #expect(try projected { $0.approvals.append(original.approvals[0]) }.request == nil)
    #expect(try projected { $0.chat.agent = "another" }.request == nil)
    #expect(try projected { $0.chat.nativeSessionID = "another" }.request == nil)
    #expect(try projected { $0.chat.workspaceID = "another" }.request == nil)
    #expect(try projected { $0.chat.lastSeq = original.lastSeq + 1 }.request == nil)
    #expect(try projected { $0.chat.state = .limitWait }.request == nil)
    #expect(try projected { $0.entries.append(ChatEntry(id: "turn-t1", turnID: "t1", tsMs: a959NowMs, body: .turn(ChatTurn()))) }.request == nil)
    var hosts = window.work.hosts()
    hosts[1].work.chats.append(original.chat)
    window.work.hosts = { [hosts] in hosts }
    #expect(try projected { _ in }.request == nil)
}

@MainActor @Test func a3690_answerOnlyOpensTheCurrentChatOnTheSameFeed() throws {
    let (window, box, feed, event) = try a3690Scene()
    defer { window.dock.controller.close() }
    let panel = window.dock.controller.feed
    let original = try #require(box.states["c-ask"])
    let before = window.chat.shown
    #expect(before?.chatID != event.chatID)
    box.states["c-ask"]?.approvals[0].request.inputJson = "Changed under the same ID"
    panel.needsYou(event, in: feed.key)
    #expect(window.chat.shown == before)
    box.states["c-ask"] = original
    window.chat.isReady = { _ in false }
    panel.needsYou(event, in: feed.key)
    #expect(window.chat.shown == before)
    window.chat.isReady = { _ in true }
    window.dock.setSheet(NSView(frame: window.root.bounds))
    panel.needsYou(event, in: feed.key)
    #expect(window.chat.shown == before)
    window.dock.setSheet(nil)
    window.dock.dockView.remove(WorkspaceFeedPanel.id)
    panel.open()
    panel.needsYou(event, in: feed.key)
    #expect(window.chat.shown == before)
    let fresh = try #require(panel.feed?.waiting.first { $0.id == event.id })
    panel.needsYou(fresh, in: feed.key)
    #expect(window.chat.shown == fresh.request?.target.shown)
    #expect(box.states["c-ask"]?.approvals == original.approvals)
}

@MainActor private func a3690Answer(_ view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "feed.answer.wait/c-ask" { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3690_answerIsAnAccessibleButtonAndLanesKeepTheExplicitAction() async throws {
    let (fixture, _, feed, event) = try a3690Scene()
    defer { fixture.dock.controller.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for (layout, width) in [(WorkspaceFeed.Layout.timeline, 360), (.lanes, 720)] {
        var opened: [WorkspaceFeed.Event] = []
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed, show: { _ in Issue.record("Unexpected navigation") },
                                                             openTest: { opened.append($0) }, live: false, layout: layout))
        let size = NSSize(width: width, height: 900)
        let window = host(view, size: size)
        defer { window.close() }
        try await a35Until("the pending request button") { a3690Answer(view) != nil }
        let button = try #require(a3690Answer(view))
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3690-\(layout.preferenceID).png")
        #expect(button.accessibilityLabel?() == "Answer in \(event.title)")
        #expect(button.accessibilityPerformPress?() == true)
        #expect(opened == [event])
    }
}
