import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A942: the columns and rows of a terminal come from its own
// cells, which the screen's scale sizes, so the tests that count them hold on
// a 1x screen as on a Retina one (`A942Cells`).

/// A terminal surface in the dock's look, in a window of `size` points that is never shown.
@MainActor
private func dockSurface(_ size: NSSize) -> (SwiftTermSurface, NSWindow) {
    let surface = SwiftTermSurface(frame: NSRect(origin: .zero, size: size))
    surface.useTheWebsLook()
    let window = host(surface, size: size)
    surface.fit()
    return (surface, window)
}

@MainActor @Test func a942_aWindowOfAFixedSizeGivesTheSameGridInTwoRunsAndItIsTheHelpersOnThisScreen() throws {
    let size = NSSize(width: 455, height: 247)
    let (first, firstWindow) = dockSurface(size)
    let (second, secondWindow) = dockSurface(size)
    #expect(first.cols == second.cols && first.rows == second.rows)
    let scale = A942Cells.scale(of: first)
    #expect(scale == firstWindow.backingScaleFactor && scale == secondWindow.backingScaleFactor)
    #expect(first.cols == A942Cells.columns(in: size.width, scale: scale))
    #expect(first.rows == Int(size.height / Theme.Code.terminalLineHeight))

    // Over many widths: the helper's columns are the surface's, one cell at a time. A window's width is whole
    // pixels of its screen, so the surface's own width is the one to count from.
    for width in stride(from: CGFloat(120), through: 900, by: 23.5) {
        let (surface, window) = dockSurface(NSSize(width: width, height: 120))
        _ = window
        #expect(abs(surface.frame.width - width) <= 1 / scale)
        #expect(surface.cols == A942Cells.columns(in: surface.frame.width, scale: scale), "\(width) points at \(scale)x")
    }
    // A surface that is in no window measures for the main screen.
    let loose = SwiftTermSurface(frame: NSRect(origin: .zero, size: size))
    loose.useTheWebsLook()
    loose.fit()
    #expect(loose.cols == A942Cells.columns(in: size.width, scale: NSScreen.main?.backingScaleFactor ?? 1))
}

@MainActor @Test func a942_theCellsAt1xAnd2xComeFromTheFontsAdvanceSnappedToThePixels() {
    let advance = A942Cells.advance()
    // The terminal's "W" is not a whole number of pixels at either scale.
    #expect(advance > 7 && advance < 8)
    let oneX = A942Cells.width(scale: 1)
    let twoX = A942Cells.width(scale: 2)
    #expect(oneX == advance.rounded())
    #expect(twoX == (advance * 2).rounded() / 2)
    // At 12.5 points: 8 at 1x, 7.5 at 2x. The same points hold fewer columns at 1x: the width tests' cause.
    #expect(oneX == 8 && twoX == 7.5)
    let tab: CGFloat = 455
    #expect(A942Cells.columns(in: tab, scale: 1) == 56 && A942Cells.columns(in: tab, scale: 2) == 60)
    #expect(A942Cells.columns(in: tab, scale: 1) < A942Cells.columns(in: tab, scale: 2))
    // A line wider than the grid takes the rows that its cells need, as the terminal wraps it when fed.
    #expect(A942Cells.rows(of: ["abcdef", "", "ab", "abcd"], columns: 4) == ["abcd", "ef", "", "ab", "abcd"])
    // A row is the dock's 20 points on both: its height, a hair under 20, rounded up to a pixel.
    for scale: CGFloat in [1, 2, 3] {
        #expect(ceil((Theme.Code.terminalLineHeight - 0.01) * scale) / scale == Theme.Code.terminalLineHeight)
    }
}
