import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private func a3181Key(_ window: NSWindow, flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
}

@MainActor @Test
func a3181_keyReflowsTheDockAndRestoresTheResizedGroupWithoutSavingAChange() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let panel = DockWorkShell.panelID
    let side = try scene.groupID(holding: panel)
    let chat = try scene.groupID(holding: "chat:chat-tie-rule")
    let pointer = A905Pointer(window: scene.window)
    let key = try a3181Key(scene.window)
    let sash = try #require(dock.placement.sashes.first { $0.axis == .row && $0.index == 0 })
    let start = CGPoint(x: sash.rect.midX, y: sash.rect.midY)
    try pointer.drag(from: start, to: CGPoint(x: start.x + 40, y: start.y), in: dock)
    let original = dock.placement
    let saved = dock.model
    let list = try #require(dock.panel(panel)?.view)
    let front = try #require(dock.groupView(side))
    #expect(scene.window.makeFirstResponder(front))
    var writes: [DockLayout] = []
    dock.onChange = { writes.append($0) }
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement.rect(of: side) == nil && dock.groupView(side) == nil)
    #expect(list.window == nil && scene.window.firstResponder !== front)
    #expect(dock.placement.rect(of: chat)?.minX == dock.rootRect.minX)
    #expect(dock.model == saved && writes.isEmpty)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement == original && dock.model == saved && writes.isEmpty)
    #expect(dock.panel(panel)?.view === list && list.window === scene.window)

    #expect(scene.window.performKeyEquivalent(with: key))
    let visibleSash = try #require(dock.placement.sashes.first { $0.axis == .row })
    let middle = CGPoint(x: visibleSash.rect.midX, y: visibleSash.rect.midY)
    let width = try #require(dock.placement.rect(of: chat)).width
    try pointer.drag(from: middle, to: CGPoint(x: middle.x + 24, y: middle.y), in: dock)
    #expect(dock.placement.rect(of: chat)?.width == width + 24)
    #expect(writes == [dock.model] && dock.model.isSound)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement.rect(of: side) == original.rect(of: side))
    #expect(dock.model.panels == saved.panels && writes.count == 1)
}

@MainActor @Test
func a3181_hiddenMiddleGroupDoesNotRenumberANestedSplitOrTakeItsResize() throws {
    let panel = DockWorkShell.panelID
    let layout = DockLayout.standard(left: ["chat"], middle: [panel], right: ["files"], bottom: ["terminal"])
    let hidden = try #require(layout.group(holding: panel)?.id)
    let files = try #require(layout.group(holding: "files")?.id)
    let chat = try #require(layout.group(holding: "chat")?.id)
    let room = CGRect(origin: .zero, size: Theme.Metric.referenceSize)
    let visible = layout.placement(in: room, gap: 0, hiding: hidden)
    let horizontal = try #require(visible.sashes.first { $0.axis == .row })
    let vertical = try #require(visible.sashes.first { $0.axis == .column })
    let changed = layout.resized(horizontal, by: 20, hiding: hidden).resized(vertical, by: 30, hiding: hidden)
    let after = changed.placement(in: room, gap: 0, hiding: hidden)
    let first = try #require(visible.rect(of: chat))
    let top = try #require(visible.rect(of: files))
    #expect(after.rect(of: chat)?.width == first.width + 20)
    #expect(after.rect(of: files)?.width == top.width - 20)
    #expect(after.rect(of: files)?.height == top.height + 30)
    #expect(changed.groups == layout.groups && changed.isSound)
    #expect(changed.placement(in: room, gap: 0).rect(of: hidden) != nil)
}

@MainActor @Test
func a3181_homeExpandsAndThePaletteAndWorkspacesMenuCanRevealTheGroup() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let controller = scene.controller
    controller.attachDashboardSample()
    controller.showSidebarSample()
    controller.home.show(page: .overview)
    defer { controller.home.leave() }
    let dock = scene.dock
    let side = try scene.groupID(holding: DockWorkShell.panelID)
    let key = try a3181Key(scene.window)
    let before = controller.home.stage.frame
    #expect(before.width < dock.rootRect.width)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(controller.home.isOn && dock.convert(controller.home.stage.frame, from: scene.root) == dock.rootRect)
    let workspaces = try #require(controller.palette.commands().first { $0.id == "view.workspaces" })
    #expect(workspaces.keys == ["⇧", "⌘", "L"])
    workspaces.run()
    #expect(dock.placement.rect(of: side) != nil && controller.home.stage.frame == before)
    let settings = SettingsModel(style: scene.style)
    #expect(settings.shortcuts.contains { $0.keys == ["⌘", "B"] && $0.title.contains("Sidebar") })

    let host = DockAppHost(style: scene.style, store: nil)
    let app = host.controller
    let appSide = try #require(app.dock.model.group(holding: DockWorkShell.panelID))
    let window = try #require(app.window)
    let appKey = try a3181Key(window)
    #expect(window.performKeyEquivalent(with: appKey))
    #expect(app.dock.placement.rect(of: appSide.id) == nil)
    host.showWorkspaces()
    #expect(app.dock.placement.rect(of: appSide.id) != nil)
}

