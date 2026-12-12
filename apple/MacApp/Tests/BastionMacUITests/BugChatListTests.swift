import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Regression tests of card swift-MacApp-05: the code block's "Copy" and the
// scroll anchor of the chat list.

@MainActor
private func list(_ rows: [ChatRow], size: NSSize) -> (ChatListView, NSWindow) {
    let list = ChatListView()
    list.host = homeMac
    let window = host(list, size: size)
    list.setRows(rows, hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    return (list, window)
}

private func codeRow(_ code: String) -> ChatRow {
    .text(TextRow(id: "code#0", gapAbove: .none, block: .code(language: "sh", code: code), isStreaming: false))
}

@MainActor @Test func bug_aCodeBlockCellIsFreedWithItsCopyButton() throws {
    let (list, window) = list([codeRow("one")], size: NSSize(width: 680, height: 300))
    weak var button: NSView?
    try autoreleasepool {
        // A cell that the table never holds: only its own references keep it.
        let cell = try #require(list.tableView(list.tableView, viewFor: nil, row: 0))
        button = try #require(find(cell, ChatListID.copy("code#0")))
    }
    #expect(button == nil, "the Copy button is freed with its cell")
    withExtendedLifetime(window) {}
}

@MainActor @Test func bug_copiedKeepsTheLookOfTheCopyButton() throws {
    let (list, window) = list([codeRow("one")], size: NSSize(width: 680, height: 300))
    list.pasteboard = testPasteboard("bugcopy")
    let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let button = try #require(find(cell, ChatListID.copy("code#0")) as? NSButton)
    button.performClick(nil)
    #expect(button.attributedTitle.string == "Copied")
    let attributes = button.attributedTitle.attributes(at: 0, effectiveRange: nil)
    #expect(attributes[.font] as? NSFont == Theme.Font.mono(Theme.Chat.codeBlockHeadSize))
    #expect(attributes[.foregroundColor] as? NSColor == Theme.Color.mute)
    #expect(button.frame.width >= button.fittingSize.width, "\"Copied\" fits")
    withExtendedLifetime(window) {}
}

@MainActor @Test func bug_aRowChangeKeepsTheTopInsetWhenScrolledToTheTop() throws {
    let rows = (0..<30).map { textRowAt($0) }
    let (list, window) = list(rows, size: NSSize(width: 680, height: 300))
    let clip = try #require(list.tableView.enclosingScrollView?.contentView)
    clip.scroll(to: NSPoint(x: 0, y: -Theme.Chat.topPadding))
    list.tableView.enclosingScrollView?.reflectScrolledClipView(clip)
    list.setRows(rows + [textRowAt(30)], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    #expect(clip.bounds.origin.y == -Theme.Chat.topPadding)
    withExtendedLifetime(window) {}
}

private func textRowAt(_ n: Int) -> ChatRow {
    .text(TextRow(id: "t#\(n)", gapAbove: .block, block: .paragraph([InlineRun("line \(n)")]), isStreaming: false))
}
