import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A907: the real chat in the dock window, in the colors of the
// theme in front. The window is the fixture's (`A905Scene`), never on the
// screen, driven by NSEvents as a person's mouse would drive it (`A905Pointer`).

/// The chat of a scene: its controller, its pane, and the view of a chat's tab.
@MainActor
private struct DockChat {
    let scene: A905Scene
    let chat: ChatController

    init(_ scene: A905Scene) throws {
        self.scene = scene
        chat = try #require(scene.controller.chat)
    }

    var pane: NSView { chat.pane }

    func tab(_ chatID: String) throws -> DockChatView {
        try #require(scene.dock.panel(DockChatHost.panelID(chatID))?.view as? DockChatView)
    }

    /// The color of the pixel at `point` of the pane, in a PNG of the window.
    func color(in png: Data, atPane point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: pane.convert(point, to: scene.root)))
    }

    /// The color of the pixel at `point` of the view with this identifier in the pane.
    func color(in png: Data, of id: String, at point: (NSRect) -> CGPoint) throws -> NSColor {
        let view = try #require(find(pane, id))
        return try #require(Snapshotter.color(in: png, at: point(view.convert(view.bounds, to: scene.root))))
    }
}

private let tieRule = Fixture.chatIDs[0]
private let review = Fixture.chatIDs[1]

/// Card A921: with no style model the colors are those of the default
/// theme (the first of `Themes.all`); the states' colors are the same in
/// every theme. (Before: "with no style every color is design 15's".)
@MainActor @Test func a907_withTheDefaultThemeEveryColorComesFromItsTokens() {
    Theme.style = Theme.defaultStyle
    let tokens = StyleTokens.of(Themes.all[0].id)
    #expect(Theme.defaultStyle == tokens)
    #expect(Theme.Color.bg == tokens.work.color())
    #expect(Theme.Color.surface == tokens.frame.color())
    #expect(Theme.Color.raised == tokens.raised.color())
    #expect(Theme.Color.hover == tokens.text.color(tokens.pressAlpha))
    #expect(Theme.Color.line == tokens.lineColor)
    #expect(Theme.Color.lineStrong == tokens.text.color(0.14))
    #expect(Theme.Color.hoverWash == tokens.text.color(tokens.tintAlpha))
    #expect(Theme.Color.text == tokens.text.color())
    #expect(Theme.Color.soft == tokens.soft.color())
    #expect(Theme.Color.mute == tokens.faint.color())
    #expect(Theme.Color.blue == tokens.accent.color())
    #expect(Theme.Color.add == NSColor(srgbHex: 0x74d39a))
    #expect(Theme.Color.del == NSColor(srgbHex: 0xf0766b))
    #expect(Theme.Color.amber == NSColor(srgbHex: 0xf0b545))
    #expect(Theme.Color.orange == NSColor(srgbHex: 0xf5894d))
}

@MainActor @Test func a907_withGraphitesTokensTheChatTakesItsColorsFromTheTable() {
    defer { Theme.style = Theme.defaultStyle }
    let graphite = StyleTokens.of("graphite")
    Theme.style = graphite
    #expect(Theme.Color.bg == graphite.work.color())
    #expect(Theme.Color.blue == graphite.accent.color())
    #expect(Theme.Color.add == NSColor(srgbHex: 0x74d39a))
    #expect(Theme.Color.surface == graphite.frame.color())
    #expect(Theme.Color.mute == graphite.faint.color())
    #expect(Theme.Color.body == RGB.mix(graphite.text, graphite.soft, 0.6).color())
    // Made once for the style: a read makes no new color.
    #expect(Theme.Color.bg === Theme.Color.bg)
    Theme.style = Theme.defaultStyle
    #expect(Theme.Color.bg == Theme.defaultStyle.work.color())
}

@MainActor @Test func a907_theFrontChatTabHoldsThePaneAndAClickOnAnotherTabMovesIt() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockChat(scene)
    let pane = dock.pane

    // "Tie-break rule" in front, with its approval card, in the pane.
    #expect(dock.chat.shown?.chatID == tieRule)
    #expect(pane.superview === (try dock.tab(tieRule)))
    #expect(pane.window === scene.window)
    #expect(isShown(pane, ChatBlockID.allow("req-1")))
    #expect(isShown(pane, ComposerID.text))
    // The tab is the title: the chat's own tabs are not in the window.
    #expect(find(scene.root, ChatShellID.header) == nil)

    try A905Pointer(window: scene.window).click(at: scene.tab(DockChatHost.panelID(review)), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(dock.chat.shown?.chatID == review)
    #expect(dock.pane === pane, "the same pane, never made again")
    #expect(pane.superview === (try dock.tab(review)))
    #expect(pane.window === scene.window)
    #expect((try dock.tab(tieRule)).window == nil)
    #expect(!isShown(pane, ChatBlockID.allow("req-1")))
    #expect(shownText(pane).contains("Review the tie-break change before I merge it."))
}

