import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A956: the command bar lists every built Settings page's rows
// as "Category: Label", read from the pages themselves (`SettingsModel.pageRows`),
// so a page built later shows with no change to the bar. Its fuzzy match reads
// the label, the category and the row's keywords; a row that is also a command
// shows once, as the command; choosing a row opens Settings at its page. The
// opener is recorded here: no Settings window comes on the screen.

/// The Machines page as its card will build it, in a private group: two machines and "Add a machine…".
private let a956Machines = SettingsPage(
    id: .machines, label: "Machines", glyph: .laptop, category: "Machines",
    rows: { _ in
        [
            SettingsPage.Row(id: "machines.home", label: "Home Mac", description: "This Mac, where the Local engine runs", keywords: "local engine"),
            SettingsPage.Row(id: "machines.studio", label: "Studio", description: "Connected over Tailscale", keywords: "remote tailnet"),
            SettingsPage.Row(id: "machines.add", label: "Add a machine…"),
        ]
    },
    view: { _ in AnyView(EmptyView()) }, results: { _, _ in AnyView(EmptyView()) })

/// The groups of the Settings window with the Machines page built.
private let a956Groups = SettingsPage.groups.map { group in group.map { $0.id == .machines ? a956Machines : $0 } }

@MainActor
private func a956Open(_ palette: PaletteController, _ text: String) -> [PaletteItem] {
    palette.open(text, animated: false)
    return palette.items
}

@MainActor @Test func a956_theBarListsEveryBuiltPagesRowsAsCategoryLabel() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    let labels = a956Open(palette, ">").map(\.label)
    // Every row of every built page, read from the pages, as "Category: Label".
    let source = SettingsModel(style: scene.style).pageRows.filter { $0.page.id != .theme }
    #expect(source.count > 20)
    for (page, row) in source { #expect(labels.contains("\(page.category): \(row.label)"), "\(page.category): \(row.label)") }
    #expect(labels.contains("Chat: Send with") && labels.contains("Terminal: Font size") && labels.contains("Terminal: Blinking cursor"))
    // Theme's rows stay as they are: each once, with its value at the right.
    for row in ThemeRow.all { #expect(labels.filter { $0 == "Theme: \(row.label)" }.count == 1, "\(row.label)") }
    #expect(palette.items.first { $0.label == "Theme: Line under tabs" }?.aside == .toggle(true))
    // A page not built yet lists nothing; every built page's rows show, whichever pages are built (card A955c: a page
    // built by another card, as Approvals, needs no change here).
    let built = Set(source.map(\.page.category))
    for page in SettingsPage.groups.joined() where !page.isBuilt && !built.contains(page.category) {
        #expect(!labels.contains { $0.hasPrefix("\(page.category): ") }, "\(page.category)")
    }
    palette.close()

    // The search reads the label, the category and the keywords, as the window's search does.
    #expect(a956Open(palette, ">send with").first?.label == "Chat: Send with")
    #expect(a956Open(palette, ">enter").contains { $0.label == "Chat: Send with" }, "a keyword of the row")
    #expect(a956Open(palette, ">terminal").contains { $0.label == "Terminal: Blinking cursor" }, "the category")
    palette.close()
}

@MainActor @Test func a956_aPageBuiltLaterShowsWithNoChangeToTheBar() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    #expect(!a956Open(palette, ">").contains { $0.label == "Machines: Home Mac" })
    palette.close()
    // The Settings window's groups with one more page built: the bar lists its rows at once.
    palette.settingsGroups = a956Groups
    let labels = a956Open(palette, ">").map(\.label)
    #expect(labels.contains("Machines: Home Mac") && labels.contains("Machines: Studio"))
    #expect(labels == labels.sorted { $0.localizedCompare($1) == .orderedAscending }, "by name, as every command")
    palette.close()
    #expect(a956Open(palette, ">machines").contains { $0.label == "Machines: Studio" }, "its category")
    #expect(a956Open(palette, ">tailnet").map(\.label) == ["Machines: Studio"], "its keywords")
    palette.close()
}

@MainActor @Test func a956_choosingARowOpensSettingsAtItsPage() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    palette.settingsGroups = a956Groups
    var opened: [String] = []
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue) \(row)") }

    let home = try #require(a956Open(palette, ">home mac").first { $0.label == "Machines: Home Mac" })
    #expect(home.gear != nil && home.aside == nil)
    home.run()
    #expect(!palette.isOpen && opened == ["machines machines.home"])
    let send = try #require(a956Open(palette, ">send with").first { $0.label == "Chat: Send with" })
    let gear = try #require(send.gear)
    gear()
    #expect(!palette.isOpen && opened.last == "chat chat.send", "the gear opens it too")
    // No Settings window was made for it.
    #expect(!NSApp.windows.contains { $0.windowController is SettingsWindowController && $0.isVisible })
}

@MainActor @Test func a956_aRowThatIsAlsoACommandShowsOnce() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    palette.settingsGroups = a956Groups
    var added = 0
    scene.controller.paletteActions.addMachine = .init(run: { added += 1 })
    var opened: [String] = []
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue) \(row)") }
    let all = a956Open(palette, ">")
    #expect(all.filter { $0.label == "Machines: Add a machine…" }.count == 1)
    let found = a956Open(palette, ">add a machine").filter { $0.label == "Machines: Add a machine…" }
    #expect(found.count == 1 && found.first?.key == "machines.add", "the command wins")
    found.first?.run()
    #expect(added == 1 && opened.isEmpty)
}
