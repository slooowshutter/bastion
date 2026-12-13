import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

/// NSEvent.mouseEvent gives other mouse events button zero. Set the button on
/// the backing event, whose location counts from the top of the window.
@MainActor
private func a3171Event(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, button: Int64 = 2, clicks: Int = 1) throws -> NSEvent {
    let window = try #require(view.window)
    let location = view.convert(point, to: nil)
    let cg = try #require(
        NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: type == .otherMouseUp ? 0 : 1)?.cgEvent)
    cg.setIntegerValueField(.mouseEventButtonNumber, value: button)
    cg.location = CGPoint(x: location.x, y: window.frame.height - location.y)
    return try #require(NSEvent(cgEvent: cg))
}

@MainActor
private func a3171Click(_ panel: String, in scene: A905Scene) throws {
    let point = try scene.tab(panel)
    let down = try a3171Event(.otherMouseDown, at: point, in: scene.dock)
    let up = try a3171Event(.otherMouseUp, at: point, in: scene.dock)
    let target = try #require(scene.root.superview?.hitTest(down.locationInWindow) as? DockGroupView)
    let before = scene.dock.model
    target.otherMouseDown(with: down)
    #expect(scene.dock.model == before)
    target.otherMouseUp(with: up)
    scene.root.layoutSubtreeIfNeeded()
}

@MainActor @Test
func a3171_inactiveActiveAndLastTabUseTheOrdinaryCloseWithoutStealingFocus() throws {
    let panels = ["one", "two", "three"].map { DockPanel(id: $0, title: $0, view: NSTextView()) }
    let layout = DockLayout.standard(left: [], middle: panels.map(\.id), right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: layout)
    defer { scene.finish() }
    let input = panels[0].view
    #expect(scene.window.makeFirstResponder(input))
    var changes: [DockLayout] = []
    scene.dock.onChange = { changes.append($0) }
    var expected = layout
    for panel in ["two", "one", "three"] {
        expected.close(panel)
        try a3171Click(panel, in: scene)
        #expect(scene.dock.model == expected)
        #expect(changes == [expected])
        changes.removeAll()
        if panel == "two" {
            #expect(scene.dock.model.group(holding: "one")?.active == "one")
            #expect(scene.window.firstResponder === input)
        }
    }
    #expect(scene.dock.model.panels.isEmpty)
    let settings = SettingsModel(style: scene.style)
    #expect(settings.shortcuts.filter { $0.keys == ["Middle click"] }.map(\.title) == ["Close a panel tab"])
}

@MainActor @Test
func a3171_dragOutOtherButtonsNonTabsAndOverlaysCannotCloseATab() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: "files")))
    let start = group.convert(try scene.tab("files"), from: scene.dock)
    let content = CGPoint(x: group.contentRect.midX, y: group.contentRect.midY)
    let before = scene.dock.model
    let down = try a3171Event(.otherMouseDown, at: start, in: group)
    let up = try a3171Event(.otherMouseUp, at: start, in: group)
    group.otherMouseDown(with: down)
    group.otherMouseDragged(with: try a3171Event(.otherMouseDragged, at: content, in: group))
    group.otherMouseUp(with: up)
    group.otherMouseDown(with: down)
    group.otherMouseUp(with: try a3171Event(.otherMouseUp, at: content, in: group))
    for point in [content, CGPoint(x: group.plusRect.midX, y: group.plusRect.midY)] {
        group.otherMouseDown(with: try a3171Event(.otherMouseDown, at: point, in: group))
        group.otherMouseUp(with: try a3171Event(.otherMouseUp, at: point, in: group))
    }
    group.otherMouseDown(with: try a3171Event(.otherMouseDown, at: start, in: group, button: 3))
    group.otherMouseUp(with: try a3171Event(.otherMouseUp, at: start, in: group, button: 3))
    group.otherMouseDown(with: try a3171Event(.otherMouseDown, at: start, in: group, clicks: 2))
    group.otherMouseUp(with: up)
    #expect(scene.dock.model == before)

    let sheet = NSView(frame: scene.root.bounds)
    group.otherMouseDown(with: down)
    scene.root.addSubview(sheet)
    group.otherMouseUp(with: up)
    sheet.removeFromSuperview()
    let popup = NSView(frame: group.bounds)
    group.addSubview(popup)
    group.otherMouseDown(with: down)
    popup.removeFromSuperview()
    group.otherMouseUp(with: up)
    #expect(scene.dock.model == before)
}

@MainActor @Test
func a3171_middleClickAsksBeforeDiscardingAnEditedFile() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    review.openFile(Fixture.reviewFile, line: nil)
    let panel = DockReviewHost.filePanelID(Fixture.reviewFile)
    let editor = try #require(scene.dock.panel(panel)?.view as? EditorView)
    try a35Type(editor, "unsaved change")
    var asked: [String] = []
    review.confirmDiscard = { path in
        asked.append(path)
        return false
    }
    try a3171Click(panel, in: scene)
    #expect(asked == [Fixture.reviewFile])
    #expect(scene.dock.panel(panel)?.view === editor && editor.isDirty)
    #expect(scene.dock.model.group(holding: panel)?.active == panel)
    review.confirmDiscard = { _ in true }
    try a3171Click(panel, in: scene)
    #expect(scene.dock.panel(panel) == nil && review.unsavedEditors.isEmpty)
}
