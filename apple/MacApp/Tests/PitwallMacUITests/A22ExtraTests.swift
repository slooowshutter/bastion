import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A22: the look of the chat tabs, beside the acceptance
// tests of `A22ChatTabsTests.swift`.

/// The frame of the view with this identifier, from the top left of `root`.
@MainActor
private func frameOf(_ root: NSView, _ id: String) -> NSRect {
    guard let view = find(root, id) else { return .null }
    return topFrame(view, in: root)
}

@MainActor @Test func a22_aLongTitleIsCutAtTheMaxWidth() throws {
    let long = String(repeating: "A very long title of a chat ", count: 6)
    let view = ChatTabsView(tabs: [ChatTab(id: "long", title: long, dot: .unread)], selectedID: "long")
    let window = host(view, size: NSSize(width: view.fittingWidth, height: Theme.Chat.tabHeight))
    _ = window
    let title = try #require(find(view, ChatTabsID.title("long")) as? NSTextField)
    #expect(abs(title.frame.width - Theme.Chat.tabTitleMaxWidth) <= 0.5)
    #expect(title.lineBreakMode == .byTruncatingTail)
    #expect(title.stringValue == long)
    #expect(isCut(view, ChatTabsID.title("long")))
}

@MainActor @Test func a22_twelveTabsScrollAndKeepTheSelectedOne() {
    let many = (1...12).map { ChatTab(id: "t\($0)", title: "Chat number \($0)", dot: $0 == 12 ? .working : .idle) }
    let view = ChatTabsView(tabs: many, selectedID: "t12")
    let window = host(view, size: NSSize(width: 600, height: Theme.Chat.tabHeight))
    _ = window
    #expect(view.fittingWidth > 600, "the tabs need more than the view gives")

    let add = frameOf(view, ChatTabsID.add)
    #expect(abs(add.maxX - 600) <= 0.5, "\"+\" stays at the right edge")
    let last = frameOf(view, ChatTabsID.tab("t12"))
    #expect(last.minX >= -0.5 && last.maxX <= add.minX - Theme.Chat.tabGap + 0.5, "the selected tab is on the screen")
    #expect(frameOf(view, ChatTabsID.tab("t1")).maxX < 0.5, "the first tabs are scrolled out")

    view.selectedID = "t1"
    view.frame = NSRect(x: 0, y: 0, width: 600, height: Theme.Chat.tabHeight)
    view.layoutSubtreeIfNeeded()
    let first = frameOf(view, ChatTabsID.tab("t1"))
    #expect(first.minX >= -0.5 && first.maxX <= add.minX - Theme.Chat.tabGap + 0.5, "the new selected tab is on the screen")
}
