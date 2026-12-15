import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3930Workspaces: Sendable {
    let source = BastionID.make()
    let destination = BastionID.make()
    let start: UInt64 = 1_794_493_380_000
    let checks = Shared(0)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        let project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.name = "Library"; $0.kind = .folder
            }]
            state.workspaces = [source, destination].map { id in
                .with {
                    $0.workspaceID = id; $0.projectID = project; $0.name = id == source ? "Review" : "Next"
                    $0.state = .ready; $0.createdMs = start
                }
            }
            state.chats = (0..<40).map { index in
                .with {
                    $0.chatID = BastionID.make(); $0.workspaceID = source; $0.agent = "codex"
                    $0.title = "Report \(index)"; $0.createdMs = start; $0.activeMs = start + 86_400_000
                }
            }
        }
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockWindowController) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { command in
            if case .usageQuery = command.body { checks.change { $0 += 1 } }
            return nil
        }) { app, host in
            let owner = host.controller
            owner.feed.attach(app, visibility: { _ in true })
            try await a35Until("the live workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
            app.work.show(workspaceID: source, onHost: "rec-box")
            host.rootView.layoutSubtreeIfNeeded()
            try await test(app, owner)
            #expect(checks.value == 0)
        }
    }
}

@MainActor private func a3930Scroll(_ root: NSView) -> NSScrollView? {
    if let scroll = root as? NSScrollView { return scroll }
    for child in root.subviews {
        if let scroll = a3930Scroll(child) { return scroll }
    }
    return nil
}

@MainActor private func a3930Picker(_ root: NSView, containing title: String) -> NSPopUpButton? {
    if let menu = root as? NSPopUpButton, menu.itemTitles.contains(where: { $0.hasPrefix(title) }) { return menu }
    for child in root.subviews {
        if let menu = a3930Picker(child, containing: title) { return menu }
    }
    return nil
}

@MainActor @Test func a3930_aRepeatedHeaderLinkScrollsToTheRingWithoutResettingLanes() async throws {
    let settings = AppearanceSettings.current
    defer { AppearanceSettings.current = settings }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.motion = .less
    let spaces = A3930Workspaces()
    try await spaces.run { _, owner in
        let panel = owner.feed
        let bar = owner.palette
        let id = WorkspaceFeedPanel.id
        panel.layout = .lanes
        bar.open("?show=feed:", animated: false)
        bar.runSelected()
        let view = try #require(owner.dock.panel(id)?.view)
        #expect(panel.headerRing == nil && owner.dock.model.group(holding: id)?.active == id)
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 640)
        let day = try #require(panel.feed?.laneDays().last?.label)
        @MainActor func pick(_ title: String) throws {
            let menu = try #require(a3930Picker(view, containing: title)?.menu)
            let index = try #require(menu.items.firstIndex { $0.title.hasPrefix(title) })
            menu.performActionForItem(at: index)
        }
        try await a35Until("the activity and day menus") {
            view.layoutSubtreeIfNeeded()
            return a3930Picker(view, containing: day) != nil && a3930Picker(view, containing: "Agents") != nil
        }
        try pick(day)
        try pick("Agents")
        @MainActor func selected() -> Bool {
            a3930Picker(view, containing: day)?.title == day &&
                a3930Picker(view, containing: "Agents")?.title.hasPrefix("Agents") == true
        }
        try await a35Until("the chosen day and activity") { selected() }
        let scroll = try #require(a3930Scroll(view))
        let normal = try Snapshotter.png(of: view, size: view.bounds.size, scale: 1)
        let accent = Theme.style.accent.color()
        var before: ContinuousClock.Instant?
        for _ in 0..<2 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.bounds.height))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await a35Until("the header is scrolled out of view") { scroll.contentView.bounds.minY > 0 }
            bar.open("?show=feed:feed-header", animated: false)
            #expect(bar.items.count == 1 && panel.headerRing?.start == before && scroll.contentView.bounds.minY > 0)
            bar.runSelected()
            let ring = try #require(panel.headerRing)
            #expect(!ring.moves && ring.start != before)
            before = ring.start
            try await a35Until("the top of the original feed") {
                view.layoutSubtreeIfNeeded()
                return scroll.contentView.bounds.minY == 0 && selected()
            }
            #expect(owner.dock.panel(id)?.view === view && panel.layout == .lanes)
        }
        let lit = try Snapshotter.png(of: view, size: view.bounds.size, scale: 1)
        Attachment.record(lit, named: "a3930-header.png")
        #expect(pixelCount(in: lit, near: accent) > pixelCount(in: normal, near: accent))
        try await a35Until("the ring is removed on its own") { panel.headerRing == nil }
        #expect(selected())
    }
}

@MainActor @Test func a3930_onlyCurrentHeaderLinksLightTheVisibleFeed() async throws {
    let spaces = A3930Workspaces()
    try await spaces.run { app, owner in
        let bar = owner.palette
        let panel = owner.feed
        let id = WorkspaceFeedPanel.id
        let dock = owner.dock
        let command = "?show=feed:feed-header"
        bar.open(command, animated: false)
        let stale = try #require(bar.items.first)
        #expect(panel.headerRing == nil && dock.panel(id) == nil)
        bar.open("?show=feed:", animated: false)
        stale.run()
        #expect(bar.isOpen && dock.panel(id) == nil && panel.headerRing == nil)
        bar.runSelected()
        #expect(dock.panel(id) != nil && panel.headerRing == nil)
        bar.open(command, animated: false)
        bar.runSelected()
        #expect(panel.headerRing?.moves == Motion.moves)
        panel.open()
        #expect(panel.headerRing == nil)
        bar.open(command, animated: false)
        bar.runSelected()
        try #require(panel.headerRing != nil)
        dock.change { $0.close(id) }
        #expect(panel.headerRing == nil && panel.feed == nil)
        bar.open(command, animated: false)
        bar.runSelected()
        try #require(panel.headerRing != nil)
        app.work.show(workspaceID: spaces.destination, onHost: "rec-box")
        owner.root.layoutSubtreeIfNeeded()
        panel.follow()
        #expect(panel.headerRing == nil && app.work.selectedWorkspaceID == spaces.destination)
        // Changing workspaces can close the previous Feed tab.
        bar.open("?show=feed:", animated: false)
        try #require(bar.items.count == 1)
        bar.runSelected()
        #expect(panel.headerRing == nil && panel.feed?.key.workspaceID == spaces.destination)
    }
}
