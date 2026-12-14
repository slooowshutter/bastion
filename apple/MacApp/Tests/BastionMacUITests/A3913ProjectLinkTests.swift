import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3913Shows(_ label: String, in view: NSView) -> Bool {
    view.layoutSubtreeIfNeeded()
    var stack = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityLabel?() == label || value?() as? String == label { return true }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a3913_onlyTheCurrentLinkSelectsItsTabInThisProject(_ layout: PageLayout) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let connection = try await a923Connect(A923Host())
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
        let id = DockProjectTab.id
        let dock = scene.view
        let tab = try #require(scene.dock.controller.projectTab)
        let bar = scene.dock.controller.palette
        let saved = dock.model
        let recent = bar.recentCommands
        bar.open("/?show=project:general", animated: false)
        let stale = try #require(bar.items.first)
        bar.setText("?show=project:environment")
        #expect(bar.items.map(\.label) == ["Open Project settings · Environment"])
        stale.run()
        #expect(bar.isOpen && dock.model == saved)
        let wrongMac = try #require(bar.items.first)
        scene.work.connection = { _ in nil }
        wrongMac.run()
        #expect(bar.isOpen && dock.model == saved)
        scene.work.connection = { _ in connection }
        bar.setText("?show=project:other")
        #expect(bar.items.isEmpty && bar.note != nil)
        bar.setText(">?show=project:environment")
        bar.runSelected()
        #expect(!bar.isOpen && dock.model.group(holding: id)?.active == id)
        #expect(dock.model.group(holding: "changes")?.id == dock.model.group(holding: id)?.id)
        let panel = try #require(dock.panel(id)?.view)
        try await a923Until("environment section") {
            a3913Shows("Environment files belong to each workspace. Variable values stay out of this panel.", in: panel)
        }
        bar.open("?show=project:icon", animated: false)
        bar.runSelected()
        try await a923Until("icon section in the existing tab") { a3913Shows("Edit project icon", in: panel) }
        #expect(dock.panel(id)?.view === panel)
        dock.change { $0.close(id) }
        let sidebarID = try #require(dock.model.group(holding: "workspaces")?.id)
        let group = try #require(dock.groupView(sidebarID))
        let target = try #require(tab.target)
        tab.show(target, in: group)
        #expect(group.group.active == id)
        bar.open("?show=project:agent", animated: false)
        bar.runSelected()
        try await a923Until("agent section after a move") {
            a3913Shows("Built-in agents used in this project", in: panel)
        }
        #expect(dock.model.group(holding: id)?.id == sidebarID)
        #expect(bar.recentCommands == recent)
        #expect(scene.work.sheet == nil && !scene.chat.hasSheet)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}
