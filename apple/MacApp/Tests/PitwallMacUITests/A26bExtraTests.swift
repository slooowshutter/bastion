import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A26b, for what the acceptance tests do not reach:
// a paste of rich text, the width of a tab, Shift+Return in the field of
// "find", the text of the field from a selection, and the gutter of an
// empty text.

private typealias Look = Theme.Code

@MainActor
private final class ExtraBench {
    let view = CodeView()
    let size = NSSize(width: 720, height: 400)
    private var window: NSWindow?

    init(_ text: String = a26SampleCode, language: CodeLanguage? = .typescript) {
        view.text = text
        view.language = language
        window = host(view, size: size)
    }

    var textView: NSTextView? { find(view, CodeViewID.text) as? NSTextView }

    var findField: NSTextField? { find(view, CodeViewID.findField) as? NSTextField }

    func offset(of piece: String) -> Int {
        (view.text as NSString).range(of: piece).location
    }
}

@MainActor @Test func a26b_aPasteOfRichTextArrivesAsPlainText() throws {
    let bench = ExtraBench("let a = 1\n")
    let textView = try #require(bench.textView)
    textView.setSelectedRange(NSRange(location: (bench.view.text as NSString).length, length: 0))

    let board = NSPasteboard.general
    board.clearContents()
    let rich = NSAttributedString(
        string: "// note",
        attributes: [.foregroundColor: NSColor.red, .backgroundColor: NSColor.blue, .font: Theme.Font.ui(20)])
    board.writeObjects([rich])
    board.setString("// note", forType: .string)

    textView.paste(nil)
    bench.view.layoutSubtreeIfNeeded()

    #expect(bench.view.text == "let a = 1\n// note")
    let last = (bench.view.text as NSString).length - 1
    #expect(close(bench.view.textColor(at: last), Look.comment, tolerance: 1), "the language colors it again")
    let storage = try #require(textView.textStorage)
    #expect(storage.attribute(.backgroundColor, at: last, effectiveRange: nil) == nil, "no rich background")
    #expect(storage.attribute(.font, at: last, effectiveRange: nil) as? NSFont == Theme.Font.mono(Look.size), "no rich font")
}

@MainActor @Test func a26b_aTabIsAsWideAsFourColumns() throws {
    let bench = ExtraBench("a\tb", language: nil)
    bench.view.layoutSubtreeIfNeeded()
    let textView = try #require(bench.textView)
    let manager = try #require(textView.layoutManager)
    let container = try #require(textView.textContainer)
    manager.ensureLayout(for: container)

    func x(ofCharacterAt index: Int) -> CGFloat {
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        return manager.boundingRect(forGlyphRange: glyphs, in: container).minX
    }
    let column = ("0" as NSString).size(withAttributes: [.font: Theme.Font.mono(Look.size)]).width
    let jump = x(ofCharacterAt: 2) - x(ofCharacterAt: 0)
    #expect(abs(jump - column * CGFloat(Look.tabColumns)) <= 1, "the tab jumps \(jump), a column is \(column)")
}

@MainActor @Test func a26b_shiftReturnInTheFindFieldGoesToTheMatchBefore() throws {
    let bench = ExtraBench()
    bench.view.openFind()
    #expect(type(bench.view, CodeViewID.findField, "rank"))
    #expect(bench.view.currentMatch == 0)
    let field = try #require(bench.findField)

    let textView = NSTextView()
    #expect(bench.view.control(field, textView: textView, doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))))
    #expect(bench.view.currentMatch == 4, "the last match, around the start")
    #expect(bench.view.control(field, textView: textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    #expect(bench.view.currentMatch == 0, "Return goes forward again")
}

@MainActor @Test func a26b_openFindPutsALineSelectionInTheField() throws {
    let bench = ExtraBench()
    let textView = try #require(bench.textView)
    textView.setSelectedRange(NSRange(location: bench.offset(of: "competitionRank") + 11, length: 4))
    bench.view.openFind()
    #expect(bench.findField?.stringValue == "Rank")
    #expect(bench.view.findMatches.count == 5)
}

@MainActor @Test func a26b_theGutterDrawsLineOneForAnEmptyText() throws {
    let bench = ExtraBench("", language: nil)
    #expect(bench.view.lineCount == 1)
    let png = try Snapshotter.png(of: bench.view, size: bench.size)
    let numbers = try #require(inkBounds(of: png, maxX: Look.gutterWidth, threshold: 40))
    #expect(numbers.minX > 20 && numbers.maxX <= Look.gutterWidth - Look.gutterPaddingRight + 1, "\(numbers)")
    #expect(numbers.height > 6, "\(numbers)")
}

@MainActor @Test func a26b_theCurrentMatchStaysBelowTheFindBar() throws {
    let bench = ExtraBench()
    bench.view.openFind()
    #expect(type(bench.view, CodeViewID.findField, "rank"))
    // The first match is the word "rank" of the comment on line 1.
    #expect(bench.view.currentMatch == 0)
    bench.view.layoutSubtreeIfNeeded()

    let textView = try #require(bench.textView)
    let container = try #require(textView.textContainer)
    let manager = try #require(textView.layoutManager)
    manager.ensureLayout(for: container)
    let match = try #require(bench.view.findMatches.first)
    let glyphs = manager.glyphRange(forCharacterRange: match, actualCharacterRange: nil)
    let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let local = rect.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
    let inView = textView.convert(local, to: bench.view)
    let top: CGFloat = bench.view.isFlipped ? inView.minY : bench.view.bounds.height - inView.maxY
    let matchRect = NSRect(x: inView.minX, y: top, width: inView.width, height: inView.height)

    let bar = topFrame(try #require(find(bench.view, CodeViewID.findBar)), in: bench.view)
    #expect(!matchRect.intersects(bar), "the match \(matchRect) is under the bar \(bar)")
    #expect(matchRect.minY >= bar.maxY - 0.5, "the match \(matchRect) is below the bar \(bar)")
}

@MainActor @Test func a26b_theFindBarInsetComesAndGoes() throws {
    let bench = ExtraBench()
    let scroll = try #require(find(bench.view, "code.scroll") as? NSScrollView)
    let before = scroll.contentInsets.top
    bench.view.openFind()
    #expect(abs(scroll.contentInsets.top - (Look.barHeight + Look.barInset)) <= 0.5, "\(scroll.contentInsets)")
    bench.view.closeFind()
    #expect(abs(scroll.contentInsets.top - before) <= 0.5, "\(scroll.contentInsets)")
}
