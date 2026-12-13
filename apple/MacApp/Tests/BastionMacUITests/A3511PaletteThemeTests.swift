import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3511Settings(_ scene: A905Scene) -> SettingsWindowController {
    let settings = SettingsWindowController(style: scene.style, drawsLights: true)
    settings.model.appMenu = { NSMenu() }
    scene.controller.palette.openSettingsPage = { [weak settings] page, row in
        settings?.model.show(page: page, row: row)
    }
    return settings
}

@MainActor @Test func a3511_clickingSimilarTabSettingsOpensTheExactRowWithoutChoosingIt() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let settings = a3511Settings(scene)
    let original = scene.style.settings
    for id in ["theme.tabLine", "theme.tabs", "theme.tabBar"] {
        settings.model.query = "unrelated search"
        palette.open(">tab", animated: false)
        let index = try #require(palette.items.firstIndex { $0.key == "set:\(id)" })
        let list = try #require(palette.card?.list)
        palette.hover(index)
        list.showSelected()
        let rect = try #require(list.rect(ofRow: index))
        let x = rect.maxX - Theme.Bar.rowPaddingX + Theme.Bar.gearOverlap - Theme.Bar.gear / 2
        try A905Pointer(window: scene.window).click(at: CGPoint(x: x, y: rect.midY), in: list)
        #expect(!palette.isOpen && settings.model.query.isEmpty)
        #expect(settings.model.current.id == .theme && settings.model.flash == id)
        #expect(scene.style.settings == original && palette.recentCommands.isEmpty)
    }
    #expect(settings.window?.isVisible == false)
}

@MainActor @Test func a3511_hiddenThemeRowStaysUsableAfterTheHighlightUntilLeaving() async throws {
    let scene = try A905Scene(theme: "cursor")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let settings = a3511Settings(scene)
    let model = settings.model
    let original = scene.style.settings
    #expect(model.tokens.split == .line && !model.rows.contains { $0.field == .gap || $0.field == .radius })
    model.flashTime = .zero
    palette.open(">corners", animated: false)
    let open = try #require(palette.items.first { $0.key == "set:theme.radius" }?.gear)
    open()
    #expect(model.page == .theme && model.flash == "theme.radius")
    try await a35Until("Highlight finished") { model.flash == nil }
    #expect(model.rows.contains { $0.field == .radius } && !model.rows.contains { $0.field == .gap })
    #expect(scene.style.settings == original)
    model.page = .chat
    model.page = .theme
    #expect(!model.rows.contains { $0.field == .radius })
}

@MainActor @Test func a3511_accessibleGearFollowsSelectionAndCancelsPreviewWithoutChangingReturn() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let settings = a3511Settings(scene)
    let original = scene.style.settings
    palette.open(">color theme", animated: false)
    let list = try #require(palette.card?.list)
    let first = try #require(list.accessibilityChildren()?.first as? NSAccessibilityElement)
    #expect(first.accessibilityRole() == .button && first.accessibilityLabel() == "Open Theme: Color theme in Settings")
    palette.runSelected()
    palette.move(1)
    #expect(scene.style.settings.themeID != original.themeID && !first.accessibilityPerformPress())
    palette.back()
    #expect(scene.style.settings == original)
    palette.setText(">quiet text")
    let index = try #require(palette.items.firstIndex { $0.key == "set:theme.color.soft" })
    palette.hover(index)
    let current = try #require(list.accessibilityChildren()?.first as? NSAccessibilityElement)
    #expect(current.accessibilityLabel() == "Open Theme: Quiet text in Settings")
    #expect(current.accessibilityPerformPress())
    #expect(settings.model.page == .theme && settings.model.flash == "theme.color.soft")
    #expect(!palette.isOpen && scene.style.settings == original && !current.accessibilityPerformPress())
    palette.open(">send with", animated: false)
    let gear = try #require(palette.items.first { $0.label == "Chat: Send with" }?.gear)
    gear()
    #expect(!palette.isOpen && settings.model.page == .chat && settings.model.flash == "chat.send")
}

@MainActor private func a3511Scrolled(_ view: NSView) -> Bool {
    if let scroll = view as? NSScrollView, scroll.contentView.bounds.minY > 0,
       let document = scroll.documentView, scroll.contentView.bounds.maxY >= document.bounds.maxY { return true }
    return view.subviews.contains { a3511Scrolled($0) }
}

@MainActor @Test func a3511_lastCodeColorScrollsIntoViewUnderThePreview() async throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let settings = a3511Settings(scene)
    let target = try #require(ThemeRow.code.last)
    palette.open(">theme", animated: false)
    let gear = try #require(palette.items.first { $0.key == "set:\(target.id)" }?.gear)
    gear()
    #expect(settings.model.flash == target.id && settings.model.current.id == .theme)
    let root = try #require(settings.window?.contentView)
    try await a35Until("Last code color in view") {
        root.layoutSubtreeIfNeeded()
        return a3511Scrolled(root)
    }
    Attachment.record(try settings.picture(), named: "a3511-theme-row.png")
    #expect(settings.window?.isVisible == false && !palette.isOpen)
}
