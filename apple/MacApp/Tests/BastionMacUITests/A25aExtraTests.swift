import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A25a: the parts of the drawer that the acceptance
// tests do not reach. The rules are in the doc comments of
// `Review/FilesDrawerView.swift`.

/// A color read back from a layer, for the translucent washes that `close`
/// cannot compare (it wants a full alpha).
private func layerColor(_ view: NSView) -> NSColor? {
    guard let layer = view.layer, let color = layer.backgroundColor else { return nil }
    return NSColor(cgColor: color)?.usingColorSpace(.sRGB)
}

@MainActor @Test func a25a_aNewModelWithTheSameRowsKeepsTheScrollPlace() throws {
    let rows = (0..<400).map { FileTreeRow(id: "src/file\($0).rs", kind: .file, name: "file\($0).rs", depth: 0) }
    var model = FilesDrawerModel()
    model.rows = rows
    let view = FilesDrawerView(model: model)
    _ = host(view, size: drawerBodySize)
    view.layoutSubtreeIfNeeded()

    let table = try #require(find(view, FilesID.table) as? NSTableView)
    let scroll = try #require(table.enclosingScrollView)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 500))
    scroll.reflectScrolledClipView(scroll.contentView)
    let before = scroll.contentView.bounds.origin.y
    #expect(before > 0, "the list scrolls at all")

    view.model = model
    view.layoutSubtreeIfNeeded()
    #expect(abs(scroll.contentView.bounds.origin.y - before) <= 0.5)
}

@MainActor @Test func a25a_theRowUnderThePointerHasHoverWash() throws {
    let hovered = "src/file5.rs"
    let rows = (0..<20).map { FileTreeRow(id: "src/file\($0).rs", kind: .file, name: "file\($0).rs", depth: 0) }
    var model = FilesDrawerModel()
    model.rows = rows
    let view = FilesDrawerView(model: model)
    _ = host(view, size: drawerBodySize)
    view.layoutSubtreeIfNeeded()

    view.setHover(hovered)
    let row = try #require(find(view, FilesID.row(hovered)))
    let color = try #require(layerColor(row))
    #expect(abs(color.redComponent - Theme.Color.hoverWash.redComponent) < 0.01)
    #expect(abs(color.greenComponent - Theme.Color.hoverWash.greenComponent) < 0.01)
    #expect(abs(color.blueComponent - Theme.Color.hoverWash.blueComponent) < 0.01)
    #expect(abs(color.alphaComponent - Theme.Color.hoverWash.alphaComponent) < 0.01)

    // The pointer leaves: the wash is gone.
    view.setHover(nil)
    #expect(layerColor(row)?.alphaComponent ?? 0 < 0.01)
}
