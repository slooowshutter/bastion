import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4590_editorAndDiffApplyAndRestoreTheOperatorsColorTogether() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let changes = try #require((scene.dock.panel(DockReviewHost.panelID(.changes))?.view as? DockReviewView)?.body as? ChangesDrawerView)
    try #require(press(changes, ChangesID.file(Fixture.reviewFile)))
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(scene.dock.panel(DockReviewHost.filePanelID(Fixture.reviewFile))?.view as? EditorView)
    let code = try #require(find(editor, EditorID.code) as? CodeView)
    let original = code.text
    let expression = "other) => other > value).length + 1"
    let start = (original as NSString).range(of: expression).location
    try #require(start != NSNotFound)
    let index = try #require(changes.model.diffRows.firstIndex {
        if case .line(let line, _) = $0 { return line.kind == .added && line.text.contains(expression) }
        return false
    })
    func check(_ color: NSColor) throws {
        scene.root.layoutSubtreeIfNeeded()
        #expect(code.text == original)
        let row = try #require(find(changes, ChangesID.diffRow(index)))
        let fields = row.subviews.compactMap { ($0 as? NSTextField)?.attributedStringValue }
        let line = try #require(fields.first { $0.string.contains(expression) })
        let diffStart = (line.string as NSString).range(of: expression).location
        for (offset, symbol) in expression.utf16.enumerated() where "=>+".utf16.contains(symbol) {
            #expect(close(code.textColor(at: start + offset), color, tolerance: 1))
            let actual = line.attribute(.foregroundColor, at: diffStart + offset, effectiveRange: nil) as? NSColor
            #expect(close(actual, color, tolerance: 1))
        }
    }
    try check(Theme.Code.fg)
    let custom = RGB(red: 0xea, green: 0x07, blue: 0xd6)
    scene.style.setCodeColor(custom, for: .operators)
    try check(custom.color())
    scene.style.setCodeColor(nil, for: .operators)
    try check(Theme.Code.fg)
}

@MainActor @Test func a4590_themePreviewTakesTheOperatorsOverrideForThePlusSign() throws {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    style.select("graphite")
    // Isolate the + in the fourth sample line. Brackets already had a custom color.
    func plus() throws -> Data {
        let tokens = style.tokens
        let renderer = ImageRenderer(content: ThemePreview(tokens: tokens).frame(width: 1100))
        let image = try #require(renderer.cgImage)
        let prefix = "    return { rank: above.length " as NSString
        let face = tokens.monoFont(SettingsMetrics.previewCodeFont)
        let left = SettingsMetrics.previewSide + 2 * CGFloat(tokens.gap) + SettingsMetrics.previewGutter
        let x = left + prefix.size(withAttributes: [.font: face]).width
        let top = SettingsMetrics.previewTitleBar + CGFloat(tokens.tabBar) * SettingsMetrics.previewBarShare + SettingsMetrics.previewCodeTop
        let row = SettingsMetrics.previewCodeLeading
        let bounds = CGRect(x: x - 2, y: top + 3 * row, width: face.pointSize + 4, height: row)
        let crop = try #require(image.cropping(to: bounds.integral))
        return try #require(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
    }
    let baseline = try plus()
    style.setCodeColor(RGB(red: 0x10, green: 0xf0, blue: 0x80), for: .operators)
    let customized = try plus()
    #expect(baseline != customized)
    style.setCodeColor(nil, for: .operators)
    #expect(try plus() == baseline)
}
