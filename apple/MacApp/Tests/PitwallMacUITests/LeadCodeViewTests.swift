import AppKit
@testable import PitwallMacUI
import Testing

/// The line numbers stay beside their lines while the find bar is open.
/// Round 2 of A26b moved the text below the bar with a top inset and drew
/// the numbers two lines too low: the gutter added the inset to the scroll
/// offset, which already holds it.
@MainActor @Test func lead_theLineNumbersStayBesideTheirLinesWithTheFindBarOpen() throws {
    _ = NSApplication.shared
    let view = CodeView()
    view.text = a26SampleCode
    view.language = .typescript
    _ = host(view, size: NSSize(width: 720, height: 400))
    let textView = try #require(find(view, CodeViewID.text) as? NSTextView)
    let gutter = try #require(find(view, CodeViewID.gutter))
    for open in [false, true] {
        if open { view.openFind() }
        view.layoutSubtreeIfNeeded()
        let manager = try #require(textView.layoutManager)
        let line = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let local = line.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
        let inGutter = textView.convert(local, to: gutter)
        let textTop = gutter.isFlipped ? inGutter.minY : gutter.bounds.height - inGutter.maxY
        #expect(abs(view.gutterLineTop(1) - textTop) < 1, "find bar open: \(open); number at \(view.gutterLineTop(1)), text at \(textTop)")
    }
}

/// The current match of find stands out from the other matches: while the
/// bar is open the selection is `findCurrent`, and plain white at 18 percent
/// again once it closes. Before, the current match was the grey selection
/// over the amber and read dimmer than the others.
@MainActor @Test func lead_theCurrentMatchOfFindStandsOut() throws {
    _ = NSApplication.shared
    let view = CodeView()
    view.text = a26SampleCode
    _ = host(view, size: NSSize(width: 720, height: 400))
    let textView = try #require(find(view, CodeViewID.text) as? NSTextView)
    func selection() -> NSColor? { textView.selectedTextAttributes[.backgroundColor] as? NSColor }
    #expect(selection() == Theme.Code.selection)
    view.openFind()
    #expect(selection() == Theme.Code.findCurrent)
    view.closeFind()
    #expect(selection() == Theme.Code.selection)
}