@MainActor @Test
func a3181_movingTheSidebarAndMaximizingPreserveAllTabsAndTheSavedLayout() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let key = try a3181Key(scene.window)
    let panel = DockWorkShell.panelID
    let terminal = try #require(dock.model.panels.first { $0.hasPrefix("term:") })
    let tools = try scene.groupID(holding: terminal)
    let view = try #require(dock.panel(terminal)?.view)
    dock.change { layout in
        layout.move(panel, to: tools, at: 0)
        layout.activate(terminal)
    }
    let moved = dock.model
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.groupView(tools) == nil && dock.model == moved)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(view.window === scene.window && dock.model.group(tools)?.active == terminal)
    dock.change { $0.maximize(tools) }
    let maximized = dock.model
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.groupView(tools) == nil && dock.model == maximized)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement.rect(of: tools) == dock.rootRect && dock.model == maximized)
    let chat = try scene.groupID(holding: "chat:chat-tie-rule")
    dock.change { $0.maximize(chat) }
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.groupView(tools) != nil && dock.model.maximized == chat)
    #expect(scene.window.performKeyEquivalent(with: key))
    #expect(dock.placement.rect(of: chat) == dock.rootRect && dock.model.maximized == chat)
    dock.reset()
    #expect(dock.model == dock.standard)
    #expect(scene.window.performKeyEquivalent(with: key))
    dock.reset()
    #expect(dock.model == dock.standard && dock.placement == dock.standard.placement(in: dock.rootRect, gap: dock.tokens.groupGap))
    dock.change { $0.close(panel) }
    #expect(!scene.controller.sidebarKey(key))
}

@MainActor @Test
func a3181_otherWindowsModifiersSheetsEditorsTerminalsAndDragsKeepTheirKeys() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let controller = scene.controller
    let key = try a3181Key(scene.window)
    let dock = scene.dock
    let before = dock.placement
    for modifier: NSEvent.ModifierFlags in [.shift, .control, .option, .function] {
        #expect(try !controller.sidebarKey(a3181Key(scene.window, flags: [.command, modifier])))
    }
    let other = NSWindow(contentRect: scene.window.frame, styleMask: .titled, backing: .buffered, defer: false)
    #expect(try !controller.sidebarKey(a3181Key(other)))
    let sheet = NSView(frame: scene.root.bounds)
    scene.root.addSubview(sheet)
    #expect(!controller.sidebarKey(key))
    sheet.removeFromSuperview()
    controller.openPalette(animated: false)
    #expect(!controller.sidebarKey(key) && controller.palette.isOpen)
    controller.palette.close()
    let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
    editor.isRichText = true
    scene.root.addSubview(editor)
    #expect(scene.window.makeFirstResponder(editor))
    #expect(!controller.sidebarKey(key))
    editor.removeFromSuperview()
    let surface = SwiftTermSurface(frame: CGRect(x: 0, y: 0, width: 540, height: 300))
    scene.root.addSubview(surface)
    let input = try #require(surface.subviews.first { $0.acceptsFirstResponder })
    #expect(scene.window.makeFirstResponder(input))
    #expect(!controller.sidebarKey(key))
    surface.removeFromSuperview()

    let pointer = A905Pointer(window: scene.window)
    let start = try scene.tab("files")
    let end = CGPoint(x: start.x - 20, y: start.y + 60)
    try pointer.drag(from: start, to: end, in: dock, drop: false)
    #expect(dock.draggedPanel == "files" && !controller.sidebarKey(key))
    dock.cancelDrag()
    try pointer.release(at: end, in: dock)
    #expect(dock.placement == before)
}
