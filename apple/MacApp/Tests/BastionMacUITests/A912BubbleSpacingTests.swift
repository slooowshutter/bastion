import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a912_sentTextIsCenteredInSingleAndWrappedBubbles() throws {
    let list = ChatListView()
    list.appearanceSettings = AppearanceSettings(defaults: MemoryDefaults())
    let window = host(list, size: NSSize(width: 330, height: 300))
    defer { window.close() }
    let messages = ["Spacing", "Please check the spacing in this message"]
    list.setRows(messages.map { message in
        .user(UserRow(id: message, gapAbove: .message, time: "15:27", blocks: [.paragraph([InlineRun(message)])],
                      attachments: [], restorePoint: nil))
    }, hasOlder: false)
    for choice in AppearanceRow.chatSizes {
        let size = try #require(Double(choice.value))
        list.appearanceSettings.chatSize = CGFloat(size)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        for index in messages.indices {
            let cell = try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))
            let bubble = try #require(cell.subviews.first?.subviews.first { $0.layer?.cornerRadius == Theme.Chat.bubbleRadius })
            #expect(shownText(bubble) == messages[index])
            // Equal view insets can still leave the letters low in a fixed-height line.
            let png = try Snapshotter.png(of: bubble, size: bubble.bounds.size)
            let ink = try #require(inkBounds(of: png, background: Theme.Color.raised))
            #expect((ink.height > Theme.Chat.userTextLineHeight) == (index == 1))
            #expect(abs(ink.midX - bubble.bounds.midX) <= 1.5, "\(choice.label) – \(messages[index])")
            #expect(abs(ink.midY - bubble.bounds.midY) <= 1, "\(choice.label) – \(messages[index])")
        }
    }
}
