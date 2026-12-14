import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3685_editorAndDiffUpdateAndRestoreTheSameFunctionImmediately() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let changes = try #require((scene.dock.panel(DockReviewHost.panelID(.changes))?.view as? DockReviewView)?.body as? ChangesDrawerView)
    try #require(press(changes, ChangesID.file(Fixture.reviewFile)))
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(scene.dock.panel(DockReviewHost.filePanelID(Fixture.reviewFile))?.view as? EditorView)
    let code = try #require(find(editor, EditorID.code) as? CodeView)
    let original = code.text
    let pos = (original as NSString).range(of: ".sort(").location
    try #require(pos != NSNotFound)
    let index = try #require(changes.model.diffRows.firstIndex {
        if case .line(let line, _) = $0 { return line.kind == .added && line.text.contains(".sort(") }
        return false
    })
    func check(_ color: NSColor) throws {
        scene.root.layoutSubtreeIfNeeded()
        #expect(code.text == original)
        #expect(close(code.textColor(at: pos + 1), color, tolerance: 1))
        let row = try #require(find(changes, ChangesID.diffRow(index)))
        let line = try #require(row.subviews.compactMap { ($0 as? NSTextField)?.attributedStringValue }.first { $0.string.contains(".sort(") })
        let start = (line.string as NSString).range(of: ".sort(").location + 1
        let actual = line.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor
        #expect(close(actual, color, tolerance: 1))
    }

    try check(Theme.Code.fg)
    let custom = RGB(red: 0xcd, green: 0x03, blue: 0xf2)
    scene.style.setCodeColor(custom, for: .functions)
    try check(custom.color())
    let view = CodeView()
    view.text = "// 🎿\nrun\nreturn x"
    view.language = .typescript
    let window = host(view, size: NSSize(width: 720, height: 400))
    defer { window.orderOut(nil) }
    let input = try #require(find(view, CodeViewID.text) as? NSTextView)
    let name = (view.text as NSString).range(of: "run")
    #expect(!close(view.textColor(at: name.location), custom.color(), tolerance: 1))
    input.insertText("()", replacementRange: NSRange(location: NSMaxRange(name), length: 0))
    #expect(close(view.textColor(at: name.location), custom.color(), tolerance: 1))
    #expect(view.text == "// 🎿\nrun()\nreturn x")
    scene.style.setCodeColor(nil, for: .functions)
    try check(Theme.Code.fg)
}
