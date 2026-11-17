import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A909: the chat's rows at the new width after a move in the
// dock, and the last seven colors of `Theme.Chat` that follow the theme.

@MainActor @Test func a909_withNoStyleTheSevenColorsAreDesign15s() {
    Theme.style = nil
    #expect(Theme.Chat.codeBackground == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09))
    #expect(Theme.Chat.linkUnderline == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35))
    #expect(Theme.Chat.toolHeadHover == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.05))
    #expect(Theme.Chat.keyCapBackground == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04))
    #expect(Theme.Chat.approvalWaitingBorder == NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 77 / 255, alpha: 0.5))
    #expect(Theme.Chat.composerFocusBorder == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25))
    #expect(Theme.Chat.composerPlaceholder == NSColor(srgbHex: 0x55555b))
}

@MainActor @Test func a909_withGraphitesTokensTheSevenColorsTakeTheirValuesFromTheTable() {
    defer { Theme.style = nil }
    let graphite = StyleTokens.of("graphite")
    let waiting = Theme.Chat.approvalWaitingBorder
    Theme.style = graphite
    #expect(Theme.Chat.codeBackground == graphite.text.color(0.09))
    #expect(Theme.Chat.linkUnderline == graphite.text.color(0.35))
    #expect(Theme.Chat.toolHeadHover == graphite.text.color(graphite.tintAlpha))
    #expect(Theme.Chat.keyCapBackground == graphite.text.color(0.04))
    #expect(Theme.Chat.composerFocusBorder == graphite.text.color(0.25))
    #expect(Theme.Chat.composerPlaceholder == graphite.faint.color())
    #expect(Theme.Chat.approvalWaitingBorder == waiting)
    // Made once for the style: a read makes no new color.
    #expect(Theme.Chat.codeBackground === Theme.Chat.codeBackground)
    Theme.style = nil
    #expect(Theme.Chat.codeBackground == NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09))
}

@MainActor @Test func a909_aChatDraggedToANarrowerLowerGroupHasItsRowsAtTheNewWidth() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    let pane = chat.pane
    let tieRule = Fixture.chatIDs[0]
    let before = try #require(find(pane, ChatListID.table)).bounds.width

    // The chat tab onto the bottom edge of the tools group: a narrower and lower group.
    let tools = try scene.group(holding: "changes")
    try A905Pointer(window: scene.window).drag(from: scene.tab(DockChatHost.panelID(tieRule)), to: CGPoint(x: tools.midX, y: tools.maxY - 40), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.groupID(holding: DockChatHost.panelID(tieRule)) != scene.groupID(holding: "changes"))
    #expect(pane.superview === scene.dock.panel(DockChatHost.panelID(tieRule))?.view)

    let table = try #require(find(pane, ChatListID.table) as? NSTableView)
    table.layoutSubtreeIfNeeded()
    scene.window.displayIfNeeded()
    let width = table.bounds.width
    #expect(width < before)
    let content = max(0, min(Theme.Chat.columnWidth, width) - 2 * Theme.Chat.sidePadding)
    // The cells of the rows on the screen, as the table holds them.
    let range = table.rows(in: table.visibleRect)
    let cells = (range.location..<(range.location + range.length)).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: false) }
    #expect(!cells.isEmpty)
    for cell in cells {
        let body = try #require(cell.subviews.first)
        #expect(abs(body.frame.width - content) <= 1, "\(cell.identifier?.rawValue ?? "")")
        // Nothing inside a row reaches past the column.
        for view in allViews(under: body) where !view.isHiddenOrHasHiddenAncestor {
            let frame = view.convert(view.bounds, to: body)
            #expect(frame.maxX <= content + 1, "\(view.identifier?.rawValue ?? String(describing: type(of: view))) is cut at the edge")
        }
    }

    // The approval card is whole across: its "Allow" lies inside the column.
    let allow = try #require(find(pane, ChatBlockID.allow("req-1")))
    let place = allow.convert(allow.bounds, to: table)
    #expect(place.minX >= 0 && place.maxX <= width)
}

@MainActor private func allViews(under root: NSView) -> [NSView] {
    root.subviews.flatMap { [$0] + allViews(under: $0) }
}
