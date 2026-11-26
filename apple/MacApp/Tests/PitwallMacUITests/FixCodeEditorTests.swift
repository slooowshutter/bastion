import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave, brief "mac", item 5: a keystroke in the code view colors only
// the lines that it can reach, "find" searches again after a pause in
// typing, and the editor knows it is dirty without comparing the whole text
// at each key.

@MainActor
private final class FixCodeBench {
    let view = CodeView()
    private var window: NSWindow?

    init(_ text: String, language: CodeLanguage?) {
        view.text = text
        view.language = language
        window = host(view, size: NSSize(width: 720, height: 400))
    }

    var textView: NSTextView? { find(view, CodeViewID.text) as? NSTextView }
    var storage: NSTextStorage? { textView?.textStorage }

    /// Replaces `range` with `text`, as a key or a paste does.
    func replace(_ range: NSRange, with text: String) {
        textView?.insertText(text, replacementRange: range)
    }
}

/// The colors and the look of every character of `bench`, against the same
/// text colored in full by a fresh set of the text. `nil` when they match.
@MainActor
private func difference(_ bench: FixCodeBench, _ reference: FixCodeBench) -> String? {
    guard let edited = bench.storage, let full = reference.storage else { return "no text storage" }
    reference.view.text = bench.view.text
    if edited.isEqual(to: full) { return nil }
    guard edited.string == full.string else { return "the texts differ" }
    for offset in 0..<edited.length {
        let a = edited.attributes(at: offset, effectiveRange: nil) as NSDictionary
        let b = full.attributes(at: offset, effectiveRange: nil) as NSDictionary
        if !a.isEqual(b) {
            let line = (edited.string as NSString).lineRange(for: NSRange(location: offset, length: 0))
            return "offset \(offset) in \((edited.string as NSString).substring(with: line).debugDescription): \(a) vs \(b)"
        }
    }
    return "the attributes differ"
}

private let fixSwiftSample = """
    import Foundation

    /* A block comment
       over two lines /* nested */ still in it */
    let rank = "tie-break"
    let poem = \"\"\"
        first line
        second "quoted" line
        \"\"\"
    // A line comment with "quotes"
    func score(_ value: Int) -> Int {
        return value * 2 + 0x1F + 3.14
    }

    """

private let fixPythonSample = """
    # A comment
    def score(value):
        text = '''many
    lines'''
        other = "one line"  # and a comment
        return value + 1

    """

private let fixMarkdownSample = """
    # Title

    Some `code` and text.
    <!-- a comment
    over lines -->
    ```
    let fenced = 1
    ```
    ## Next 2

    """

private let fixScriptSample = """
    // A sample
    const rank = `template
    over lines`;
    /* block */ const value = 'single' + "double";
    function go() { return 42; }

    """

/// A fixed sequence of numbers, so that a failure comes back the same.
private struct Steps {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(max(1, bound)))
    }
}

/// Item 5: after a sequence of edits, each colored only where it can
/// reach, every character has the attributes that coloring the whole text
/// gives. The edits open and close block comments and strings over many
/// lines, join and split lines, and escape a line end.
@MainActor @Test func fix_incrementalColoringGivesTheColorsOfAFullColoring() throws {
    let cases: [(CodeLanguage, String, [String])] = [
        (.swift, fixSwiftSample, ["/*", "*/", "\"", "\"\"\"", "\n", "//", "\\", "x", "let ", "12.5", " ", "/* a\n b */", "\"\"\"\nq\n\"\"\""]),
        (.rust, fixSwiftSample, ["/*", "*/", "\"", "\n", "//", "\\", "fn ", "7"]),
        (.python, fixPythonSample, ["#", "\"\"\"", "'''", "'", "\"", "\n", "\\", "def ", "1", " "]),
        (.markdown, fixMarkdownSample, ["# ", "```", "`", "<!--", "-->", "\n", "## h\n", "x"]),
        (.typescript, fixScriptSample, ["`", "/*", "*/", "'", "\"", "\n", "//", "\\", "const ", "9"]),
        (.shell, fixPythonSample, ["#", "'", "\"", "\n", "\\", "if "]),
    ]
    for (language, sample, pieces) in cases {
        let bench = FixCodeBench(sample, language: language)
        let reference = FixCodeBench("", language: language)
        var steps = Steps(state: UInt64(language.rawValue.utf8.count))
        // The edits that matter most, first: a block comment that opens and swallows the rest, then closes.
        let middle = (bench.view.text as NSString).range(of: "let rank").location
        if middle != NSNotFound {
            for (at, piece) in [(middle, "/*"), (middle + 2, " "), ((bench.view.text as NSString).length - 1, "*/")] {
                bench.replace(NSRange(location: at, length: 0), with: piece)
                let found = difference(bench, reference)
                #expect(found == nil, "\(language) after \(piece.debugDescription) at \(at): \(found ?? "")")
            }
        }
        for step in 0..<150 {
            let length = (bench.view.text as NSString).length
            let at = steps.next(length + 1)
            let removed = steps.next(3) == 0 ? min(length - at, 1 + steps.next(12)) : 0
            let piece = steps.next(4) == 0 ? "" : pieces[steps.next(pieces.count)]
            bench.replace(NSRange(location: at, length: removed), with: piece)
            let found = difference(bench, reference)
            #expect(found == nil, "\(language), step \(step): \(piece.debugDescription) at \(at) over \(removed): \(found ?? "")")
            if found != nil { break }
        }
    }
}

