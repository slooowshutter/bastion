import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A936: the Editor page of Settings and what its settings do
// on every open editor. Each test keeps the settings in defaults of its own
// (a suite name), never the app's. A test that draws in a theme puts the
// default back with no wait in between (tasks/A921.md). Pictures in
// /tmp/a936-shots/.

private let a936Shots = URL(fileURLWithPath: "/tmp/a936-shots")

/// A Swift file with nested indents, a blank line inside a block, a line
/// longer than the editor, and a name used far from its declaration.
private let a936Code = """
    import Foundation

    struct Standings {
        var rows: [Row] = []

        func rank(of member: Member) -> Int {
            let above = rows.filter { $0.total > member.total }

            return above.count + 1
        }
    }

    // A comment that is far longer than the width of the editor, so that wrapping long lines has something to wrap, word after word, until it ends here.
    let table = Standings()
    """

/// Fresh settings on defaults of their own, with the suite to remove.
@MainActor
private func a936Settings() throws -> (settings: EditorSettings, suite: String) {
    let suite = "a936-\(UUID().uuidString)"
    return (EditorSettings(defaults: try #require(UserDefaults(suiteName: suite))), suite)
}

@MainActor
private func a936Editor(_ settings: EditorSettings, width: CGFloat = 900) -> (editor: EditorView, window: NSWindow) {
    var model = EditorModel()
    model.document = EditorDocument(path: "web/lib/scoring/Standings.swift", revision: "r1", text: a936Code, lineEnds: .lf, hasBOM: false, readOnly: nil)
    model.hostName = "Home Mac"
    let editor = EditorView(model: model, settings: settings)
    let window = host(editor, size: NSSize(width: width, height: 560))
    editor.layoutSubtreeIfNeeded()
    return (editor, window)
}

@MainActor
private func a936Code(_ editor: EditorView) throws -> (code: CodeView, text: NSTextView) {
    let code = try #require(find(editor, EditorID.code) as? CodeView)
    let text = try #require(find(code, CodeViewID.text) as? NSTextView)
    return (code, text)
}

/// The rows of `line`, as the layout has them.
@MainActor
private func a936Rows(_ textView: NSTextView, line: NSRange) -> Int {
    guard let manager = textView.layoutManager else { return 0 }
    let glyphs = manager.glyphRange(forCharacterRange: line, actualCharacterRange: nil)
    var rows = 0
    manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, _ in rows += 1 }
    return rows
}

@MainActor @Test func a936_eachSettingShowsOnAnOpenEditorAtOnceAndComesBackOnTheSameDefaults() throws {
    let (settings, suite) = try a936Settings()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let (editor, window) = a936Editor(settings)
    defer { window.close() }
    var (code, textView) = try a936Code(editor)
    let ns = a936Code as NSString
    let longLine = ns.range(of: "// A comment that is far longer")
    let lineOfLong = ns.lineRange(for: longLine)

    // The web's initial values: 12.5 on lines of 20, tabs of 4, no wrap, the guides and the hint.
    #expect(settings.look == .initial)
    #expect(code.codeFont.pointSize == 12.5 && code.lineHeight == 20)
    #expect((textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 12.5)
    #expect(a936Rows(textView, line: lineOfLong) == 1, "one row: it scrolls sideways")
    #expect(textView.frame.width > 900, "the long line makes the code wider than the editor")
    #expect(isShown(editor, EditorID.hint) && text(editor, EditorID.hint) == "Hold ⌘ and click a name to open its definition")
    let pathFrame = try #require(find(editor, EditorID.path)).frame
    let hintFrame = try #require(find(editor, EditorID.hint)).frame
    let closeFrame = try #require(find(editor, EditorID.close)).frame
    #expect(pathFrame.maxX <= hintFrame.minX - CodeLook.hintGap && hintFrame.maxX < closeFrame.minX)
    let guidesOn = try Snapshotter.png(of: editor, size: editor.bounds.size)

    // The font size: the code, its lines and its numbers at once.
    settings.set(.size, to: "14")
    editor.layoutSubtreeIfNeeded()
    #expect(code.codeFont.pointSize == 14 && code.lineHeight == 22)
    #expect((textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 14)
    let style = try #require(textView.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(style.minimumLineHeight == 22 && style.maximumLineHeight == 22)
    #expect(textView.string == a936Code, "the text stays")

    // The tab size: a tab is that many columns.
    settings.set(.tabSize, to: "2")
    let column = (" " as NSString).size(withAttributes: [.font: code.codeFont]).width
    let tabs = try #require(textView.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(abs(tabs.defaultTabInterval - 2 * column) < 0.01)

    // Wrapping: the long line breaks into rows at the width of the code, and nothing scrolls sideways.
    settings.set(.wrap, to: "true")
    editor.layoutSubtreeIfNeeded()
    let scroll = try #require(textView.enclosingScrollView)
    #expect(a936Rows(textView, line: lineOfLong) > 1, "the long line wraps")
    #expect(textView.frame.width <= scroll.contentSize.width + 0.5 && !scroll.hasHorizontalScroller)
    // The next line's number stands beside the first row of its line, after the wrapped rows.
    #expect(code.cursorLine == 1)

    // The guides: the picture changes where an indent is, and comes back without them.
    settings.set(.size, to: nil)
    settings.set(.tabSize, to: nil)
    settings.set(.wrap, to: nil)
    editor.layoutSubtreeIfNeeded()
    #expect(try Snapshotter.png(of: editor, size: editor.bounds.size) == guidesOn, "the same editor again")
    settings.set(.guides, to: "false")
    editor.layoutSubtreeIfNeeded()
    let guidesOff = try Snapshotter.png(of: editor, size: editor.bounds.size)
    // The first guide of "let above" (8 columns in): a line at the code's left edge, under the body of `rank`.
    let lineTop = Theme.Code.headHeight + Theme.Code.paddingTop + CGFloat(6) * code.lineHeight
    let space = (" " as NSString).size(withAttributes: [.font: code.codeFont]).width
    let x = Theme.Code.gutterWidth + 4 * space + 0.5
    let on = try #require(Snapshotter.color(in: guidesOn, at: NSPoint(x: x, y: lineTop + code.lineHeight / 2)))
    let off = try #require(Snapshotter.color(in: guidesOff, at: NSPoint(x: x, y: lineTop + code.lineHeight / 2)))
    #expect(!close(on, off, tolerance: 1), "a guide shows at the second level of the indent")
    #expect(close(off, Theme.Color.bg, tolerance: 2) || close(off, Theme.Code.activeLine, tolerance: 2), "no guide when off")

    // The hint goes, and comes back; a narrow editor has none.
    settings.set(.hint, to: "false")
    editor.layoutSubtreeIfNeeded()
    #expect(!isShown(editor, EditorID.hint))
    settings.set(.hint, to: "true")
    editor.layoutSubtreeIfNeeded()
    #expect(isShown(editor, EditorID.hint))
    let narrow = a936Editor(settings, width: CodeLook.hintMinWidth - 20)
    defer { narrow.window.close() }
    #expect(!isShown(narrow.editor, EditorID.hint), "under 620 wide, as the web's container query")

    // Saved: a new editor on the same defaults shows them, the halves of a conflict too.
    settings.set(.size, to: "13")
    settings.set(.wrap, to: "true")
    settings.set(.tabSize, to: "2")
    let again = EditorSettings(defaults: settings.defaults)
    #expect(again.look == EditorLook(size: 13, tabSize: 2, wrap: true, guides: false, hint: true))
    let (second, secondWindow) = a936Editor(again)
    defer { secondWindow.close() }
    (code, textView) = try a936Code(second)
    #expect(code.look == again.look && code.codeFont.pointSize == 13 && code.lineHeight == 21)
    #expect(try #require(find(second, EditorID.mine) as? CodeView).look == again.look)
    #expect(try #require(find(second, EditorID.theirs) as? CodeView).look == again.look)
    // A value the row does not take is not saved.
    again.set(.size, to: "40")
    #expect(again.value(of: .size) == "13")
}

@MainActor @Test func a936_aCommandClickOnANameOpensItsDefinitionInTheFile() throws {
    let (settings, suite) = try a936Settings()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let (editor, window) = a936Editor(settings)
    defer { window.close() }
    let (code, textView) = try a936Code(editor)
    let ns = a936Code as NSString
    // `Standings` used on the last line is declared on line 3; the declaration itself is no link.
    let use = ns.range(of: "Standings()")
    #expect(code.definitionLine(ofNameAt: use.location + 2) == 3)
    #expect(code.definitionLine(ofNameAt: ns.range(of: "struct Standings").location + 8) == nil)
    #expect(code.definitionLine(ofNameAt: ns.range(of: "rows.filter").location) == 4, "a member declared with var")
    #expect(code.definitionLine(ofNameAt: ns.range(of: "Foundation").location) == nil, "a name the file does not declare")

    // ⌘-click on the use: the cursor goes to the definition's line.
    let manager = try #require(textView.layoutManager)
    let container = try #require(textView.textContainer)
    let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: use.location, length: 9), actualCharacterRange: nil)
    var box = manager.boundingRect(forGlyphRange: glyphs, in: container)
    box.origin.x += textView.textContainerOrigin.x
    box.origin.y += textView.textContainerOrigin.y
    let point = textView.convert(NSPoint(x: box.midX, y: box.midY), to: nil)
    let click = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1))
    #expect(code.cursorLine == 1)
    textView.mouseDown(with: click)
    #expect(code.cursorLine == 3, "the line of `struct Standings`")
}

