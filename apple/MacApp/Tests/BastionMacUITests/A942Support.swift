import AppKit
import CoreText

@testable import BastionMacUI

// Card A942. A terminal's cells as SwiftTerm measures them on the screen of a
// window (`computeFontDimensions` in SwiftTerm's `AppleTerminalView`), so that
// a test computes its columns from the surface's own cells and holds on a 1x
// screen as on a Retina one.

/// The cells of a terminal of the dock. A cell is as wide as "W" in the
/// terminal's font, snapped to the pixels of the window's screen: at 12.5
/// points that is 7.5 on a Retina screen and 8 on a 1x one, so the same
/// points hold fewer columns at 1x. A row is the dock's
/// `Theme.Code.terminalLineHeight` on both (the height is rounded up to a
/// pixel from a hair under it). The terminal's scroller is an overlay: it
/// takes no column.
@MainActor
enum A942Cells {
    /// The terminal's font in the dock (`useTheWebsLook`).
    static var font: NSFont { Theme.Font.mono(Theme.Code.terminalSize) }

    /// The advance of "W" in `font`, before it is snapped.
    static func advance(_ font: NSFont = font) -> CGFloat {
        var characters: [UniChar] = [0x57]
        var glyphs: [CGGlyph] = [0]
        let glyph = CTFontGetGlyphsForCharacters(font, &characters, &glyphs, 1) ? NSGlyph(glyphs[0]) : font.glyph(withName: "W")
        return font.advancement(forGlyph: glyph).width
    }

    /// The width of a cell of `font` on a screen of `scale` pixels a point.
    static func width(_ font: NSFont = font, scale: CGFloat) -> CGFloat {
        max(1, (advance(font) * scale).rounded() / scale)
    }

    /// The columns that `points` of width hold on a screen of `scale`.
    static func columns(in points: CGFloat, _ font: NSFont = font, scale: CGFloat) -> Int {
        Int(points / width(font, scale: scale))
    }

    /// The rows that `lines` take on a grid of `columns`, as a terminal that
    /// is fed them at that size wraps them: each line cut every `columns`
    /// characters, an empty line one empty row.
    static func rows(of lines: [String], columns: Int) -> [String] {
        guard columns > 0 else { return lines }
        return lines.flatMap { line -> [String] in
            guard !line.isEmpty else { return [""] }
            return stride(from: 0, to: line.count, by: columns).map { start in
                String(line.dropFirst(start).prefix(columns))
            }
        }
    }

    /// The scale of the screen that `view` is drawn for: its window's, else the main screen's, as SwiftTerm reads it.
    static func scale(of view: NSView) -> CGFloat {
        view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
    }
}