/// Item 5: a key in the middle of a long file colors its own line, not the
/// whole text; a key that opens a block comment colors on to where it ends.
@MainActor @Test func fix_aKeyColorsOnlyTheLinesItCanReach() throws {
    let line = "    let value = \"text\" + 42 // note\n"
    let text = String(repeating: line, count: 3_000)
    let bench = FixCodeBench(text, language: .swift)
    let length = (text as NSString).length
    #expect(bench.view.lastColoredRange == NSRange(location: 0, length: length), "setting the text colors it all")

    let middle = 1_500 * (line as NSString).length + 8
    bench.replace(NSRange(location: middle, length: 0), with: "x")
    // The text storage widens its edited range to the whole line, so the line after it is colored too.
    #expect(bench.view.lastColoredRange.length <= 3 * (line as NSString).length, "\(bench.view.lastColoredRange)")
    #expect(bench.view.textColor(at: middle) == Theme.Code.fg)
    #expect(bench.view.textColor(at: middle + 12) == Theme.Code.string)

    bench.replace(NSRange(location: middle, length: 0), with: "/*")
    let lastText = (bench.view.text as NSString).range(of: "text", options: .backwards).location
    #expect(bench.view.textColor(at: lastText) == Theme.Code.comment, "an open block comment reaches the end")
    bench.replace(NSRange(location: middle, length: 2), with: "")
    #expect(bench.view.textColor(at: lastText - 2) == Theme.Code.string, "and goes when it is removed")
}

/// Item 5: with the find bar open, a key in the code searches again after a
/// pause in typing, not at once; any reading of the matches, and ⌘G, gets
/// the matches of the text of now.
@MainActor @Test func fix_findSearchesAgainAfterAPauseInTyping() async throws {
    let bench = FixCodeBench(a26SampleCode, language: .typescript)
    let view = bench.view
    view.openFind()
    let field = try #require(find(view, CodeViewID.findField) as? NSTextField)
    field.stringValue = "rank"
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    let count = try #require(find(view, CodeViewID.findCount) as? NSTextField)
    #expect(count.stringValue == "1 of 5")

    let end = (view.text as NSString).length
    bench.replace(NSRange(location: end, length: 0), with: "rank\n")
    #expect(count.stringValue == "1 of 5", "no search at the key itself")
    // Other tests share the main actor and may hold it a while: wait for the search itself, not for a time.
    let waiting = try #require(view.pendingSearch, "a search waits for the pause")
    await waiting.value
    #expect(count.stringValue.hasSuffix("of 6"), "searched after the pause: \(count.stringValue)")

    // A large cut, then ⌘G at once: the matches are of the text of now.
    bench.replace(NSRange(location: 0, length: (view.text as NSString).length - 5), with: "")
    #expect(view.findMatches == [NSRange(location: 0, length: 4)])
    let next = try #require(keyEvent("g", .command, code: 0))
    #expect(view.handleKey(next))
    #expect(bench.textView?.selectedRange() == NSRange(location: 0, length: 4))
}

