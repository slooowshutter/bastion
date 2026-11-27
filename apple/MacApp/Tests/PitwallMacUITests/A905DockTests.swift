import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A905: the panels' views kept alive, the live theme, the six
// tab shapes, the fixture's panels, the saved layout and the window.

/// True when `color` is `rgb` within `tolerance` on each channel, in sRGB.
@MainActor
private func near(_ color: NSColor, _ rgb: RGB, _ tolerance: CGFloat = 0.02) -> Bool {
    guard let srgb = color.usingColorSpace(.sRGB) else { return false }
    let want = rgb.color()
    return abs(srgb.redComponent - want.redComponent) <= tolerance && abs(srgb.greenComponent - want.greenComponent) <= tolerance
        && abs(srgb.blueComponent - want.blueComponent) <= tolerance
}

/// `top` at `alpha` over `under`, as drawing it with that alpha gives.
private func over(_ top: RGB, _ alpha: Double, _ under: RGB) -> RGB {
    RGB.mix(top, under, alpha)
}

@MainActor @Test func a905_aPanelsViewAndItsTypedTextSurviveMovesAndGoingToTheBack() throws {
    let field = NSTextField(string: "")
    let panels = [
        DockPanel(id: "note", title: "Note", view: field),
        DockPanel(id: "other", title: "Other", view: NSView()),
        DockPanel(id: "chat", title: "Chat", isWork: true, view: NSView()),
        DockPanel(id: "tool", title: "Tool", view: NSView()),
    ]
    let layout = DockLayout.standard(left: ["note", "other"], middle: ["chat"], right: ["tool"], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: layout)
    defer { scene.finish() }
    let pointer = A905Pointer(window: scene.window)
    let home = try scene.groupID(holding: "note")
    let away = try scene.groupID(holding: "chat")

    // Typed into, as the keyboard does: through the field editor.
    #expect(scene.window.makeFirstResponder(field))
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.insertText("typed by hand", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(field.stringValue == "typed by hand")

    // To another group and back: the same view, in each group in turn.
    try pointer.drag(from: scene.tab("note"), to: CGPoint(x: try scene.group(holding: "chat").midX, y: try scene.group(holding: "chat").midY), in: scene.dock)
    #expect(scene.dock.model.group(away)?.tabs == ["chat", "note"])
    #expect(scene.dock.panel("note")?.view === field)
    #expect(field.superview === scene.dock.groupView(away))
    #expect(field.window === scene.window)
    #expect(field.stringValue == "typed by hand")
    try pointer.drag(from: scene.tab("note"), to: CGPoint(x: try scene.group(holding: "other").midX, y: try scene.group(holding: "other").midY), in: scene.dock)
    #expect(scene.dock.model.group(home)?.tabs == ["other", "note"])
    #expect(field.superview === scene.dock.groupView(home))
    #expect(field.stringValue == "typed by hand")

    // To the back: out of the window but alive, then forward again.
    try pointer.click(at: scene.tab("other"), in: scene.dock)
    #expect(field.window == nil)
    #expect(scene.dock.panel("note")?.view === field)
    try pointer.click(at: scene.tab("note"), in: scene.dock)
    #expect(field.window === scene.window)
    #expect(field.stringValue == "typed by hand")

    // A field that is being edited when its tab goes to the back keeps its text.
    #expect(scene.window.makeFirstResponder(field))
    let again = try #require(field.currentEditor() as? NSTextView)
    again.insertText(", twice", replacementRange: NSRange(location: again.string.count, length: 0))
    scene.dock.change { $0.activate("other") }
    #expect(field.window == nil)
    scene.dock.change { $0.activate("note") }
    #expect(field.stringValue == "typed by hand, twice")
}

@MainActor @Test func a905_aNewThemeDrawsAgainAndKeepsTheLayoutAndTheViews() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let before = scene.dock.model
    let views = scene.dock.panels.map { ObjectIdentifier($0.view) }
    // A point of the Workspaces' tab bar, right of its "+".
    func barPoint() throws -> CGPoint {
        let rect = try scene.group(holding: "workspaces")
        return CGPoint(x: rect.maxX - 20, y: rect.minY + 4)
    }

    scene.style.select("cursor")
    scene.root.layoutSubtreeIfNeeded()
    let cursor = StyleTokens.of("cursor")
    #expect(scene.dock.tokens == cursor)
    // Flush: the groups meet, with one line between them and none round the dock.
    let left = try scene.group(holding: "workspaces")
    let middle = try scene.group(holding: "chat:chat-tie-rule")
    #expect(middle.minX - left.maxX == DockMetrics.line)
    #expect(left.minX == 0 && scene.dock.rootRect.minY == DockMetrics.line)
    var png = try scene.png()
    #expect(near(try scene.color(in: png, atDock: barPoint()), cursor.frame))
    #expect(near(try scene.color(in: png, atDock: CGPoint(x: left.maxX + 0.25, y: left.midY)), over(cursor.line, cursor.lineAlpha, cursor.frame)))

    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    png = try scene.png()
    #expect(near(try scene.color(in: png, atDock: barPoint()), clay.frame))
    let apart = try scene.group(holding: "workspaces")
    #expect(try scene.group(holding: "chat:chat-tie-rule").minX - apart.maxX == clay.gap)
    // Nothing closed, nothing moved, nothing made again.
    #expect(scene.dock.model == before)
    #expect(scene.dock.panels.map { ObjectIdentifier($0.view) } == views)
    #expect(scene.dock.panel("chat:chat-tie-rule")?.view.window === scene.window)
    #expect(scene.window.backgroundColor == clay.window.color())
}

