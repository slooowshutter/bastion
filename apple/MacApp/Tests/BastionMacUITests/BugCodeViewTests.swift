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
