import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3931_fullDeclarationReturnsWhenThePaneExpandsEvenIfTheCodeStillScrolls() throws {
    let before = AppearanceSettings.current
    defer { AppearanceSettings.current = before }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    var model = ChangesDrawerModel()
    let path = "source/prefs.ts"
    let place = "export type Préférence = {"
    model.files = [ChangedFile(path: path, added: 1, removed: 1)]
    model.selectedPath = path
    model.hunks = UnifiedDiff.parse("@@ -12,2 +12,2 @@ \(place)\n-previous\n+\(String(repeating: "text", count: 40))\n };\n")
    let drawer = ChangesDrawerView(model: model)
    let window = host(drawer, size: drawerBodySize)
    defer { window.close() }
    let table = try #require(find(drawer, ChangesID.diff) as? NSTableView)
    var actions: [ChangesDrawerAction] = []
    drawer.onAction = { actions.append($0) }
    @MainActor func heading() throws -> NSTextField {
        drawer.layoutSubtreeIfNeeded()
        let row = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        return try #require(row.subviews.compactMap { $0 as? NSTextField }.first { !$0.stringValue.isEmpty })
    }
    let full = try heading().attributedStringValue
    try #require(full.string == place)
    let name = (place as NSString).range(of: "Préférence")
    #expect(full.attribute(.foregroundColor, at: name.location, effectiveRange: nil) as? NSColor == Theme.Color.soft)
    #expect(full.attribute(.foregroundColor, at: NSMaxRange(name), effectiveRange: nil) as? NSColor == Theme.Review.faint)
    #expect(table.bounds.width > drawer.bounds.width)
    for _ in 0..<2 {
        window.setContentSize(NSSize(width: 290, height: 340))
        #expect(try heading().stringValue == "type Préférence")
        window.setContentSize(drawerBodySize)
        #expect(try heading().stringValue == place)
        drawer.activateDiffRow(0)
    }
    #expect(actions == Array(repeating: .openLine(path: path, line: 12), count: 2))
    window.setContentSize(NSSize(width: 290, height: 340))
    AppearanceSettings.current.layout = .classic
    #expect(try heading().stringValue == place)
}