/// The theme of each shape, and what its tab in front shows at its top and
/// at its foot, and just under it.
@MainActor @Test(arguments: [
    ("cursor", TabShape.cursor), ("slate", .framed), ("graphite", .soft), ("ocean", .capsule), ("affect", .affect), ("midnight", .underline),
])
func a905_eachShapeDrawsItsTabInFrontAsItsEdgeSays(_ theme: String, _ shape: TabShape) throws {
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    let tokens = scene.dock.tokens
    #expect(tokens.shape == shape)
    let tab = try scene.tabRect("changes")
    let png = try scene.png()
    let top = try scene.color(in: png, atDock: CGPoint(x: tab.midX, y: tab.minY + 0.25))
    let foot = try scene.color(in: png, atDock: CGPoint(x: tab.midX, y: tab.maxY - 0.25))
    let under = try scene.color(in: png, atDock: CGPoint(x: tab.midX, y: tab.maxY + 0.25))
    let fill = tokens.raised
    let outline = over(tokens.line, tokens.lineAlpha, fill)
    switch tokens.spec.edge {
    case .flush:
        // The accent on top of a tab that takes its panel's color (the tools: `frame`).
        #expect(near(top, tokens.accent))
        #expect(near(foot, tokens.frame))
    case .framed:
        // The accent on top, under the outline; the outline at the foot.
        #expect(near(top, over(tokens.line, tokens.lineAlpha, tokens.accent)))
        #expect(near(foot, outline))
    case .none:
        #expect(near(top, fill))
        #expect(near(foot, fill))
    case .outline:
        #expect(near(top, outline))
        #expect(near(foot, outline))
    case .underline:
        // No fill and no accent on top; the accent at the foot and on the bar's line.
        #expect(near(top, tokens.frame))
        #expect(near(foot, tokens.accent))
        #expect(near(under, tokens.accent))
    case .notion:
        // No fill; its line lies lower, on the bar's line (card A2202's tests).
        #expect(near(top, tokens.frame))
        #expect(near(foot, tokens.frame))
    }
    if tokens.spec.edge != .underline {
        #expect(!near(foot, tokens.accent, 0.1))
        #expect(!near(under, tokens.accent, 0.1))
    }
}

