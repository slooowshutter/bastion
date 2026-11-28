import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of part 22, card A2202 (CONTRACTS-22.md 2.1 and 2.2): the Notion theme's tabs in the dock, in the window in
// small and on its card; the Notion theme as a preset that turns the Notion layout on; and the Layout row of the
// Appearance page. Every value lives in memory (`MemoryDefaults`); the app's Appearance values are put back at once.

/// The values of the Appearance page in memory, the app's while `body` runs, the app's own back after. `body` gets
/// them and the defaults they are kept in.
@MainActor
private func usingAppearance<T>(_ body: (AppearanceSettings, UserDefaults) throws -> T) rethrows -> T {
    let app = AppearanceSettings.current
    let defaults = MemoryDefaults()
    let mine = AppearanceSettings(defaults: defaults)
    AppearanceSettings.current = mine
    defer { AppearanceSettings.current = app }
    return try body(mine, defaults)
}

/// How many times a notification was posted, counted on the main thread.
@MainActor
private final class Posts {
    var count = 0
    private var token: (any NSObjectProtocol)?

    init(_ name: Notification.Name) {
        token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    func stop() {
        token.map(NotificationCenter.default.removeObserver)
        token = nil
    }
}

/// The color of `rgb` at `alpha` over `under`, as the drawing blends it.
private func over(_ rgb: RGB, _ alpha: Double, _ under: RGB) -> NSColor {
    RGB.mix(rgb, under, alpha).color()
}

// MARK: - The tabs in the dock

/// A tab bar of one group, drawn as `DockGroupView` draws it: the frame, the line under the tabs, then each tab by
/// `DockTabArt`. "Changes" is in front, "Files" behind it, under the pointer when `hover`.
@MainActor
private final class A2202Bar: NSView {
    let tokens: StyleTokens
    let groupInFront: Bool
    let hover: Bool
    let panels = [DockPanel(id: "changes", title: "Changes", view: NSView()), DockPanel(id: "files", title: "Files", view: NSView())]
    private(set) var rects: [CGRect] = []

    init(tokens: StyleTokens, groupInFront: Bool = true, hover: Bool = false) {
        self.tokens = tokens
        self.groupInFront = groupInFront
        self.hover = hover
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: tokens.tabBar + 20))
        let art = DockTabArt(tokens: tokens)
        let block = tokens.tabBlock
        var x = block
        rects = panels.enumerated().map { index, panel in
            x += tokens.spec.tabMarginInline
            let rect = CGRect(x: x, y: block, width: art.width(of: panel, front: index == 0), height: tokens.tabBar - DockMetrics.line - 2 * block)
            x = rect.maxX + tokens.spec.tabMarginInline
            return rect
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        tokens.frame.color().setFill()
        bounds.fill()
        tokens.lineColor.setFill()
        CGRect(x: 0, y: tokens.tabBar - DockMetrics.line, width: bounds.width, height: DockMetrics.line).fill(using: .sourceOver)
        let art = DockTabArt(tokens: tokens)
        for (index, panel) in panels.enumerated() {
            let front = index == 0
            art.draw(
                panel, in: rects[index], front: front, hover: !front && hover, close: front, closeHover: false, surface: tokens.frame.color(),
                groupInFront: groupInFront)
        }
    }

    func png(_ name: String? = nil) throws -> Data {
        let png = try Snapshotter.png(of: self, size: bounds.size)
        if let name { try png.write(to: shotsDir.appendingPathComponent(name)) }
        return png
    }
}

