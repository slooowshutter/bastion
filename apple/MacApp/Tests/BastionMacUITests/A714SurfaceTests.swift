import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A714: the Mac's terminal as one of two viewers (CONTRACTS-7.md 11.4).
// No window is shown on the screen and no engine runs.

/// What a surface told its owner.
@MainActor
private final class Calls {
    var resizes: [TerminalSizeRule.Size] = []
    var used = 0
    var input: [Data] = []

    init(_ surface: SwiftTermSurface) {
        surface.onResize = { [self] cols, rows in resizes.append(.init(cols: cols, rows: rows)) }
        surface.onOwnerUsed = { [self] in used += 1 }
        surface.onInput = { [self] bytes in input.append(bytes) }
    }
}

@MainActor
private func makeSurface(width: CGFloat = 900, height: CGFloat = 600) -> SwiftTermSurface {
    _ = NSApplication.shared
    return SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: width, height: height))
}

/// The main queue gets SwiftTerm's late repeats of a size.
@MainActor
private func letTheQueueRun() async {
    for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(20)) }
}

/// A surface in a window that is never shown, with the terminal in focus.
@MainActor
private func focused(_ surface: SwiftTermSurface) -> NSWindow {
    let window = NSWindow(
        contentRect: surface.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = surface
    window.makeFirstResponder(surface.subviews.first { !($0 is TerminalYieldBanner) })
    return window
}

@MainActor
private func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
}

