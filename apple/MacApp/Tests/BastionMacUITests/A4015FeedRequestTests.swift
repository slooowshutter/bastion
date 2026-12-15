import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4015Requests(_ view: NSView) -> [AnyObject] {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    var buttons: [AnyObject] = []
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "feed.answer.wait/c-ask" { buttons.append(node) }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return buttons
}

@MainActor @Test func a4015_onlyOneAnswerForTheCurrentRequestAndNoAnswerUnderCode() async throws {
    let box = A959States()
    let (window, _) = try a959Window(box)
    defer { window.dock.controller.close() }
    var state = try #require(box.states["c-ask"])
    state.lastSeq = 10
    let item = BNItem.with {
        $0.itemID = state.approvals[0].itemID; $0.kind = .toolCall
        $0.toolKind = .execute; $0.status = .awaitingApproval; $0.title = "Hidden text"
    }
    state.entries.append(ChatEntry(id: item.itemID, turnID: "t1", tsMs: a959NowMs, body: .item(item)))
    box.states["c-ask"] = state
    let hostID = try #require(window.work.hosts().first?.chip.id)
    window.work.show(workspaceID: "w-alpha", onHost: hostID)
    window.chat.show("c-wait", inWorkspace: "w-alpha")
    window.refresh()
    window.dock.controller.feed.open()
    var feed = try #require(window.dock.controller.feed.feed)
    let target = try #require(feed.waiting.first { $0.chatID == "c-ask" })
    #expect(target.request?.word == "Run a command")
    #expect(feed.waiting.contains { $0.request == nil })
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for layout in [WorkspaceFeed.Layout.log, .cards, .report, .byChat, .timeline] {
        var opened: [WorkspaceFeed.Event] = []
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed,
            show: { _ in Issue.record("Unexpected navigation") },
            openTest: { opened.append($0) }, live: false, layout: layout))
        let size = NSSize(width: layout == .log || layout == .report ? 340 : 800, height: 1100)
        let mounted = host(view, size: size)
        defer { mounted.close() }
        try await a35Until("the request in \(layout.rawValue)") { !a4015Requests(view).isEmpty }
        let buttons = a4015Requests(view)
        #expect(buttons.count == 1)
        let answer = try #require(buttons.first)
        #expect(answer.accessibilityLabel?() == "Answer in \(target.title)")
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4015-\(layout.preferenceID).png")
        #expect(answer.accessibilityPerformPress?() == true)
        #expect(opened == [target])
    }
    feed.history = (0..<80).map { index in
        WorkspaceFeed.Event(id: "change\(index)", ms: a959NowMs, filter: .code,
                            symbol: "checkmark", title: "Change \(index)")
    }
    for filter in [WorkspaceFeed.Filter.all, .code] {
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed,
            show: { _ in Issue.record("Unexpected navigation") },
            openTest: { _ in Issue.record("Unexpected navigation") }, live: true, layout: .log, filter: filter))
        let size = NSSize(width: 720, height: 520)
        let mounted = host(view, size: size)
        defer { mounted.close() }
        func scroll(in root: NSView) -> NSScrollView? {
            if let value = root as? NSScrollView { return value }
            for child in root.subviews {
                if let value = scroll(in: child) { return value }
            }
            return nil
        }
        try await a35Until("the Log is long enough to scroll") {
            view.layoutSubtreeIfNeeded()
            guard let page = scroll(in: view)?.documentView else { return false }
            return page.bounds.height > size.height * 2
        }
        let list = try #require(scroll(in: view))
        let height = try #require(list.documentView?.bounds.height)
        let initial = a4015Requests(view)
        #expect(initial.count == (filter == .all ? 1 : 0))
        let top = initial.first?.accessibilityFrame?()
        list.contentView.scroll(to: NSPoint(x: 0, y: height / 2))
        list.reflectScrolledClipView(list.contentView)
        try await a35Until("the history moved") {
            view.layoutSubtreeIfNeeded()
            return list.contentView.bounds.minY > size.height
        }
        let remaining = a4015Requests(view)
        #expect(remaining.count == initial.count)
        #expect(remaining.first?.accessibilityFrame?() == top)
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4015-scrolled-\(filter.rawValue).png")
    }
}
