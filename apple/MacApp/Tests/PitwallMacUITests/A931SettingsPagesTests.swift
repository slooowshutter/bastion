import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A931: the pages of the Settings window, one file each, and
// the Shortcuts page.

/// A Settings window that never comes on the screen, on a style model with defaults of its own, reading `menu`
/// as the app's menus.
@MainActor
private final class A931Scene {
    let suite = "a931-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite", groups: [[SettingsPage]] = SettingsPage.groups, menu: NSMenu? = appMenu()) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.appMenu = { menu }
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the model's changes, also kept in `shotsDir` as `name`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

/// The menus of the app as `PitwallApp/main.swift` builds them (`mainMenu()`), with the items that the
/// Mac's code makes itself, plus a hidden item and items with no key.
@MainActor
private func appMenu() -> NSMenu {
    let style = StyleModel(defaults: UserDefaults(suiteName: "a931-menu") ?? .standard)
    func item(_ title: String, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
    func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }
    let hidden = item("Secret", "k")
    hidden.isHidden = true
    let main = NSMenu()
    main.addItem(
        menu(
            "Pitwall",
            [
                SettingsWindowController.menuItem(style: style), item("Agents…", ""), .separator(), item("Hide Pitwall", "h"), .separator(),
                item("Quit Pitwall", "q"),
            ]))
    main.addItem(
        menu(
            "Shell",
            [
                item("Workspaces", "l", [.command, .shift]), .separator(), item("New Chat", "n"), item("New Terminal", "t"), item("Close Terminal", "w"),
                .separator(), NextUnreadMenu.makeItem(target: nil, action: nil), .separator(), item("Usage", "u", [.command, .shift]),
                item("Archive Workspace…", ""), hidden,
            ]))
    main.addItem(
        menu(
            "Edit",
            [
                item("Undo", "z"), item("Redo", "z", [.command, .shift]), .separator(), item("Cut", "x"), item("Copy", "c"), item("Paste", "v"),
                item("Select All", "a"), .separator(), SearchMenu.makeItem(),
            ]))
    main.addItem(PaletteMenu.make())
    main.addItem(
        menu(
            "Window",
            [item("Minimize", "m"), .separator(), item("Next Terminal", "]", [.command, .shift]), item("Previous Terminal", "[", [.command, .shift])]))
    return main
}

/// The pages with these ones built too, as their cards will build them.
@MainActor
private func groups(building ids: Set<SettingsPageID>) -> [[SettingsPage]] {
    SettingsPage.groups.map { group in
        group.map { page in
            var page = page
            if ids.contains(page.id) { page.isBuilt = true }
            return page
        }
    }
}

@MainActor
private func sidebar(_ model: SettingsModel) -> [[SettingsPageID]] {
    model.sidebar.map { $0.map(\.id) }
}

@MainActor
private func pixel(_ png: Data, _ x: CGFloat, _ y: CGFloat) -> NSColor? {
    Snapshotter.color(in: png, at: NSPoint(x: x, y: y))
}

/// Whether two pictures of the same size have the same bytes in the columns from `from` (points) to the right.
@MainActor
private func sameRight(_ a: Data, _ b: Data, from: CGFloat) throws -> Bool {
    let one = try #require(NSBitmapImageRep(data: a))
    let two = try #require(NSBitmapImageRep(data: b))
    try #require(one.pixelsWide == two.pixelsWide && one.pixelsHigh == two.pixelsHigh && one.bitsPerPixel == two.bitsPerPixel)
    let left = Int(from * 2) * one.bitsPerPixel / 8
    let width = one.pixelsWide * one.bitsPerPixel / 8 - left
    let bytesOne = try #require(one.bitmapData)
    let bytesTwo = try #require(two.bitmapData)
    for row in 0..<one.pixelsHigh where memcmp(bytesOne + row * one.bytesPerRow + left, bytesTwo + row * two.bytesPerRow + left, width) != 0 {
        return false
    }
    return true
}