@MainActor
private func click(at point: NSPoint, in window: NSWindow) -> NSEvent {
    NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

private func size(_ cols: Int, _ rows: Int) -> TerminalSizeRule.Size {
    TerminalSizeRule.Size(cols: cols, rows: rows)
}

@MainActor @Test func a714_appResizeIsNotAFrameChange() async {
    let surface = makeSurface()
    let calls = Calls(surface)
    surface.reset(cols: 80, rows: 24)
    surface.fit()
    await letTheQueueRun()
    calls.resizes.removeAll()
    let fitted = surface.fittedSize

    // The app takes the size of the host: the grid changes, nothing is told.
    surface.takeHostSize(cols: 60, rows: 20)
    await letTheQueueRun()
    #expect(surface.cols == 60 && surface.rows == 20)
    #expect(calls.resizes.isEmpty, "the app's own resize reached onResize: \(calls.resizes)")
    #expect(surface.fittedSize == fitted, "the size that the frame fits changed")

    // A reset takes the size of the host too.
    surface.reset(cols: 100, rows: 30)
    await letTheQueueRun()
    #expect(surface.cols == 100 && surface.rows == 30)
    #expect(calls.resizes.isEmpty, "a reset reached onResize: \(calls.resizes)")

    // The owner changes the frame: that one is told, with the new grid.
    surface.setFrameSize(NSSize(width: 700, height: 500))
    await letTheQueueRun()
    #expect(calls.resizes == [size(surface.cols, surface.rows)])
    #expect(surface.cols != 100 || surface.rows != 30)
}

@MainActor @Test func a714_aFrameChangeWhileShowingTheHostSizeIsTold() async {
    let surface = makeSurface()
    let calls = Calls(surface)
    surface.reset(cols: 80, rows: 24)
    surface.fit()
    await letTheQueueRun()
    let frameGrid = size(surface.cols, surface.rows)
    surface.takeHostSize(cols: 60, rows: 20)
    await letTheQueueRun()
    calls.resizes.removeAll()

    // The same frame again does not change the frame. A real change does,
    // and it is told even when its grid is the one that the frame had.
    surface.setFrameSize(NSSize(width: 901, height: 601))
    await letTheQueueRun()
    #expect(calls.resizes == [frameGrid])
    #expect(surface.cols == frameGrid.cols && surface.rows == frameGrid.rows)
    #expect(surface.fittedSize == frameGrid)

    // The host's size is the grid of the frame, and the frame changes by a
    // few points that keep that grid: still told, once.
    surface.takeHostSize(cols: frameGrid.cols, rows: frameGrid.rows)
    calls.resizes.removeAll()
    surface.setFrameSize(NSSize(width: 902, height: 602))
    await letTheQueueRun()
    #expect(calls.resizes == [frameGrid])
}

@MainActor @Test func a714_theHostSizeIsExactAndKeepsContentAndModes() async {
    let surface = makeSurface()
    let calls = Calls(surface)
    surface.reset(cols: 80, rows: 24)
    surface.feed(Data("hello\r\nworld\u{1b}[?2004h".utf8))
    await letTheQueueRun()
    for (cols, rows) in [(40, 10), (60, 20), (120, 50), (20, 5), (80, 24)] {
        surface.takeHostSize(cols: cols, rows: rows)
        await letTheQueueRun()
        #expect(surface.cols == cols && surface.rows == rows, "asked \(cols)x\(rows), got \(surface.cols)x\(surface.rows)")
    }
    #expect(calls.resizes.isEmpty)
    #expect(surface.screenLines().first == "hello")
    #expect(surface.screenLines().dropFirst().first == "world")
    // Bracketed paste is a mode of the program: it survives the resizes.
    surface.paste("x")
    #expect(calls.input.last == Data("\u{1b}[200~x\u{1b}[201~".utf8))

    // Wrap off is a mode too, and a soft reset would turn it on again.
    surface.feed(Data("\u{1b}[?7l".utf8))
    surface.takeHostSize(cols: 20, rows: 5)
    surface.feed(Data("\u{1b}[H\u{1b}[2J\(String(repeating: "x", count: 30))".utf8))
    #expect(surface.screenLines().first == String(repeating: "x", count: 20))
    #expect(surface.screenLines().dropFirst().first == "", "the line wrapped: the mode was lost")
}

@MainActor @Test func a714_bannerClickFits() throws {
    let surface = makeSurface()
    let calls = Calls(surface)
    let window = focused(surface)
    let banner = try #require(surface.subviews.compactMap { $0 as? TerminalYieldBanner }.first)
    #expect(banner.isHidden, "a terminal that nobody else sized shows no banner")
    #expect(surface.isYielded == false)

    surface.isYielded = true
    #expect(!banner.isHidden)
    #expect(banner.accessibilityLabel() == "Sized by another device. Click to fit.")
    #expect(banner.accessibilityRole() == .button)
    #expect(surface.frame.contains(banner.frame))

    // The whole banner is the click target, not only its text.
    let corner = NSPoint(x: banner.frame.minX + 2, y: banner.frame.minY + 2)
    let hit = surface.hitTest(surface.superview?.convert(corner, from: surface) ?? corner)
    #expect(hit === banner)
    banner.mouseDown(with: click(at: corner, in: window))
    #expect(calls.used == 1, "one click on the banner is one use")
    #expect(calls.resizes.isEmpty && calls.input.isEmpty)

    surface.isYielded = false
    #expect(banner.isHidden)
}

@MainActor @Test func a714_theOwnerTypingAndClickingIsReported() throws {
    let surface = makeSurface()
    let calls = Calls(surface)
    let window = focused(surface)

    #expect(surface.handleKeyDown(key("a", code: 0, in: window)) == false)
    #expect(calls.used == 1, "a key typed into the terminal")
    #expect(surface.handleKeyDown(key("c", code: 8, modifiers: .command, in: window)) == false)
    #expect(calls.used == 1, "a menu shortcut is not use of the terminal")
    #expect(surface.handleKeyDown(key("v", code: 9, modifiers: .command, in: window)) == false)
    #expect(calls.used == 2, "a paste with the keys")
    // Shift+Return is a key that the surface handles itself: it counts too.
    #expect(surface.handleKeyDown(key("\r", code: 36, modifiers: .shift, in: window)) == true)
    #expect(calls.used == 3)
    #expect(calls.input.last == SpecialKeys.shiftEnter)

    surface.paste("text")
    #expect(calls.used == 4, "a paste of the app")

    let terminal = try #require(surface.subviews.first { !($0 is TerminalYieldBanner) })
    terminal.mouseDown(with: click(at: NSPoint(x: 50, y: 50), in: window))
    #expect(calls.used == 5, "a click into the terminal")
    surface.mouseDown(with: click(at: NSPoint(x: 50, y: 50), in: window))
    #expect(calls.used == 6, "a click on the area around the terminal")

    // A key while another view has the focus is not for this terminal.
    window.makeFirstResponder(nil)
    #expect(surface.handleKeyDown(key("a", code: 0, in: window)) == false)
    #expect(calls.used == 6)
}

@MainActor @Test func a714_withNoSecondViewerNothingIsDifferent() async {
    let surface = makeSurface()
    let calls = Calls(surface)
    let banner = surface.subviews.compactMap { $0 as? TerminalYieldBanner }.first
    #expect(banner?.isHidden == true)

    // A reset, then the fit after the snapshot: one report of the frame's grid.
    surface.reset(cols: 80, rows: 24)
    #expect(surface.cols == 80 && surface.rows == 24)
    surface.fit()
    await letTheQueueRun()
    let grid = size(surface.cols, surface.rows)
    #expect(calls.resizes == [grid], "fit after a reset tells the grid of the frame once")
    #expect(surface.fittedSize == grid)

    // A change of the frame is told, as before.
    surface.setFrameSize(NSSize(width: 700, height: 500))
    await letTheQueueRun()
    #expect(calls.resizes.count == 2)
    #expect(calls.resizes.last == size(surface.cols, surface.rows))
    #expect(surface.cols < grid.cols && surface.rows < grid.rows)

    // The terminal fills its surface, and draws what it is fed.
    surface.feed(Data("abc".utf8))
    #expect(surface.screenLines().first == "abc")
    #expect(surface.subviews.first { !($0 is TerminalYieldBanner) }?.frame == surface.bounds)
}

/// A paste that holds an escape cannot end the bracketed paste itself: the
/// escape is dropped, as on the iPhone (`PhoneTerminalModel.pasted`).
@MainActor @Test func bug_aPasteCannotEndItsOwnBracket() async {
    let surface = makeSurface()
    let calls = Calls(surface)
    surface.reset(cols: 80, rows: 24)
    surface.feed(Data("\u{1b}[?2004h".utf8))
    await letTheQueueRun()
    surface.paste("a\u{1b}[201~b")
    #expect(calls.input.last == Data("\u{1b}[200~a[201~b\u{1b}[201~".utf8))
}
