import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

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

/// The menus of the app as `BastionApp/main.swift` builds them (`mainMenu()`), with the items that the
/// Mac's code makes itself, plus a hidden item and items with no key.
@MainActor
private func appMenu() -> NSMenu {
    let style = StyleModel(defaults: UserDefaults(suiteName: "a931-menu") ?? .standard)
    // Card A944: the suite goes when the menus are made (the style only reads it); nothing is left on disk.
    defer { UserDefaults.standard.removePersistentDomain(forName: "a931-menu") }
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
            "Bastion",
            [
                SettingsWindowController.menuItem(style: style), item("Agents…", ""), .separator(), item("Hide Bastion", "h"), .separator(),
                item("Quit Bastion", "q"),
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

/// The pages with these ones as stubs, as before their cards built them (card A944), and these ones built.
@MainActor
private func groups(stubbing stubs: Set<SettingsPageID> = [], building ids: Set<SettingsPageID>) -> [[SettingsPage]] {
    SettingsPage.groups.map { group in
        group.map { page in
            var page = stubs.contains(page.id) ? SettingsPage(id: page.id, label: page.label, glyph: page.glyph, category: page.category) : page
            if ids.contains(page.id) { page.isBuilt = true }
            return page
        }
    }
}

@MainActor
private func sidebar(_ model: SettingsModel) -> [[SettingsPageID]] {
    model.sidebar.map { $0.map(\.id) }
}

/// Card A944. The built pages of `groups` as the sidebar must list them: in the web's groups and order, with no
/// empty group.
private func builtPages(of groups: [[SettingsPage]]) -> [[SettingsPageID]] {
    groups.map { $0.filter(\.isBuilt).map(\.id) }.filter { !$0.isEmpty }
}

/// The top of the sidebar's first section, under the search.
private let sectionsTop = SettingsMetrics.header + SettingsMetrics.sidePadding + SettingsMetrics.searchHeight + SettingsMetrics.searchBottom

/// Card A944. The middle of the section `id` in the sidebar, in points from the top of the window: the sections
/// above it, and a line with its room between two groups.
@MainActor
private func middle(of id: SettingsPageID, in model: SettingsModel) -> CGFloat? {
    var y = sectionsTop
    for (index, group) in model.sidebar.enumerated() {
        if index > 0 { y += SettingsMetrics.line + 2 * SettingsMetrics.groupLineSpacing }
        for page in group {
            if page.id == id { return y + SettingsMetrics.sectionHeight / 2 }
            y += SettingsMetrics.sectionHeight
        }
    }
    return nil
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
    #expect(SettingsPage.groups.map(\.count) == [2, 8, 7, 1])
    #expect(all.map(\.label) == [
        "Account", "Usage", "Appearance", "Theme", "Status bar", "Chat", "Editor", "Terminal", "Notifications", "Approvals", "Projects", "Agents",
        "Vault", "Voice", "Machines", "Files and logs", "Network", "Keyboard shortcuts",
    ])
    #expect(all.map(\.category) == [
        "Account", "Usage", "Appearance", "Theme", "Status bar", "Chat", "Editor", "Terminal", "Notifications", "Approvals", "Project", "Agents",
        "Vault", "Voice", "Machines", "Files", "Network", "Preferences",
    ])
    #expect(SettingsPageID.statusBar.rawValue == "statusbar")
    // Card A944: the pages that their cards built, Theme and Shortcuts among them; the others are stubs, with no row.
    let built = all.filter(\.isBuilt).map(\.id)
    #expect(built.contains(.theme) && built.contains(.shortcuts))

    let scene = try A931Scene()
    defer { scene.finish() }
    // The sidebar: the built pages, in the web's groups and order, and no group with none.
    let listed = builtPages(of: SettingsPage.groups)
    #expect(sidebar(scene.model) == listed)
    #expect(Array(listed.joined()) == SettingsPageID.allCases.filter { built.contains($0) })
    #expect(listed.last == [.shortcuts])
    #expect(scene.model.pageRows.allSatisfy { $0.page.isBuilt })
    let png = try scene.shot("a931-sidebar.png")
    // The line between the first two groups: under the first group's last page, where the web's `my-2` puts it.
    let tokens = scene.style.tokens
    let line = sectionsTop + SettingsMetrics.sectionHeight * CGFloat(listed[0].count) + SettingsMetrics.groupLineSpacing + SettingsMetrics.line / 2
    #expect(close(pixel(png, SettingsMetrics.side / 2, line), RGB.mix(tokens.line, tokens.sheet, tokens.lineAlpha).color()))
    #expect(close(pixel(png, SettingsMetrics.side / 2, line - 2), tokens.sheet.color()))

    // A page not built yet is out of the sidebar, and asking for it shows the Theme page.
    let stubbed = try A931Scene(groups: groups(stubbing: [.chat], building: []))
    defer { stubbed.finish() }
    #expect(!sidebar(stubbed.model).joined().contains(.chat))
    #expect(sidebar(stubbed.model) == builtPages(of: stubbed.model.groups))
    stubbed.model.page = .chat
    #expect(stubbed.model.current.id == .theme)
    stubbed.model.page = .shortcuts
    #expect(stubbed.model.current.id == .shortcuts)

    // Built by its card: a stub flipped to built shows in its place, with a line between groups only where a group
    // has a built page. Agents opens a group of its own unless a page beside it is built.
    let flipped = try A931Scene(groups: groups(stubbing: [.chat, .agents], building: [.chat, .agents]))
    defer { flipped.finish() }
    #expect(sidebar(flipped.model) == builtPages(of: groups(building: [.agents])))
    #expect(sidebar(flipped.model).contains { $0.contains(.agents) && Set($0).isSubset(of: [.projects, .agents, .vault, .voice, .machines, .network, .files]) })
    flipped.model.page = .chat
    #expect(flipped.model.current.id == .chat)
    let shown = try flipped.shot("a931-sidebar-chat-built.png")
    // Chat is lit, in its place: the row in front has the pressed wash, the one above it has none.
    let chat = try #require(middle(of: .chat, in: flipped.model))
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
    #expect(shortcuts.prefix(7).map(\.title) == [
        "Go to file", "Show all commands", "Open settings", "Find in files", "Go to line", "Go to symbol in file", "Show or hide the workspaces",
    ])
    #expect(keys["Go to file"] == ["⌘", "P"])
    #expect(keys["Show all commands"] == ["⇧", "⌘", "P"])
    #expect(keys["Open settings"] == ["⌘", ","])
    #expect(keys["Find in files"] == ["⇧", "⌘", "F"])
    // Card A944: the command bar's keys of card A934, with the web's words.
    #expect(keys["Go to line"] == ["⌃", "G"])
    #expect(keys["Go to symbol in file"] == ["⇧", "⌘", "O"])
    #expect(keys["Show or hide the workspaces"] == ["⇧", "⌘", "L"])
    #expect(keys["New chat"] == ["⌘", "N"])
    #expect(keys["New terminal"] == ["⌘", "T"])
    // Since #176 cmd-J toggles the terminal and Next Unread is shift-cmd-J (CONTRACTS-6.md section 8).
    #expect(keys["Next unread chat"] == ["⇧", "⌘", "J"])
    #expect(keys["Show the usage"] == ["⇧", "⌘", "U"])
    #expect(keys["Close the terminal"] == ["⌘", "W"])
    #expect(keys["Next terminal"] == ["⇧", "⌘", "]"])
    #expect(keys["Redo"] == ["⇧", "⌘", "Z"])
    #expect(keys["Quit Bastion"] == ["⌘", "Q"])
    // The keys outside the menus that the app has, with the web's words.
    #expect(keys["Send a message"] == ["Return"])
    #expect(keys["A new line in a message"] == ["⇧", "Return"])
    #expect(keys["Give a panel the whole window"] == ["Double-click its tab"])
    // No row for an item with no key, a hidden one, or a key the menus do not have.
    #expect(keys["Agents"] == nil && keys["Agents…"] == nil && keys["Archive Workspace"] == nil && keys["Secret"] == nil)
    #expect(keys["Go back"] == nil && keys["Close a tab"] == nil)
    // Card A944: one row for each item of the menus with a key (each title once), and the three keys outside them.
    var keyed = Set<String>()
    func walk(_ menu: NSMenu) {
        for item in menu.items where !item.isHidden {
            if let submenu = item.submenu {
                walk(submenu)
            } else if !item.keyEquivalent.isEmpty {
                keyed.insert(item.title)
            }
        }
    }
    walk(try #require(scene.model.appMenu()))
    #expect(Set(shortcuts.compactMap(\.menuTitle)) == keyed)
    #expect(shortcuts.count == Set(shortcuts.map(\.title)).count)
    // Card A318: and "Steer or queue, the other way" after "Send a message".
    let outside = ["Give a panel the whole window", "Send a message", "Steer or queue, the other way", "A new line in a message"]
    #expect(shortcuts.filter { $0.menuTitle == nil }.map(\.title) == outside)
    #expect(Shortcut.all(in: NSMenu()).map(\.title) == outside)
    #expect(Shortcut.all(in: nil).count == 4)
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
    // Card A944: "Go to file" first; "Go to symbol in file" (card A934's) holds the three words too.
    #expect(results.map(\.page.id) == [.shortcuts])
    #expect(results.first?.rows.map(\.label) == ["Go to file", "Go to symbol in file"])
    #expect(model.resultsNote == "2 for “Go to file”")
    #expect(try #require(model.found).isEmpty)
    _ = try scene.shot("a931-search-go-to-file.png")

    // A word of several pages: each page's rows under its name, in the sidebar's order.
    model.query = "file"
    results = try #require(model.results)
    let pages = results.map(\.page.id)
    #expect(pages == model.sidebar.joined().map(\.id).filter { pages.contains($0) })
    #expect(results.first { $0.page.id == .theme }?.rows.map(\.label) == ["Depth", "Panels"])
    #expect(results.first { $0.page.id == .shortcuts }?.rows.map(\.label) == ["Go to file", "Find in files", "Go to symbol in file"])
    #expect(results.allSatisfy { found in found.rows.allSatisfy { "\($0.label) \($0.description ?? "") \($0.keywords) \(found.page.label)".lowercased().contains("file") } })
    #expect(model.resultsNote == "\(results.reduce(0) { $0 + $1.rows.count }) for “file”")
    _ = try scene.shot("a931-search-file.png")
    // By the menu's own words, and by the page's name (card A944: on the Shortcuts page; another page may hold the
    // words too, as the Status bar's rows do "command" and "bar").
    model.query = "command bar"
    #expect(model.results?.first { $0.page.id == .shortcuts }?.rows.map(\.label) == ["Show all commands"])
    model.query = "keyboard quit"
    #expect(model.results?.first { $0.page.id == .shortcuts }?.rows.map(\.label) == ["Quit Bastion"])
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
    // Card A944: the window opens at Appearance, the web's first page, once it is built; this test is the Theme page's.
    for scene in [before, now] { scene.model.page = .theme }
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
