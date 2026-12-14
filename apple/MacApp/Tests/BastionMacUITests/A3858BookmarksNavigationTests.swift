import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3858Word(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "dash-nav-" + id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3858_theWordRevealsAndTracksTheXFilterWithoutAnotherPageOrSync() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let hosts = A1802Hosts()
            hosts.ready = ["home"]
            let model = a1802Model(hosts)
            model.registeredApp = { nil }
            let view = NSHostingView(rootView: DashboardView(model: model))
            view.sizingOptions = []
            let window = host(view, size: NSSize(width: 384, height: 600))
            defer { window.close() }

            @MainActor func picked(_ id: String) -> Bool {
                guard let node = a3858Word(id, in: view), node.isAccessibilitySelected?() == true,
                      let frame = node.accessibilityFrame?() else { return false }
                return frame.width > 0 && frame.minX >= window.frame.minX && frame.maxX <= window.frame.maxX
            }

            try await a923Until("Overview") { picked("overview") }
            #expect(DashboardIdeas.existing(model) == nil)
            #expect(!hosts.sent.contains { isListXPosts($0.command) || isSyncX($0.command) })
            model.page = .ideas
            try await a923Until("Ideas") { picked("ideas") && hosts.sent.contains { isListXPosts($0.command) } }
            let ideas = DashboardIdeas.of(model)
            let x = DashboardX.of(model)
            ideas.show(category: "work")
            ideas.show(folder: "earlier")
            ideas.show(unread: true)
            ideas.search("text from earlier")
            let post = DashboardRowKey(hostID: "home", id: "saved")
            ideas.pickPost(post)
            try await a923Until("Selecting X inside Ideas reveals Bookmarks") { picked("bookmarks") }
            #expect(a3858Word("ideas", in: view)?.isAccessibilitySelected?() != true)
            let word = try #require(a3858Word("bookmarks", in: view))
            #expect(word.accessibilityRole?() == NSAccessibility.Role.button && word.accessibilityLabel?() == "Bookmarks")
            let reads = hosts.sent.filter { isListXPosts($0.command) }.count
            try #require(word.accessibilityPerformPress?() == true)
            try await a923Until("An explicit visit clears the old search and X filters") {
                x.filter == DashboardXFilter() && ideas.query.isEmpty
            }
            #expect(model.page == .ideas && ideas.kind == .x && ideas.selection == .post(post))
            #expect(hosts.sent.filter { isListXPosts($0.command) }.count == reads + 1)
            try hosts.answerLast("home", a1802Page([]), isListXPosts)
            #expect(hosts.sent.filter { isSyncX($0.command) }.count == 1)
            ideas.show(folder: "earlier")
            try #require(a3858Word("bookmarks", in: view)?.accessibilityPerformPress?() == true)
            try await a923Until("Filters clear while the original sync runs") { !x.filter.isOn }
            try hosts.answerLast("home", a1802Page([]), isListXPosts)
            #expect(hosts.sent.filter { isSyncX($0.command) }.count == 1)
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3858-\(layout.rawValue).png")
            try #require(a3858Word("ideas", in: view)?.accessibilityPerformPress?() == true)
            try await a923Until("Ideas restores the shared list") { ideas.kind == .all && picked("ideas") }
            #expect(a3858Word("bookmarks", in: view)?.isAccessibilitySelected?() != true)
            #expect(ideas.selection == .post(post) && model.page == .ideas)
            #expect(hosts.sent.filter { isSyncX($0.command) }.count == 1)
        }
    }
}

@MainActor @Test func a3858_bookmarksKeysRespectTheCurrentFilterFocusAndCover() throws {
    let (dock, dashboard) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    let model = dashboard.model
    let window = try #require(dashboard.view.window)
    window.makeFirstResponder(nil)
    let target = DashboardPageFocus.bookmarks
    let old = DashboardPageKeys(model)
    let anotherWord = old.handle(target, focused: .page(.ideas), key: .return, modifiers: [])
    #expect(!anotherWord)
    #expect(!old.handle(target, focused: target, key: .space, modifiers: .command))
    let cover = NSView(frame: dock.root.bounds)
    dock.root.addSubview(cover)
    old.press(target)
    #expect(old.handle(target, focused: target, key: .space, modifiers: []))
    #expect(model.page == .needsYou)
    cover.removeFromSuperview()
    try #require(old.handle(target, focused: target, key: .return, modifiers: []))
    let ideas = try #require(DashboardIdeas.existing(model))
    #expect(model.page == .ideas && ideas.kind == .x)
    let stale = DashboardPageKeys(model)
    ideas.show(kind: .all)
    stale.press(target)
    #expect(stale.handle(target, focused: target, key: .space, modifiers: []))
    #expect(ideas.kind == .all)
    window.makeFirstResponder(nil)
    let current = DashboardPageKeys(model)
    #expect(current.handle(target, focused: target, key: .space, modifiers: []))
    #expect(ideas.kind == .x)
    let ideasWord = DashboardPageFocus.page(.ideas)
    #expect(DashboardPageKeys(model).handle(ideasWord, focused: ideasWord, key: .return, modifiers: []))
    #expect(ideas.kind == .all && model.page == .ideas)
}

@MainActor @Test func a3858_paletteUsesTheSameListingAndCannotDiscardANewIdea() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    owner.home.show(page: .overview)
    let model = try #require(owner.dashboard?.model)
    let bookmarks = try #require(owner.palette.commands().first { $0.id == "bookmarks.open" })
    let openIdeas = try #require(owner.palette.commands().first { $0.id == "dashboard.ideas" })
    bookmarks.run()
    let ideas = try #require(DashboardIdeas.existing(model))
    #expect(owner.home.isOn && DashboardPageFocus.selected(in: model) == .bookmarks)
    openIdeas.run()
    #expect(ideas.kind == .all && DashboardPageFocus.selected(in: model) == .page(.ideas))
    try #require(ideas.beginNewIdea(prefill: "Keep my first draft"))
    let draft = try #require(ideas.newIdea)
    defer { ideas.cancelNewIdea(draft) }
    bookmarks.run()
    DashboardPageKeys(model).press(.bookmarks)
    #expect(ideas.newIdea === draft && draft.text == "Keep my first draft")
    #expect(ideas.kind == .all && model.page == .ideas)
}
