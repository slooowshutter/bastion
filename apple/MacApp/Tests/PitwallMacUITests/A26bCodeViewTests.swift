import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A26b: the code view. The rules are in the doc
// comments of `Code/CodeView.swift`. The colors need card A26a.

private typealias Look = Theme.Code

let a26SampleCode = """
    // Members with the same total share a rank.
    export function competitionRank(value: number, values: number[]): number {
        return values.filter((other) => other > value).length + 1;
    }

    const rank = "tie-break";
    const Rank = competitionRank(9000, [9000, 9000, 100]);
    """ + "\n"

@MainActor
private final class Bench {
    let view = CodeView()
    let seen = Seen<CodeViewAction>()
    let size: NSSize
    private var window: NSWindow?

    init(_ text: String = a26SampleCode, language: CodeLanguage? = .typescript, size: NSSize = NSSize(width: 720, height: 400)) {
        self.size = size
        view.text = text
        view.language = language
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: size)
    }

    var textView: NSTextView? { find(view, CodeViewID.text) as? NSTextView }

    /// Types at the cursor, as the keyboard does.
    func type(_ text: String) {
        guard let textView else { return }
        textView.insertText(text, replacementRange: textView.selectedRange())
        view.layoutSubtreeIfNeeded()
    }

    func key(_ characters: String, _ flags: NSEvent.ModifierFlags = .command, code: UInt16 = 0) -> Bool {
        guard let event = keyEvent(characters, flags, code: code) else { return false }
        return view.handleKey(event)
    }

    func offset(of piece: String) -> Int {
        (view.text as NSString).range(of: piece).location
    }
}