@MainActor @Test func a2202_theEdgeIsTheTextInTheGroupInFrontAndTheQuietTextInAGroupBehind() throws {
    let tokens = StyleTokens.of("notion")
    #expect(tokens.spec.edge == .notion && tokens.tabBlock == 6)
    let inFront = A2202Bar(tokens: tokens)
    let behind = A2202Bar(tokens: tokens, groupInFront: false)
    let front = try #require(inFront.rects.first)
    // The line lies on the line under the tabs: its two points end where that line starts.
    let foot: CGFloat = tokens.tabBar - DockMetrics.line
    #expect(front.maxY + tokens.tabBlock == foot)
    let lit = try inFront.png("a2202-tabs-group-in-front.png")
    let quiet = try behind.png("a2202-tabs-group-behind.png")
    let middle = front.midX
    for y in [foot - 1.75, foot - 0.25] {
        #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: middle, y: y)), tokens.text.color()), "y \(y)")
        #expect(close(Snapshotter.color(in: quiet, at: NSPoint(x: middle, y: y)), tokens.soft.color()), "y \(y)")
    }
    // Two points high: the frame above it, the bar's line under it.
    #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: middle, y: foot - 2.25)), tokens.frame.color()))
    #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: middle, y: foot + 0.5)), over(tokens.line, tokens.lineAlpha, tokens.frame)))
    // Six points in from each side of the tab, and nothing under the tab behind.
    for x in [front.minX + 3, front.maxX - 3, inFront.rects[1].midX] {
        #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: x, y: foot - 1)), tokens.frame.color()), "x \(x)")
    }
    #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: front.minX + NotionTabMetrics.edgeInset + 2, y: foot - 1)), tokens.text.color()))
    // No fill in front: the top of the tab is the bar.
    #expect(close(Snapshotter.color(in: lit, at: NSPoint(x: front.minX + 3, y: front.minY + 1)), tokens.frame.color()))

    // Another shape draws its edge as before, in a group in front or not.
    let midnight = StyleTokens.of("midnight")
    #expect(try A2202Bar(tokens: midnight).png() == (try A2202Bar(tokens: midnight, groupInFront: false).png()))
}

@MainActor @Test func a2202_aTabUnderThePointerIsASoftPillOfThePressedWash() throws {
    let tokens = StyleTokens.of("notion")
    let bar = A2202Bar(tokens: tokens, hover: true)
    let files = try #require(bar.rects.last)
    let png = try bar.png("a2202-tabs-hover.png")
    // Left of the title, in the tab's padding: the text at the pressed alpha over the bar.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: files.minX + 4, y: files.midY)), over(tokens.text, tokens.pressAlpha, tokens.frame)))
    // Round corners of 6: the corner itself stays the bar's.
    #expect(tokens.spec.tabRadius == 6)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: files.minX + 0.5, y: files.minY + 0.5)), tokens.frame.color()))
    // Without the pointer, nothing.
    let still = try A2202Bar(tokens: tokens).png()
    #expect(close(Snapshotter.color(in: still, at: NSPoint(x: files.minX + 4, y: files.midY)), tokens.frame.color()))

    // The other shapes keep the hover wash of the web (`--theme-tint`).
    let graphite = StyleTokens.of("graphite")
    let soft = A2202Bar(tokens: graphite, hover: true)
    let other = try #require(soft.rects.last)
    #expect(close(Snapshotter.color(in: try soft.png(), at: NSPoint(x: other.minX + 4, y: other.midY)), over(graphite.text, graphite.tintAlpha, graphite.frame)))
}

@MainActor @Test func a2202_theFixturesDockInNotionDrawsTheLineUnderEachTabInFrontAndThePillUnderThePointer() throws {
    try usingAppearance { appearance, _ in
        let scene = try A905Scene(theme: "notion")
        defer { scene.finish() }
        #expect(appearance.layout == .notion, "`--theme notion` turns the Notion layout on")
        let tokens = scene.dock.tokens
        #expect(tokens.shape == .notion && tokens.split == .line && tokens.panelRadius == 0)
        let png = try scene.png()
        try png.write(to: shotsDir.appendingPathComponent("a2202-dock.png"))
        // The tab in front of each group: no fill, and the line on the line under the tabs: in the text color in the
        // group that holds the keyboard (the chats, in the fixture), in the quiet color in the others (card A2206).
        for panel in ["workspaces", "chat:chat-tie-rule", "changes", "term:t-tests"] {
            let tab = try scene.tabRect(panel)
            let foot = tab.maxY + tokens.tabBlock
            let line = panel.hasPrefix("chat:") ? tokens.text.color() : tokens.soft.color()
            #expect(close(try scene.color(in: png, atDock: CGPoint(x: tab.midX, y: foot - 1)), line), "\(panel)")
            #expect(close(try scene.color(in: png, atDock: CGPoint(x: tab.minX + 3, y: tab.minY + 2)), tokens.frame.color()), "\(panel)")
        }
        // A tab behind has none.
        let files = try scene.tabRect("files")
        #expect(close(try scene.color(in: png, atDock: CGPoint(x: files.midX, y: files.maxY + tokens.tabBlock - 1)), tokens.frame.color()))

        // The pointer on it: the soft pill of the pressed wash.
        try A905Pointer(window: scene.window).hover(at: CGPoint(x: files.midX, y: files.midY), in: scene.dock)
        scene.root.displayIfNeeded()
        let hovered = try scene.png()
        try hovered.write(to: shotsDir.appendingPathComponent("a2202-dock-hover.png"))
        let wash = RGB.mix(tokens.text, tokens.frame, tokens.pressAlpha).color()
        #expect(close(try scene.color(in: hovered, atDock: CGPoint(x: files.minX + 4, y: files.midY)), wash))
    }
}