@MainActor @Test func a931_theSidebarListsThemeAndShortcutsInTheWebsOrderAndABuiltPageTakesItsPlace() throws {
    // Every section of the web, once, in its order and groups, with its words.
    let all = SettingsPage.groups.joined()
    #expect(all.map(\.id) == SettingsPageID.allCases)
    #expect(SettingsPage.groups.map(\.count) == [2, 8, 3, 1])
    #expect(all.map(\.label) == [
        "Account", "Usage", "Appearance", "Theme", "Status bar", "Chat", "Editor", "Terminal", "Notifications", "Approvals", "Projects", "Agents",
        "Machines", "Keyboard shortcuts",
    ])
    #expect(all.map(\.category) == [
        "Account", "Usage", "Appearance", "Theme", "Status bar", "Chat", "Editor", "Terminal", "Notifications", "Approvals", "Project", "Agents",
        "Machines", "Preferences",
    ])
    #expect(all.filter(\.isBuilt).map(\.id) == [.theme, .shortcuts])
    #expect(SettingsPageID.statusBar.rawValue == "statusbar")

    let scene = try A931Scene()
    defer { scene.finish() }
    #expect(sidebar(scene.model) == [[.theme], [.shortcuts]])
    let png = try scene.shot("a931-sidebar.png")
    // The line between the two groups: under Theme, where the web's `my-2` puts it.
    let tokens = scene.style.tokens
    let line = SettingsMetrics.header + SettingsMetrics.sidePadding + SettingsMetrics.searchHeight + SettingsMetrics.searchBottom
        + SettingsMetrics.sectionHeight + SettingsMetrics.groupLineSpacing + SettingsMetrics.line / 2
    #expect(close(pixel(png, SettingsMetrics.side / 2, line), RGB.mix(tokens.line, tokens.sheet, tokens.lineAlpha).color()))
    #expect(close(pixel(png, SettingsMetrics.side / 2, line - 2), tokens.sheet.color()))

    // A page not built yet is out of the sidebar, and asking for it shows the Theme page.
    scene.model.page = .chat
    #expect(scene.model.current.id == .theme)
    scene.model.page = .shortcuts
    #expect(scene.model.current.id == .shortcuts)

    // Built by its card: it shows in its place, with a line between groups only where a group has a built page.
    let built = try A931Scene(groups: groups(building: [.chat, .agents]))
    defer { built.finish() }
    #expect(sidebar(built.model) == [[.theme, .chat], [.agents], [.shortcuts]])
    built.model.page = .chat
    #expect(built.model.current.id == .chat)
    let shown = try built.shot("a931-sidebar-chat-built.png")
    // Chat is lit, just under Theme: the row in front has the pressed wash.
    let chat = SettingsMetrics.header + SettingsMetrics.sidePadding + SettingsMetrics.searchHeight + SettingsMetrics.searchBottom
        + SettingsMetrics.sectionHeight * 1.5
    let lit = RGB.mix(tokens.text, tokens.sheet, tokens.pressAlpha).color()
    #expect(close(pixel(shown, SettingsMetrics.side - SettingsMetrics.sidePadding - 6, chat), lit))
    #expect(close(pixel(shown, SettingsMetrics.side - SettingsMetrics.sidePadding - 6, chat - SettingsMetrics.sectionHeight), tokens.sheet.color()))
    let everything = try A931Scene(groups: groups(building: Set(SettingsPageID.allCases)))
    defer { everything.finish() }
    #expect(sidebar(everything.model) == SettingsPage.groups.map { $0.map(\.id) })
    _ = try everything.shot("a931-sidebar-every-page.png")
}

