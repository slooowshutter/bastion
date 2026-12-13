import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test
func a3155_buttonOpensFilesAndRespectsEscapeAndSheets() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer {
        palette.close()
        scene.finish()
    }
    let root = scene.controller.root
    let button = root.commandCenter
    #expect(!button.isHidden && button.frame.width == 400)
    #expect(button.frame.midX == root.bounds.midX && button.frame.midY == DockMetrics.titleBar / 2)
    #expect(button.accessibilityRole() == .button)
    #expect(button.accessibilityLabel() == "Search files, commands and settings")
    #expect(root.hitTest(root.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: root.superview)) === button)
    let before = scene.window.firstResponder
    button.performClick(nil)
    #expect(palette.isOpen && palette.text.isEmpty)
    #expect(palette.items.contains { $0.group == "Files" })
    let editor = try #require(scene.window.firstResponder as? NSTextView)
    #expect(editor.delegate === palette.card?.field)
    let escape = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: scene.window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    editor.keyDown(with: escape)
    #expect(!palette.isOpen && scene.window.firstResponder === before)

    root.addSubview(NSView(frame: root.bounds))
    button.performClick(nil)
    #expect(!palette.isOpen)
}

@MainActor @Test
func a3155_longNamesAndActionsLeaveAnIconThenOnlyTheShortcut() throws {
    let panel = DockPanel(id: "note", title: "Note", view: NSView())
    let layout = DockLayout.standard(left: [], middle: [panel.id], right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: [panel], layout: layout)
    let palette = scene.controller.palette
    defer {
        palette.close()
        scene.finish()
    }
    let root = scene.controller.root
    let button = root.commandCenter
    let long = String(repeating: "long workspace name ", count: 10)
    root.show(title: long, branch: long, detail: "ide :41070")
    let controls = NSView()
    root.setHeaderRight(controls, width: 265)
    scene.window.setContentSize(NSSize(width: 720, height: 720))
    root.layoutSubtreeIfNeeded()
    #expect(!button.isHidden && button.frame.width == DockMetrics.headerButton)
    #expect(button.frame.midX == root.bounds.midX && button.frame.maxX < controls.frame.minX)
    #expect(root.titleTextEnd <= button.frame.minX - DockMetrics.titleSpacing && root.detailRect == nil)
    #expect(button.accessibilityLabel() == "Search files, commands and settings")
    #expect(button.accessibilityPerformPress())
    #expect(palette.isOpen && palette.text.isEmpty)
    palette.close()

    root.setHost(HostChip(id: "host", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"))
    root.layoutSubtreeIfNeeded()
    #expect(button.isHidden && button.frame.isEmpty)
    #expect(root.titleTextEnd <= root.hostChip.frame.minX - DockMetrics.titleSpacing)
    let shortcut = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: scene.window.windowNumber,
            context: nil, characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))
    #expect(scene.window.performKeyEquivalent(with: shortcut))
    #expect(palette.isOpen && palette.text.isEmpty)
    palette.close()

    scene.window.setContentSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    #expect(!button.isHidden && button.frame.width == 400)
    #expect(button.frame.maxX < root.hostChip.frame.minX && root.hostChip.frame.maxX < controls.frame.minX)
    #expect(root.titleTextEnd < button.frame.minX && root.titleTextEnd > DockMetrics.titleLead)
    root.chiefHost = long
    root.layoutSubtreeIfNeeded()
    #expect(!button.isHidden && root.titleTextEnd < button.frame.minX)
    Attachment.record(try scene.png(), named: "a3155-chief.png")
}

@MainActor @Test
func a3155_homeButtonAndPaletteFollowTheTheme() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
    let root = scene.controller.root
    root.isHome = true
    root.layoutSubtreeIfNeeded()
    let button = root.commandCenter
    #expect(!button.isHidden && !root.homeButton.isHidden && button.frame.maxX < root.homeButton.frame.minX)
    let sampleX = button.frame.minX + DockMetrics.hostGap
    func tint(_ name: String) throws -> CGFloat {
        let png = try scene.png()
        Attachment.record(png, named: name)
        let fill = try #require(Snapshotter.color(in: png, at: CGPoint(x: sampleX, y: button.frame.midY)))
        let background = try #require(Snapshotter.color(in: png, at: CGPoint(x: sampleX, y: button.frame.minY / 2)))
        return fill.redComponent - background.redComponent
    }
    #expect(try tint("a3155-dark.png") > 0)
    scene.style.setCustom(
        ThemeCustom(colors: [
            .window: RGB(red: 233, green: 230, blue: 223), .text: RGB(red: 31, green: 30, blue: 27),
            .soft: RGB(red: 110, green: 106, blue: 98),
        ]), for: "graphite")
    #expect(try tint("a3155-light.png") < 0)
}