// MARK: - The preset

@MainActor @Test func a2202_pickingNotionSetsTheLayoutAndAnotherThemeKeepsIt() throws {
    usingAppearance { appearance, _ in
        let posts = Posts(AppearanceSettings.layoutDidChange)
        defer { posts.stop() }
        let style = StyleModel(defaults: MemoryDefaults())
        style.select("graphite")
        #expect(appearance.layout == .classic && posts.count == 0)

        // `--theme notion`, the Dev menu and the models below all pick through `select`.
        style.select("notion")
        #expect(style.settings.themeID == "notion" && style.tokens.shape == .notion)
        #expect(appearance.layout == .notion && posts.count == 1)
        style.select("graphite")
        #expect(style.settings.themeID == "graphite" && appearance.layout == .notion && posts.count == 1)

        // Picked again after the owner went back to Classic: Notion again, as the web's `setTheme`.
        appearance.layout = .classic
        style.select("notion")
        #expect(appearance.layout == .notion && posts.count == 3)
        style.select("notion")
        #expect(posts.count == 3, "no change, no notification")
        style.select("no-such-theme")
        #expect(style.settings.themeID == "notion")

        // The Theme page's grid and the command bar pick through the Settings model.
        appearance.layout = .classic
        style.select("terminal")
        _ = NSApplication.shared
        let controller = SettingsWindowController(style: style, drawsLights: true)
        #expect(controller.model.set(.preset, to: "notion"))
        #expect(style.settings.themeID == "notion" && appearance.layout == .notion)
        #expect(controller.model.set(.preset, to: "clay"))
        #expect(appearance.layout == .notion)

        // The Dev menu's next theme after Terminal is Notion.
        appearance.layout = .classic
        style.select("terminal")
        style.step(by: 1)
        #expect(style.settings.themeID == "notion" && appearance.layout == .notion)
    }
}

@MainActor @Test func a2202_aStyleSavedBeforeThisCardStillLoadsAndALoadIsNoPick() throws {
    usingAppearance { appearance, _ in
        let defaults = MemoryDefaults()
        // As the app saved it before this card.
        let before = ##"{"customs":{"clay":{"colors":{"accent":"#ff8800"},"depth":0}},"themeID":"clay"}"##
        defaults.set(Data(before.utf8), forKey: StyleModel.defaultsKey)
        let old = StyleModel(defaults: defaults)
        #expect(old.settings.themeID == "clay" && old.settings.customs["clay"]?.depth == 0)
        #expect(old.tokens == StyleTokens(old.settings.look) && old.tokens.accent.hex == "#ff8800")

        // A saved Notion theme loads without changing the layout the owner has since chosen.
        old.select("notion")
        appearance.layout = .classic
        let again = StyleModel(defaults: defaults)
        #expect(again.settings.themeID == "notion" && again.tokens.shape == .notion)
        #expect(appearance.layout == .classic)
    }
}

// MARK: - The Settings window

/// A Settings window that never comes on the screen, its Appearance page on `appearance`.
@MainActor
private func a2202Settings(_ style: StyleModel, _ appearance: AppearanceSettings) throws -> SettingsWindowController {
    _ = NSApplication.shared
    let groups = SettingsPage.groups.map { group in
        group.map { page -> SettingsPage in
            if page.id == .appearance { return .appearance(settings: appearance) }
            var page = page
            page.isBuilt = page.id == .theme || page.id == .shortcuts
            return page
        }
    }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
    controller.model.appMenu = { NSMenu() }
    try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    return controller
}

/// The window as a PNG once SwiftUI took in the changes, also kept in `shotsDir` as `name`.
@MainActor @discardableResult
private func shot(_ controller: SettingsWindowController, _ name: String) throws -> Data {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    let png = try controller.picture()
    try png.write(to: shotsDir.appendingPathComponent(name))
    return png
}