@MainActor @Test func a26b_theTextAndItsLook() throws {
    let bench = Bench()
    let view = bench.view
    let textView = try #require(bench.textView)
    #expect(view.text == a26SampleCode && textView.string == a26SampleCode && bench.seen.actions.isEmpty)
    #expect(view.isEditable && textView.isEditable && textView.isSelectable && !textView.isRichText && textView.allowsUndo)
    #expect(!textView.isAutomaticQuoteSubstitutionEnabled && !textView.isAutomaticDashSubstitutionEnabled && !textView.isAutomaticTextReplacementEnabled)
    #expect(!textView.isAutomaticSpellingCorrectionEnabled && !textView.isAutomaticLinkDetectionEnabled && !textView.isContinuousSpellCheckingEnabled)
    #expect(textView.font == Theme.Font.mono(Look.size) && textView.textContainer?.lineFragmentPadding == 0)
    #expect(view.lineCount == 8 && view.cursorLine == 1)
    #expect(view.language == .typescript)

    // Each line is 22 high: 7 lines of code, and the empty one after the last line end.
    let used = try #require(textView.layoutManager).usedRect(for: try #require(textView.textContainer))
    #expect(used.height >= 7 * Look.lineHeight - 1 && used.height <= 8 * Look.lineHeight + 1, "\(used)")
    let second = try #require(textView.layoutManager).lineFragmentRect(forGlyphAt: (a26SampleCode as NSString).range(of: "export").location, effectiveRange: nil)
    #expect(abs(second.minY - Look.lineHeight) <= 0.5 && abs(second.height - Look.lineHeight) <= 0.5, "\(second)")

    // The gutter is at the left, 60 wide, and the code starts after it.
    let gutter = topFrame(try #require(find(view, CodeViewID.gutter)), in: view)
    #expect(abs(gutter.minX) <= 0.5 && abs(gutter.width - Look.gutterWidth) <= 0.5 && abs(gutter.height - bench.size.height) <= 0.5)
    let glyph = try #require(textView.layoutManager).boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: try #require(textView.textContainer))
    let origin = textView.convert(NSPoint(x: glyph.minX + textView.textContainerOrigin.x, y: glyph.minY + textView.textContainerOrigin.y), to: view)
    let top = view.isFlipped ? origin.y : bench.size.height - origin.y
    #expect(abs(origin.x - Look.gutterWidth) <= 1, "\(origin)")
    #expect(abs(top - Look.paddingTop) <= 1.5, "\(top)")
    #expect(!isShown(view, CodeViewID.findBar) && !isShown(view, CodeViewID.lineBar))

    let (page, size) = blackPage(view, size: bench.size)
    let png = try shoot(page, size: size, as: "a26b-code.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
    // Line numbers are drawn in the gutter, and nothing is left of them.
    let numbers = try #require(inkBounds(of: png, maxX: Look.gutterWidth - Look.gutterPaddingRight + 1, threshold: 40))
    #expect(numbers.minX > 20 && numbers.maxX <= Look.gutterWidth - Look.gutterPaddingRight + 1 && numbers.height > 7 * Look.lineHeight - 12, "\(numbers)")
    // The line of the cursor has `activeLine` behind it.
    let active = Snapshotter.color(in: png, at: NSPoint(x: 600, y: Look.paddingTop + Look.lineHeight / 2))
    let plain = Snapshotter.color(in: png, at: NSPoint(x: 600, y: Look.paddingTop + Look.lineHeight * 2.5))
    // Card A921: the web's wash, the theme's `text` at 3.5 percent (was design 15's white at 4.5 over black).
    #expect(close(plain, Theme.Color.bg) && !close(active, Theme.Color.bg) && close(active, flat(Look.activeLine, over: Theme.Color.bg), tolerance: 4))
}

@MainActor @Test func a26b_theColorsOfTheLanguage() {
    let bench = Bench()
    let view = bench.view
    #expect(CodeView.color(of: .comment) == Look.comment && CodeView.color(of: .keyword) == Look.keyword)
    #expect(CodeView.color(of: .string) == Look.string && CodeView.color(of: .number) == Look.number)
    #expect(close(view.textColor(at: 0), Look.comment, tolerance: 1), "the comment")
    #expect(close(view.textColor(at: bench.offset(of: "export")), Look.keyword, tolerance: 1))
    #expect(close(view.textColor(at: bench.offset(of: "competitionRank")), Look.fg, tolerance: 1))
    #expect(close(view.textColor(at: bench.offset(of: "\"tie-break\"") + 3), Look.string, tolerance: 1))
    #expect(close(view.textColor(at: bench.offset(of: "9000")), Look.number, tolerance: 1))
    #expect(view.textColor(at: (a26SampleCode as NSString).length) == nil && view.textColor(at: -1) == nil)

    // Another language, and no language.
    view.language = .python
    #expect(close(view.textColor(at: 0), Look.fg, tolerance: 1), "// is no comment in Python")
    view.language = nil
    #expect(close(view.textColor(at: bench.offset(of: "export")), Look.fg, tolerance: 1))
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a26b_typingColorsAgainAndSendsOneActionForEachChange() throws {
    let bench = Bench("let a = 1\n", language: .swift)
    let textView = try #require(bench.textView)
    textView.setSelectedRange(NSRange(location: (bench.view.text as NSString).length, length: 0))
    bench.type("// done")
    #expect(bench.view.text == "let a = 1\n// done" && bench.seen.actions == [.textChanged])
    #expect(close(bench.view.textColor(at: 12), Look.comment, tolerance: 1))
    #expect(bench.view.lineCount == 2 && bench.view.cursorLine == 2)
    bench.type("\n")
    #expect(bench.view.lineCount == 3 && bench.view.cursorLine == 3 && bench.seen.actions == [.textChanged, .textChanged])

    // The coloring is no undo step: an undo takes typing back, and is a change of the owner too.
    #expect(textView.undoManager?.canUndo == true)
    textView.undoManager?.undo()
    #expect(bench.view.text.hasPrefix("let a = 1\n") && (bench.view.text as NSString).length < 18, "\(bench.view.text)")
    #expect(close(bench.view.textColor(at: 0), Look.keyword, tolerance: 1))
    #expect(bench.seen.actions.count >= 3 && bench.seen.actions.allSatisfy { $0 == .textChanged })

    // A new text from the owner of the view sends nothing and empties the undo stack.
    bench.seen.actions.removeAll()
    bench.view.text = "x"
    #expect(bench.view.text == "x" && bench.seen.actions.isEmpty && bench.view.cursorLine == 1)
    #expect(textView.undoManager?.canUndo != true)
}

@MainActor @Test func a26b_aViewThatCannotBeEdited() throws {
    let bench = Bench()
    bench.view.isEditable = false
    let textView = try #require(bench.textView)
    #expect(!bench.view.isEditable && !textView.isEditable && textView.isSelectable)
    bench.type("more")
    #expect(bench.view.text == a26SampleCode && bench.seen.actions.isEmpty)
    #expect(bench.key("s") && bench.seen.actions.isEmpty, "cmd-S is taken and sends nothing")
    #expect(bench.key("f") && isShown(bench.view, CodeViewID.findBar), "find works in a file that is read-only")
}

@MainActor @Test func a26b_saveIsCommandS() {
    let bench = Bench()
    #expect(bench.key("s") && bench.seen.actions == [.save])
    #expect(!bench.key("s", []) && !bench.key("s", [.command, .option]) && bench.seen.actions == [.save])
    #expect(!bench.key("x") && !bench.key("\u{1b}", [], code: escapeKey), "Escape with no bar is not taken")
}

@MainActor @Test func a26b_find() throws {
    let bench = Bench()
    let view = bench.view
    #expect(bench.key("f") && isShown(view, CodeViewID.findBar))
    let bar = topFrame(try #require(find(view, CodeViewID.findBar)), in: view)
    #expect(abs(bar.maxX - (bench.size.width - Look.barInset)) <= 0.5 && abs(bar.minY - Look.barInset) <= 0.5)
    #expect(abs(bar.width - Look.barWidth) <= 0.5 && abs(bar.height - Look.barHeight) <= 0.5)
    #expect(view.findMatches.isEmpty && view.currentMatch == nil && (text(view, CodeViewID.findCount) ?? "") == "")

    // No regard to case: "rank" is in competitionRank (twice), rank and Rank, and in the comment.
    #expect(type(view, CodeViewID.findField, "rank"))
    let all = view.findMatches
    #expect(all.count == 5 && view.currentMatch == 0 && text(view, CodeViewID.findCount) == "1 of 5")
    #expect(all.allSatisfy { (view.text as NSString).substring(with: $0).lowercased() == "rank" })
    #expect(bench.textView?.selectedRange() == all[0])
    #expect(bench.seen.actions.isEmpty, "a search is no change of the text")

    #expect(press(view, CodeViewID.findNext) && view.currentMatch == 1 && text(view, CodeViewID.findCount) == "2 of 5")
    #expect(bench.key("g") && view.currentMatch == 2)
    #expect(bench.key("g", [.command, .shift]) && view.currentMatch == 1)
    #expect(press(view, CodeViewID.findPrevious) && press(view, CodeViewID.findPrevious) && view.currentMatch == 4, "around the start")
    #expect(press(view, CodeViewID.findNext) && view.currentMatch == 0, "around the end")
    #expect(bench.textView?.selectedRange() == all[0])

    let (page, size) = blackPage(view, size: bench.size)
    try shoot(page, size: size, as: "a26b-find.png")

    #expect(type(view, CodeViewID.findField, "no such text"))
    #expect(view.findMatches.isEmpty && view.currentMatch == nil && text(view, CodeViewID.findCount) == "No results")
    _ = press(view, CodeViewID.findNext)
    #expect(bench.key("g") && view.currentMatch == nil, "with no match the keys do nothing")

    // Matches never overlap.
    bench.view.text = "aaaa"
    #expect(type(view, CodeViewID.findField, "aa") && view.findMatches == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])

    #expect(bench.key("\u{1b}", [], code: escapeKey) && !isShown(view, CodeViewID.findBar) && view.findMatches.isEmpty)
    #expect(bench.key("f") && press(view, CodeViewID.findClose) && !isShown(view, CodeViewID.findBar))
}

@MainActor @Test func a26b_findStartsAtTheCursor() throws {
    let bench = Bench()
    bench.view.show(line: 6, flash: false)
    bench.view.openFind()
    #expect(type(bench.view, CodeViewID.findField, "rank"))
    // Line 6 is `const rank = "tie-break";`: the third match (after the comment and line 2).
    #expect(bench.view.currentMatch == 2 && text(bench.view, CodeViewID.findCount) == "3 of 5")
    bench.view.closeFind()
    bench.view.show(line: 8, flash: false)
    bench.view.openFind()
    #expect(type(bench.view, CodeViewID.findField, "members") && bench.view.currentMatch == 0, "with none after the cursor: the first of the text")
}

@MainActor @Test func a26b_goToLine() throws {
    let bench = Bench()
    let view = bench.view
    #expect(bench.key("l") && isShown(view, CodeViewID.lineBar) && !isShown(view, CodeViewID.findBar))
    #expect((find(view, CodeViewID.lineField) as? NSTextField)?.placeholderString == "Go to line" || (find(view, CodeViewID.lineField) as? NSTextField)?.placeholderAttributedString?.string == "Go to line")
    #expect(view.goToLine(" 3 ") && view.cursorLine == 3)
    #expect(bench.textView?.selectedRange() == NSRange(location: (a26SampleCode as NSString).range(of: "    return").location, length: 0))
    #expect(view.goToLine("999") && view.cursorLine == 8)
    #expect(view.goToLine("0") && view.cursorLine == 1)
    #expect(!view.goToLine("abc") && !view.goToLine("") && !view.goToLine("3.5") && !view.goToLine("-2x") && view.cursorLine == 1)
    // One bar at a time.
    #expect(bench.key("f") && isShown(view, CodeViewID.findBar) && !isShown(view, CodeViewID.lineBar))
    #expect(bench.key("l") && bench.key("\u{1b}", [], code: escapeKey) && !isShown(view, CodeViewID.lineBar))
}

@MainActor @Test func a26b_showALineOfALongFile() throws {
    let long = (1...400).map { "let line\($0) = \($0)" }.joined(separator: "\n")
    let bench = Bench(long, language: .swift)
    #expect(bench.view.lineCount == 400)
    bench.view.show(line: 250, flash: true)
    bench.view.layoutSubtreeIfNeeded()
    #expect(bench.view.cursorLine == 250)
    // The line is in the middle of the view.
    let textView = try #require(bench.textView)
    let visible = textView.visibleRect
    let lineY = Look.paddingTop + 249 * Look.lineHeight
    #expect(visible.minY < lineY && lineY < visible.maxY && abs(visible.midY - lineY) < 3 * Look.lineHeight, "\(visible) \(lineY)")
    let (page, size) = blackPage(bench.view, size: bench.size)
    let png = try shoot(page, size: size, as: "a26b-line.png")
    #expect(inkBounds(of: png, maxX: Look.gutterWidth, threshold: 40) != nil, "the numbers of the lines on the screen are drawn")
    bench.view.show(line: 0, flash: false)
    #expect(bench.view.cursorLine == 1)
    bench.view.show(line: 1_000, flash: false)
    #expect(bench.view.cursorLine == 400)
}

@MainActor @Test func a26b_longLinesScrollSidewaysAndNeverWrap() throws {
    let wide = String(repeating: "wide ", count: 400) + "\nshort\n"
    let bench = Bench(wide, language: nil)
    let textView = try #require(bench.textView)
    let used = try #require(textView.layoutManager).usedRect(for: try #require(textView.textContainer))
    #expect(used.height >= 2 * Look.lineHeight - 1 && used.height <= 3 * Look.lineHeight + 1, "one row for each line: \(used)")
    #expect(textView.frame.width > bench.size.width, "the text is wider than the view")
    #expect(bench.view.lineCount == 3)
}

@MainActor @Test func a26b_aFileOfTheLargestSizeOpensFast() {
    let line = "let value = other.filter { $0 > 10 } // tie \"x\"\n"
    let text = String(repeating: line, count: 524_288 / line.utf8.count)
    let clock = ContinuousClock()
    var bench: Bench?
    let took = clock.measure { bench = Bench(text, language: .swift) }
    #expect(bench?.view.lineCount == 524_288 / line.utf8.count + 1)
    #expect(took < .seconds(8), "\(took)")
}
