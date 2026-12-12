import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Bugs of the code view found in the clean-up of 12 Dec 2026.

@MainActor
private func bugCodeView(_ text: String) -> (view: CodeView, window: NSWindow) {
    let view = CodeView()
    view.text = text
    let window = host(view, size: NSSize(width: 720, height: 400))
    view.layoutSubtreeIfNeeded()
    return (view, window)
}

@MainActor @Test func bug_crlfLinesAreCountedForTheDocumentHeight() throws {
    let text = (1...200).map { "line \($0)" }.joined(separator: "\r\n") + "\nlast"
    let (view, window) = bugCodeView(text)
    let textView = try #require(find(view, CodeViewID.text) as? NSTextView)
    #expect(textView.frame.height >= 200 * Theme.Code.lineHeight, "\(textView.frame)")
    #expect(textView.frame.width < 720 * 2, "\(textView.frame)")
    window.close()
}

@MainActor @Test func bug_shiftCommandLetterIsNotTakenByTheCodeView() {
    let (view, window) = bugCodeView("one\ntwo\n")
    for letter in ["f", "l", "s"] {
        let event = keyEvent(letter, [.command, .shift])
        #expect(event.map { !view.handleKey($0) } == true, "shift-command-\(letter)")
    }
    #expect(!isShown(view, CodeViewID.lineBar) && !isShown(view, CodeViewID.findBar))
    window.close()
}

@MainActor @Test func bug_theUnderlineOfAnArmedNameGoesWhenTheTextChanges() throws {
    let text = "struct Standings {}\n\nlet table = Standings()\n"
    let (view, window) = bugCodeView(text)
    defer { window.close() }
    let textView = try #require(find(view, CodeViewID.text) as? NSTextView)
    let manager = try #require(textView.layoutManager)
    let container = try #require(textView.textContainer)
    let use = (text as NSString).range(of: "Standings()").location
    let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: use, length: 9), actualCharacterRange: nil)
    let box = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let point = textView.convert(NSPoint(x: box.midX + textView.textContainerOrigin.x, y: box.midY + textView.textContainerOrigin.y), to: nil)
    func move(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    }
    textView.mouseMoved(with: try move(.command))
    #expect(manager.temporaryAttribute(.underlineStyle, atCharacterIndex: use, effectiveRange: nil) != nil, "the name is armed")
    textView.insertText("xx", replacementRange: NSRange(location: 0, length: 0))
    textView.mouseMoved(with: try move([]))
    var underlined: [Int] = []
    for offset in 0..<(textView.string as NSString).length where manager.temporaryAttribute(.underlineStyle, atCharacterIndex: offset, effectiveRange: nil) != nil {
        underlined.append(offset)
    }
    #expect(underlined.isEmpty, "underlined at \(underlined)")
}

@MainActor @Test func bug_theFlashKeepsTheFindMarksOfItsLine() throws {
    let text = "alpha\nbeta needle\ngamma\n"
    let (view, window) = bugCodeView(text)
    defer { window.close() }
    let textView = try #require(find(view, CodeViewID.text) as? NSTextView)
    let manager = try #require(textView.layoutManager)
    view.openFind()
    #expect(type(view, CodeViewID.findField, "needle"))
    view.show(line: 2, flash: true)
    view.show(line: 1, flash: false)
    let at = (text as NSString).range(of: "needle").location
    let color = manager.temporaryAttribute(.backgroundColor, atCharacterIndex: at, effectiveRange: nil) as? NSColor
    #expect(color == Theme.Code.findMatch, "\(String(describing: color))")
}
