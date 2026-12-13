import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
    root.subviews.compactMap { $0 as? T } + root.subviews.flatMap { views(type, in: $0) }
}

@MainActor
private func withChat(_ body: (ChatListView) throws -> Void) throws {
    let name = "a3522." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let original = AppearanceSettings.current
    let style = Theme.style
    defer {
        Theme.style = style
        AppearanceSettings.current = original
        defaults.removePersistentDomain(forName: name)
    }
    AppearanceSettings.current = AppearanceSettings(defaults: defaults)
    Theme.style = Theme.defaultStyle
    let list = ChatListView()
    list.settings = ChatSettings(defaults: defaults)
    let window = host(list, size: NSSize(width: 250, height: 300))
    defer { window.contentView = nil }
    let end = TurnEndRow(id: "answer", gapAbove: .block, model: "An unusually long model name", time: "2:15 PM",
                         duration: "48s", status: nil, isError: false)
    let work = WorkingRow(id: "busy", gapAbove: .message, text: "The agent is working on a very long task")
    list.setRows([.turnEnd(end), .working(work)], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    try body(list)
}

@MainActor
private func row(_ index: Int, of list: ChatListView) throws -> NSView {
    list.layoutSubtreeIfNeeded()
    return try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))
}

@MainActor @Test func a3522_sameRowsChangeFacesWithChatAndTheme() throws {
    try withChat { list in
        let first = try row(0, of: list)
        #expect(views(ChatAgentImage.self, in: first).isEmpty)
        let height = list.tableView.rect(ofRow: 0).height
        list.chatID = "source"
        list.applyPending()
        #expect(list.lastChange.reloaded == ["answer", "busy"])
        let answer = try row(0, of: list)
        let busy = try row(1, of: list)
        let mark = try #require(views(ChatAgentImage.self, in: answer).first)
        let working = try #require(views(ChatAgentImage.self, in: busy).first)
        let original = try #require(mark.image)
        #expect(working.image === original)
        #expect(!mark.isAccessibilityElement())
        #expect(!mark.working && working.working)
        #expect(height == list.tableView.rect(ofRow: 0).height)
        for badge in [mark, working] {
            let line = try #require(badge.superview)
            let label = try #require(views(NSTextField.self, in: line).first)
            #expect(label.frame.minX > badge.frame.maxX)
            #expect(label.frame.maxX <= line.bounds.maxX)
            #expect(label.lineBreakMode == .byTruncatingTail)
            #expect(label.toolTip == label.stringValue)
        }
        list.chatID = "target"
        list.applyPending()
        let switched = try row(0, of: list)
        let current = try #require(views(ChatAgentImage.self, in: switched).first?.image)
        #expect(current.tiffRepresentation != original.tiffRepresentation)
        var settings = StyleSettings()
        settings.themeID = Themes.all[1].id
        Theme.style = StyleTokens(settings.look)
        list.applyColors()
        let recolored = try row(0, of: list)
        let other = try #require(views(ChatAgentImage.self, in: recolored).first?.image)
        #expect(current.tiffRepresentation != other.tiffRepresentation)
        list.chatID = nil
        list.applyPending()
        let cleared = try row(0, of: list)
        #expect(views(ChatAgentImage.self, in: cleared).isEmpty)
    }
}

@MainActor @Test func a3522_respectsHiddenTimesMotionAndVeryNarrowLines() throws {
    try withChat { list in
        AppearanceSettings.current.motion = .less
        list.chatID = "quiet"
        list.applyPending()
        #expect(list.settings.set(.times, to: "false"))
        #expect(list.tableView.numberOfRows == 1)
        let working = try row(0, of: list)
        let quiet = try #require(views(ChatAgentImage.self, in: working).first)
        #expect(quiet.working)
        #expect(quiet.layer?.animation(forKey: "twinkle") == nil)
        AppearanceSettings.current.motion = .full
        list.chatID = "active"
        list.applyPending()
        let live = try row(0, of: list)
        let moving = try #require(views(ChatAgentImage.self, in: live).first)
        #expect(moving.layer?.animation(forKey: "twinkle") != nil)
        moving.removeFromSuperview()
        #expect(moving.layer?.animation(forKey: "twinkle") == nil)
        let narrow = NSView(frame: NSRect(x: 0, y: 0, width: 25, height: Theme.Chat.workingLineHeight))
        let offset = ChatAgentMark().place(in: narrow, chat: "active", gap: Theme.Chat.workingGap, scale: 1, working: true)
        #expect(offset == 0 && narrow.subviews.isEmpty)
    }
}
