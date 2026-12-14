import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3909Node(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var nodes: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a3909Browser(_ owner: DockWindowController) throws -> NSHostingView<DataBrowserView> {
    let slot = try #require(owner.dock.panel(DataController.panelID)?.view)
    slot.layoutSubtreeIfNeeded()
    return try #require(slot.subviews.first as? NSHostingView<DataBrowserView>)
}

@MainActor @Test func a3909_inspectorOpensARealSettingsTabAndSelectionLeavesTheBrowserAlone() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let model = data.model
    let spy = DataRequests()
    model.request = { command in
        spy.bodies.append(command)
        return try DataSample.answer(command)
    }
    owner.showDataSample("home")
    model.search = "Local"
    let original = model.selectedID
    let browser = try a3909Browser(owner)
    let group = try #require(owner.dock.model.group(holding: DataController.panelID))
    try await a923Until("inspector settings link") { a3909Node(browser, "data.connection.settings") != nil }
    try #require(a3909Node(browser, "data.connection.settings")?.accessibilityPerformPress?() == true)
    let id = DataConnectionSettings.panelID
    let panel = try #require(owner.dock.panel(id))
    #expect(panel.title == "Connection settings")
    #expect(owner.dock.model.group(holding: id)?.id == group.id)
    #expect(owner.dock.model.group(holding: id)?.active == id)
    let settings = try #require(panel.view as? NSHostingView<DataConnectionSettings>)
    #expect(settings.rootView.connections(matching: "production direct_url") == [DataSample.production])
    #expect(settings.rootView.connections(matching: "SQLite") == [DataSample.sqlite])
    try await a923Until("independent selection") { a3909Node(settings, "data.settings.row.1") != nil }
    try #require(a3909Node(settings, "data.settings.row.1")?.accessibilityPerformPress?() == true)
    try await a923Until("the preview in the settings page") {
        guard let node = a3909Node(settings, "data.settings.name") else { return false }
        let read: (() -> Any?)? = node.accessibilityValue
        return (read?() as? String ?? node.accessibilityLabel?()) == DataSample.preview.name
    }
    #expect(!model.browsing && model.selectedID == original && model.search == "Local")
    #expect(spy.bodies.isEmpty)
    Attachment.record(try Snapshotter.png(of: settings, size: settings.bounds.size, scale: 1), named: "a3909-inspector.png")
}

@MainActor @Test func a3909_movedAndReopenedSettingsRespectTheOriginalGroupAndRefuseStaleLinks() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.showDataSample("home")
    let data = try #require(owner.data)
    let dock = owner.dock
    let model = data.model
    let link = try #require(a3909Browser(owner).rootView.settingsLink)
    let id = DataConnectionSettings.panelID
    let open = { link.open(DataSample.local, model.pickerID) }
    open()
    let settings = try #require(dock.panel(id)?.view as? NSHostingView<DataConnectionSettings>)
    let initial = settings.rootView
    let group = try #require(dock.model.group(holding: "changes"))
    dock.change { layout in
        layout.restore()
        layout.move(id, to: group.id, at: 0)
        layout.activate("changes")
        layout.activate(DataController.panelID)
    }
    #expect(!initial.allowed())
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    open()
    #expect(dock.model.group(group.id)?.active == "changes")
    cover.removeFromSuperview()
    try #require(dock.toggleGroup(holding: id))
    open()
    #expect(dock.model.group(group.id)?.active == id)
    #expect(dock.panel(id)?.view === settings && settings.window === owner.window)
    #expect(!initial.allowed() && settings.rootView.allowed())
    dock.remove(id)
    #expect(!settings.rootView.allowed())
    open()
    #expect(dock.panel(id)?.view !== settings && dock.model.group(holding: id)?.active == id)
    dock.remove(id)
    dock.remove(DataController.panelID)
    data.open()
    open()
    #expect(dock.panel(id) == nil)
}

@MainActor @Test func a3909_detachedInspectorReturnsInPlaceAndRejectsLateNavigation() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.showDataSample("home")
    let data = try #require(owner.data)
    let model = data.model
    let browser = try a3909Browser(owner)
    let docked = try #require(browser.rootView.settingsLink)
    let original = owner.dock.model
    data.openWindow()
    let window = try #require(data.presentation?.window)
    docked.open(DataSample.local, model.pickerID)
    #expect(browser.rootView.settingsPage == nil)
    let detached = try #require(browser.rootView.settingsLink)
    detached.open(DataSample.local, model.pickerID)
    let page = try #require(browser.rootView.settingsPage)
    let back = try #require(page.back)
    #expect(page.allowed() && page.current && page.initialID == model.selectedID)
    #expect(owner.dock.model == original && window.contentView === browser)
    back()
    #expect(!page.allowed() && browser.rootView.settingsPage == nil)
    detached.open(DataSample.local, model.pickerID)
    back()
    #expect(browser.rootView.settingsPage != nil)
    window.close()
    detached.open(DataSample.local, model.pickerID)
    #expect(browser.window === owner.window && browser.rootView.settingsPage == nil)
    #expect(owner.dock.model == original && !model.browsing)
}

