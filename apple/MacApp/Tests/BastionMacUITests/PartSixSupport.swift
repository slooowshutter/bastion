import AppKit
import BastionKit

@testable import BastionMacUI

// Shared by the acceptance tests of the views of part 6, cards A25a to A36b.

/// The size of the body of a review's tab in these tests: 440 wide and 841
/// high, what design 15's drawer gave its body in the reference window
/// (card A921: the drawer's sizes left `Theme`; the tests keep this size).
let drawerBodySize = NSSize(width: 440, height: 841)

/// The body of a review's tab on a page for a picture: a panel on
/// `surface` with corners of 12, a border of `lineStrong`, and a head of 48
/// with the title and the small text, on the window's ground.
@MainActor
func drawerPage(title: String, meta: String, body: NSView) -> (page: NSView, size: NSSize) {
    let head: CGFloat = 48
    let size = NSSize(width: drawerBodySize.width + 16, height: drawerBodySize.height + head + 16)
    let page = TopDownView(frame: NSRect(origin: .zero, size: size))
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    let drawer = TopDownView(frame: NSRect(x: 8, y: 8, width: drawerBodySize.width, height: size.height - 16))
    drawer.wantsLayer = true
    drawer.layer?.backgroundColor = Theme.Color.surface.cgColor
    drawer.layer?.cornerRadius = 12
    drawer.layer?.borderWidth = 1
    drawer.layer?.borderColor = Theme.Color.lineStrong.cgColor
    drawer.layer?.masksToBounds = true
    page.addSubview(drawer)

    let titleField = NSTextField(labelWithString: title)
    titleField.font = Theme.Font.ui(Theme.Metric.drawerTitleSize, .semibold)
    titleField.textColor = Theme.Color.text
    let titleSize = titleField.fittingSize
    titleField.frame = NSRect(x: Theme.Metric.drawerTitleLeft, y: (head - titleSize.height) / 2, width: titleSize.width, height: titleSize.height)
    drawer.addSubview(titleField)
    let metaField = NSTextField(labelWithString: meta)
    metaField.font = Theme.Font.ui(12)
    metaField.textColor = Theme.Color.mute
    let metaSize = metaField.fittingSize
    metaField.frame = NSRect(x: titleField.frame.maxX + 10, y: (head - metaSize.height) / 2 + 1, width: metaSize.width, height: metaSize.height)
    drawer.addSubview(metaField)

    body.frame = NSRect(x: 0, y: head, width: drawerBodySize.width, height: drawerBodySize.height)
    drawer.addSubview(body)
    page.layoutSubtreeIfNeeded()
    return (page, size)
}

/// Card A921. `color` drawn over the opaque `ground`, as a picture has it:
/// the web's washes (`hover`, `hoverWash`) are white at a few percent.
func flat(_ color: NSColor, over ground: NSColor) -> NSColor {
    let alpha = color.usingColorSpace(.sRGB)?.alphaComponent ?? 1
    return Theme.mix(color.withAlphaComponent(1), ground, alpha)
}

/// A view on the black of the window, at its own size, for a picture.
@MainActor
func blackPage(_ view: NSView, size: NSSize, inset: CGFloat = 0) -> (page: NSView, size: NSSize) {
    let full = NSSize(width: size.width + 2 * inset, height: size.height + 2 * inset)
    let page = TopDownView(frame: NSRect(origin: .zero, size: full))
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    view.frame = NSRect(x: inset, y: inset, width: size.width, height: size.height)
    page.addSubview(view)
    page.layoutSubtreeIfNeeded()
    return (page, full)
}

/// Writes a picture for the review of the lead and returns it.
@MainActor
@discardableResult
func shoot(_ page: NSView, size: NSSize, as name: String) throws -> Data {
    let png = try Snapshotter.png(of: page, size: size)
    try png.write(to: shotsDir.appendingPathComponent(name))
    return png
}

/// A key event for `handleKey`: the key of `characters` (for example "f")
/// with these modifier keys.
func keyEvent(_ characters: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16 = 0) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
}

/// The key code of Escape, of Return and of the arrow keys.
let escapeKey: UInt16 = 53
let returnKeyCode: UInt16 = 36

/// True when the control with this identifier is shown and can be clicked.
@MainActor
func isOn(_ root: NSView, _ id: String) -> Bool {
    isShown(root, id) && (find(root, id) as? NSControl)?.isEnabled == true
}

/// The menu of the control with this identifier: of a pop up button, or of
/// a button that opens its `menu`.
@MainActor
func menuOf(_ root: NSView, _ id: String) -> NSMenu? {
    let view = find(root, id)
    return (view as? NSPopUpButton)?.menu ?? view?.menu
}

/// The items of a menu that are choices: those with a `String` as their
/// `representedObject`, by that string.
@MainActor
func choiceItems(_ menu: NSMenu?) -> [(id: String, item: NSMenuItem)] {
    (menu?.items ?? []).compactMap { item in (item.representedObject as? String).map { ($0, item) } }
}

/// Picks the item of a menu whose `representedObject` is `id`, as a click does.
@MainActor
func pickItem(_ menu: NSMenu?, _ id: String) -> Bool {
    guard let menu, let index = menu.items.firstIndex(where: { $0.representedObject as? String == id }), menu.items[index].isEnabled else { return false }
    menu.performActionForItem(at: index)
    return true
}

/// The text color of the label with this identifier.
@MainActor
func textColor(_ root: NSView, _ id: String) -> NSColor? {
    (find(root, id) as? NSTextField)?.textColor
}

/// How many pixels of `png` are opaque and within `tolerance` (0 to 255,
/// in each channel) of `color`. Every second pixel in both directions is
/// looked at.
func pixelCount(in png: Data, near color: NSColor, tolerance: Int = 6) -> Int {
    guard let bitmap = NSBitmapImageRep(data: png), let data = bitmap.bitmapData, bitmap.bitsPerPixel == 32, !bitmap.isPlanar, let want = color.usingColorSpace(.sRGB) else { return 0 }
    let alphaFirst = bitmap.bitmapFormat.contains(.alphaFirst)
    let target = [Int((want.redComponent * 255).rounded()), Int((want.greenComponent * 255).rounded()), Int((want.blueComponent * 255).rounded())]
    var count = 0
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
        let row = data + y * bitmap.bytesPerRow
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            let pixel = row + x * 4
            let first = alphaFirst ? 1 : 0
            guard Int(alphaFirst ? pixel[0] : pixel[3]) > 250 else { continue }
            if abs(Int(pixel[first]) - target[0]) <= tolerance, abs(Int(pixel[first + 1]) - target[1]) <= tolerance, abs(Int(pixel[first + 2]) - target[2]) <= tolerance { count += 1 }
        }
    }
    return count
}
