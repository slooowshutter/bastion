import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a3911_resultsKeepTheElapsedTimeAndFullToolOutput(_ layout: PageLayout) throws {
    var state = ChatState()
    var event = BNAgentEvent()
    event.seq = 1
    event.tsMs = 100
    event.turnID = "turn"
    event.itemID = "step"
    event.itemCompleted.item = .with {
        $0.itemID = "step"
        $0.kind = .toolCall
        $0.toolKind = .execute
        $0.name = "Bash"
        $0.inputJson = #"{"command":"swift test"}"#
        $0.status = .running
    }
    ChatStore.apply(&state, event)
    event.seq += 1
    event.tsMs += 250
    event.itemCompleted.item.status = .completed
    event.itemCompleted.item.output = "✔ Test run with 14 tests in 0 suites passed after 0.125 seconds."
    ChatStore.apply(&state, event)
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    list.settings.set(.times, to: "true")
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    appearance.layout = layout
    list.appearanceSettings = appearance
    let window = host(list, size: NSSize(width: 720, height: 260))
    defer { window.orderOut(nil) }
    list.expanded = ["step", "step#output"]
    list.setRows(ChatRows.make(state, timeZone: chatTimeZone, locale: chatLocale), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let group = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let step = try #require(find(group, ChatBlockID.toolLine("step")) as? NSButton)
    let labels = step.subviews.compactMap { $0 as? NSTextField }
    let duration = try #require(labels.first { $0.stringValue == "250 ms" })
    let count = try #require(labels.first { $0.stringValue == "14 passed" })
    #expect(count.frame.maxX < duration.frame.minX && duration.frame.maxX <= step.bounds.maxX)
    #expect(step.accessibilityLabel()?.contains("14 passed") == true)
    #expect(step.accessibilityHelp() == "Duration 250 ms")
    let output = try #require(find(list, ChatBlockID.toolOutput("step")) as? NSTextView)
    #expect(output.string == "$ swift test\n" + event.itemCompleted.item.output)
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3911-\(layout.rawValue).png")
}
