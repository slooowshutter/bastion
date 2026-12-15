import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4401_searchHasOneAccessibleFieldEvenWhenItsPlaceholderIsVisible() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    let groups = SettingsPage.groups.map { pages in
        pages.map { SettingsPage(id: $0.id, label: $0.label, glyph: $0.glyph, category: $0.category) }
    }
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()), groups: groups)
    let view = NSHostingView(rootView: SettingsView(model: model, drawsLights: true, close: {}))
    view.sizingOptions = []
    let size = NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height)
    let window = host(view, size: size)
    defer { window.close() }

    @MainActor func searchNodes() -> [AnyObject] {
        view.layoutSubtreeIfNeeded()
        var visited = [ObjectIdentifier: AnyObject]()
        var stack = [view as AnyObject]
        while let node = stack.popLast() {
            guard visited.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return visited.values.filter { $0.accessibilityIdentifier?() == "settings.sidebar.search" }
    }
    @MainActor func check() async throws {
        try await a35Until("the Settings text field") {
            searchNodes().contains { $0.accessibilityRole?() == NSAccessibility.Role.textField }
        }
        let fields = searchNodes()
        #expect(fields.count == 1)
        #expect(fields.first?.accessibilityRole?() == NSAccessibility.Role.textField)
        #expect(!window.isVisible && !window.isKeyWindow)
    }
    try await check()
    window.setContentSize(NSSize(width: size.width, height: size.height / 2))
    model.query = "search"
    try await check()
    model.show(page: .shortcuts, row: nil)
    #expect(model.query.isEmpty)
    try await check()
}
