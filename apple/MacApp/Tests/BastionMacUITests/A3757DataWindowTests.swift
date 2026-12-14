import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3757_moveAndReturnPreservesOneEditorAndRejectsRetainedWindowControls() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let parent = try #require(owner.window)
    owner.showDataSample("console")
    let data = try #require(owner.data)
    let model = data.model
    let panel = try #require(owner.dock.panel(DataController.panelID)?.view)
    panel.layoutSubtreeIfNeeded()
    let hosted = try #require(panel.subviews.first as? NSHostingView<DataBrowserView>)
    let text = try #require(find(panel, CodeViewID.text) as? NSTextView)
    let draft = "SELECT 12"
    text.string = draft
    text.didChangeText()
    text.setSelectedRange(NSRange(location: 7, length: 2))
    let open = try #require(hosted.rootView.windowButton)
    #expect(!open.detached && !parent.isVisible)
    open.move()
    let detached = try #require(data.presentation)
    let window = detached.window
    #expect(window.title == "Data" && !window.isVisible)
    #expect(window.contentView === hosted && text.window === window)
    #expect(data.model === model && model.page == .console)
    #expect(text.string == draft && text.selectedRange().length == 2)
    #expect(panel.subviews.count == 1 && panel.subviews.first is NSButton)
    data.open()
    #expect(data.presentation === detached)
    let close = try #require(hosted.rootView.windowButton)
    #expect(close.detached)
    close.move()
    #expect(data.presentation == nil && window.contentView == nil)
    #expect(text.window === parent && panel.subviews.first === hosted)
    #expect(model.sql == draft && text.string == draft && !model.isRunning)
    open.move()
    #expect(data.presentation == nil)
    data.openWindow()
    let again = try #require(data.presentation)
    close.move()
    #expect(data.presentation === again)
    again.window.close()
    #expect(data.presentation == nil && text.window === parent)
}

@MainActor @Test func a3757_closeTabOrOwnerReturnsTheBrowserAndNoHiddenActionCanReopenIt() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    owner.showDataSample("home")
    let data = try #require(owner.data)
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    try #require(owner.root.hasSheet)
    data.openWindow()
    #expect(data.presentation == nil)
    cover.removeFromSuperview()
    data.openWindow()
    let window = try #require(data.presentation?.window)
    let browser = try #require(window.contentView as? NSHostingView<DataBrowserView>)
    let back = try #require(browser.rootView.windowButton)
    owner.root.addSubview(cover)
    back.move()
    #expect(data.presentation?.window === window && owner.root.hasSheet)
    cover.removeFromSuperview()
    data.model.search = "SQLite"
    owner.dock.remove(DataController.panelID)
    #expect(data.presentation == nil && window.contentView == nil)
    back.move()
    data.openWindow()
    #expect(!owner.dock.model.panels.contains(DataController.panelID) && data.presentation == nil)
    data.open()
    #expect(data.model.search == "SQLite")
    data.openWindow()
    let next = try #require(data.presentation?.window)
    owner.close()
    #expect(next.contentView == nil && data.presentation == nil)
}
