import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func a4444Scene(_ check: (A905Scene) throws -> Void) throws {
    let saved = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current.layout = .notion
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.window.setContentSize(NSSize(width: 1920, height: 900))
    scene.root.layoutSubtreeIfNeeded()
    try check(scene)
}

@MainActor @Test func a4444_sidebarAndCommandBShareVisibilityWithoutChangingTheLayout() throws {
    try a4444Scene { scene in
        let dock = scene.dock
        let root = scene.controller.root
        let button = root.sidebarButton
        let group = try scene.groupID(holding: DockWorkShell.panelID)
        let front = try #require(dock.groupView(group))
        let terminal = try scene.groupID(holding: "term:t-tests")
        let saved = dock.model
        let placement = dock.placement
        let old = try #require(button.onPress)
        let center = root.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: root.superview)
        #expect(root.hitTest(center) === button)
        #expect(button.accessibilityLabel() == "Hide Sidebar" && button.accessibilityHelp() == "Hide Sidebar (⌘B)")
        try #require(scene.window.makeFirstResponder(front))
        button.performClick(nil)
        #expect(dock.groupView(group) == nil && scene.window.firstResponder !== front)
        #expect(button.accessibilityLabel() == "Show Sidebar")
        old()
        #expect(dock.groupView(group) == nil)
        #expect(root.terminalButton.accessibilityPerformPress())
        #expect(dock.groupView(terminal) == nil)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: scene.window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b",
            isARepeat: false, keyCode: 11))
        #expect(scene.window.performKeyEquivalent(with: key))
        #expect(dock.groupView(group) != nil && dock.groupView(terminal) == nil)
        #expect(button.accessibilityLabel() == "Hide Sidebar")
        #expect(root.terminalButton.accessibilityPerformPress())
        #expect(dock.placement == placement && dock.model == saved)
    }
}

@MainActor @Test func a4444_homeResizesWithoutLeavingOrAcceptingTheWorkspaceClick() throws {
    try a4444Scene { scene in
        let owner = scene.controller
        owner.attachDashboardSample()
        owner.root.layoutSubtreeIfNeeded()
        let button = owner.root.sidebarButton
        let hide = try #require(button.onPress)
        owner.home.show(page: .overview)
        defer { owner.home.leave() }
        let before = owner.home.stage.frame
        hide()
        #expect(owner.home.isOn && owner.home.stage.frame == before && before.width < scene.dock.rootRect.width)
        #expect(owner.root.toolsButton.isHidden && owner.root.terminalButton.isHidden)
        #expect(button.accessibilityPerformPress())
        #expect(owner.home.isOn && scene.dock.convert(owner.home.stage.frame, from: scene.root) == scene.dock.rootRect)
        #expect(button.accessibilityPerformPress())
        #expect(owner.home.isOn && owner.home.stage.frame == before)
    }
}

@MainActor @Test func a4444_sidebarFollowsMovedAndMaximizedGroupsAndNeverHidesTheLastOne() throws {
    try a4444Scene { scene in
        let dock = scene.dock
        let button = scene.controller.root.sidebarButton
        let stale = try #require(button.onPress)
        let side = DockWorkShell.panelID
        let terminal = try #require(scene.controller.terminalPanel)
        let target = try scene.groupID(holding: terminal)
        dock.change {
            $0.move(side, to: target, at: 0)
            $0.activate(terminal)
        }
        let moved = dock.model
        stale()
        #expect(dock.groupView(target) != nil)
        #expect(button.accessibilityPerformPress())
        #expect(dock.groupView(target) == nil && dock.model == moved)
        #expect(scene.controller.root.terminalButton.accessibilityPerformPress())
        #expect(dock.groupView(target) != nil && dock.model == moved)
        dock.change { $0.maximize(target) }
        #expect(button.isHidden && !button.accessibilityPerformPress())
        #expect(dock.placement.rect(of: target) == dock.rootRect)
        let chat = try scene.groupID(holding: "chat:chat-tie-rule")
        dock.change { $0.maximize(chat) }
        #expect(button.accessibilityPerformPress())
        #expect(dock.groupView(target) != nil && dock.model.maximized == chat)
        #expect(button.accessibilityPerformPress())
        #expect(dock.placement.rect(of: chat) == dock.rootRect)
        dock.reset()
        dock.change { $0.close(side) }
        #expect(button.isHidden && !button.accessibilityPerformPress())
    }
}

@MainActor @Test func a4444_sidebarYieldsToOtherTitleActionsAndRejectsStaleWindowsAndLayouts() throws {
    try a4444Scene { scene in
        let root = scene.controller.root
        let button = root.sidebarButton
        let click = try #require(button.onPress)
        let placement = scene.dock.placement
        let other = NSWindow(contentRect: scene.window.frame, styleMask: .titled, backing: .buffered, defer: false)
        other.contentView?.addSubview(button)
        click()
        #expect(!button.accessibilityPerformPress() && scene.dock.placement == placement)
        root.addSubview(button)
        AppearanceSettings.current.layout = .classic
        click()
        root.layoutSubtreeIfNeeded()
        #expect(button.isHidden && scene.dock.placement == placement)
        AppearanceSettings.current.layout = .notion
        root.layoutSubtreeIfNeeded()
        try #require(!button.isHidden)
        #expect(button.frame.maxX < root.terminalButton.frame.minX && button.frame.minX > root.commandCenter.frame.maxX)
        scene.window.setContentSize(NSSize(width: 720, height: 720))
        root.layoutSubtreeIfNeeded()
        #expect(button.isHidden && button.frame.isEmpty && !button.accessibilityPerformPress())
    }
}
