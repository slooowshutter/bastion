import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3206_onlyTheLastClosedTabOffersTheCurrentLayout() throws {
    let panels = ["a", "b", "c"].map { DockPanel(id: $0, title: $0, view: NSView()) }
    let initial = DockLayout.standard(left: ["a"], middle: ["b", "c"], right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: initial)
    defer { scene.finish() }
    let dock = scene.dock
    var changes: [DockLayout] = []
    dock.onChange = { changes.append($0) }
    dock.change { $0.close("a"); $0.close("b") }
    #expect(find(dock, "dock.empty") == nil)
    dock.change { $0.close("c") }
    scene.root.layoutSubtreeIfNeeded()
    #expect(text(dock, "dock.empty") == "Every tab is closed.")
    let button = try #require(find(dock, "dock.empty.restore") as? NSButton)
    #expect(button.accessibilityLabel() == "Open the usual layout")
    let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: dock.superview)
    #expect(dock.hitTest(center) === button)
    button.performClick(nil)
    #expect(dock.model == initial && changes.last == initial)
    #expect(button.superview == nil && find(dock, "dock.empty") == nil)
    dock.change { $0.close("c") }
    button.performClick(nil)
    #expect(!dock.model.panels.contains("c"))
    dock.standard = .standard(left: [], middle: ["c"], right: [], bottom: [])
    dock.change { $0.close("a"); $0.close("b") }
    let next = try #require(find(dock, "dock.empty.restore") as? NSButton)
    button.performClick(nil)
    #expect(dock.model.groups.isEmpty)
    next.performClick(nil)
    #expect(dock.model.panels == ["c"])
}

@MainActor @Test func a3206_noUnknownTabsOrInertResetButton() throws {
    let appearance = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = appearance }
    for layout in [DockLayout(), .standard(left: ["gone"], middle: [], right: [], bottom: [])] {
        let scene = try A905Scene(theme: "notion", panels: [], layout: layout)
        defer { scene.finish() }
        #expect(scene.dock.model.groups.isEmpty)
        #expect(find(scene.dock, "dock.empty.restore") == nil)
    }
}
