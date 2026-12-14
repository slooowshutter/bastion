import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3883Rows(_ source: String, kind: BNToolKind = .mcp, status: BNToolStatus = .completed,
                       redacted: Bool = false, output: String = "") -> [ChatRow] {
    let item = BNItem.with {
        $0.itemID = "lookup"
        $0.kind = .toolCall
        $0.toolKind = kind
        $0.status = status
        $0.name = source
        $0.title = "Check standings"
        $0.redacted = redacted
        $0.output = output
    }
    var state = ChatState()
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    return chatRows(state)
}

@MainActor private func a3883Group(_ list: ChatListView) throws -> NSView {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    return try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a3883_hubNameKeepsTheRealDisclosureAndOutput(_ layout: PageLayout) throws {
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    settings.layout = layout
    defer { settings.layout = .classic }
    let list = ChatListView()
    list.appearanceSettings = settings
    let window = host(list, size: NSSize(width: 720, height: 250))
    defer { window.orderOut(nil) }
    var actions = [ChatListAction]()
    list.onAction = { actions.append($0) }
    list.expanded = ["lookup"]
    list.setRows(a3883Rows("mcp__bastion__supabase__query", output: "3 results"), hasOlder: false)
    let group = try a3883Group(list)
    let button = try #require(find(group, ChatBlockID.toolLine("lookup")) as? NSButton)
    let title = "supabase  ·  query"
    let labels = button.subviews.compactMap { $0 as? NSTextField }
    let label = try #require(labels.first { $0.stringValue == title })
    let text = label.attributedStringValue
    #expect(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.blue)
    #expect(text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor == Theme.Color.text)
    #expect(button.toolTip == title && label.toolTip == title)
    #expect(button.accessibilityLabel() == "Used supabase, query, done")
    #expect(button.subviews.contains { $0 is NSImageView } == (layout == .notion))
    #expect(button.isEnabled)
    button.performClick(nil)
    #expect(actions == [.toggle("lookup#output")])
    list.expanded = ["lookup", "lookup#output"]
    let expanded = try a3883Group(list)
    let output = try #require(find(expanded, ChatBlockID.toolOutput("lookup")) as? NSTextView)
    #expect(output.string == "3 results" && output.isSelectable && !output.isEditable)
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3883-\(layout.rawValue).png")
}

@MainActor @Test func a3883_narrowFailedCallKeepsBothNamesAndItsStatus() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 310, height: 190))
    defer { window.orderOut(nil) }
    list.expanded = ["lookup"]
    list.setRows(a3883Rows("bastion_work-tools__query_current_standings", status: .failed), hasOlder: false)
    let group = try a3883Group(list)
    let button = try #require(find(group, ChatBlockID.toolLine("lookup")) as? NSButton)
    let title = "work-tools  ·  query_current_standings"
    let labels = button.subviews.compactMap { $0 as? NSTextField }
    let name = try #require(labels.first { $0.stringValue == title })
    let status = try #require(labels.first { $0.stringValue == "failed" })
    let style = name.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    #expect(style?.lineBreakMode == .byTruncatingMiddle)
    #expect(name.frame.width > 0 && name.frame.maxX < status.frame.minX)
    #expect(status.frame.maxX <= button.bounds.maxX && status.textColor == Theme.Color.del)
    #expect(!button.isEnabled && name.toolTip == title && button.toolTip == title)
    #expect(button.accessibilityLabel() == "Used work-tools, query_current_standings, failed")
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3883-narrow.png")
}

@MainActor @Test func a3883_ordinaryAndUnverifiedCallsKeepTheExistingTitle() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 520, height: 220))
    defer { window.orderOut(nil) }
    list.expanded = ["lookup"]
    let source = "mcp__bastion__supabase__query"
    let id = ChatBlockID.toolLine("lookup")
    list.setRows(a3883Rows(source), hasOlder: false)
    let initial = try a3883Group(list)
    #expect(find(initial, id)?.toolTip == "supabase  ·  query")
    for rows in [a3883Rows(source, redacted: true), a3883Rows("mcp__other__query"), a3883Rows(source, kind: .other)] {
        list.setRows(rows, hasOlder: false)
        let group = try a3883Group(list)
        let button = try #require(find(group, id) as? NSButton)
        #expect(button.toolTip == nil)
        #expect(shownText(button).contains("Check standings"))
        #expect(!shownText(button).contains("supabase"))
    }
}
