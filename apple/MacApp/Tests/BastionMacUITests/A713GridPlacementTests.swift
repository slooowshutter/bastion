import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A713, second round (the lead's point 5, in A714's surface): a grid of
// the host taller than the pane keeps the row of the cursor in view, and the
// banner sits over the top of the terminal, never over the row of the
// cursor. The pictures go to /tmp/A714-shots/ for the lead.

@MainActor
private func a713Surface(width: CGFloat, height: CGFloat) -> (SwiftTermSurface, NSWindow) {
    _ = NSApplication.shared
    let surface = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: width, height: height))
    let window = NSWindow(contentRect: surface.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = surface
    return (surface, window)
}

@MainActor
private func a713Parts(_ surface: SwiftTermSurface) throws -> (terminal: NSView, banner: TerminalYieldBanner) {
    let terminal = try #require(surface.subviews.first { !($0 is TerminalYieldBanner) })
    let banner = try #require(surface.subviews.compactMap { $0 as? TerminalYieldBanner }.first)
    return (terminal, banner)
}

/// A shell session with no names in it: `count` lines, the last one the
/// prompt where the cursor waits.
private func a713Session(_ count: Int) -> Data {
    let lines = (1..<count).map { index in
        index % 3 == 1 ? "$ make test" : "  test \(index) passed in 0.\(index % 10)s"
    }
    return Data((lines.joined(separator: "\r\n") + "\r\n$ ").utf8)
}

/// The top and bottom of the row `row` of the grid, in the surface.
@MainActor
private func a713RowSpan(_ terminal: NSView, row: Int, rows: Int) -> (top: CGFloat, bottom: CGFloat) {
    let cell = terminal.frame.height / (CGFloat(rows) + 0.01)
    let top = terminal.frame.maxY - CGFloat(row) * cell
    return (top, top - cell)
}

@MainActor
private func a713Shot(_ surface: SwiftTermSurface, _ name: String) throws {
    let folder = URL(fileURLWithPath: "/tmp/A714-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let bitmap = try #require(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
    surface.cacheDisplay(in: surface.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: folder.appendingPathComponent(name))
}

/// A phone's grid of 30 rows in a pane of about 12: the rows of the end of
/// the session, with the prompt, are in view; the banner is over the top.
@MainActor @Test func a713_tallGridKeepsTheCursorInView() throws {
    let (surface, window) = a713Surface(width: 720, height: 210)
    _ = window
    surface.feed(a713Session(30))
    surface.isYielded = true
    surface.takeHostSize(cols: 60, rows: 30)
    surface.feed(Data())
    let (terminal, banner) = try a713Parts(surface)
    #expect(terminal.frame.height > surface.bounds.height, "the grid is taller than the pane")
    #expect(!banner.isHidden)
    #expect(banner.frame.maxY > surface.bounds.height - 20, "the banner is at the top")
    let lines = surface.screenLines()
    let row = try #require(lines.lastIndex { $0.hasPrefix("$ ") && !$0.contains("make") })
    let span = a713RowSpan(terminal, row: row, rows: 30)
    #expect(span.bottom >= -0.5, "the row of the cursor is not below the pane")
    #expect(span.top <= banner.frame.minY + 0.5, "the row of the cursor is not under the banner")
    try a713Shot(surface, "A713-tall-grid.png")
}

/// The usual case: a phone's grid that fits the pane starts under the
/// banner, and the cursor row is clear of it.
@MainActor @Test func a713_shortGridStartsUnderTheBanner() throws {
    let (surface, window) = a713Surface(width: 720, height: 420)
    _ = window
    surface.feed(a713Session(6))
    surface.isYielded = true
    surface.takeHostSize(cols: 60, rows: 14)
    let (terminal, banner) = try a713Parts(surface)
    #expect(terminal.frame.maxY <= banner.frame.minY + 0.5, "the first row is under the banner")
    #expect(terminal.frame.minY >= 0)
    try a713Shot(surface, "A713-usual.png")
}
