import AppKit
import BastionKit
import Combine
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4278Nodes(_ view: NSView) -> [AnyObject] {
    view.layoutSubtreeIfNeeded()
    var pending = [view as AnyObject]
    var seen = [ObjectIdentifier: AnyObject]()
    while let node = pending.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return Array(seen.values)
}

@MainActor @Test func a4278_shortSettingsScrollOnlyTheGroupsAndRevealRepeatedLinks() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    // Use the real groups and titles, without opening any page's stores or connections.
    let groups = SettingsPage.groups.map { group in
        group.map { page in
            var title = SettingsPage(id: page.id, label: page.label, glyph: page.glyph, category: page.category)
            title.isBuilt = page.isBuilt
            return title
        }
    }
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()), groups: groups)
    let view = NSHostingView(rootView: SettingsView(model: model, drawsLights: true, close: {}))
    view.sizingOptions = []
    let size = NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height)
    let window = host(view, size: size)
    defer { window.close() }
    try #require(!window.isVisible && !window.isKeyWindow)

    @MainActor func sidebar(_ root: NSView) -> NSScrollView? {
        if let scroll = root as? NSScrollView, topFrame(scroll, in: view).maxX <= SettingsMetrics.side { return scroll }
        for child in root.subviews {
            if let scroll = sidebar(child) { return scroll }
        }
        return nil
    }
    @MainActor func node(_ id: String) -> AnyObject? {
        a4278Nodes(view).first { $0.accessibilityIdentifier?() == id }
    }
    @MainActor func selected(_ id: SettingsPageID) -> Bool {
        node("settings.section.\(id.rawValue)")?.isAccessibilitySelected?() == true
    }
    try await a35Until("Appearance selected at full height") { selected(.appearance) }
    #expect(sidebar(view) == nil)
    let ids = a4278Nodes(view).compactMap { $0.accessibilityIdentifier?() }.filter { $0.hasPrefix("settings.section.") }
    #expect(ids.sorted() == model.sidebar.joined().map { "settings.section.\($0.id.rawValue)" }.sorted())
    let menu = SettingsWindowController.menuItem(style: model.style)
    #expect(menu.keyEquivalent == "," && menu.keyEquivalentModifierMask == .command)

    window.setContentSize(NSSize(width: size.width, height: size.height / 2))
    try await a35Until("a scroll view for the groups") {
        view.layoutSubtreeIfNeeded()
        return sidebar(view) != nil
    }
    let scroll = try #require(sidebar(view))
    let clip = scroll.contentView
    let document = try #require(scroll.documentView)
    try #require(document.frame.height > clip.bounds.height)
    let search = try #require(node("settings.sidebar.search")?.accessibilityFrame?())
    let restore = try #require(node("settings.sidebar.restore")?.accessibilityFrame?())
    let responder = window.firstResponder
    for _ in 0..<2 {
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        #expect(clip.bounds.minY == 0)
        model.show(page: .shortcuts, row: nil)
        try await a35Until("the selected final section is fully visible") {
            selected(.shortcuts) && clip.bounds.maxY >= document.frame.height
        }
        #expect(node("settings.sidebar.search")?.accessibilityFrame?() == search)
        #expect(node("settings.sidebar.restore")?.accessibilityFrame?() == restore)
        #expect(window.firstResponder === responder)
    }

    model.query = "search"
    try await a35Until("the search clears selection") { !selected(.shortcuts) }
    var visits: [SettingsPageID] = []
    let watch = model.$page.dropFirst().sink { visits.append($0) }
    defer { watch.cancel() }
    try #require(node("settings.section.network")?.accessibilityPerformPress?() == true)
    try await a35Until("one action leaves search for Network") { model.query.isEmpty && selected(.network) }
    #expect(visits == [.network])
    model.show(page: .account, row: nil)
    try await a35Until("the first group returns into view") { selected(.account) && clip.bounds.minY == 0 }
    #expect(!window.isVisible && !window.isKeyWindow && !model.confirmingRestore)
}