@MainActor @Test func a931_shortcutsListTheKeysOfTheMenusInKeyCaps() throws {
    let scene = try A931Scene()
    defer { scene.finish() }
    let shortcuts = Shortcut.all(in: scene.model.appMenu())
    let keys = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.title, $0.keys) })
    // The web's rows first, in its order and words, with the keys that the menus have.
    #expect(shortcuts.prefix(5).map(\.title) == ["Go to file", "Show all commands", "Open settings", "Find in files", "Show or hide the workspaces"])
    #expect(keys["Go to file"] == ["⌘", "P"])
    #expect(keys["Show all commands"] == ["⇧", "⌘", "P"])
    #expect(keys["Open settings"] == ["⌘", ","])
    #expect(keys["Find in files"] == ["⇧", "⌘", "F"])
    #expect(keys["Show or hide the workspaces"] == ["⇧", "⌘", "L"])
    #expect(keys["New chat"] == ["⌘", "N"])
    #expect(keys["New terminal"] == ["⌘", "T"])
    #expect(keys["Next unread chat"] == ["⌘", "J"])
    #expect(keys["Show the usage"] == ["⇧", "⌘", "U"])
    #expect(keys["Close the terminal"] == ["⌘", "W"])
    #expect(keys["Next terminal"] == ["⇧", "⌘", "]"])
    #expect(keys["Redo"] == ["⇧", "⌘", "Z"])
    #expect(keys["Quit Pitwall"] == ["⌘", "Q"])
    // The keys outside the menus that the app has, with the web's words.
    #expect(keys["Send a message"] == ["Return"])
    #expect(keys["A new line in a message"] == ["⇧", "Return"])
    #expect(keys["Give a panel the whole window"] == ["Double-click its tab"])
    // No row for an item with no key, a hidden one, or a key the menus do not have.
    #expect(keys["Agents"] == nil && keys["Agents…"] == nil && keys["Archive Workspace"] == nil && keys["Secret"] == nil)
    #expect(keys["Go back"] == nil && keys["Go to line"] == nil)
    #expect(shortcuts.count == 24)
    #expect(Shortcut.all(in: NSMenu()).map(\.title) == ["Give a panel the whole window", "Send a message", "A new line in a message"])
    #expect(Shortcut.all(in: nil).count == 3)
    // An item that the page has no words for keeps its own, and its key in upper case holds Shift, as AppKit reads it.
    let extra = NSMenu()
    extra.addItem(NSMenuItem(title: "Fold All…", action: nil, keyEquivalent: "K"))
    let option = NSMenuItem(title: "Step", action: nil, keyEquivalent: "\r")
    option.keyEquivalentModifierMask = [.option, .control]
    extra.addItem(option)
    #expect(Shortcut.all(in: extra).suffix(2).map(\.title) == ["Fold All", "Step"])
    #expect(Shortcut.all(in: extra).suffix(2).map(\.keys) == [["⇧", "⌘", "K"], ["⌃", "⌥", "Return"]])

    // Drawn: the page's title, then a row for each key, its caps at the right of the page.
    scene.model.page = .shortcuts
    let png = try scene.shot("a931-shortcuts-graphite.png")
    let tokens = scene.style.tokens
    let firstRow = SettingsMetrics.header + SettingsMetrics.pageTop + SettingsMetrics.pageTitleFont * SettingsMetrics.bodyLeading
        + SettingsMetrics.titleBottom + SettingsMetrics.shortcutHeight / 2
    let right = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset
    let cap = RGB.mix(tokens.text, tokens.sheet, Double(Theme.Bar.keyAlpha)).color()
    #expect(close(pixel(png, right - 2, firstRow), cap))
    #expect(close(pixel(png, right - 2, firstRow + Theme.Bar.keyHeight / 2 + 2), tokens.sheet.color()))
    // A line under the row, across it.
    let under = firstRow + SettingsMetrics.shortcutHeight / 2
    let ruled = RGB.mix(tokens.line, tokens.sheet, tokens.lineAlpha).color()
    for x in [SettingsMetrics.side + SettingsMetrics.pageInset + 2, right - 60] {
        #expect(stride(from: under - 2, through: under + 1, by: 0.5).contains { close(pixel(png, x, $0), ruled) })
    }
    for theme in ["cursor", "clay"] {
        let other = try A931Scene(theme: theme)
        defer { other.finish() }
        other.model.page = .shortcuts
        _ = try other.shot("a931-shortcuts-\(theme).png")
    }
}