@MainActor @Test func a3909_replacedOrStaleDiscoveryAndAmbiguousSourcesCannotExposeOldDetails() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.showDataSample("home")
    let browser = try a3909Browser(owner)
    let model = browser.rootView.model
    let open = try #require(browser.rootView.settingsLink)
    let revision = model.pickerID
    let id = DataConnectionSettings.panelID
    open.open(DataSample.local, revision)
    let panel = try #require(owner.dock.panel(id)?.view as? NSHostingView<DataConnectionSettings>)
    let original = panel.rootView
    #expect(original.current)
    model.connections = DataSample.connections
    #expect(!original.current)
    #expect(original.connections(matching: "").isEmpty)
    owner.dock.remove(id)
    open.open(DataSample.local, revision)
    #expect(owner.dock.panel(id) == nil)
    model.connections.append(DataSample.local)
    open.open(DataSample.local, model.pickerID)
    #expect(owner.dock.panel(id) == nil)
    model.connections = DataSample.connections
    model.request = { _ in throw DataModel.unexpected }
    open.open(DataSample.local, model.pickerID)
    #expect(!model.currentDiscovery && owner.dock.panel(id) == nil)
    #expect(DataConnectionSettings.address(DataSample.local) == "postgres://••••@127.0.0.1:54322")
    #expect(DataConnectionSettings.address(DataSample.sqlite) == DataSample.sqlite.address)
    #expect(DataConnectionSettings.safe("first\nsecond") == "—")
    #expect(DataConnectionSettings.origin(DataSample.local.sources[0]) == ".env.local · DATABASE_URL")
}

@MainActor @Test func a3909_narrowProductionSettingsAndActiveQueryAreIndependent() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let data = try #require(owner.data)
    let model = data.model
    let spy = DataRequests()
    var waiting: CheckedContinuation<Void, Never>?
    defer { waiting?.resume() }
    model.request = { body in
        spy.bodies.append(body)
        if case .runDataQuery = body {
            await withCheckedContinuation { waiting = $0 }
        }
        return try DataSample.answer(body)
    }
    owner.showDataSample("home")
    model.select(DataSample.production.connectionID)
    let browser = try a3909Browser(owner)
    let link = try #require(browser.rootView.settingsLink)
    link.open(DataSample.production, model.pickerID)
    let dock = owner.dock
    let id = DataConnectionSettings.panelID
    let settings = try #require(dock.panel(id)?.view as? NSHostingView<DataConnectionSettings>)
    let size = NSSize(width: 320, height: 640)
    let narrow = NSHostingView(rootView: settings.rootView)
    let window = host(narrow, size: size)
    defer { window.close() }
    let pixels = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    pixels.size = size
    narrow.cacheDisplay(in: narrow.bounds, to: pixels)
    #expect(close(pixels.colorAt(x: pixels.pixelsWide - 1, y: pixels.pixelsHigh / 2), NSColor(DataLook.red)))
    Attachment.record(try Snapshotter.png(of: narrow, size: size, scale: 1), named: "a3909-compact.png")
    #expect(spy.bodies.isEmpty)
    let tools = try #require(dock.model.group(holding: "changes"))
    dock.change { layout in
        layout.restore()
        layout.move(id, to: tools.id, at: 0)
        layout.activate(DataController.panelID)
    }
    model.open(DataSample.local.connectionID)
    try await a923Until("one requested schema") { model.browsing && !model.busy }
    model.show(.console)
    model.sql = "SELECT 12"
    model.run(model.sql)
    try await a923Until("the requested statement") { waiting != nil }
    #expect(settings.rootView.current && settings.rootView.allowed())
    dock.remove(id)
    link.open(DataSample.production, model.pickerID)
    #expect(dock.panel(id) == nil && model.isRunning && model.sql == "SELECT 12")
    waiting?.resume()
    waiting = nil
    try await a923Until("the original statement completing") { !model.busy }
    #expect(model.console != nil && spy.bodies.count == 2 && model.selected == DataSample.local)
}
