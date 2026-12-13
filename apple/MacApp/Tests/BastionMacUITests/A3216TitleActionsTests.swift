import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3216_resetRestoresTheLayoutButLeavesCoveredWindowsAlone() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let root = scene.controller.root
    let reset = root.resetButton
    let settings = root.settingsButton
    let dock = scene.dock
    #expect(reset.accessibilityLabel() == "Reset the layout" && settings.toolTip == "Settings (⌘,)")
    try #require(!reset.isHidden && !settings.isHidden)
    for button in [reset, settings] {
        let center = root.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: root.superview)
        #expect(root.hitTest(center) === button)
    }
    dock.change { $0.close("files") }
    let altered = dock.model
    let sheet = NSView(frame: root.bounds)
    root.addSubview(sheet)
    reset.performClick(nil)
    #expect(dock.model == altered)
    sheet.removeFromSuperview()
    scene.controller.openPalette(animated: false)
    reset.performClick(nil)
    #expect(dock.model == altered)
    scene.controller.palette.close()
    #expect(reset.accessibilityPerformPress())
    #expect(dock.model == dock.standard && dock.model != altered)
    let menu = SettingsWindowController.menuItem(style: scene.style)
    #expect(menu.keyEquivalent == "," && menu.keyEquivalentModifierMask == .command)
    #expect(SettingsWindowController.shared(style: scene.style) === SettingsWindowController.shared(style: scene.style))
}

@MainActor @Test func a3216_titleActionsAvoidSearchAndHideResetOnHomeAndChief() throws {
    let appearance = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = appearance }
    for theme in ["graphite", "notion"] {
        let scene = try A905Scene(theme: theme)
        defer { scene.finish() }
        let root = scene.controller.root
        scene.controller.attachDashboardSample()
        root.layoutSubtreeIfNeeded()
        #expect(!root.settingsButton.isHidden)
        for width in [Theme.Metric.referenceSize.width, 720] {
            scene.window.setContentSize(NSSize(width: width, height: 720))
            root.layoutSubtreeIfNeeded()
            let buttons: [NSView] = [root.commandCenter, root.settingsButton, root.resetButton, root.homeButton, root.hostChip]
            let shown = (buttons + [root.headerRight, scene.controller.data?.button].compactMap { $0 }).filter { !$0.isHidden }
            for (index, control) in shown.enumerated() {
                #expect(shown.dropFirst(index + 1).allSatisfy { !$0.frame.intersects(control.frame) })
            }
            Attachment.record(try scene.png(), named: "a3216-\(theme)-\(Int(width)).png")
        }
        scene.window.setContentSize(Theme.Metric.referenceSize)
        root.isHome = true
        root.layoutSubtreeIfNeeded()
        #expect(!root.settingsButton.isHidden && root.resetButton.isHidden)
        root.isHome = false
        root.chiefHost = "Home Mac"
        root.layoutSubtreeIfNeeded()
        #expect(!root.settingsButton.isHidden && root.resetButton.isHidden)
    }
}
