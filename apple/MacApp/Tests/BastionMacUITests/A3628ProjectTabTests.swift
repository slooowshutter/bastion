import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3628Show(_ layout: PageLayout, test: (FixtureDock) throws -> Void) async throws {
    let wire = A923Host()
    let connection = try await a923Connect(wire)
    do {
        let previous = AppearanceSettings.current
        let folds = SidebarFolds.current
        AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
        SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
        defer {
            AppearanceSettings.current = previous
            SidebarFolds.current = folds
            Theme.style = Theme.defaultStyle
        }
        AppearanceSettings.current.layout = layout
        let scene = try FixtureDock.chat(defaults: MemoryDefaults())
        defer { scene.dock.window?.close() }
        scene.work.connection = { _ in connection }
        scene.chat.connection = scene.work.connection
        scene.refresh()
        scene.root.layoutSubtreeIfNeeded()
        try test(scene)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor private func a3628Group(_ view: DockView, holding panel: String) throws -> DockGroupView {
    let group = try #require(view.model.group(holding: panel))
    return try #require(view.groupView(group.id))
}

@MainActor private func a3628Choose(_ menu: NSMenu) throws {
    let items = menu.items.filter { $0.identifier == DockPlusID.projectSettings }
    try #require(items.count == 1)
    let item = try #require(items.first)
    #expect(item.toolTip == "Settings of this project")
    #expect(item.image != nil && item.isEnabled)
    let target = try #require(item.target)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
}

@MainActor private func a3628MiddleClick(_ group: DockGroupView, at point: CGPoint) throws {
    let window = try #require(group.window)
    let position = group.convert(point, to: nil)
    for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
        let raw = try #require(NSEvent.mouseEvent(
            with: type, location: position, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .otherMouseDown ? 1 : 0)?.cgEvent)
        raw.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.center.rawValue))
        raw.location = CGPoint(x: position.x, y: window.frame.height - position.y)
        let event = try #require(NSEvent(cgEvent: raw))
        if type == .otherMouseDown { group.otherMouseDown(with: event) } else { group.otherMouseUp(with: event) }
    }
}

@MainActor @Test func a3628_notionGearHasNoHiddenXAndOnlyAMiddleClickClosesIt() async throws {
    try await a3628Show(.notion) { scene in
        let dock = scene.view
        let id = DockProjectTab.id
        let group = try a3628Group(dock, holding: "search")
        #expect(group.group.tabs.suffix(2) == ["search", id])
        try a3628Choose(group.plusMenu())
        group.reveal(id, animated: false)
        group.viewWillDraw()
        let tab = try #require(group.tabRects.last)
        #expect(tab.width == 2 * DockMetrics.tabPadding + DockMetrics.plusGlyph)
        #expect(group.tabHints.filter { $0.rect.intersects(tab) }.map(\.text) == [DockProjectTab.help])
        let oldX = DockTabArt(tokens: dock.tokens).closeRect(in: tab)
        let point = CGPoint(x: oldX.midX, y: oldX.midY)
        let window = try #require(group.window)
        let pointer = A905Pointer(window: window)
        try pointer.hover(at: point, in: group)
        try pointer.click(at: point, in: group)
        #expect(group.group.active == id)
        #expect(dock.panel(id)?.view.window === window)
        let snapshot = try Snapshotter.png(of: group, size: group.bounds.size, scale: 1)
        Attachment.record(snapshot, named: "a3628-project-gear.png")
        try a3628MiddleClick(group, at: point)
        #expect(dock.model.group(holding: id) == nil)
        #expect(dock.panel(id)?.view.window == nil)
        let sidebar = try a3628Group(dock, holding: "workspaces")
        try a3628Choose(sidebar.plusMenu())
        #expect(sidebar.group.active == id)
        try a3628Choose(group.plusMenu())
        #expect(sidebar.group.active == id && !group.group.tabs.contains(id))
    }
}

@MainActor @Test func a3628_classicOpensOnDemandAndAStaleMenuDoesNothing() async throws {
    try await a3628Show(.classic) { scene in
        let dock = scene.view
        let id = DockProjectTab.id
        #expect(dock.panel(id) == nil)
        let group = try a3628Group(dock, holding: "changes")
        let menu = group.plusMenu()
        let live = scene.work.connection
        scene.work.connection = { _ in nil }
        try a3628Choose(menu)
        #expect(dock.panel(id) == nil)
        #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.projectSettings })
        scene.work.connection = live
        let beforeSheet = group.plusMenu()
        scene.dock.setSheet(NSView())
        try a3628Choose(beforeSheet)
        #expect(dock.panel(id) == nil)
        scene.dock.setSheet(nil)
        try a3628Choose(group.plusMenu())
        #expect(group.group.active == id)
        let saved = dock.model
        let controller = try #require(scene.dock.controller.projectTab)
        controller.enter(saved: nil)
        #expect(dock.panel(id) == nil)
        controller.enter(saved: saved)
        dock.use(saved)
        scene.style.select("cursor")
        #expect(dock.model == saved)
        #expect(dock.panel(id)?.view.window === scene.dock.window)
        let stale = group.plusMenu()
        dock.change { $0.close(id) }
        scene.work.isConnected = { _ in false }
        try a3628Choose(stale)
        #expect(dock.model.group(holding: id) == nil)
    }
}
