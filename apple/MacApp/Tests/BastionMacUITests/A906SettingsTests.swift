import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A906: the Settings window and its Theme page.

/// A Settings window that never comes on the screen, on a style model with defaults of its own.
@MainActor
private final class A906Scene {
    let suite = "a906-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true)
        let content = try #require(controller.window?.contentView)
        content.layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    var content: NSView {
        get throws { try #require(controller.window?.contentView) }
    }

    /// Lets SwiftUI take in a change of the model and lay out again.
    func settle() throws {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try content.layoutSubtreeIfNeeded()
    }

    /// The window as a PNG, also kept in `shotsDir` as `name`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        try settle()
        let png = try controller.picture()
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

/// The page's scroll view, under the pinned header and preview.
@MainActor
private func pageScroll(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap(pageScroll).first
}

/// The color of the picture at `point`, in points from the top left of the window.
@MainActor
private func pixel(_ png: Data, _ x: CGFloat, _ y: CGFloat) -> NSColor? {
    Snapshotter.color(in: png, at: NSPoint(x: x, y: y))
}

/// Card A927. The height of a point of the side on the window's own ground, from the sidebar's layout: halfway
/// between the bottom of its last section and the top of "Restore the defaults", so that a page that a card builds
/// later moves it rather than landing on it.
@MainActor
private func sideGround(_ model: SettingsModel) -> CGFloat {
    let groups = model.sidebar
    let sections = CGFloat(groups.joined().count) * SettingsMetrics.sectionHeight
    let lines = CGFloat(max(0, groups.count - 1)) * (SettingsMetrics.line + 2 * SettingsMetrics.groupLineSpacing)
    let last = SettingsMetrics.header + SettingsMetrics.sidePadding + SettingsMetrics.searchHeight + SettingsMetrics.searchBottom + sections + lines
    let restore = SettingsMetrics.height - SettingsMetrics.sidePadding - SettingsMetrics.sectionHeight
    return (last + restore) / 2
}

/// The colors of a picture of the window down a line of points, decoded once.
@MainActor
private func column(_ png: Data, x: CGFloat, from top: CGFloat, to bottom: CGFloat) throws -> [NSColor] {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    // As `Snapshotter.color`: the bytes in the picture's own color space, not multiplied by the alpha.
    return stride(from: top, to: bottom, by: 1).compactMap { y -> NSColor? in
        var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&raw, atX: Int(x * 2), y: Int(y * 2))
        let most = CGFloat((1 << bitmap.bitsPerSample) - 1)
        var parts = raw.map { CGFloat($0) / most }
        if bitmap.bitmapFormat.contains(.alphaFirst) { parts.append(parts.removeFirst()) }
        let alpha = parts[parts.count - 1]
        if !bitmap.bitmapFormat.contains(.alphaNonpremultiplied), alpha > 0 {
            for index in 0..<(parts.count - 1) { parts[index] = min(1, parts[index] / alpha) }
        }
        return NSColor(colorSpace: bitmap.colorSpace, components: &parts, count: parts.count).usingColorSpace(.sRGB)
    }
}

/// The labels of rows, in order.
private func labels(_ rows: [ThemeRow]) -> [String] { rows.map(\.label) }

private let webRows = [
    "Color theme", "Between panels", "Depth", "Gap", "Corners", "Lines", "Tabs", "Tab bar height", "Line under tabs",
    "Window", "Panels", "Raised", "Text", "Quiet text", "Accent",
]

@MainActor @Test func a906_theRowsAreTheWebsInOrderAndGapAndCornersHideWhenTheSplitIsLine() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    let model = scene.model
    #expect(labels(model.rows) == webRows)
    #expect(model.rows.map(\.id) == [
        "theme.preset", "theme.split", "theme.depth", "theme.gap", "theme.radius", "theme.line", "theme.tabs", "theme.tabBar", "theme.tabLine",
        "theme.color.window", "theme.color.sheet", "theme.color.raised", "theme.color.text", "theme.color.soft", "theme.color.accent",
    ])
    #expect(model.rows.map(\.group) == [nil] + Array(repeating: "Panels", count: 8) + Array(repeating: "Colors", count: 6))
    // The controls and the steps of the web.
    let row = { (id: String) in ThemeRow.all.first { $0.id == id } }
    #expect(row("theme.split")?.control == .segmented && row("theme.split")?.choices.map(\.label) == ["Gap", "Line"])
    #expect(row("theme.depth")?.choices.map(\.label) == ["Flat", "10%", "20%", "30%", "40%", "50%", "60%", "70%", "80%", "90%", "100%"])
    #expect(row("theme.gap")?.choices.map(\.value) == ["0", "2", "4", "6", "8", "10", "12", "14", "16", "20", "24"])
    #expect(row("theme.radius")?.choices.map(\.value) == ["0", "2", "4", "6", "8", "10", "12", "14", "16", "18", "20", "24"])
    #expect(row("theme.tabBar")?.choices.map(\.label) == ["28 px", "30 px", "32 px", "35 px", "38 px", "40 px", "44 px", "48 px"])
    #expect(row("theme.tabs")?.control == .menu && row("theme.tabs")?.choices.map(\.label) == ["Flush", "Framed", "Soft", "Pill", "Underline", "Card", "Notion"])
    #expect(row("theme.tabLine")?.control == .toggle && row("theme.line")?.control == .color)
    #expect(row("theme.color.soft")?.description == "Details, counts and the tabs behind.")

    // A line between the panels: no gap, no corners.
    #expect(model.set(.split, to: "line"))
    #expect(scene.style.tokens.split == .line)
    #expect(labels(model.rows) == webRows.filter { $0 != "Gap" && $0 != "Corners" })
    #expect(model.headerNote == "Graphite, changed")
    // Back to the gap, the theme's own: no change is left.
    #expect(model.set(.split, to: "gap"))
    #expect(labels(model.rows) == webRows)
    #expect(scene.style.settings.customs["graphite"] == nil)
    // Cursor is flush as made: there they are hidden from the start.
    #expect(model.set(.preset, to: "cursor"))
    #expect(labels(model.rows) == webRows.filter { $0 != "Gap" && $0 != "Corners" })
}

