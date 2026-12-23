import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4661Spoken(_ view: NSView) -> [String] {
    let words = [view.accessibilityLabel(), view.accessibilityTitle(), view.accessibilityHelp(),
                 view.accessibilityValue() as? String, view.toolTip]
    return words.compactMap { $0 } + view.subviews.flatMap { a4661Spoken($0) }
}

@MainActor @Test(arguments: [false, true])
func a4661_bothLayoutsRemoveThePreviewAndExpandedTextWhenAThoughtBecomesHidden(_ notion: Bool) throws {
    let suite = "a4661." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let list = ChatListView()
    list.settings = ChatSettings(defaults: defaults)
    list.appearanceSettings = AppearanceSettings(defaults: defaults)
    list.appearanceSettings.layout = notion ? .notion : .classic
    let window = host(list, size: NSSize(width: 540, height: 320))
    defer { window.orderOut(nil) }
    let id = ChatBlockID.reasoningToggle("thought")
    var actions: [ChatListAction] = []
    list.onAction = { actions.append($0) }
    var thought = ReasoningRow(id: "thought", gapAbove: .none, text: "First line\nEarlier detail",
                               redacted: false, isStreaming: true, title: "Thinking", preview: "First line")
    func render() throws -> NSView {
        list.setRows([.reasoning(thought)], hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        return try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    }
    let closed = try render()
    #expect(shownText(closed).contains("First line"))
    #expect(press(closed, id))
    #expect(actions == [.toggle("thought")])
    list.expanded = ["thought"]
    let open = try render()
    #expect(shownText(open).contains("Earlier detail"))

    // Simulate a stale row with both fields still populated.
    thought.isStreaming = false
    thought.redacted = true
    thought.title = "Thought, hidden"
    thought.preview = "Private preview"
    for expanded in [true, false] {
        list.expanded = expanded ? ["thought"] : []
        let hidden = try render()
        let control = try #require(find(hidden, id) as? NSControl)
        #expect(!control.isEnabled)
        #expect(shownText(hidden).contains("Thought, hidden"))
        let spoken = a4661Spoken(hidden)
        for word in ["Earlier detail", "First line", "Private preview"] {
            #expect(!shownText(hidden).contains(word))
            #expect(!spoken.contains { $0.contains(word) })
        }
    }
    #expect(actions == [.toggle("thought")])
}
