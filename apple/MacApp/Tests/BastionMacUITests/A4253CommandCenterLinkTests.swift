import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a4253Link = "?show=chat:command-center"

@MainActor @Test func a4253_onlyExplicitChoiceHighlightsSearchWithoutOpeningIt() throws {
    let scene = try A905Scene(theme: "graphite")
    let bar = scene.controller.palette
    let settings = AppearanceSettings.current
    defer {
        bar.close()
        scene.finish()
        AppearanceSettings.current = settings
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.motion = .less
    let root = scene.controller.root
    let button = root.commandCenter
    let before = scene.window.firstResponder
    let recent = bar.recentCommands
    #expect(button.frame.width > DockMetrics.headerButton && !scene.window.isVisible)
    bar.open(a4253Link, animated: false)
    let old = try #require(bar.items.first)
    #expect(bar.items.count == 1 && old.label.contains(button.title))
    #expect(bar.isOpen && button.linkHighlight == nil && !bar.waitingForFiles)
    bar.runSelected()
    let link = try #require(button.linkHighlight)
    #expect(link.superview === button && link.frame == button.bounds && !link.ring.moves)
    #expect(!bar.isOpen && !root.hasSheet && bar.recentCommands == recent)
    #expect(scene.window.firstResponder === before && !scene.window.isKeyWindow && !scene.window.isVisible)
    let middle = CGPoint(x: button.frame.midX, y: button.frame.midY)
    #expect(root.hitTest(root.convert(middle, to: root.superview)) === button)

    bar.open(a4253Link, animated: false)
    #expect(link.superview == nil && button.linkHighlight == nil)
    old.run()
    #expect(bar.isOpen && button.linkHighlight == nil)
    let current = try #require(bar.items.first)
    for query in [a4253Link + "-more", a4253Link + "/extra", a4253Link + "&extra", "https://example.invalid/" + a4253Link] {
        bar.setText(query)
        #expect(bar.items.isEmpty && bar.note != nil && !bar.waitingForFiles)
    }
    current.run()
    #expect(bar.isOpen && button.linkHighlight == nil)
}

@MainActor @Test func a4253_compactControlRetiresItsLinkWhenSpaceRunsOut() throws {
    let panel = DockPanel(id: "note", title: "Note", view: NSView())
    let layout = DockLayout.standard(left: [], middle: [panel.id], right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: [panel], layout: layout)
    let bar = scene.controller.palette
    let settings = AppearanceSettings.current
    defer {
        bar.close()
        scene.finish()
        AppearanceSettings.current = settings
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.motion = .full
    let root = scene.controller.root
    let button = root.commandCenter
    let long = String(repeating: "long workspace name ", count: 10)
    root.show(title: long, branch: long, detail: "ide :41070")
    root.setHeaderRight(NSView(), width: 265)
    let narrow = NSSize(width: 720, height: 720)
    scene.window.setContentSize(narrow)
    root.layoutSubtreeIfNeeded()
    #expect(!button.isHidden && button.frame.width == DockMetrics.headerButton)
    bar.open(a4253Link, animated: false)
    bar.runSelected()
    let link = try #require(button.linkHighlight)
    #expect(link.frame == button.bounds && link.ring.moves && !bar.isOpen)
    let middle = CGPoint(x: button.frame.midX, y: button.frame.midY)
    #expect(root.hitTest(root.convert(middle, to: root.superview)) === button)
    root.setHost(HostChip(id: "host", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"))
    root.layoutSubtreeIfNeeded()
    #expect(button.isHidden && link.superview == nil && button.linkHighlight == nil)
    bar.open(a4253Link, animated: false)
    #expect(bar.items.isEmpty && bar.note != nil && bar.isOpen)
    scene.window.setContentSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    bar.setText(a4253Link)
    let old = try #require(bar.items.first)
    scene.window.setContentSize(narrow)
    root.layoutSubtreeIfNeeded()
    #expect(button.isHidden)
    scene.window.setContentSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    old.run()
    #expect(!button.isHidden && bar.isOpen && button.linkHighlight == nil)
    #expect(!scene.window.isKeyWindow && !scene.window.isVisible)
}

@MainActor @Test func a4253_unavailableControlAndCoversInvalidateTheAction() throws {
    let scene = try A905Scene(theme: "graphite")
    let bar = scene.controller.palette
    defer {
        bar.close()
        scene.finish()
    }
    let root = scene.controller.root
    let button = root.commandCenter
    bar.open(a4253Link, animated: false)
    let old = try #require(bar.items.first)
    button.alphaValue = 0
    old.run()
    #expect(bar.isOpen && button.linkHighlight == nil)
    button.alphaValue = 1
    button.isEnabled = false
    old.run()
    #expect(bar.isOpen && button.linkHighlight == nil)
    bar.setText(a4253Link)
    #expect(bar.items.isEmpty && bar.note != nil)
    button.isEnabled = true
    bar.setText(a4253Link)
    let shown = try #require(bar.items.first)
    let cover = NSView(frame: root.bounds)
    root.addSubview(cover)
    shown.run()
    cover.removeFromSuperview()
    shown.run()
    #expect(bar.isOpen && button.linkHighlight == nil)
    bar.setText(a4253Link)
    bar.runSelected()
    #expect(!bar.isOpen && button.linkHighlight != nil)
    button.isEnabled = false
    #expect(button.linkHighlight == nil && !scene.window.isVisible && !scene.window.isKeyWindow)
}

@MainActor @Test func a4253_completedRingIsRemoved() async throws {
    let scene = try A905Scene(theme: "graphite")
    let bar = scene.controller.palette
    defer {
        bar.close()
        scene.finish()
    }
    let button = scene.controller.root.commandCenter
    bar.open(a4253Link, animated: false)
    bar.runSelected()
    let link = try #require(button.linkHighlight)
    try await Task.sleep(until: link.ring.start + link.ring.duration, clock: .continuous)
    try await a35Until("the command center ring goes away") { button.linkHighlight == nil }
    #expect(link.superview == nil && !bar.isOpen && !scene.window.isVisible && !scene.window.isKeyWindow)
}
