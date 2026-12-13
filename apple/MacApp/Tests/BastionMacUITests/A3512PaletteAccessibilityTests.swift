import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3512Selection(_ list: PaletteListView) throws -> NSAccessibilityElement {
    try #require(list.accessibilitySelectedChildren()?.first as? NSAccessibilityElement)
}

@MainActor @Test func a3512_keyboardAndPointerChangeTheSpokenResultWithoutReplacingTheSearch() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    scene.controller.review?.openFile(Fixture.reviewFile, line: nil)
    palette.open(animated: false)
    let card = try #require(palette.card)
    let field = card.field
    let list = card.list
    #expect(card.accessibilityLabel() == "Command palette" && card.accessibilitySubrole() == .dialog)
    #expect(field.accessibilityRole() == .comboBox && field.isAccessibilityExpanded())
    #expect(field.accessibilityLinkedUIElements()?.first as? PaletteListView === list)
    #expect(list.accessibilityRole() == .list && list.accessibilityRowCount() == palette.items.count)
    let headings = (list.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        .filter { $0.accessibilityRole() != .row }.compactMap { $0.accessibilityLabel() }
    #expect(headings == ["Recently opened", "Files"])

    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.insertText("scft", replacementRange: editor.selectedRange())
    scene.root.layoutSubtreeIfNeeded()
    let first = try a3512Selection(list)
    #expect(first.accessibilityRole() == .row && first.isAccessibilitySelected())
    #expect(first.accessibilityLabel() == "score-fight.ts, web/lib/scoring")
    #expect(field.accessibilitySharedFocusElements()?.first as? NSAccessibilityElement === first)
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    let second = try a3512Selection(list)
    #expect(second.accessibilityIndex() == 1 && !first.isAccessibilitySelected())
    #expect(second.accessibilityLabel() == "score-fight.test.ts, web/lib/scoring")
    #expect(field.accessibilityValueDescription() == second.accessibilityLabel())
    #expect(field.accessibilityValue() == "scft" && editor.string == "scft")
    #expect(!first.accessibilityPerformPress())

    let rect = try #require(list.rect(ofRow: 0))
    try A905Pointer(window: scene.window).hover(at: CGPoint(x: rect.midX, y: rect.midY), in: list)
    let hovered = try a3512Selection(list)
    #expect(hovered.accessibilityFrameInParentSpace() == rect && hovered.accessibilityIndex() == 0)
    #expect(field.accessibilityValueDescription() == hovered.accessibilityLabel())
    #expect(!second.accessibilityPerformPress() && hovered.accessibilityPerformPress())
    #expect(!palette.isOpen && !field.isAccessibilityExpanded() && !hovered.accessibilityPerformPress())
}

@MainActor @Test func a3512_voiceOverCanRevealDistantOptionsButCannotActivateInvisibleOrCoveredGears() throws {
    let scene = try A905Scene(theme: "cursor")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    var opened: [String] = []
    palette.openSettingsPage = { _, id in opened.append(id) }
    palette.open(">", animated: false)
    let card = try #require(palette.card)
    let list = card.list
    let index = try #require(palette.items.lastIndex { $0.gear != nil })
    let key = palette.items[index].key
    let rows = try #require(list.accessibilityRows() as? [NSAccessibilityElement])
    let row = rows[index]
    #expect(list.accessibilityVisibleRows()?.count ?? 0 < rows.count)
    #expect(!row.accessibilityPerformPress() && palette.isOpen)
    list.setAccessibilitySelectedChildren([row])
    #expect(list.visibleRect.intersects(row.accessibilityFrameInParentSpace()))
    #expect(row.isAccessibilitySelected() && palette.selected == index)
    #expect(try a3512Selection(list) === row)
    let gear = try #require(list.accessibilityVisibleChildren()?.first as? NSAccessibilityElement)
    #expect(gear.accessibilityRole() == .button)
    let sheet = NSView(frame: scene.controller.root.bounds)
    scene.controller.root.addSubview(sheet)
    #expect(!gear.accessibilityPerformPress() && !row.accessibilityPerformPress())
    list.setAccessibilitySelectedRows([rows[0]])
    #expect(palette.selected == index)
    sheet.removeFromSuperview()
    card.isHidden = true
    #expect(!gear.accessibilityPerformPress() && !row.accessibilityPerformPress())
    card.isHidden = false
    #expect(gear.accessibilityPerformPress() && !palette.isOpen)
    #expect(opened.map { "set:\($0)" } == [key])
    palette.open(">", animated: false)
    palette.hover(index)
    palette.card?.list.showSelected()
    #expect(!gear.accessibilityPerformPress() && !row.accessibilityPerformPress())
    #expect(list.accessibilityRows()?.isEmpty == true && palette.isOpen)
}

