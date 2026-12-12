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

private func textRowAt(_ n: Int) -> ChatRow {
    .text(TextRow(id: "t#\(n)", gapAbove: .block, block: .paragraph([InlineRun("line \(n)")]), isStreaming: false))
}