// MARK: - The page

/// A Settings window that never comes on the screen, on a style model and editor settings of their own.
@MainActor
private final class A936Scene {
    let suite = "a936-page-\(UUID().uuidString)"
    let controller: SettingsWindowController
    let settings: EditorSettings
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        let defaults = try #require(UserDefaults(suiteName: suite))
        let style = StyleModel(defaults: defaults)
        style.select(theme)
        settings = EditorSettings(defaults: defaults)
        controller = SettingsWindowController(style: style, drawsLights: true)
        controller.model.editorSettings = settings
        controller.model.page = .editor
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the changes, kept as `/tmp/a936-shots/<name>`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try FileManager.default.createDirectory(at: a936Shots, withIntermediateDirectories: true)
        try png.write(to: a936Shots.appendingPathComponent(name))
        return png
    }
}

@MainActor @Test func a936_thePageIsInTheSidebarInTheWebsPlaceAndTheSearchFindsEachRow() throws {
    let scene = try A936Scene()
    defer { scene.finish() }
    let model = scene.model
    // In the web's order: after Theme (and the pages of its group before it), before Terminal and the others.
    let order = SettingsPage.groups.joined().map(\.id)
    let shown = model.sidebar.joined().map(\.id)
    #expect(shown.contains(.editor) && model.current.id == .editor)
    #expect(shown == order.filter { shown.contains($0) }, "the sidebar keeps the web's order")
    let group = try #require(model.sidebar.first { $0.contains { $0.id == .theme } })
    #expect(group.firstIndex { $0.id == .editor } ?? 0 > group.firstIndex { $0.id == .theme } ?? 0, "in the group of the look, after Theme")
    // The web's rows, in its order, but for "Code font".
    #expect(SettingsPage.editor.rows(model).map(\.label) == ["Font size", "Tab size", "Wrap long lines", "Indent guides", "Show the ⌘-click hint"])
    // The search finds each row by its label, under the page's name.
    for row in SettingsPage.editor.rows(model) {
        model.query = row.label
        let found = try #require(model.results?.first { $0.page.id == .editor })
        #expect(found.rows.map(\.id).contains(row.id), "\(row.label)")
    }
    model.query = "zoom"
    #expect(model.results?.first { $0.page.id == .editor }?.rows.map(\.label) == ["Font size"])
    model.query = ""

    // A choice of the page reaches the store, and every editor on it.
    scene.settings.set(.size, to: "14")
    #expect(scene.settings.value(of: .size) == "14" && scene.settings.look.size == 14)
}