@MainActor @Test func a3512_changedQueryNoResultsAndDisabledCommandsRejectOldActions() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let usage = NSButton()
    var runs = 0
    scene.controller.paletteActions.usage = PaletteActions.Action(isOn: { usage.isEnabled }) { runs += 1 }
    palette.open(">usage", animated: false)
    let card = try #require(palette.card)
    let row = try a3512Selection(card.list)
    #expect(row.accessibilityLabel()?.contains("Usage: Show the usage") == true)
    row.setAccessibilityEnabled(false)
    #expect(!row.accessibilityPerformPress())
    row.setAccessibilityEnabled(true)
    usage.isEnabled = false
    #expect(!row.accessibilityPerformPress() && runs == 0)
    usage.isEnabled = true
    card.field.stringValue = ">something else"
    #expect(!row.accessibilityPerformPress())
    palette.setText(">zzzzzzzzzzzzzzzzz")
    #expect(card.list.accessibilityRowCount() == 0 && card.list.accessibilitySelectedRows()?.isEmpty == true)
    #expect(card.field.accessibilityValueDescription() == "No results")
    palette.setText("zzzzzzzzzzzzzzzzz")
    let note = try #require(card.list.accessibilityChildren()?.first as? NSAccessibilityElement)
    #expect(note.accessibilityRole() == .staticText && note.accessibilityLabel() == palette.note)
    #expect(card.field.accessibilityValueDescription() == palette.note)
    palette.setText(">usage")
    #expect(!row.accessibilityPerformPress() && runs == 0)
    let fresh = try a3512Selection(card.list)
    #expect(fresh.accessibilityPerformPress() && runs == 1)
}

@MainActor @Test func a3512_paletteChoicesAnnounceOnceWithoutReadingQueriesOrPreviewingTwice() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    var messages: [String] = []
    palette.announceConfirmation = { text, _ in messages.append(text) }
    palette.announce = { text, _ in messages.append(text) }
    palette.open(">color theme", animated: false)
    let card = try #require(palette.card)
    let list = card.list
    #expect(card.field.accessibilityLabel() == "Commands and settings")
    #expect(try a3512Selection(list).accessibilityPerformPress())
    #expect(card.field.accessibilityLabel() == "Theme: Color theme")
    #expect(card.field.accessibilityValueDescription()?.contains("Checked") == true)
    palette.move(1)
    #expect(scene.style.settings.themeID != "graphite" && messages.isEmpty)
    palette.back()
    #expect(scene.style.settings.themeID == "graphite" && messages.isEmpty)
    palette.setText(">line under tabs")
    let toggle = try a3512Selection(list)
    #expect(toggle.accessibilityLabel() == "Theme: Line under tabs, On")
    #expect(toggle.accessibilityPerformPress())
    #expect(messages == ["Theme: Line under tabs, Off"] && palette.shownToast == messages.first)
    #expect(!toggle.accessibilityPerformPress() && messages.count == 1)
    palette.open(">quiet text", animated: false)
    palette.runSelected()
    #expect(palette.card?.field.accessibilityLabel() == "Theme: Quiet text")
    #expect(palette.card?.field.accessibilityValueDescription() == palette.note)
    palette.setText("invalid color sample")
    palette.runSelected()
    #expect(messages.last == "Invalid color. Try #7AA2F7 or #7AF." && palette.isOpen)
    palette.setText("#abc")
    palette.runSelected()
    #expect(messages.count == 3 && messages.last == palette.shownToast)
    palette.say("Unavailable", isProblem: true)
    #expect(messages.count == 4 && messages.last == "Unavailable")
}
