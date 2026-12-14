import AppKit

/// The sample chat alone adjusts its bottom inset to keep the top line whole.
@MainActor
enum TourChatEdge {
    static func adjustment(top: CGFloat, blocks: [CGRect], spare: CGFloat) -> CGFloat {
        guard top > 0, blocks.contains(where: { $0.minY < top && $0.maxY > top }) else { return 0 }
        // As in the web tour, prefer a nearby break just above the cut.
        // AppKit lays out text at fractional points. Round both limits outwards so the
        // clip view's rounding can't bring part of a line back across the edge.
        let sorted = blocks.filter { !$0.isEmpty }.map(\.integral).sorted { $0.minY < $1.minY }
        var start = top
        var end = top
        for rect in sorted.reversed() where rect.minY < top && rect.maxY > start {
            start = rect.minY
        }
        if top - start <= spare { return start - top }
        for rect in sorted where rect.maxY > top && rect.minY < end {
            end = rect.maxY
        }
        return end - top
    }

    /// Ignore the row's surrounding padding. A single cell can hold multiple paragraphs or tool labels.
    static func blocks(in table: NSTableView) -> [CGRect] {
        var result: [CGRect] = []
        func collect(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0, !view.bounds.isEmpty else { return }
            if let text = view as? NSTextView, let layout = text.layoutManager, let container = text.textContainer {
                let origin = text.textContainerOrigin
                let range = layout.glyphRange(for: container)
                layout.enumerateLineFragments(forGlyphRange: range) { _, used, _, _, _ in
                    result.append(text.convert(used.offsetBy(dx: origin.x, dy: origin.y), to: table))
                }
            } else if view is NSControl || view.subviews.isEmpty {
                result.append(view.convert(view.bounds, to: table))
            } else {
                view.subviews.forEach { collect($0) }
            }
        }
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound else { return [] }
        for row in visible.location..<NSMaxRange(visible) {
            if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) { collect(cell) }
        }
        return result
    }
}
