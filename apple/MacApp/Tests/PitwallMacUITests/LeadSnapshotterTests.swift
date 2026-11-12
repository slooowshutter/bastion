import AppKit
@testable import PitwallMacUI
import Testing

/// `Snapshotter.color` gives back the color that a view drew. Card A29 found a
/// dark gray read about 5/255 too bright: `colorAt` tagged the PNG bytes as
/// Generic RGB before the change to sRGB.
@MainActor @Test func lead_snapshotterReadsBackTheColorThatWasDrawn() throws {
    _ = NSApplication.shared
    let view = NSView()
    view.wantsLayer = true
    let drawn = NSColor(srgbRed: 19 / 255, green: 20 / 255, blue: 23 / 255, alpha: 1)
    view.layer?.backgroundColor = drawn.cgColor
    let png = try Snapshotter.png(of: view, size: NSSize(width: 10, height: 10))
    let read = try #require(Snapshotter.color(in: png, at: NSPoint(x: 5, y: 5)))
    #expect(abs(read.redComponent - drawn.redComponent) < 0.5 / 255)
    #expect(abs(read.greenComponent - drawn.greenComponent) < 0.5 / 255)
    #expect(abs(read.blueComponent - drawn.blueComponent) < 0.5 / 255)
    #expect(read.alphaComponent == 1)
    #expect(Snapshotter.color(in: png, at: NSPoint(x: 10, y: 5)) == nil)
}