@MainActor @Test func a906_depthZeroOnGraphiteIsAChangeAndSeventyIsAsMadeAgain() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    let model = scene.model
    #expect(model.headerNote == "Graphite, as made")
    #expect(model.value(of: .depth) == "70" && !model.isChanged(.depth))

    #expect(model.set(.depth, to: "0"))
    #expect(scene.style.settings.customs["graphite"]?.depth == 0)
    #expect(scene.style.tokens.depth == 0)
    // Flat: the frame is the panels' own color.
    #expect(scene.style.tokens.frame == scene.style.tokens.sheet)
    #expect(model.value(of: .depth) == "0" && model.isChanged(.depth))
    #expect(ThemeRow.all.first { $0.id == "theme.depth" }?.label(of: "0") == "Flat")
    #expect(model.headerNote == "Graphite, changed")
    #expect(model.isChanged)

    #expect(model.set(.depth, to: "70"))
    #expect(scene.style.settings.customs["graphite"] == nil)
    #expect(scene.style.tokens == StyleTokens.of("graphite"))
    #expect(model.headerNote == "Graphite, as made")
    #expect(!model.isChanged)
    // Saved, as every change of the style model.
    #expect(StyleModel(defaults: try #require(UserDefaults(suiteName: scene.suite))).settings == scene.style.settings)
}

@MainActor @Test func a906_aColorFieldTakesThreeOrSixDigitsAndRefusesTheRest() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    let model = scene.model
    let own = model.value(of: .color(.accent))
    #expect(own == "#d9c7a5")

    #expect(model.set(.color(.accent), to: "#abc"))
    #expect(model.value(of: .color(.accent)) == "#aabbcc")
    #expect(scene.style.tokens.accent == RGB(red: 0xaa, green: 0xbb, blue: 0xcc))
    #expect(model.set(.color(.accent), to: nil))
    #expect(model.value(of: .color(.accent)) == own)
    #expect(model.set(.color(.accent), to: "#A1B2C3"))
    #expect(model.value(of: .color(.accent)) == "#a1b2c3")
    #expect(model.set(.color(.accent), to: "#aabbcc"))
    #expect(scene.style.settings.customs["graphite"]?.colors[.accent] == RGB(red: 0xaa, green: 0xbb, blue: 0xcc))

    // Refused: the value stays as it was, and nothing is saved.
    let before = scene.style.settings
    for text in ["blue", "#12", "#abcd", "#aabbccdd", "#ggg", "12345"] {
        #expect(!model.set(.color(.accent), to: text), "\(text)")
        #expect(!model.set(.line, to: text), "\(text)")
    }
    #expect(scene.style.settings == before)
    #expect(model.value(of: .color(.accent)) == "#aabbcc")

    // The theme's own color, typed, is no change; empty is the theme's own.
    #expect(model.set(.color(.accent), to: "#D9C7A5"))
    #expect(!model.isChanged(.color(.accent)))
    #expect(scene.style.settings.customs["graphite"] == nil)

    // Lines: the theme's own is the text at 9 percent over the panels; a color typed is the owner's, empty takes it back.
    #expect(model.value(of: .line) == "#31312f")
    #expect(model.set(.line, to: "#123"))
    #expect(scene.style.tokens.line == RGB(red: 0x11, green: 0x22, blue: 0x33) && scene.style.tokens.lineAlpha == 1)
    #expect(model.value(of: .line) == "#112233")
    #expect(model.set(.line, to: ""))
    #expect(model.value(of: .line) == "#31312f" && scene.style.settings.customs["graphite"] == nil)
}

