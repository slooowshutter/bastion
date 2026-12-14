import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3920Model(_ context: String) -> ChangesDrawerModel {
    var model = ChangesDrawerModel()
    model.files = [
        ChangedFile(path: "app/score.ts", added: 1, removed: 1),
        ChangedFile(path: "docs/Guide.md", oldPath: "docs/Notes.md", status: .renamed, added: 0, removed: 0),
        ChangedFile(path: "icon.png", binary: true),
    ]
    model.selectedPath = model.files[0].path
    model.hunks = UnifiedDiff.parse("@@ -9 +17 @@ \(context)\n-before\n+after\n")
    return model
}

@MainActor private func a3920Heading(_ view: ChangesDrawerView) throws -> NSTextField {
    view.layoutSubtreeIfNeeded()
    let table = try #require(find(view, ChangesID.diff) as? NSTableView)
    let row = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    #expect(row.toolTip == "Open at line 17")
    return try #require(row.subviews.compactMap { $0 as? NSTextField }.first { !$0.stringValue.isEmpty })
}

@MainActor @Test func a3920_notionShowsTheDeclarationAndSeparatorsAndReturnsToClassicInPlace() throws {
    let saved = AppearanceSettings.current
    let before = Theme.style
    defer {
        AppearanceSettings.current = saved
        Theme.style = before
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    let full = "export async function scoreFight(value: number) {"
    let model = a3920Model(full)
    let view = ChangesDrawerView(model: model)
    let size = NSSize(width: 290, height: 340)
    let window = host(view, size: size)
    defer { window.close() }
    var actions = [ChangesDrawerAction]()
    view.onAction = { actions.append($0) }
    let separator = "changes.separator"
    let first = ChangesID.file(model.files[0].path)
    let second = ChangesID.file(model.files[1].path)
    let last = ChangesID.file(model.files[2].path)
    #expect(try a3920Heading(view).stringValue == full)
    #expect(find(view, separator) == nil)

    AppearanceSettings.current.layout = .notion
    func checkNotion() throws {
        let text = try a3920Heading(view).attributedStringValue
        try #require(text.string == "function scoreFight")
        let kind = text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let name = text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor
        #expect(kind == Theme.Review.faint && name == Theme.Color.soft)
        for id in [first, second] {
            let row = try #require(find(view, id))
            let line = try #require(find(row, separator))
            #expect(line.frame.maxY == row.bounds.height && line.frame.width == row.bounds.width)
            #expect(line.layer?.backgroundColor == Theme.Color.line.cgColor)
        }
        let final = try #require(find(view, last))
        #expect(find(final, separator) == nil && labels(final).contains("Binary"))
    }
    try checkNotion()
    Attachment.record(try Snapshotter.png(of: view, size: size), named: "a3920-dark.png")
    var style = StyleSettings()
    let colors = style.look.colors
    style.setCustom(ThemeCustom(line: colors.soft, colors: [
        .window: colors.text, .sheet: colors.text, .text: colors.sheet, .soft: colors.raised,
    ]), for: style.themeID)
    Theme.style = StyleTokens(style.look)
    view.applyColors()
    try checkNotion()
    Attachment.record(try Snapshotter.png(of: view, size: size), named: "a3920-light.png")
    #expect(actions.isEmpty)
    view.activateDiffRow(0)
    view.activateDiffRow(2)
    try #require(press(view, second))
    #expect(actions == [.openLine(path: "app/score.ts", line: 17), .openLine(path: "app/score.ts", line: 17),
                        .select("docs/Guide.md")])
    AppearanceSettings.current.layout = .classic
    let restored = try a3920Heading(view)
    #expect(restored.stringValue == full && restored.textColor == Theme.Review.mute)
    #expect(find(view, separator) == nil)
}

@MainActor @Test func a3920_hunkFallbacksAndChangingFileRowsNeverReuseAnOldName() throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    let view = ChangesDrawerView(model: a3920Model("public class func make() -> Self {"))
    let window = host(view, size: NSSize(width: 260, height: 320))
    defer { window.close() }
    #expect(try a3920Heading(view).stringValue == "func make")
    for (context, expected) in [
        ("export type Standing = {", "type Standing"),
        ("", "From line 17"),
        ("pub fn rank<T>(items: &[T])", "fn rank"),
        ("// function inAComment()", "// function inAComment()"),
        ("import type Standing from './rank'", "import type Standing from './rank'"),
        ("actor Inbox {", "actor Inbox"),
        ("# A section about class names", "# A section about class names"),
        ("calculate(value)", "calculate(value)"),
    ] {
        var next = a3920Model(context)
        next.files.removeLast(2)
        view.model = next
        let heading = try a3920Heading(view)
        #expect(heading.stringValue == expected)
        #expect(find(view, "changes.separator") == nil)
        #expect(shownText(find(view, ChangesID.diffRow(2))).contains("after"))
    }
}
