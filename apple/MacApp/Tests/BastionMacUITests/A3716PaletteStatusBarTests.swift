import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3716Connect(_ owner: DockWindowController, _ store: StatusBarSettings) -> PaletteController {
    let source = StatusBarSample(items: Fixture.statusBarItems { _ in }, settings: store)
    StatusBarPresenter.present(source, on: owner)
    owner.palette.settingsGroups = [[.statusBarPage(settings: store)]]
    owner.root.layoutSubtreeIfNeeded()
    return owner.palette
}

@MainActor private func a3716Style(_ palette: PaletteController) throws {
    palette.open(">status bar style", animated: false)
    let index = try #require(palette.items.firstIndex { $0.key == "set:statusBar.style" })
    palette.run(index)
    palette.owner?.root.layoutSubtreeIfNeeded()
    try #require(!palette.items.isEmpty && palette.items[palette.selected].checked)
}

@MainActor @Test func a3716_existingStatusRowsUseTheLiveSwitchesAndKeepTheExactGear() throws {
    let scene = try A905Scene(theme: "graphite")
    let store = StatusBarSettings(defaults: MemoryDefaults())
    let palette = a3716Connect(scene.controller, store)
    defer { palette.close(); scene.finish() }
    var messages: [String] = []
    palette.announceConfirmation = { text, _ in messages.append(text) }
    palette.open(">", animated: false)
    let rows = palette.items.filter { $0.label.hasPrefix("Status bar: ") }
    #expect(rows.count == StatusBarPageRows.all.count && Set(rows.map(\.key)).count == rows.count)
    for entry in StatusBarCatalog.entries {
        let row = try #require(rows.first { $0.key == "set:" + StatusBarSettings.itemKey(entry.id) })
        #expect(row.aside == .toggle(entry.on) && row.gear != nil)
    }
    #expect(rows.first { $0.key == "set:statusBar.style" }?.aside == .text("Classic"))
    let branch = try #require(rows.first { $0.key == "set:" + StatusBarSettings.itemKey(.branch) })
    let bar = try #require(scene.controller.root.statusBar)
    store.set(.branch, on: false)
    #expect(!bar.shown.contains { $0.item.id == .branch })
    branch.run()
    #expect(!palette.isOpen && messages == ["Status bar: Branch, On"])
    #expect(store.defaults.object(forKey: StatusBarSettings.itemKey(.branch)) == nil)
    #expect(bar.shown.contains { $0.item.id == .branch } && palette.recentCommands == [branch.key])
    branch.run()
    #expect(messages.count == 1 && store.isOn(.branch))

    var gear = ""
    palette.openSettingsPage = { page, row in gear = "\(page.rawValue)/\(row)" }
    palette.open(">status bar branch", animated: false)
    let list = try #require(palette.card?.list)
    let ax = try #require(list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(ax.accessibilityLabel() == "Status bar: Branch, On")
    let button = try #require(list.accessibilityVisibleChildren()?.first as? NSAccessibilityElement)
    #expect(button.accessibilityPerformPress() && gear == "statusbar/statusBar.item.branch")
    #expect(!ax.accessibilityPerformPress() && store.isOn(.branch) && messages.count == 1)
}

@MainActor @Test func a3716_arrowAndVoiceOverPreviewAllLooksWithoutSavingBeforeReturn() throws {
    let scene = try A905Scene(theme: "graphite")
    let store = StatusBarSettings(defaults: MemoryDefaults())
    store.style = "quiet"
    let palette = a3716Connect(scene.controller, store)
    defer { palette.close(); scene.finish() }
    let bar = try #require(scene.controller.root.statusBar)
    let mirror = StatusBarView(source: StatusBarMirror(settings: store))
    let ids = bar.shown.map { $0.item.id }
    var messages: [String] = []
    palette.announceConfirmation = { text, _ in messages.append(text) }
    try a3716Style(palette)
    let card = try #require(palette.card)
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    let options = StatusBarLooks.all.map(\.style)
    #expect(palette.items.map(\.label) == options.map(\.name))
    #expect(palette.items.compactMap(\.detail) == options.map(\.note))
    #expect(palette.items.filter(\.checked).map(\.key) == ["quiet"])
    for _ in options {
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        scene.root.layoutSubtreeIfNeeded()
        #expect(bar.look.style.id == palette.items[palette.selected].key && bar.frame.height == bar.height)
        #expect(Set(bar.shown.map { $0.item.id }) == Set(ids))
        #expect(store.defaults.string(forKey: StatusBarSettings.styleKey) == "quiet" && mirror.look.style.id == "quiet")
    }
    let rows = try #require(card.list.accessibilityRows() as? [NSAccessibilityElement])
    let index = try #require(palette.items.firstIndex { $0.key == "islands" })
    card.list.setAccessibilitySelectedRows([rows[index]])
    #expect(bar.look.style.id == "islands" && store.style == "quiet")
    #expect(palette.recentCommands.isEmpty && messages.isEmpty)
    for width in [940, 1480] {
        scene.window.setContentSize(NSSize(width: CGFloat(width), height: 780))
        scene.root.layoutSubtreeIfNeeded()
        #expect(bar.frame.width == scene.root.bounds.width && bar.frame.height == bar.height)
        Attachment.record(try scene.png(), named: "a3716-style-\(width).png")
    }
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(!palette.isOpen && store.style == "islands" && bar.look.style.id == "islands")
    #expect(messages == ["Status bar: Style, " + options[index].name] && palette.recentCommands == ["set:statusBar.style"])
    try a3716Style(palette)
    palette.setText("Classic")
    palette.runSelected()
    #expect(store.defaults.object(forKey: StatusBarSettings.styleKey) == nil && !store.isChanged)
}