@MainActor @Test func a905_theFixtureGivesItsPanelsInTheDefaultLayout() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let chats = ["chat:chat-tie-rule", "chat:chat-review", "chat:chat-badge"]
    let tools = ["changes", "files", "checks", "search"]
    let terminals = ["term:t-tests", "term:t-zsh"]
    #expect(dock.model == DockLayout.standard(left: ["workspaces"], middle: chats, right: tools, bottom: terminals))
    #expect(dock.panels.map(\.id) == ["workspaces"] + chats + tools + terminals)
    #expect(dock.panels.map(\.title) == ["Workspaces", "Tie-break rule", "Review before merge", "Tie badge copy", "Changes", "Files", "Checks", "Search", "tests", "zsh"])
    #expect(dock.panels.map(\.aside) == [nil, nil, nil, nil, "3", nil, "3/5", nil, "Home Mac", "This Mac"])
    #expect(dock.panels.filter(\.monospaced).map(\.id) == terminals)
    #expect(dock.panels.filter(\.isWork).map(\.id) == chats)
    #expect(dock.closedPanels.isEmpty)
    // The tab in front of each group is in the window; the others wait outside it.
    for panel in dock.panels {
        let front = dock.model.group(holding: panel.id)?.active == panel.id
        #expect((panel.view.window === scene.window) == front, "\(panel.id)")
    }
    // The default sizes of the web: 272 points, the rest, 470 points over 250.
    let root = dock.rootRect
    #expect(try scene.group(holding: "workspaces").width == DockLayout.leftWidth)
    #expect(try scene.group(holding: "changes").width == DockLayout.rightWidth)
    #expect(try scene.group(holding: "term:t-tests").height == DockLayout.bottomHeight)
    #expect(try scene.group(holding: "term:t-tests").maxY == root.maxY)
}

@MainActor @Test func a905_theLayoutIsSavedForTheWorkspaceAndReadAtTheStart() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "a905-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory)

    let first = try A905Scene(theme: "graphite")
    defer { first.finish() }
    first.controller.keepLayout(in: store)
    // Nothing is written until the person changes something.
    #expect(!FileManager.default.fileExists(atPath: store.file(workspace: Fixture.chatWorkspaceID).path))
    try A905Pointer(window: first.window).drag(
        from: first.tab("files"), to: CGPoint(x: try first.group(holding: "chat:chat-tie-rule").maxX - 30, y: try first.group(holding: "chat:chat-tie-rule").midY),
        in: first.dock)
    let changed = first.dock.model
    #expect(store.load(workspace: Fixture.chatWorkspaceID) == changed)

    let second = try A905Scene(theme: "graphite")
    defer { second.finish() }
    let standard = second.dock.model
    #expect(standard != changed)
    second.controller.keepLayout(in: store)
    #expect(second.dock.model == changed)
    #expect(second.dock.panel("files")?.view.window === second.window)
    // "Reset the layout" goes back to the default and saves it.
    second.controller.resetLayout()
    #expect(second.dock.model == standard)
    #expect(store.load(workspace: Fixture.chatWorkspaceID) == standard)
}

@MainActor @Test func a905_aSavedTabOfAPanelThatIsGoneIsClosed() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "a905-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory)
    var saved = DockLayout.standard(left: ["workspaces", "gone"], middle: ["chat:chat-tie-rule"], right: ["changes"], bottom: [])
    saved.activate("gone")
    try store.save(saved, workspace: Fixture.chatWorkspaceID)

    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.keepLayout(in: store)
    #expect(scene.dock.model.panels == ["workspaces", "chat:chat-tie-rule", "changes"])
    #expect(scene.dock.model.group(holding: "workspaces")?.active == "workspaces")
    #expect(scene.dock.closedPanels.map(\.id) == ["chat:chat-review", "chat:chat-badge", "files", "checks", "search", "term:t-tests", "term:t-zsh"])
}

@MainActor @Test func a905_theWindowHasAClearTitleBarWithItsButtonsOverTheDocksTitleBar() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let window = scene.window
    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(window.titlebarAppearsTransparent)
    #expect(window.minSize == NSSize(width: Theme.Metric.windowMinWidth, height: Theme.Metric.windowMinHeight))
    #expect(window.backgroundColor == StyleTokens.of("graphite").window.color())
    #expect(scene.root.frame.size == window.frame.size)
    #expect(scene.dock.frame.minY == DockMetrics.titleBar)
    // Each button in the middle of the web's light: 26, 46 and 66 points
    // from the left, 22 from the top.
    let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    for (index, kind) in kinds.enumerated() {
        let button = try #require(window.standardWindowButton(kind))
        let frame = button.convert(button.bounds, to: nil)
        #expect(abs(frame.midX - (26 + 20 * CGFloat(index))) <= 1, "\(kind)")
        #expect(abs(window.frame.height - frame.midY - DockMetrics.titleBar / 2) <= 1, "\(kind)")
    }
}
