import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func a4429Scene(_ check: (A905Scene) throws -> Void) throws {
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

@MainActor @Test func a4429_controlsFollowTheSameLiveGroupsAsThePalette() throws {
    try a4429Scene { scene in
        let owner = scene.controller
        let dock = scene.dock
        let terminal = owner.root.terminalButton
        let tools = owner.root.toolsButton
        let original = dock.placement
        let model = dock.model
        let id = try #require(owner.terminalPanel)
        let view = try #require(dock.panel(id)?.view)
        let group = try scene.groupID(holding: id)
        let review = try scene.groupID(holding: "changes")
        let hide = try #require(terminal.onPress)
        #expect(terminal.accessibilityLabel() == "Hide the terminal")
        #expect(tools.accessibilityHelp() == "Hide the tools group (⌥⌘B)")
        let front = try #require(dock.groupView(group))
        #expect(scene.window.makeFirstResponder(front))
        try #require(terminal.accessibilityPerformPress())
        #expect(view.window == nil && dock.groupView(group) == nil && scene.window.firstResponder !== front)
        #expect(terminal.accessibilityLabel() == "Show the terminal")
        hide()
        #expect(dock.groupView(group) == nil)
        tools.performClick(nil)
        #expect(dock.groupView(review) == nil && tools.accessibilityLabel() == "Show the tools")
        let command = try #require(owner.palette.commands().first { $0.id == "view.tools" })
        command.run()
        #expect(tools.accessibilityLabel() == "Hide the tools")
        #expect(terminal.accessibilityPerformPress())
        #expect(dock.model == model && dock.placement == original)
        #expect(dock.panel(id)?.view === view && view.window === scene.window)
    }
}

@MainActor @Test func a4429_maximizedAndMissingPanelsNeverCloseOrRecreateTabs() throws {
    try a4429Scene { scene in
        let dock = scene.dock
        let root = scene.controller.root
        let chat = try scene.groupID(holding: "chat:chat-tie-rule")
        let review = try scene.groupID(holding: "changes")
        let terminal = try scene.groupID(holding: "term:t-tests")
        dock.change { $0.maximize(chat) }
        let maximized = dock.model
        #expect(root.toolsButton.accessibilityLabel() == "Show the tools")
        #expect(root.toolsButton.accessibilityPerformPress())
        #expect(dock.groupView(review) != nil && dock.model == maximized)
        #expect(root.toolsButton.accessibilityPerformPress())
        #expect(dock.placement.rect(of: chat) == dock.rootRect && dock.model == maximized)
        dock.change { $0.maximize(review) }
        #expect(root.toolsButton.isHidden && !root.toolsButton.accessibilityPerformPress())
        #expect(dock.placement.rect(of: review) == dock.rootRect)
        dock.reset()
        let stale = try #require(root.terminalButton.onPress)
        let terminals = try #require(dock.model.group(terminal))
        let tools = try #require(dock.model.group(review))
        dock.change { layout in
            for id in terminals.tabs + tools.tabs { layout.close(id) }
        }
        let closed = dock.model
        stale()
        #expect(root.terminalButton.isHidden && root.toolsButton.isHidden)
        #expect(!root.terminalButton.accessibilityPerformPress() && !root.toolsButton.accessibilityPerformPress())
        #expect(dock.model == closed && scene.controller.terminalPanel == nil && scene.controller.toolsPanel == nil)
        #expect(root.resetButton.accessibilityPerformPress())
        #expect(dock.model == dock.standard && !root.terminalButton.isHidden && !root.toolsButton.isHidden)
    }
}

@MainActor @Test func a4429_coveredBusyAndRetargetedWindowsRejectClicks() throws {
    try a4429Scene { scene in
        let owner = scene.controller
        let root = owner.root
        let dock = scene.dock
        let tools = root.toolsButton
        let original = dock.placement
        let sheet = NSView(frame: root.bounds)
        root.addSubview(sheet)
        #expect(!tools.accessibilityPerformPress())
        sheet.removeFromSuperview()
        owner.openPalette(animated: false)
        #expect(!tools.accessibilityPerformPress())
        owner.palette.close()
        let chat = "chat:chat-tie-rule"
        let pointer = A905Pointer(window: scene.window)
        let room = try scene.group(holding: chat)
        let point = CGPoint(x: room.midX, y: room.midY)
        try pointer.drag(from: scene.tab("files"), to: point, in: dock, drop: false)
        try #require(dock.draggedPanel == "files")
        #expect(!tools.accessibilityPerformPress())
        try pointer.escape()
        try pointer.release(at: point, in: dock)
        dock.beginRename(chat)
        try #require(dock.renaming == chat)
        #expect(!tools.accessibilityPerformPress())
        dock.endRename(commit: false)
        let field = NSTextView(frame: .zero)
        field.isEditable = true
        field.isRichText = true
        root.addSubview(field)
        try #require(scene.window.makeFirstResponder(field))
        #expect(!tools.accessibilityPerformPress())
        try #require(scene.window.makeFirstResponder(nil))
        field.removeFromSuperview()
        let hide = try #require(tools.onPress)
        let work = try #require(owner.work)
        let selected = try #require(work.selected)
        var host = try #require(work.hosts().first { $0.chip.id == selected.hostID })
        host.chip.id = "second-host"
        work.hosts = { [host] in [host] }
        work.show(workspaceID: selected.workspace.workspaceID, onHost: host.chip.id)
        root.layoutSubtreeIfNeeded()
        hide()
        #expect(dock.placement == original)
        #expect(tools.accessibilityPerformPress())
    }
}

@MainActor @Test func a4429_existingTitleControlsKeepPriorityAcrossLayoutsAndPlaces() throws {
    try a4429Scene { scene in
        let root = scene.controller.root
        scene.controller.attachDashboardSample()
        root.layoutSubtreeIfNeeded()
        try #require(!root.terminalButton.isHidden && !root.toolsButton.isHidden)
        let original = scene.dock.placement
        let click = try #require(root.terminalButton.onPress)
        AppearanceSettings.current.layout = .classic
        click()
        #expect(scene.dock.placement == original)
        root.layoutSubtreeIfNeeded()
        #expect(root.terminalButton.isHidden && root.toolsButton.isHidden)
        let settings = root.settingsButton.frame
        let reset = root.resetButton.frame
        AppearanceSettings.current.layout = .notion
        root.layoutSubtreeIfNeeded()
        #expect(root.settingsButton.frame == settings && root.resetButton.frame == reset)
        for button in [root.terminalButton, root.toolsButton] {
            let center = root.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: root.superview)
            #expect(root.hitTest(center) === button)
        }
        Attachment.record(try scene.png(), named: "a4429-title.png")
        for width in [Theme.Metric.referenceSize.width, 720] {
            scene.window.setContentSize(NSSize(width: width, height: 720))
            root.layoutSubtreeIfNeeded()
            let buttons: [NSView] = [root.commandCenter, root.settingsButton, root.resetButton, root.homeButton,
                                     root.hostChip, root.terminalButton, root.toolsButton]
            let shown = (buttons + [root.headerRight, scene.controller.data?.button].compactMap { $0 }).filter { !$0.isHidden }
            for (index, button) in shown.enumerated() {
                #expect(shown.dropFirst(index + 1).allSatisfy { !$0.frame.intersects(button.frame) })
            }
        }
        #expect(root.terminalButton.isHidden && root.toolsButton.isHidden)
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        root.isHome = true
        root.layoutSubtreeIfNeeded()
        #expect(!root.settingsButton.isHidden && root.terminalButton.isHidden && root.toolsButton.isHidden)
        root.isHome = false
        root.chiefHost = "Home Mac"
        root.layoutSubtreeIfNeeded()
        #expect(!root.settingsButton.isHidden && root.terminalButton.isHidden && root.toolsButton.isHidden)
    }
}