@MainActor @Test func a906_aClickOnAThemeCardPutsItInFrontAndOutlinesIt() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    let model = scene.model
    // Card A944: ⌘, opens at Appearance, the web's first page; the cards are the Theme page's.
    model.page = .theme
    // The cards: four across, in the order of the themes, each with the theme's name.
    let grid = try #require(ThemeRow.all.first { $0.control == .themes })
    #expect(grid.choices.map(\.label) == Themes.all.map(\.name))

    // The card's click: Clay is row 2, column 3.
    #expect(model.set(.preset, to: grid.choices[6].value))
    #expect(scene.style.settings.themeID == "clay")
    #expect(model.headerNote == "Clay, as made")
    #expect(!model.set(.preset, to: "no-such-theme"))
    #expect(scene.style.settings.themeID == "clay")

    // Drawn at once: the window in Clay's colors, Clay's card outlined in its accent, Graphite's in a line.
    let png = try scene.shot("a906-clay-chosen.png")
    let clay = StyleTokens.of("clay")
    #expect(close(pixel(png, SettingsMetrics.side / 2, sideGround(model)), clay.sheet.color()))
    let card = (SettingsMetrics.pageWidth - 2 * SettingsMetrics.pageInset - 3 * SettingsMetrics.gridSpacingX) / 4
    let gridTop = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.titleRow + SettingsMetrics.titleBottom
        + SettingsMetrics.previewTitleBar + SettingsMetrics.previewBody + SettingsMetrics.previewBottom + SettingsMetrics.rowPadding
    /// The points in the accent just left of the cards of a column, down the first three rows of cards.
    func accentLeftOf(column: Int) -> Int {
        let x = SettingsMetrics.side + SettingsMetrics.pageInset + CGFloat(column) * (card + SettingsMetrics.gridSpacingX) - 1
        let colors = (try? BastionMacUITests.column(png, x: x, from: gridTop, to: gridTop + 260)) ?? []
        return colors.filter { close($0, clay.accent.color(), tolerance: 12) }.count
    }
    // Clay's card (column 3) has its ring, about its own height; Graphite's (column 2) has none any more.
    #expect(accentLeftOf(column: 2) > Int(SettingsMetrics.swatchHeight / 2))
    #expect(accentLeftOf(column: 1) == 0)
}

@MainActor @Test func a906_resetToDefaultsIsTheThemeInFrontOnlyAndRestoreIsAllAfterTheQuestion() throws {
    let scene = try A906Scene(theme: "clay")
    defer { scene.finish() }
    let model = scene.model
    #expect(!model.hasChanges)
    #expect(model.set(.radius, to: "4"))
    #expect(model.set(.color(.text), to: "#fff"))
    #expect(model.set(.preset, to: "graphite"))
    #expect(model.set(.depth, to: "30"))
    #expect(model.set(.tabLine, to: "false"))
    #expect(model.set(.tabs, to: "capsule"))
    #expect(Set(scene.style.settings.customs.keys) == ["clay", "graphite"])
    #expect(model.isChanged(theme: "clay") && model.isChanged(theme: "graphite") && !model.isChanged(theme: "slate"))
    #expect(model.hasChanges)

    // "Reset to defaults": Graphite as made; Clay keeps its changes.
    model.resetTheme()
    #expect(scene.style.settings.customs["graphite"] == nil)
    #expect(scene.style.settings.customs["clay"] == ThemeCustom(radius: 4, colors: [.text: RGB(red: 255, green: 255, blue: 255)]))
    #expect(model.headerNote == "Graphite, as made")
    #expect(scene.style.tokens == StyleTokens.of("graphite"))

    // "Restore the defaults" asks first, in the window: until then nothing goes.
    #expect(model.set(.gap, to: "12"))
    model.confirmingRestore = true
    #expect(scene.style.settings.customs.count == 2)
    // The question, as the sheet shows it.
    let question = NSHostingView(rootView: RestoreQuestion(model: model))
    let size = question.fittingSize
    #expect(size.width == SettingsMetrics.confirmWidth && size.height > 0)
    _ = host(question, size: size)
    try Snapshotter.png(of: question, size: size).write(to: shotsDir.appendingPathComponent("a906-restore-question.png"))
    model.restoreDefaults()
    #expect(scene.style.settings.customs.isEmpty)
    #expect(!model.confirmingRestore)
    #expect(scene.style.settings.themeID == "graphite")
    #expect(!model.hasChanges)
}