@MainActor @Test func a936_picturesOfThePageInThreeThemes() throws {
    for theme in ["graphite", "cursor", "clay"] {
        let scene = try A936Scene(theme: theme)
        defer { scene.finish() }
        _ = try scene.shot("\(theme)-editor-page.png")
        if theme == "graphite" {
            // Changed values, and the Theme page beside it, as the same window draws it.
            scene.settings.set(.size, to: "13")
            scene.settings.set(.tabSize, to: "2")
            scene.settings.set(.wrap, to: "true")
            _ = try scene.shot("graphite-editor-page-changed.png")
            scene.model.page = .theme
            _ = try scene.shot("graphite-theme-page.png")
            scene.model.page = .editor
            scene.model.query = "wrap"
            _ = try scene.shot("graphite-search-wrap.png")
        }
    }
}

@MainActor @Test func a936_picturesOfAnEditorWithEachSetting() throws {
    for theme in ["graphite", "cursor", "clay"] {
        let (settings, suite) = try a936Settings()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        Theme.style = StyleTokens.of(theme)
        defer { Theme.style = Theme.defaultStyle }
        try FileManager.default.createDirectory(at: a936Shots, withIntermediateDirectories: true)
        let (editor, window) = a936Editor(settings)
        defer { window.close() }
        try Snapshotter.png(of: editor, size: editor.bounds.size).write(to: a936Shots.appendingPathComponent("\(theme)-editor-initial.png"))
        settings.set(.size, to: "14")
        settings.set(.wrap, to: "true")
        editor.layoutSubtreeIfNeeded()
        try Snapshotter.png(of: editor, size: editor.bounds.size).write(to: a936Shots.appendingPathComponent("\(theme)-editor-14-wrap.png"))
    }
}