@MainActor @Test func a907_aDraggedChatTabKeepsThePaneAndTheOtherChatInFrontShowsWhereToClick() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockChat(scene)
    let pane = dock.pane
    let pointer = A905Pointer(window: scene.window)
    let tools = try scene.group(holding: "changes")

    // "Tie-break rule" into the group of the tools: it keeps the pane.
    try pointer.drag(from: scene.tab(DockChatHost.panelID(tieRule)), to: CGPoint(x: tools.midX, y: tools.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.groupID(holding: DockChatHost.panelID(tieRule)) == scene.groupID(holding: "changes"))
    #expect(dock.chat.shown?.chatID == tieRule)
    #expect(pane.superview === (try dock.tab(tieRule)))
    #expect(pane.window === scene.window)

    // "Review before merge" came in front where it was. Card A924 (the
    // lead changed these lines): it shows itself, in a pane of its own, with
    // no "Click to show this chat here".
    let other = try dock.tab(review)
    #expect(other.window === scene.window)
    let otherPane = try #require(other.pane)
    #expect(otherPane !== pane)
    #expect(shownText(otherPane).contains("Review the tie-break change before I merge it."))
    #expect(!isShown(other, DockChatView.hintID(review)))
    #expect(!isShown(try dock.tab(tieRule), DockChatView.hintID(tieRule)))
    try scene.png().write(to: shotsDir.appendingPathComponent("a907-two-chats-graphite.png"))

    // A click on it makes it the chat in front; each pane stays in its tab.
    let middle = other.convert(CGPoint(x: other.bounds.midX, y: other.bounds.midY), to: scene.dock)
    try pointer.click(at: middle, in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(dock.chat.shown?.chatID == review)
    #expect(dock.pane === otherPane && otherPane.superview === other)
    #expect(pane.superview === (try dock.tab(tieRule)))
    #expect(!isShown(try dock.tab(tieRule), DockChatView.hintID(tieRule)))
    #expect(text(try dock.tab(tieRule), DockChatView.titleID(tieRule)) == "Tie-break rule")
}

@MainActor @Test func a907_allowOnTheApprovalCardInTheDockDoesWhatItDoesInDesign15() throws {
    // What design 15's window showed (card A920: that window is gone, its
    // answer is written here): no host, so the answer is not sent and the
    // chat says so.
    let result = "The answer was not sent: no connection to this host"

    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockChat(scene)
    #expect(press(dock.pane, ChatBlockID.allow("req-1")))
    scene.root.layoutSubtreeIfNeeded()
    #expect(text(dock.pane, ChatShellID.notice) == result)
    #expect(isShown(dock.pane, ChatShellID.notice))
    #expect(dock.chat.lastError == result)
}

@MainActor @Test func a907_afterClayThePixelsOfTheChatAreClays() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockChat(scene)
    let pane = dock.pane
    let background = CGPoint(x: 12, y: 160)
    let graphite = StyleTokens.of("graphite")
    var png = try scene.png()
    #expect(close(try dock.color(in: png, atPane: background), graphite.work.color()))

    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a907-after-clay.png"))
    #expect(dock.pane === pane)
    #expect(close(try dock.color(in: png, atPane: background), clay.work.color()))
    // The box of the composer is `raised` in the dock (A912), and "Allow", in a row made
    // before the change, is `text`: both Clay's now.
    #expect(close(try dock.color(in: png, of: ComposerID.box) { CGPoint(x: $0.minX + 10, y: $0.midY) }, clay.raised.color()))
    #expect(close(try dock.color(in: png, of: ChatBlockID.allow("req-1")) { CGPoint(x: $0.minX + 4, y: $0.midY) }, clay.text.color()))
    #expect(!close(clay.text.color(), graphite.text.color()))
}

@MainActor @Test func a907_aSheetOfTheChatCoversTheDockWindow() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockChat(scene)
    dock.chat.send(ChatListAction.restore(n: 1))
    scene.root.layoutSubtreeIfNeeded()
    let sheet = try #require(find(scene.root, WorkShellID.sheet))
    #expect(sheet.superview === scene.window.contentView)
    #expect(sheet.frame == scene.root.bounds)
    #expect(scene.root.subviews.last === sheet, "over the title bar and the dock")
    #expect(isShown(sheet, ChatShellID.restoreConfirm))
    dock.chat.cancelRestore()
    #expect(find(scene.root, WorkShellID.sheet) == nil)
}

@MainActor @Test func a907_theDockWindowPutsItsThemeInFrontAndTheSceneGivesTheDefaultBack() throws {
    do {
        let scene = try A905Scene(theme: "clay")
        defer { scene.finish() }
        #expect(Theme.style == StyleTokens.of("clay"))
        #expect(Theme.Color.bg == StyleTokens.of("clay").work.color())
    }
    // Card A921: one set of values. Every test after a dock window in
    // another theme sees the default theme's colors.
    #expect(Theme.style == Theme.defaultStyle)
    #expect(Theme.Color.bg == Theme.defaultStyle.work.color())
}