@MainActor @Test func a2202_theLayoutRowIsFirstWritesTheLayoutAndTheSearchFindsIt() throws {
    try usingAppearance { appearance, saved in
        let style = StyleModel(defaults: MemoryDefaults())
        style.select("graphite")
        let controller = try a2202Settings(style, appearance)
        let model = controller.model
        #expect(model.current.id == .appearance)

        // First on the page, in the web's words, with the web's two choices.
        let rows = model.pageRows.filter { $0.page.id == .appearance }.map(\.row)
        let row = try #require(rows.first)
        #expect(row.id == "appearance.layout" && row.label == "Layout")
        #expect(row.description == "How pages are built. Notion draws them in Notion's style: clean rows, tags, callouts and toggles, with few boxes.")
        #expect(AppearanceRow.layouts.map(\.value) == PageLayout.allCases.map(\.rawValue))
        #expect(AppearanceRow.layouts.map(\.label) == ["Classic", "Notion"])
        #expect(AppearanceRow.layouts.map(\.note) == [
            "Cards and panels, as the pages were first drawn.", "Notion's style on our own pages: clean rows, tags, callouts and toggles.",
        ])

        // The search finds it by its name and by either choice.
        for word in ["layout", "Notion", "classic", "page design"] {
            model.query = word
            let found = try #require(model.results?.first { $0.page.id == .appearance }, "\(word)")
            #expect(found.rows.map(\.id).contains("appearance.layout"), "\(word)")
        }
        model.query = ""

        // The row's choice writes the value, which tells the app at once; a value it does not offer changes nothing.
        let posts = Posts(AppearanceSettings.layoutDidChange)
        defer { posts.stop() }
        let classic = try shot(controller, "a2202-appearance-classic.png")
        appearance.pickLayout("notion")
        #expect(appearance.layout == .notion && posts.count == 1)
        #expect(saved.string(forKey: "settings.appearance.layout") == "notion")
        appearance.pickLayout("cards")
        #expect(appearance.layout == .notion && posts.count == 1)
        let notion = try shot(controller, "a2202-appearance-notion.png")

        // The control shows it: "Notion", the last choice at the page's right, is the lit one now. It is found in the
        // picture: the first point under the title, at the page's right, that is not the page's ground.
        let right = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset
        let rowsTop = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.titleRow
        let top = try #require(
            stride(from: rowsTop, to: rowsTop + 120, by: 0.5).first { y in
                !close(Snapshotter.color(in: classic, at: NSPoint(x: right - SettingsMetrics.segmentRadius, y: y)), style.tokens.sheet.color())
            })
        let inside = NSPoint(x: right - SettingsMetrics.segmentPadding - 3, y: top + SettingsMetrics.segmentPadding + SettingsMetrics.segmentHeight / 2)
        let off = try #require(Snapshotter.color(in: classic, at: inside))
        let on = try #require(Snapshotter.color(in: notion, at: inside))
        #expect(on.redComponent > off.redComponent + 10 / 255, "the lit choice is lighter: \(on) over \(off)")

        appearance.pickLayout("classic")
        #expect(appearance.layout == .classic && posts.count == 2)
    }
}

/// Card A906's Panels rows and colors, each with the Notion theme in front: each changes the tokens, and taking it
/// back gives "Notion, as made" again.
@MainActor @Test func a2202_everyPanelsRowAndColorWorksWithTheNotionTheme() throws {
    try usingAppearance { appearance, _ in
        let style = StyleModel(defaults: MemoryDefaults())
        style.select("notion")
        let controller = try a2202Settings(style, appearance)
        let model = controller.model
        model.page = .theme
        let made = style.tokens
        let changes: [(ThemeField, String, (StyleTokens) -> Bool)] = [
            (.split, "gap", { $0.split == .gap && $0.gap == 8 && $0.panelRadius == 0 }),
            (.depth, "0", { $0.depth == 0 && $0.frame == $0.sheet }),
            (.tabs, "soft", { $0.shape == .soft && $0.spec.edge == TabEdge.none }),
            (.tabBar, "32", { $0.tabBar == 32 && $0.tabBlock == 3.5 }),
            (.tabLine, "false", { !$0.tabLine }),
            (.line, "#445566", { $0.line.hex == "#445566" && $0.lineAlpha == 1 }),
            (.color(.text), "#eeeeee", { $0.text.hex == "#eeeeee" }),
            (.color(.accent), "#ff8800", { $0.accent.hex == "#ff8800" }),
        ]
        for (field, value, holds) in changes {
            #expect(model.set(field, to: value), "\(field)")
            #expect(holds(style.tokens), "\(field) \(value)")
            #expect(model.headerNote == "Notion, changed", "\(field)")
            #expect(model.set(field, to: nil), "\(field)")
            #expect(style.tokens == made && model.headerNote == "Notion, as made", "\(field)")
        }
        // Apart, with a gap and round corners, the panels float; picture of it for the review.
        #expect(model.set(.split, to: "gap") && model.set(.gap, to: "12") && model.set(.radius, to: "10"))
        #expect(style.tokens.gap == 12 && style.tokens.panelRadius == 10)
        try shot(controller, "a2202-theme-notion-gap.png")
        model.resetTheme()
        #expect(style.tokens == made && model.headerNote == "Notion, as made")
    }
}

