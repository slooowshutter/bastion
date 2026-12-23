import AppKit
import BastionKit
import class SwiftTerm.TerminalView
import Testing

@testable import BastionMacUI

@MainActor @Test(arguments: [false, true])
func a4575_terminalFollowsLayoutWithoutDisturbingItsSession(appOwned: Bool) throws {
    let previous = AppearanceSettings.current
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = appearance
    defer { AppearanceSettings.current = previous }
    appearance.layout = .notion
    let style = StyleModel(defaults: MemoryDefaults())
    let settings = TerminalSettings(defaults: MemoryDefaults())
    settings.set(TerminalSettings.cursor, to: "underline")
    settings.set(TerminalSettings.blink, to: "false")
    settings.set(TerminalSettings.copyOnSelect, to: "true")

    let tab: NSView
    let surface: SwiftTermSurface
    if appOwned {
        let held = DockSurfaceView(terminalID: "shell", style: style)
        held.settings = settings
        surface = SwiftTermSurface(frame: NSRect(origin: .zero, size: Theme.Metric.referenceSize))
        held.hold(surface)
        tab = held
    } else {
        let fixture = DockTerminalView(feed: Data("fixture\r\n".utf8), style: style)
        fixture.settings = settings
        surface = fixture.surface
        tab = fixture
    }
    let window = host(tab, size: NSSize(width: 640, height: 300))
    let terminal = try #require(surface.subviews.compactMap { $0 as? TerminalView }.first)
    #expect(window.makeFirstResponder(terminal))
    surface.feed(Data(String(repeating: "output\r\n", count: surface.rows + 1).utf8))
    surface.selectAll()
    let selection = try #require(surface.selectedText())
    let background = terminal.selectedTextBackgroundColor
    let foreground = terminal.selectedTextForegroundColor
    let screen = surface.screenLines()
    let history = surface.scrollbackLineCount
    #expect(history > 0)
    let frame = surface.frame
    let grid = TerminalSizeRule.Size(cols: surface.cols, rows: surface.rows)
    surface.onResize = { _, _ in Issue.record("Recoloring resized the terminal") }
    surface.onInput = { _ in Issue.record("Recoloring sent input") }
    defer {
        surface.onResize = nil
        surface.onInput = nil
    }

    @MainActor func check(cursor: RGB) {
        #expect(close(terminal.nativeBackgroundColor, style.tokens.frame.color()))
        #expect(close(terminal.nativeForegroundColor, style.tokens.text.color()))
        #expect(close(terminal.caretColor, cursor.color()))
        #expect(terminal.selectedTextBackgroundColor == background)
        #expect(terminal.selectedTextForegroundColor == foreground)
        #expect(surface.selectedText() == selection)
        #expect(surface.screenLines() == screen)
        #expect(surface.scrollbackLineCount == history)
        #expect(surface.cursor == (.underline, false))
        #expect(surface.copiesOnSelect)
        #expect(surface.frame == frame)
        #expect(surface.cols == grid.cols && surface.rows == grid.rows)
        #expect(surface.superview === tab)
        #expect(window.firstResponder === terminal)
    }

    check(cursor: style.tokens.soft)
    appearance.layout = .classic
    check(cursor: style.tokens.accent)
    appearance.layout = .notion
    check(cursor: style.tokens.soft)
    style.select("clay")
    check(cursor: style.tokens.soft)
}
