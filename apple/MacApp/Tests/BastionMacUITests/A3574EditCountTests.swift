import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3574Rows(_ status: BNToolStatus, output: String) -> [ChatRow] {
    let item = BNItem.with {
        $0.itemID = "edit"
        $0.kind = .toolCall
        $0.toolKind = .edit
        $0.name = "Edit"
        $0.status = status
        $0.title = "src/LongFileNameForTheNarrowColumn.swift"
        $0.inputJson = #"{"file_path":"src/LongFileNameForTheNarrowColumn.swift","old_string":"before","new_string":"first\nsecond"}"#
        $0.output = output
    }
    var state = ChatState()
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    return ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
}

@MainActor private func a3574Row(_ list: ChatListView) throws -> NSButton {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    for index in 0..<list.tableView.numberOfRows {
        if let cell = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true),
           let button = find(cell, ChatBlockID.toolLine("edit")) as? NSButton { return button }
    }
    return try #require(find(list, ChatBlockID.toolLine("edit")) as? NSButton, "Expected edit step in \(shownText(list))")
}

@MainActor @Test func a3574_narrowEditRendersCountsAndKeepsTheFileClickableWithoutOutput() throws {
    let list = ChatListView()
    list.host = homeMac
    let window = host(list, size: NSSize(width: 336, height: 190))
    defer { window.orderOut(nil) }
    var files = FileListing()
    let path = "src/LongFileNameForTheNarrowColumn.swift"
    files.items = [FileItem(path: path)]
    list.fileListing = ChatFileListing(.init(hostID: "mac", workspaceID: "ws"), listing: files)
    var opened: [String] = []
    list.onFileReference = { opened.append($0.path) }
    list.expanded = ["edit"]
    list.setRows(a3574Rows(.completed, output: ""), hasOlder: false)
    let row = try a3574Row(list)
    #expect(!row.isEnabled)
    let count = try #require(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "+2 −1" })
    let label = "Changes in this edit, 2 lines added, 1 line removed"
    #expect(count.accessibilityLabel() == label)
    #expect(row.accessibilityLabel() == "Edited \(path), \(label)")
    let text = count.attributedStringValue
    #expect(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.add)
    #expect(text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor == Theme.Color.del)
    let file = try #require(row.superview?.subviews.compactMap { $0 as? ChatTextView }.first { $0.toolTip == path })
    #expect(file.frame.width > 0 && file.frame.maxX < count.convert(count.bounds, to: row.superview).minX)
    #expect(count.frame.maxX <= row.bounds.maxX)
    let link = try #require(file.textStorage?.attribute(.link, at: 0, effectiveRange: nil) as? ChatFileReference)
    file.clicked(onLink: link, at: 0)
    #expect(opened == [path])
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3574-narrow-edit.png")
}

@MainActor @Test func a3574_countsKeepDisclosureAndYieldToFailureStatus() throws {
    let list = ChatListView()
    list.host = homeMac
    let window = host(list, size: NSSize(width: 560, height: 210))
    defer { window.orderOut(nil) }
    var actions: [ChatListAction] = []
    list.onAction = { actions.append($0) }
    list.expanded = ["edit"]
    list.setRows(a3574Rows(.completed, output: "Changed"), hasOlder: false)
    let row = try a3574Row(list)
    row.performClick(nil)
    #expect(actions.contains(.toggle("edit#output")))
    list.setRows(a3574Rows(.failed, output: "Failed"), hasOlder: false)
    let failed = try a3574Row(list)
    let labels = failed.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
    #expect(labels.contains("failed") && !labels.contains("+2 −1"))
}