@MainActor @Test func a2202_theThemePageListsTheNotionTabsAndDrawsTheirEdge() throws {
    // The Tabs row lists the shape with the web's words.
    let tabs = try #require(ThemeRow.all.first { $0.id == "theme.tabs" })
    #expect(tabs.choices.map(\.value) == TabShape.allCases.map(\.rawValue))
    let choice = try #require(tabs.choices.first { $0.value == "notion" })
    #expect(choice.label == "Notion" && choice.note == "Quiet tabs with a line in the text color under the one in front")
    let grid = try #require(ThemeRow.all.first { $0.id == "theme.preset" })
    #expect(grid.choices.first { $0.value == "notion" }?.label == "Notion")

    try usingAppearance { appearance, _ in
        let style = StyleModel(defaults: MemoryDefaults())
        style.select("notion")
        let controller = try a2202Settings(style, appearance)
        controller.model.page = .theme
        #expect(controller.model.headerNote == "Notion, as made")
        let tokens = style.tokens
        let png = try shot(controller, "a2202-theme.png")

        // The window in small: the first tab of "Workspaces" has no fill, and the band of `inset 0 -2px` in the
        // text color at its foot.
        let bar = tokens.tabBar * SettingsMetrics.previewBarShare
        let block = max(0, min(tokens.spec.tabMarginBlock * SettingsMetrics.previewMarginShare, (bar - SettingsMetrics.previewTabMinimum) / 2))
        let barTop = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.titleRow + SettingsMetrics.titleBottom
            + SettingsMetrics.previewTitleBar + SettingsMetrics.line
        let tabFoot = barTop + bar - SettingsMetrics.line - block
        let tabLeft = SettingsMetrics.side + SettingsMetrics.pageInset + tokens.spec.tabMarginInline
        let middle = tabLeft + 30
        #expect(close(Snapshotter.color(in: png, at: NSPoint(x: middle, y: tabFoot - 1)), tokens.text.color(), tolerance: 8))
        #expect(close(Snapshotter.color(in: png, at: NSPoint(x: tabLeft + 4, y: barTop + block + 3)), tokens.frame.color()))
    }

    // Notion's card: the `inset 0 -2px` of the text under the tab in front, nothing under the one behind.
    let look = ThemeLook(try #require(Themes.named("notion")))
    let width: CGFloat = 160
    let card = NSHostingView(rootView: ThemeSwatch(look: look).frame(width: width))
    card.frame = CGRect(x: 0, y: 0, width: width, height: SettingsMetrics.swatchHeight)
    card.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: card, size: card.frame.size)
    try png.write(to: shotsDir.appendingPathComponent("a2202-swatch.png"))
    let side = width * SettingsMetrics.swatchSideShare
    let work = width - side - SettingsMetrics.line
    let room = work - 2 * SettingsMetrics.swatchTabInset
    let frontLeft = side + SettingsMetrics.line + SettingsMetrics.swatchTabInset
    let front = room * SettingsMetrics.swatchTabShare
    let behindMiddle = frontLeft + front + SettingsMetrics.swatchTabSpacing + room * SettingsMetrics.swatchOtherTabShare / 2
    let tabHeight = SettingsMetrics.swatchTabBar - SettingsMetrics.swatchTabInset - SettingsMetrics.swatchTabBottom
    let edgeY = SettingsMetrics.line + SettingsMetrics.swatchTabInset + tabHeight - SettingsMetrics.swatchTabEdge / 2
    let tokens = StyleTokens(look)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: frontLeft + front / 2, y: edgeY)), look.colors.text.color()))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: behindMiddle, y: edgeY)), tokens.frame.color()))
}