@MainActor @Test func a931_theSearchFindsGoToFileAndTheRowsOfEveryBuiltPage() throws {
    let scene = try A931Scene()
    defer { scene.finish() }
    let model = scene.model
    #expect(model.results == nil)
    model.query = "Go to file"
    var results = try #require(model.results)
    #expect(results.map(\.page.id) == [.shortcuts])
    #expect(results.first?.rows.map(\.label) == ["Go to file"])
    #expect(model.resultsNote == "1 for “Go to file”")
    #expect(try #require(model.found).isEmpty)
    _ = try scene.shot("a931-search-go-to-file.png")

    // A word of both pages: each page's rows under its name, in the sidebar's order.
    model.query = "file"
    results = try #require(model.results)
    #expect(results.map(\.page.id) == [.theme, .shortcuts])
    #expect(results[0].rows.map(\.label) == ["Depth", "Panels"])
    #expect(results[1].rows.map(\.label) == ["Go to file", "Find in files"])
    #expect(model.resultsNote == "4 for “file”")
    _ = try scene.shot("a931-search-file.png")
    // By the menu's own words, and by the page's name.
    model.query = "command bar"
    #expect(model.results?.first?.rows.map(\.label) == ["Show all commands"])
    model.query = "keyboard quit"
    #expect(model.results?.first?.rows.map(\.label) == ["Quit Pitwall"])
    // The Theme rows as before.
    model.query = "corner"
    #expect(model.results?.map(\.page.id) == [.theme])
    #expect(model.found?.map(\.label) == ["Corners"])
    // The rows of a page not built yet are not searched; built, they are.
    model.query = "zzz"
    #expect(try #require(model.results).isEmpty)
    #expect(model.resultsNote == "nothing for “zzz”")
    model.query = ""
    #expect(model.results == nil)
    #expect(model.pageRows.allSatisfy { $0.page.isBuilt })
    #expect(Set(model.pageRows.map(\.row.id)).count == model.pageRows.count)
}

@MainActor @Test func a931_theThemePageIsDrawnAsBeforeWhateverTheSidebarHolds() throws {
    // The window of card A906 had the Theme page alone in its sidebar.
    let before = try A931Scene(groups: SettingsPage.groups.map { $0.filter { $0.id == .theme } })
    defer { before.finish() }
    #expect(sidebar(before.model) == [[.theme]])
    let now = try A931Scene()
    defer { now.finish() }
    for theme in ["graphite", "clay", "cursor"] {
        before.style.select(theme)
        now.style.select(theme)
        let old = try before.shot("a931-theme-alone-\(theme).png")
        let new = try now.shot("a931-theme-\(theme).png")
        // The page, right of the side's line, pixel for pixel; the side differs by the Shortcuts page.
        #expect(try sameRight(old, new, from: SettingsMetrics.side), "\(theme)")
        #expect(try !sameRight(old, new, from: 0), "\(theme)")
    }
    // The same in the search's results and with a change that moves the rows.
    for scene in [before, now] {
        #expect(scene.model.set(.split, to: "line"))
        scene.model.query = "corner"
    }
    #expect(try sameRight(try before.shot("a931-theme-alone-corner.png"), try now.shot("a931-theme-corner.png"), from: SettingsMetrics.side))
    for scene in [before, now] { scene.model.query = "" }
    #expect(try sameRight(try before.shot("a931-theme-alone-line.png"), try now.shot("a931-theme-line.png"), from: SettingsMetrics.side))
}

@MainActor @Test func a931_everySectionHasItsGlyphInsideLucidesGrid() throws {
    let all = Array(SettingsPage.groups.joined())
    #expect(Set(all.map(\.glyph)).count == all.count)
    // Each glyph, large, on the window's ground, in a row: for the eye, and each one draws inside its square.
    let size: CGFloat = 48
    let tokens = StyleTokens.of("graphite")
    let strip = HStack(spacing: size / 2) {
        ForEach(all) { page in page.glyph.view(size: size, color: Color(tokens.text)) }
    }
    .padding(size / 2)
    .background(Color(tokens.sheet))
    let view = NSHostingView(rootView: strip)
    let width = CGFloat(all.count) * size * 1.5 + size / 2
    _ = host(view, size: NSSize(width: width, height: size * 2))
    try Snapshotter.png(of: view, size: NSSize(width: width, height: size * 2)).write(to: shotsDir.appendingPathComponent("a931-glyphs.png"))
    for page in all {
        var pen = SettingsPen(rect: CGRect(x: 0, y: 0, width: 24, height: 24))
        page.glyph.drawSection(&pen)
        let bounds = pen.path.boundingRect
        if page.glyph == .swatchBook { continue }
        #expect(!pen.path.isEmpty, "\(page.id)")
        #expect(bounds.minX >= 1 && bounds.minY >= 1 && bounds.maxX <= 23 && bounds.maxY <= 23, "\(page.id): \(bounds)")
    }
}