@MainActor @Test func a906_theSearchFindsByLabelDescriptionAndKeywordsAndSaysWhenNothingMatches() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    let model = scene.model
    #expect(model.found == nil)

    model.query = "corner"
    #expect(labels(try #require(model.found)) == ["Corners"])
    #expect(model.resultsNote == "1 for “corner”")
    // By a keyword, and every word must be found.
    model.query = "divider"
    #expect(labels(try #require(model.found)) == ["Between panels", "Lines", "Line under tabs"])
    model.query = "divider color"
    #expect(labels(try #require(model.found)) == ["Lines"])
    // By the description.
    model.query = "  MENUS  "
    #expect(labels(try #require(model.found)) == ["Raised"])
    model.query = "zzz"
    #expect(try #require(model.found).isEmpty)
    #expect(model.resultsNote == "nothing for “zzz”")
    _ = try scene.shot("a906-search-nothing.png")
    model.query = "corner"
    _ = try scene.shot("a906-search-corner.png")
    model.query = ""
    #expect(model.found == nil)
}

@MainActor @Test func a906_theWindowIsInTheThemeInFrontAndFollowsAChangeAtOnce() throws {
    let scene = try A906Scene(theme: "graphite")
    defer { scene.finish() }
    // Card A944: ⌘, opens at Appearance, the web's first page; the preview and its rows are the Theme page's.
    scene.model.page = .theme
    let graphite = StyleTokens.of("graphite")
    var png = try scene.shot("a906-graphite.png")
    #expect(close(pixel(png, SettingsMetrics.side / 2, sideGround(scene.model)), graphite.sheet.color()))
    // The preview's title bar is the window's color.
    let previewTop = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.titleRow + SettingsMetrics.titleBottom
    let previewRight = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset
    #expect(close(pixel(png, previewRight - 20, previewTop + SettingsMetrics.previewTitleBar / 2), graphite.window.color()))

    // Graphite with depth 0 and a line between panels: flat and flush, at once.
    #expect(scene.model.set(.depth, to: "0"))
    #expect(scene.model.set(.split, to: "line"))
    let flat = scene.style.tokens
    png = try scene.shot("a906-graphite-depth0-line.png")
    // Flush: the side panel starts at the left edge of the preview, under one line; flat: it is the panels' color.
    let side = SettingsMetrics.side + SettingsMetrics.pageInset
    let body = previewTop + SettingsMetrics.previewTitleBar
    #expect(close(pixel(png, side + 4, body + 60), flat.frame.color()))
    #expect(flat.frame == graphite.sheet)

    // Rows further down, scrolled as the owner would: the preview stays at the top.
    let scroll = try #require(pageScroll(try scene.content))
    func scrolled(to y: CGFloat, _ name: String) throws {
        let end = (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y, end))))
        scroll.reflectScrolledClipView(scroll.contentView)
        let png = try scene.shot(name)
        #expect(close(pixel(png, previewRight - 20, previewTop + SettingsMetrics.previewTitleBar / 2), scene.style.tokens.window.color()))
    }
    try scrolled(to: 640, "a906-graphite-depth0-line-rows.png")
    try scrolled(to: 2000, "a906-graphite-depth0-line-colors.png")
    #expect(scene.model.set(.split, to: "gap"))
    #expect(scene.model.set(.depth, to: "70"))
    // Where the web's second picture is: Corners under the preview.
    try scrolled(to: 899, "a906-graphite-rows.png")
    try scrolled(to: 2000, "a906-graphite-colors.png")
}

@MainActor @Test func a906_settingsIsOneWindowOpenedByCommandComma() throws {
    let suite = "a906-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    let item = SettingsWindowController.menuItem(style: style)
    #expect(item.title == "Settings…" && item.keyEquivalent == "," && item.keyEquivalentModifierMask == .command)
    #expect(item.target != nil && item.action != nil)
    let first = SettingsWindowController.shared(style: style)
    #expect(SettingsWindowController.shared(style: style) === first)
    #expect(first.window?.title == "Settings")
    #expect(first.window?.isVisible == false)
}
