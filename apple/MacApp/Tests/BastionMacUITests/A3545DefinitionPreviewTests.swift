import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private struct A3545Editor {
    let code: CodeView
    let text: NSTextView
    let window: NSWindow

    init(path: String = "web/src/score.ts", width: CGFloat = 600) throws {
        var model = EditorModel()
        let source = "// ⚽️\n  export const score = () => 1\n\nscore()\n"
        model.document = EditorDocument(path: path, revision: "r1", text: source, lineEnds: .lf, hasBOM: false, readOnly: nil)
        let editor = EditorView(model: model)
        window = host(editor, size: NSSize(width: width, height: 360))
        editor.layoutSubtreeIfNeeded()
        let view = try #require(find(editor, EditorID.code) as? CodeView)
        code = view
        text = try #require(find(view, CodeViewID.text) as? NSTextView)
    }

    var preview: NSView? { find(code, "code.definition") }

    func point(at needle: String) throws -> NSPoint {
        let range = (text.string as NSString).range(of: needle, options: .backwards)
        try #require(range.location != NSNotFound)
        let manager = try #require(text.layoutManager)
        let container = try #require(text.textContainer)
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let box = manager.boundingRect(forGlyphRange: glyphs, in: container)
        let origin = text.textContainerOrigin
        return text.convert(NSPoint(x: origin.x + box.midX, y: origin.y + box.midY), to: nil)
    }

    func move(_ needle: String = "score") throws {
        let event = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: try point(at: needle), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        text.mouseMoved(with: event)
    }
}

@MainActor @Test func a3545_delayedCardUsesRealEditorTextAndDoesNotInterceptCommandClick() async throws {
    let editor = try A3545Editor(width: 248)
    defer { editor.window.close() }
    let before = editor.code.definitionsReadCount
    let selected = editor.text.selectedRange()
    try editor.move()
    #expect(editor.code.definitionsReadCount == before)
    #expect(editor.preview == nil)
    let pending = try #require(editor.code.pendingPreview)
    await pending.value
    let card = try #require(editor.preview)
    #expect(editor.code.bounds.contains(card.frame))
    #expect(card.hitTest(NSPoint(x: card.frame.midX, y: card.frame.midY)) == nil)
    #expect(Set(card.subviews.compactMap { ($0 as? NSTextField)?.stringValue }) == [
        "export const score = () => 1", "web/src/score.ts:2, ⌘-click to open",
    ])
    #expect(editor.text.selectedRange() == selected)
    let click = try #require(NSEvent.mouseEvent(
        with: .leftMouseDown, location: try editor.point(at: "score"), modifierFlags: .command,
        timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    editor.text.mouseDown(with: click)
    #expect(editor.preview == nil)
    #expect(editor.code.cursorLine == 2)
}

@MainActor @Test func a3545_newTextAndNavigationInvalidatePendingAndVisibleDefinitions() async throws {
    let editor = try A3545Editor()
    defer { editor.window.close() }
    try editor.move()
    let pending = try #require(editor.code.pendingPreview)
    editor.code.text = "let score = 55\nprint(score)\n" + String(repeating: "\n", count: 60)
    editor.code.layoutSubtreeIfNeeded()
    await pending.value
    #expect(editor.preview == nil)
    try editor.move()
    await editor.code.pendingPreview?.value
    let preview = try #require(editor.preview)
    #expect(preview.subviews.contains { ($0 as? NSTextField)?.stringValue == "let score = 55" })
    let scroll = try #require(editor.text.enclosingScrollView)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(editor.preview == nil)
    editor.code.show(line: 1, flash: false)
    try editor.move()
    let navigating = try #require(editor.code.pendingPreview)
    editor.code.show(line: 2, flash: false)
    await navigating.value
    #expect(editor.preview == nil)
}

@MainActor @Test func a3545_noEnvPreviewAndNoLinkOnDeclaration() async throws {
    let env = try A3545Editor(path: "web/.env.local")
    defer { env.window.close() }
    try env.move()
    #expect(env.code.pendingPreview == nil)
    let editor = try A3545Editor()
    defer { editor.window.close() }
    try editor.move("const score =")
    await editor.code.pendingPreview?.value
    #expect(editor.preview == nil)
}
