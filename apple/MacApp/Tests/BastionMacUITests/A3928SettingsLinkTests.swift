import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@Test func a3928_rowHasThreeCrestsOrAStillRingThenClears() {
    let pulse = ShowLinkRing(moves: true)
    #expect(pulse.duration == .milliseconds(3400))
    let frames = (0...6).map { pulse.light(after: pulse.duration * $0 / 6) }
    #expect(frames.map { ($0.edge * 100).rounded() } == [0, 100, 45, 100, 45, 100, 0])
    #expect(frames.map { ($0.wash * 100).rounded() } == [0, 10, 4, 10, 4, 10, 0])
    let still = ShowLinkRing(moves: false)
    #expect(still.duration == .milliseconds(2400))
    let expected = ShowLinkRing.Light(edge: 1, wash: 0.08)
    #expect(still.light(after: .zero) == expected)
    #expect(still.light(after: still.duration - .milliseconds(1)) == expected)
    #expect(still.light(after: still.duration) == ShowLinkRing.Light(edge: 0, wash: 0))
}

@MainActor @Test func a3928_linkVisitOwnsTheScrollAndRegularPaletteVisitsKeepTheirWash() async throws {
    _ = NSApplication.shared
    let suite = "a3928-" + BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    style.select("graphite")
    let window = SettingsWindowController(style: style)
    let model = window.model
    let row = "terminal.cursor"
    model.flashTime = .zero
    model.show(page: .terminal, row: row)
    #expect(model.linkRing == nil && model.flash == row)
    model.show(page: .terminal, row: row, ring: ShowLinkRing(moves: false))
    let visit = model.flashes
    model.show(page: .terminal, row: row, ring: ShowLinkRing(moves: false))
    #expect(model.flashes > visit)
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.flash == row && model.linkRing?.moves == false)
    model.query = "color"
    #expect(model.linkRing == nil && model.flash == nil)
    model.show(page: .terminal, row: row, ring: ShowLinkRing(moves: true))
    model.page = .chat
    #expect(model.linkRing == nil && model.flash == nil)
    model.show(page: .chat, row: "chat.send", ring: ShowLinkRing(moves: false))
    window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    #expect(model.linkRing == nil && model.flash == nil)
    #expect(window.window?.isVisible == false)
}

@MainActor @Test func a3928_rowUsesTheCurrentThemeAccentWithoutMovingTheControl() async throws {
    _ = NSApplication.shared
    let suite = "a3928-" + BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    let window = SettingsWindowController(style: style)
    let model = window.model
    let content = try #require(window.window?.contentView)
    model.show(page: .chat, row: nil)
    for theme in ["graphite", "clay"] {
        style.select(theme)
        try await Task.sleep(for: .milliseconds(50))
        content.layoutSubtreeIfNeeded()
        let normal = try window.picture()
        let color = style.tokens.accent.color()
        model.show(page: .chat, row: "chat.send", ring: ShowLinkRing(moves: false))
        try await Task.sleep(for: .milliseconds(100))
        content.layoutSubtreeIfNeeded()
        let lit = try window.picture()
        Attachment.record(lit, named: "a3928-linked-\(theme).png")
        #expect(pixelCount(in: lit, near: color) > pixelCount(in: normal, near: color))
        model.endLink()
    }
    #expect(window.window?.isVisible == false)
}
