import AppKit
import PitwallKit

@testable import PitwallMacUI

// Shared by the acceptance tests of the chat views, cards A19 to A22.

let chatTimeZone = TimeZone(identifier: "UTC") ?? .gmt
let chatLocale = Locale(identifier: "en_US_POSIX")

/// The rows of a sample chat, as the tests of card A18 pin them.
func chatRows(_ state: ChatState) -> [ChatRow] {
    ChatRows.make(state, timeZone: chatTimeZone, locale: chatLocale)
}

/// The machine of the reference chat.
let homeMac = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80")

/// Collects the actions of a view.
@MainActor
final class Seen<Action> {
    var actions: [Action] = []
}

/// A view whose y grows downwards, to stack views for a screenshot.
final class TopDownView: NSView {
    override var isFlipped: Bool { true }
}

/// Every text that is shown under `root`: of labels, text views and button
/// titles, one for each line.
@MainActor
func shownText(_ root: NSView?) -> String {
    guard let root, !root.isHidden else { return "" }
    var parts: [String] = []
    switch root {
    case let view as NSTextView: parts.append(view.string)
    case let field as NSTextField: parts.append(field.stringValue)
    case let button as NSButton: parts.append(button.title)
    default: break
    }
    for child in root.subviews {
        parts.append(shownText(child))
    }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n")
}

/// True when the view with this identifier is under `root` and neither it
/// nor a view above it is hidden.
@MainActor
func isShown(_ root: NSView, _ id: String) -> Bool {
    guard let view = find(root, id) else { return false }
    return !view.isHiddenOrHasHiddenAncestor
}

/// The labels of one line under `root` that are too narrow for their text
/// and do not say that they cut it with "…". (A label needs its
/// `fittingSize`: its `intrinsicContentSize` is some points too narrow.)
@MainActor
func cutLabels(_ root: NSView) -> [String] {
    guard !root.isHidden else { return [] }
    var out: [String] = []
    if let field = root as? NSTextField, let cell = field.cell, !field.isEditable, !cell.wraps, !field.stringValue.isEmpty {
        let cuts = [NSLineBreakMode.byTruncatingTail, .byTruncatingHead, .byTruncatingMiddle].contains(field.lineBreakMode)
        if !cuts, !cell.expansionFrame(withFrame: field.bounds, in: field).isEmpty { out.append(field.stringValue) }
    }
    for child in root.subviews {
        out.append(contentsOf: cutLabels(child))
    }
    return out
}

/// True when the label with this identifier does not show its whole text
/// (it ends in "…", or it is clipped).
@MainActor
func isCut(_ root: NSView, _ id: String) -> Bool {
    guard let field = find(root, id) as? NSTextField, let cell = field.cell else { return true }
    return !cell.expansionFrame(withFrame: field.bounds, in: field).isEmpty
}

/// The views under `root` that reach out of their parent by more than one
/// point. The content of a scroll view is not counted: it is larger than
/// what shows of it. The inside of a button, a label, a text view, an image
/// view and a spinner is not looked at: AppKit lays it out.
@MainActor
func strays(_ root: NSView) -> [String] {
    guard !root.isHidden else { return [] }
    if root is NSButton || root is NSTextField || root is NSTextView || root is NSImageView || root is NSProgressIndicator { return [] }
    var out: [String] = []
    let scrolls = root is NSScrollView || root is NSClipView
    for child in root.subviews where !child.isHidden {
        let name = String(describing: Swift.type(of: child))
        if name.hasPrefix("_") || child is NSScroller { continue }
        if !scrolls, !root.bounds.insetBy(dx: -1, dy: -1).contains(child.frame) {
            out.append("\(child.identifier?.rawValue ?? name) \(child.frame) in \(root.identifier?.rawValue ?? String(describing: Swift.type(of: root))) \(root.bounds)")
        }
        out.append(contentsOf: strays(child))
    }
    return out
}

/// The smallest rectangle, in points from the top left, around every pixel
/// of `png` that is opaque and stands more than `threshold` (0 to 255) from
/// `background` in a channel. On black (design 15's window) that is text,
/// icons and borders, but not `surface` and not `raised`. Card A921: a
/// picture on a theme's ground passes that ground (`Theme.Color.bg`).
/// `nil` when there is none. Pixels at or right of `maxX` are not looked at.
func inkBounds(of png: Data, maxX: CGFloat = .infinity, threshold: Int = 24, scale: CGFloat = 2, background: NSColor = .black) -> NSRect? {
    guard let bitmap = NSBitmapImageRep(data: png), let data = bitmap.bitmapData, bitmap.bitsPerPixel == 32, !bitmap.isPlanar else { return nil }
    let back = background.usingColorSpace(.sRGB) ?? .black
    let ground = [back.redComponent, back.greenComponent, back.blueComponent].map { Int(($0 * 255).rounded()) }
    let alphaFirst = bitmap.bitmapFormat.contains(.alphaFirst)
    let wide = min(bitmap.pixelsWide, maxX == .infinity ? bitmap.pixelsWide : Int(maxX * scale))
    var minX = Int.max, minY = Int.max, maxSeenX = -1, maxSeenY = -1
    for y in 0..<bitmap.pixelsHigh {
        let row = data + y * bitmap.bytesPerRow
        for x in 0..<wide {
            let pixel = row + x * 4
            let alpha = Int(alphaFirst ? pixel[0] : pixel[3])
            let first = alphaFirst ? 1 : 0
            guard alpha > 250,
                abs(Int(pixel[first]) - ground[0]) > threshold || abs(Int(pixel[first + 1]) - ground[1]) > threshold
                    || abs(Int(pixel[first + 2]) - ground[2]) > threshold
            else { continue }
            minX = min(minX, x)
            maxSeenX = max(maxSeenX, x)
            minY = min(minY, y)
            maxSeenY = max(maxSeenY, y)
        }
    }
    guard maxSeenX >= 0 else { return nil }
    return NSRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxSeenX - minX + 1) / scale, height: CGFloat(maxSeenY - minY + 1) / scale)
}

/// A pasteboard of its own for one test.
@MainActor
func testPasteboard(_ name: String) -> NSPasteboard {
    let board = NSPasteboard(name: NSPasteboard.Name("pitwall.test.\(name)"))
    board.clearContents()
    return board
}

/// A row of the kind that the test asks for, by its ID.
func row(_ rows: [ChatRow], _ id: String) -> ChatRow? {
    rows.first { $0.id == id }
}
