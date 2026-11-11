import AppKit
import Foundation

/// The root of the repository, found from the place of this file.
let repoRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // PitwallMacUITests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // MacApp
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // the repository

let recordingsDir = repoRoot.appendingPathComponent("tests/fixtures/recordings")

/// Screenshots of the tests go here, for the review by the lead.
let shotsDir: URL = {
    let url = repoRoot.appendingPathComponent("apple/MacApp/.build/shots")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()

/// The first view under `root` (or `root` itself) with this identifier.
@MainActor
func find(_ root: NSView, _ id: String) -> NSView? {
    if root.identifier?.rawValue == id { return root }
    for child in root.subviews {
        if let hit = find(child, id) { return hit }
    }
    return nil
}

/// Every view under `root` whose identifier starts with `prefix`.
@MainActor
func findAll(_ root: NSView, prefix: String) -> [NSView] {
    var hits: [NSView] = []
    if let id = root.identifier?.rawValue, id.hasPrefix(prefix) { hits.append(root) }
    for child in root.subviews {
        hits.append(contentsOf: findAll(child, prefix: prefix))
    }
    return hits
}

/// The frame of `view` inside `root`, with y counted from the top of `root`.
@MainActor
func topFrame(_ view: NSView, in root: NSView) -> NSRect {
    let rect = view.convert(view.bounds, to: root)
    let top = root.isFlipped ? rect.minY : root.bounds.height - rect.maxY
    return NSRect(x: rect.minX, y: top, width: rect.width, height: rect.height)
}

/// Puts `view` into a window that is never shown, at `size`, and lays it out.
@MainActor
func host(_ view: NSView, size: NSSize) -> NSWindow {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = view
    view.frame = NSRect(origin: .zero, size: size)
    view.layoutSubtreeIfNeeded()
    return window
}

/// True when the two colors differ by at most `tolerance` in each of red, green and blue (0 to 255).
func close(_ a: NSColor?, _ b: NSColor, tolerance: CGFloat = 3) -> Bool {
    guard let a = a?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) * 255 <= tolerance
        && abs(a.greenComponent - b.greenComponent) * 255 <= tolerance
        && abs(a.blueComponent - b.blueComponent) * 255 <= tolerance
}

func lines(of file: String) throws -> [String] {
    try String(contentsOf: recordingsDir.appendingPathComponent(file), encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

/// Rows of a screen as text, with spaces at the end of a row and empty rows at the end removed.
func trimmed(_ rows: [String]) -> [String] {
    var out = rows.map { row -> String in
        var row = row
        while row.last == " " { row.removeLast() }
        return row
    }
    while out.last == "" { out.removeLast() }
    return out
}