/// Item 5: the editor is dirty while its text differs from the document,
/// and clean again when the owner types it back, also with a change of the
/// same length.
@MainActor @Test func fix_theEditorIsDirtyExactlyWhileTheTextDiffers() throws {
    var model = EditorModel()
    model.document = EditorDocument(
        path: "web/lib/scoring/score-fight.ts", revision: String(repeating: "a1", count: 32), text: a26SampleCode, lineEnds: .lf, hasBOM: false,
        readOnly: nil)
    let view = EditorView(model: model)
    let seen = Seen<EditorAction>()
    view.onAction = { [seen] in seen.actions.append($0) }
    let window = host(view, size: NSSize(width: 1000, height: 600))
    let code = try #require(find(view, EditorID.code).flatMap { find($0, CodeViewID.text) } as? NSTextView)
    defer { window.close() }

    code.insertText("x", replacementRange: NSRange(location: 3, length: 0))
    #expect(view.isDirty)
    code.insertText("", replacementRange: NSRange(location: 3, length: 1))
    #expect(!view.isDirty)
    let first = (a26SampleCode as NSString).substring(with: NSRange(location: 0, length: 1))
    code.insertText("#", replacementRange: NSRange(location: 0, length: 1))
    #expect(view.isDirty, "a change of the same length")
    code.insertText(first, replacementRange: NSRange(location: 0, length: 1))
    #expect(!view.isDirty)
    #expect(seen.actions == [.dirtyChanged(true), .dirtyChanged(false), .dirtyChanged(true), .dirtyChanged(false)])

    // A save that was written: the text is clean against the new document.
    code.insertText("y", replacementRange: NSRange(location: 0, length: 0))
    var saved = view.model
    saved.document?.text = view.text
    view.saved(saved)
    #expect(!view.isDirty)
}

/// From the check of the "mac" work: with the find bar open and the cursor in
/// the code, the search after a pause in typing updates the highlights and the
/// count only. Before, it selected the next match and scrolled to it, so the
/// next key overwrote that match.
@MainActor @Test func dyn_aSearchAfterTypingNeverMovesTheCursor() async throws {
    let bench = FixCodeBench(a26SampleCode, language: .typescript)
    let view = bench.view
    view.openFind()
    let field = try #require(find(view, CodeViewID.findField) as? NSTextField)
    field.stringValue = "rank"
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    let count = try #require(find(view, CodeViewID.findCount) as? NSTextField)
    #expect(count.stringValue == "1 of 5")

    // The cursor goes back into the code, at its very start, and a key is typed there.
    let text = try #require(bench.textView)
    text.setSelectedRange(NSRange(location: 0, length: 0))
    bench.replace(NSRange(location: 0, length: 0), with: "x")
    let caret = text.selectedRange()
    #expect(caret == NSRange(location: 1, length: 0))
    let waiting = try #require(view.pendingSearch, "a search waits for the pause")
    await waiting.value
    #expect(view.findMatches.count == 5, "the highlights are of the text of now")
    #expect(text.selectedRange() == caret, "the cursor stays where the owner types")
    bench.replace(text.selectedRange(), with: "y")
    #expect(view.text.hasPrefix("xy"), "the next key lands at the cursor, not on a match")

    // ⌘G still goes to a match.
    let next = try #require(keyEvent("g", .command, code: 0))
    #expect(view.handleKey(next))
    #expect(view.findMatches.contains(text.selectedRange()))
}

/// From the check of wave 2: after a search that an edit ran, Cmd-G goes to
/// the match that the count names ("1 of 5" goes to the first), not past it.
@MainActor @Test func dyn_cmdGAfterTypingGoesToTheMatchTheCountNames() async throws {
    let bench = FixCodeBench(a26SampleCode, language: .typescript)
    let view = bench.view
    view.openFind()
    let field = try #require(find(view, CodeViewID.findField) as? NSTextField)
    field.stringValue = "rank"
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    let count = try #require(find(view, CodeViewID.findCount) as? NSTextField)
    let text = try #require(bench.textView)
    text.setSelectedRange(NSRange(location: 0, length: 0))
    bench.replace(NSRange(location: 0, length: 0), with: "x")
    let waiting = try #require(view.pendingSearch)
    await waiting.value
    #expect(count.stringValue == "1 of 5")
    let next = try #require(keyEvent("g", .command, code: 0))
    #expect(view.handleKey(next))
    #expect(text.selectedRange() == view.findMatches[0] && view.currentMatch == 0 && count.stringValue == "1 of 5")
    #expect(view.handleKey(next))
    #expect(text.selectedRange() == view.findMatches[1] && count.stringValue == "2 of 5", "then on")
}
