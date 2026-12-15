import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3900Rows(edit: Bool = false) -> [ChatRow] {
    var state = ChatState()
    var event = BNAgentEvent()
    event.seq = 1
    event.tsMs = 100
    event.turnID = "turn"
    event.itemID = "step"
    event.itemCompleted.item = .with {
        $0.itemID = "step"
        $0.kind = .toolCall
        $0.toolKind = edit ? .edit : .execute
        $0.name = edit ? "Edit" : "Bash"
        $0.title = edit ? "src/Changed.swift" : ""
        $0.inputJson = edit
            ? #"{"file_path":"src/Changed.swift","old_string":"a\nb","new_string":"c"}"#
            : #"{"command":"swift test"}"#
        $0.status = .running
    }
    ChatStore.apply(&state, event)
    event.seq += 1
    event.tsMs += 250
    event.itemCompleted.item.status = edit ? .completed : .failed
    event.itemCompleted.item.output = edit ? "" : "No tests found"
    ChatStore.apply(&state, event)
    return ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
}

@MainActor private func a3900Step(_ list: ChatListView) throws -> NSButton {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let group = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    return try #require(find(group, ChatBlockID.toolLine("step")) as? NSButton)
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a3900_chatTimesSwitchKeepsTheFailedStatusAndOutput(_ layout: PageLayout) throws {
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    list.settings.set(.times, to: "true")
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    appearance.layout = layout
    list.appearanceSettings = appearance
    let window = host(list, size: NSSize(width: 720, height: 260))
    defer { window.orderOut(nil) }
    list.expanded = ["step", "step#output"]
    list.setRows(a3900Rows(), hasOlder: false)
    let step = try a3900Step(list)
    let labels = step.subviews.compactMap { $0 as? NSTextField }
    let duration = try #require(labels.first { $0.stringValue == "250 ms" })
    let status = try #require(labels.first { $0.stringValue == "failed" })
    #expect(status.frame.maxX < duration.frame.minX && duration.frame.maxX <= step.bounds.maxX)
    #expect(status.textColor == Theme.Color.del && duration.textColor == Theme.Color.del)
    #expect(step.accessibilityHelp() == "Duration 250 ms")
    let output = try #require(find(list, ChatBlockID.toolOutput("step")) as? NSTextView)
    #expect(output.string == "$ swift test\nNo tests found" && output.isSelectable && !output.isEditable)
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3900-\(layout.rawValue).png")
    list.settings.set(.times, to: "false")
    let hidden = try a3900Step(list)
    #expect(!shownText(hidden).contains("250 ms") && hidden.accessibilityHelp() != "Duration 250 ms")
    #expect(shownText(hidden).contains("failed"))
    list.settings.set(.times, to: "true")
    let restored = try a3900Step(list)
    #expect(shownText(restored).contains("250 ms"))
}

@MainActor @Test func a3900_narrowEditKeepsItsCountsAndOpenFileAction() throws {
    let path = "src/Changed.swift"
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    list.settings.set(.times, to: "true")
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    appearance.layout = .notion
    list.appearanceSettings = appearance
    let window = host(list, size: NSSize(width: 336, height: 190))
    defer { window.orderOut(nil) }
    var files = FileListing()
    files.items = [FileItem(path: path)]
    list.fileListing = ChatFileListing(.init(hostID: "mac", workspaceID: "ws"), listing: files)
    var opened = [String]()
    list.onFileReference = { opened.append($0.path) }
    list.expanded = ["step"]
    list.setRows(a3900Rows(edit: true), hasOlder: false)
    let step = try a3900Step(list)
    let labels = step.subviews.compactMap { $0 as? NSTextField }
    let count = try #require(labels.first { $0.stringValue == "+1 −2" })
    let link = try #require(step.superview?.subviews.compactMap { $0 as? ChatTextView }.first { $0.toolTip == path })
    #expect(link.frame.width > 0 && link.frame.maxX < count.convert(count.bounds, to: step.superview).minX)
    #expect(step.accessibilityHelp() == "Duration 250 ms")
    if let duration = labels.first(where: { $0.stringValue == "250 ms" }) {
        #expect(count.frame.maxX < duration.frame.minX && duration.frame.maxX <= step.bounds.maxX)
    } else {
        #expect(step.toolTip?.contains("250 ms") == true)
    }
    let reference = try #require(link.textStorage?.attribute(.link, at: 0, effectiveRange: nil) as? ChatFileReference)
    link.clicked(onLink: reference, at: 0)
    #expect(opened == [path])
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3900-narrow.png")
}
