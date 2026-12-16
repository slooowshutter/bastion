import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a4316Query = "?show=chat:title-project"

@MainActor private func a4316Scene(_ test: (A905Scene) throws -> Void) throws {
    let saved = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current.motion = .less
    for layout in [PageLayout.classic, .notion] {
        AppearanceSettings.current.layout = layout
        let scene = try A905Scene(theme: layout == .classic ? "graphite" : "notion")
        defer {
            scene.controller.palette.close()
            scene.finish()
        }
        let owner = scene.controller
        owner.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
        owner.attachDashboardSample()
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        owner.root.layoutSubtreeIfNeeded()
        try #require(!scene.window.isVisible && !owner.root.projectButton.isHidden)
        try test(scene)
        #expect(!scene.window.isVisible && !scene.window.isKeyWindow)
    }
}

@MainActor @Test func a4316_showProjectHighlightsOnlyTheDisplayedButtonAndNeverOpensIt() throws {
    try a4316Scene { scene in
        let owner = scene.controller, root = owner.root, bar = owner.palette
        let project = root.projectButton, name = try #require(project.project?.name)
        let selection = owner.work?.selected, recent = bar.recentCommands
        bar.open("> /" + a4316Query, animated: false)
        let action = try #require(bar.items.first)
        #expect(bar.items.count == 1 && action.label.contains(name))
        #expect(root.commandCenter.linkHighlight == nil)
        bar.runSelected()
        let highlight = try #require(root.commandCenter.linkHighlight)
        #expect(highlight.superview === project && highlight.frame == project.bounds && !highlight.ring.moves)
        let middle = CGPoint(x: project.frame.midX, y: project.frame.midY)
        #expect(root.hitTest(root.convert(middle, to: root.superview)) === project)
        #expect(!bar.isOpen && !owner.home.isOn && owner.dashboard?.model.titleProject == nil)
        #expect(owner.work?.selected == selection && recent == bar.recentCommands)
        bar.open(a4316Query, animated: false)
        #expect(highlight.superview == nil)
        action.run()
        #expect(bar.isOpen && root.commandCenter.linkHighlight == nil)
        for text in [a4316Query + ".extra", "https://example.invalid/" + a4316Query] {
            bar.setText(text)
            #expect(bar.items.isEmpty && bar.note != nil)
        }
    }
}

@MainActor @Test func a4316_hiddenOrReplacedProjectRetiresTheOfferAndHighlight() throws {
    try a4316Scene { scene in
        let owner = scene.controller, root = owner.root, bar = owner.palette
        bar.open(a4316Query, animated: false)
        let retained = try #require(bar.items.first)
        root.projectButton.isEnabled = false
        root.projectButton.isEnabled = true
        retained.run()
        #expect(bar.isOpen && root.commandCenter.linkHighlight == nil)
        bar.close()
        bar.open(a4316Query, animated: false)
        bar.runSelected()
        let highlight = try #require(root.commandCenter.linkHighlight)
        scene.window.setContentSize(NSSize(width: 720, height: 720))
        root.layoutSubtreeIfNeeded()
        #expect(root.projectButton.isHidden && highlight.superview == nil)
        bar.open(a4316Query, animated: false)
        #expect(bar.items.isEmpty && bar.note != nil)
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        root.layoutSubtreeIfNeeded()
        bar.setText(a4316Query)
        let current = try #require(bar.items.first)
        root.show(title: "Detached", branch: "topic", detail: "")
        root.layoutSubtreeIfNeeded()
        current.run()
        #expect(bar.isOpen && !owner.home.isOn && root.commandCenter.linkHighlight == nil)
    }
}