@MainActor @Test func a936_theHalvesOfAConflictCountTheirOwnLinesAtTheSettingsSize() throws {
    let (settings, suite) = try a936Settings()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    settings.set(.size, to: "13")
    let (editor, window) = a936Editor(settings)
    defer { window.close() }
    var model = editor.model
    model.conflict = EditorModel.Conflict(theirs: "one\ntwo\nthree\nfour", revision: "r2")
    editor.model = model
    editor.layoutSubtreeIfNeeded()
    // The halves get their text set straight: their lines are read again, at the size of the settings.
    let theirs = try #require(find(editor, EditorID.theirs) as? CodeView)
    let mine = try #require(find(editor, EditorID.mine) as? CodeView)
    #expect(theirs.lineCount == 4 && mine.lineCount == a936Code.components(separatedBy: "\n").count)
    #expect(theirs.codeFont.pointSize == 13 && mine.lineHeight == 21)
}

/// The time that the search for declarations takes on `text`, through a ⌘-click's question on its first name.
@MainActor
private func a936DefinitionTime(_ text: String) -> Duration {
    let code = CodeView()
    code.text = text
    let clock = ContinuousClock()
    let start = clock.now
    _ = code.definitionLine(ofNameAt: 0)
    return clock.now - start
}

@MainActor @Test func a936_aCraftedFileNeverHoldsTheSearchForDeclarations() throws {
    // The security review of A936: an agent's file must not make the pattern backtrack for long.
    // 5,000 attributes with no closing and no keyword, on one line (longer than a declaration is read).
    let attributes = "a\n" + String(repeating: "@a( ", count: 5_000) + "\n" + "let b = 1\n"
    #expect(a936DefinitionTime(attributes) < .milliseconds(250))
    // Lines just short enough to be read, each the worst case of the pattern, up to the size the editor opens.
    let worst = String(repeating: "@a( ", count: (CodeLook.declarationLineMax - 4) / 4) + "x"
    let lines = Array(repeating: worst, count: (Limits.fileReadMaxBytes - 4_096) / (worst.utf8.count + 1))
    let many = "a\n" + lines.joined(separator: "\n")
    #expect(many.utf8.count <= Limits.fileReadMaxBytes)
    #expect(a936DefinitionTime(many) < .seconds(1))
    let words = String(repeating: "static private public ", count: (CodeLook.declarationLineMax - 4) / 22)
    let modifiers = "a\n" + Array(repeating: words, count: (Limits.fileReadMaxBytes - 4_096) / (words.utf8.count + 1)).joined(separator: "\n")
    #expect(a936DefinitionTime(modifiers) < .seconds(1))
    // A 1 MB line, and short lines up to the size: no wait either.
    #expect(a936DefinitionTime("a\n" + String(repeating: "x", count: 1_048_576)) < .milliseconds(250))
    #expect(a936DefinitionTime("a\n" + Array(repeating: "x y", count: 120_000).joined(separator: "\n")) < .seconds(1))
    // The pattern still finds a declaration among them, and leaves a name in a long line alone.
    let code = CodeView()
    code.text = "let first = 1\n" + String(repeating: "@a( ", count: 400) + "\nprivate(set) var second = first\nfunc " + String(repeating: "z", count: 2_000)
    let ns = code.text as NSString
    #expect(code.definitionLine(ofNameAt: ns.range(of: "= first").location + 2) == 1)
    #expect(code.definitionLine(ofNameAt: ns.range(of: "zzz").location) == nil, "a line longer than a declaration is not read")
}