@MainActor @Test func a3716_emptyFilterBackEscapeAndReopeningRestoreTheSavedStyle() throws {
    let scene = try A905Scene(theme: "cursor")
    let store = StatusBarSettings(defaults: MemoryDefaults())
    let palette = a3716Connect(scene.controller, store)
    defer { palette.close(); scene.finish() }
    let bar = try #require(scene.controller.root.statusBar)
    try a3716Style(palette)
    palette.setText("Quiet")
    #expect(bar.look.style.id == "quiet")
    let stale = try #require(palette.items.first)
    palette.setText("No such style")
    stale.focus?()
    stale.run()
    #expect(palette.items.isEmpty && bar.look.style.id == "classic")
    palette.setText("Quiet")
    #expect(bar.look.style.id == "quiet")
    palette.setText("")
    palette.move(1)
    let editor = try #require(palette.card?.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
    #expect(palette.step.isRoot && bar.look.style.id == "classic")
    try a3716Style(palette)
    palette.move(1)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen && bar.look.style.id == "classic")
    try a3716Style(palette)
    palette.move(1)
    palette.open(">", animated: false)
    #expect(bar.look.style.id == "classic" && !store.isChanged && palette.recentCommands.isEmpty)
}

@MainActor @Test func a3716_anotherWindowAnExplicitWriteOrRestoreRetiresTheOldPicker() throws {
    let scene = try A905Scene(theme: "graphite")
    let other = try Fixture.dockWindow(style: scene.style)
    let store = StatusBarSettings(defaults: MemoryDefaults())
    let first = a3716Connect(scene.controller, store)
    let second = a3716Connect(other, store)
    defer { first.close(); second.close(); scene.finish() }
    let bar = try #require(scene.controller.root.statusBar)
    try a3716Style(first)
    first.move(1)
    let stale = try #require(first.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    try a3716Style(second)
    second.setText("Meters")
    #expect(bar.look.style.id == "meters" && other.root.statusBar?.look.style.id == "meters")
    #expect(!stale.accessibilityPerformPress())
    first.move(1)
    first.runSelected()
    first.close()
    #expect(bar.look.style.id == "meters" && !store.isChanged && first.recentCommands.isEmpty)
    store.restore()
    second.runSelected()
    #expect(bar.look.style.id == "classic" && !store.isChanged && second.recentCommands.isEmpty)
    try a3716Style(second)
    second.move(1)
    store.style = "classic"
    second.runSelected()
    #expect(!store.isChanged && bar.look.style.id == "classic")
    try a3716Style(first)
    first.move(1)
    store.apply(StatusBarCatalog.presets[0])
    first.runSelected()
    #expect(bar.look.style.id == "classic" && first.recentCommands.isEmpty)
}

@MainActor @Test func a3716_hiddenBarsStayHiddenUntilExplicitlyShown() throws {
    let scene = try A905Scene(theme: "graphite")
    let store = StatusBarSettings(defaults: MemoryDefaults())
    let palette = a3716Connect(scene.controller, store)
    defer { palette.close(); scene.finish() }
    palette.open(">show the status bar", animated: false)
    palette.runSelected()
    #expect(!store.show && scene.controller.statusBar == nil)
    try a3716Style(palette)
    palette.setText("Meters")
    #expect(scene.controller.statusBar == nil && !store.show && store.style == "classic")
    palette.runSelected()
    #expect(scene.controller.statusBar == nil && store.style == "meters")
    palette.open(">show the status bar", animated: false)
    #expect(palette.items.first?.aside == .toggle(false))
    palette.runSelected()
    #expect(scene.controller.root.statusBar?.look.style.id == "meters")
    #expect(store.defaults.object(forKey: StatusBarSettings.showKey) == nil)
}
