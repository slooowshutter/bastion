import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3525_emptyHeadersFollowLayoutWithoutLosingStartersOrSending() throws {
    let name = "a3525." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let original = Theme.style
    defer {
        defaults.removePersistentDomain(forName: name)
        Theme.style = original
    }
    let scene = A3002Chat(A3002Place.seoul, A3002Place.seoulChat)
    let list = scene.pane.list
    let settings = AppearanceSettings(defaults: defaults)
    list.appearanceSettings = settings
    let title = try #require(find(list, ChatListID.emptyTitle) as? NSTextField)
    let context = try #require(find(list, ChatListID.empty) as? NSTextField)
    let mark = try #require(list.subviews.compactMap { $0 as? NSImageView }.first)
    let buttons = list.subviews.compactMap { $0 as? ChatStarterButton }
    #expect(buttons.count == 3)
    let wide = NSSize(width: 720, height: 480)
    list.frame.size = wide
    list.layoutSubtreeIfNeeded()
    #expect(context.alignment == .center && mark.isHidden)
    settings.layout = .notion
    list.layoutSubtreeIfNeeded()
    #expect(context.alignment == .left)
    #expect(!mark.isHidden && !mark.isAccessibilityElement())
    #expect(mark.frame.height == DashboardAgentMark.large && mark.frame.maxY <= title.frame.minY)
    #expect(mark.frame.minX == title.frame.minX && title.frame.minX == context.frame.minX)
    let first = try #require(mark.image)
    list.chatID = "another"
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    #expect(mark.image !== first)
    let second = try #require(mark.image)
    var style = StyleSettings()
    style.themeID = Themes.all[1].id
    Theme.style = Theme.style == Theme.defaultStyle ? StyleTokens(style.look) : Theme.defaultStyle
    list.applyColors()
    list.layoutSubtreeIfNeeded()
    #expect(mark.image !== second)
    for size in [wide, NSSize(width: 160, height: 190), wide] {
        list.frame.size = size
        list.layoutSubtreeIfNeeded()
        #expect(mark.isHidden == (size != wide))
        #expect(title.frame.maxY <= context.frame.minY)
        var last = context.frame
        for button in buttons {
            #expect(!button.isHidden && last.maxY <= button.frame.minY)
            #expect(button.frame.minX == context.frame.minX && list.bounds.contains(button.frame))
            last = button.frame
        }
    }
    list.isCatchingUp = true
    #expect(mark.isHidden && buttons.allSatisfy(\.isHidden))
    list.isCatchingUp = false
    list.layoutSubtreeIfNeeded()
    #expect(!mark.isHidden)
    settings.layout = .classic
    list.layoutSubtreeIfNeeded()
    #expect(context.alignment == .center && mark.isHidden)
    settings.layout = .notion
    list.layoutSubtreeIfNeeded()
    list.setRows([.working(WorkingRow(id: "work", gapAbove: .block, text: "Working"))], hasOlder: false)
    list.applyPending()
    #expect(mark.isHidden && title.isHidden && context.isHidden)
    #expect(scene.box.isEmpty)
}
