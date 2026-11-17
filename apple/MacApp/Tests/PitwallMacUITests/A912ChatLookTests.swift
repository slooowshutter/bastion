import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A912: in the dock window the chat wears the look of the
// web's Graphite Dock chat (testing-ui/app/variants/v11-graphite-dock.tsx);
// with no style, design 15's chat is as it was, value for value and pixel
// for pixel. Pictures go to `shotsDir`, for the lead.

/// The text view whose text starts with `prefix`, under `root`.
@MainActor
private func textView(_ root: NSView, startingWith prefix: String) -> NSTextView? {
    if let text = root as? NSTextView, text.string.hasPrefix(prefix) { return text }
    for child in root.subviews {
        if let hit = textView(child, startingWith: prefix) { return hit }
    }
    return nil
}

/// The FNV-1a hash of the pixels of a PNG, with its size.
private func pixelDigest(_ png: Data) throws -> String {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let data = try #require(bitmap.bitmapData)
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for index in 0..<(bitmap.bytesPerRow * bitmap.pixelsHigh) {
        hash = (hash ^ UInt64(data[index])) &* 0x0000_0100_0000_01b3
    }
    return "\(bitmap.pixelsWide)x\(bitmap.pixelsHigh) \(String(hash, radix: 16))"
}

/// A composer as the dock shows the fixture's chat: the agent, a model, an
/// effort, two accounts and the machine.
@MainActor
private func dockComposer() -> ComposerView {
    var model = ComposerModel()
    model.modelID = "opus"
    model.effort = "xhigh"
    model.account = "a"
    model.accounts = ["a", "b"]
    model.agentName = "Claude Code"
    model.hostName = "Home Mac"
    model.hostColorHex = "#74d39a"
    return ComposerView(model: model)
}

@MainActor @Test func a912_withNoStyleEveryValueOfTheChatIsDesign15s() {
    Theme.style = nil
    #expect(!Theme.Chat.webLook)
    // The values that follow the style, as design 15 wrote them before this card.
    let lengths: [(String, CGFloat, CGFloat)] = [
        ("columnWidth", Theme.Chat.columnWidth, 680),
        ("sidePadding", Theme.Chat.sidePadding, 16),
        ("topPadding", Theme.Chat.topPadding, 40),
        ("bottomPadding", Theme.Chat.bottomPadding, 48),
        ("gapMessage", Theme.Chat.gapMessage, 36),
        ("gapBlock", Theme.Chat.gapBlock, 16),
        ("gapParagraph", Theme.Chat.gapParagraph, 12),
        ("gapListItem", Theme.Chat.gapListItem, 8),
        ("emptySize", Theme.Chat.emptySize, 16),
        ("userTextSize", Theme.Chat.userTextSize, 19),
        ("userTextLineHeight", Theme.Chat.userTextLineHeight, 28.5),
        ("userCodeSize", Theme.Chat.userCodeSize, 15),
        ("textSize", Theme.Chat.textSize, 16),
        ("textLineHeight", Theme.Chat.textLineHeight, 27.2),
        ("codeSize", Theme.Chat.codeSize, 13.5),
        ("codeRadius", Theme.Chat.codeRadius, 6),
        ("codePaddingX", Theme.Chat.codePaddingX, 6),
        ("codePaddingY", Theme.Chat.codePaddingY, 2),
        ("heading1Size", Theme.Chat.heading1Size, 20),
        ("heading2Size", Theme.Chat.heading2Size, 17),
        ("heading3Size", Theme.Chat.heading3Size, 16),
        ("listIndent", Theme.Chat.listIndent, 20),
        ("listLevelIndent", Theme.Chat.listLevelIndent, 20),
        ("quoteIndent", Theme.Chat.quoteIndent, 14),
        ("codeBlockSize", Theme.Chat.codeBlockSize, 13),
        ("codeBlockLineHeight", Theme.Chat.codeBlockLineHeight, 20),
        ("codeBlockRadius", Theme.Chat.codeBlockRadius, 10),
        ("codeBlockPaddingX", Theme.Chat.codeBlockPaddingX, 14),
        ("codeBlockPaddingY", Theme.Chat.codeBlockPaddingY, 12),
        ("tableTextSize", Theme.Chat.tableTextSize, 14),
        ("tableLineHeight", Theme.Chat.tableLineHeight, 22),
        ("turnEndSize", Theme.Chat.turnEndSize, 12),
        ("turnEndLineHeight", Theme.Chat.turnEndLineHeight, 18),
        ("noticeSize", Theme.Chat.noticeSize, 13.5),
        ("workingSize", Theme.Chat.workingSize, 14),
        ("workingDot", Theme.Chat.workingDot, 8),
        ("toolSize", Theme.Chat.toolSize, 13.5),
        ("toolLineHeight", Theme.Chat.toolLineHeight, 26),
        ("toolHeadHeight", Theme.Chat.toolHeadHeight, 34),
        ("toolChevron", Theme.Chat.toolChevron, 16),
        ("toolGap", Theme.Chat.toolGap, 10),
        ("toolCheck", Theme.Chat.toolCheck, 14),
        ("toolVerbWidth", Theme.Chat.toolVerbWidth, 62),
        ("toolNameSize", Theme.Chat.toolNameSize, 12.5),
        ("toolMetaSize", Theme.Chat.toolMetaSize, 11.5),
        ("reasoningSize", Theme.Chat.reasoningSize, 13.5),
        ("reasoningLineHeight", Theme.Chat.reasoningLineHeight, 26),
        ("reasoningIcon", Theme.Chat.reasoningIcon, 16),
        ("reasoningGap", Theme.Chat.reasoningGap, 10),
        ("reasoningTextLineHeight", Theme.Chat.reasoningTextLineHeight, 21),
        ("approvalRadius", Theme.Chat.approvalRadius, 16),
        ("approvalPadding", Theme.Chat.approvalPadding, 20),
        ("approvalTitleSize", Theme.Chat.approvalTitleSize, 14),
        ("approvalIcon", Theme.Chat.approvalIcon, 18),
        ("approvalDetailSize", Theme.Chat.approvalDetailSize, 12.5),
        ("approvalDetailHeight", Theme.Chat.approvalDetailHeight, 18),
        ("approvalBoxTop", Theme.Chat.approvalBoxTop, 12),
        ("approvalBoxSize", Theme.Chat.approvalBoxSize, 13.5),
        ("approvalBoxPaddingX", Theme.Chat.approvalBoxPaddingX, 14),
        ("approvalBoxPaddingY", Theme.Chat.approvalBoxPaddingY, 10),
        ("approvalButtonsTop", Theme.Chat.approvalButtonsTop, 16),
        ("approvalButtonHeight", Theme.Chat.approvalButtonHeight, 36),
        ("approvalButtonSize", Theme.Chat.approvalButtonSize, 14),
        ("approvalAllowPaddingX", Theme.Chat.approvalAllowPaddingX, 20),
        ("approvalDenyPaddingX", Theme.Chat.approvalDenyPaddingX, 16),
        ("composerMaxWidth", Theme.Chat.composerMaxWidth, 712),
        ("composerSidePadding", Theme.Chat.composerSidePadding, 16),
        ("composerBottomPadding", Theme.Chat.composerBottomPadding, 24),
        ("composerRadius", Theme.Chat.composerRadius, 20),
        ("composerTextSize", Theme.Chat.composerTextSize, 16),
        ("composerLineHeight", Theme.Chat.composerLineHeight, 24),
        ("composerPaddingX", Theme.Chat.composerPaddingX, 20),
        ("composerPaddingTop", Theme.Chat.composerPaddingTop, 16),
        ("controlRowHeight", Theme.Chat.controlRowHeight, 32),
        ("controlRowBottom", Theme.Chat.controlRowBottom, 12),
        ("controlRowPaddingX", Theme.Chat.controlRowPaddingX, 12),
        ("controlGap", Theme.Chat.controlGap, 4),
        ("controlSize", Theme.Chat.controlSize, 13),
        ("pillPaddingX", Theme.Chat.pillPaddingX, 10),
        ("pillChevron", Theme.Chat.pillChevron, 14),
        ("pillGap", Theme.Chat.pillGap, 6),
        ("attachIcon", Theme.Chat.attachIcon, 16),
        ("micButton", Theme.Chat.micButton, 30),
        ("micIcon", Theme.Chat.micIcon, 18),
        ("micLeft", Theme.Chat.micLeft, 8),
        ("sendButton", Theme.Chat.sendButton, 32),
        ("sendIcon", Theme.Chat.sendIcon, 16),
    ]
    for (name, value, design15) in lengths {
        #expect(value == design15, "\(name)")
    }
    let weights: [(String, NSFont.Weight, NSFont.Weight)] = [
        ("userTextWeight", Theme.Chat.userTextWeight, .medium),
        ("boldWeight", Theme.Chat.boldWeight, .semibold),
        ("approvalAllowWeight", Theme.Chat.approvalAllowWeight, .semibold),
        ("approvalDenyWeight", Theme.Chat.approvalDenyWeight, .medium),
    ]
    for (name, value, design15) in weights {
        #expect(value == design15, "\(name)")
    }
    // The values only the web draws change nothing in design 15.
    #expect(Theme.Chat.bubbleMaxShare == 1)
    #expect(Theme.Chat.codeSideSpace == 0)
    #expect(Theme.Chat.linkWeight == .regular)
    #expect(Theme.Chat.toolHeadInset == 0)
    #expect(Theme.Chat.toolBoxPaddingY == 0)
    #expect(Theme.Chat.toolLineGap == Theme.Chat.toolGap)
    #expect(Theme.Chat.toolStatusSize == Theme.Chat.toolSize)
    #expect(Theme.Chat.approvalMaxWidth == .greatestFiniteMagnitude)
    #expect(Theme.Chat.approvalButtonRadius == Theme.Chat.approvalButtonHeight / 2)
    #expect(Theme.Chat.modelWeight == .medium)
    #expect(Theme.Chat.pillPaddingRight == Theme.Chat.pillPaddingX)
    #expect(Theme.Chat.pillRadius == 0)
    #expect(Theme.Chat.iconButtonRadius >= Theme.Chat.micButton / 2)
    #expect(Theme.Chat.sendLeft == 0)
    // The colors that both looks read are design 15's own.
    #expect(Theme.Chat.agentText == Theme.Color.body)
    #expect(Theme.Chat.composerBorder == Theme.Color.lineStrong)
    #expect(Theme.Chat.sendOff == Theme.Color.raised)
    #expect(Theme.Chat.approvalBoxFill == Theme.Color.bg)
}

@MainActor @Test func a912_withGraphitesTokensTheChatTakesTheWebsValues() {
    defer { Theme.style = nil }
    let graphite = StyleTokens.of("graphite")
    Theme.style = graphite
    #expect(Theme.Chat.webLook)
    // The column (93), the text at the chat size 13.5 with `leading-[1.6]` (543).
    #expect(Theme.Chat.columnWidth == 1080 && Theme.Chat.sidePadding == 28)
    #expect(Theme.Chat.textSize == 13.5 && Theme.Chat.textLineHeight == 13.5 * 1.6)
    #expect(Theme.Chat.userTextSize == 13.5 && Theme.Chat.userTextLineHeight == 13.5 * 1.55)
    #expect(Theme.Chat.bubbleMaxShare == 0.8 && Theme.Chat.bubbleRadius == 14)
    #expect(Theme.Chat.approvalButtonHeight == 30 && Theme.Chat.approvalButtonRadius == 8 && Theme.Chat.approvalMaxWidth == 720)
    #expect(Theme.Chat.composerRadius == 14 && Theme.Chat.composerTextSize == 13.5 && Theme.Chat.composerLineHeight == 21)
    // Colors come from the tokens.
    #expect(Theme.Chat.agentText == graphite.text.color())
    #expect(Theme.Chat.composerBorder == graphite.text.color(0.05))
    #expect(Theme.Chat.sendOff == graphite.text.color(0.07))
    #expect(Theme.Chat.toolBox == graphite.text.color(0.03))
    #expect(Theme.Chat.approvalBoxFill == graphite.window.color(0.5))
    // Made once for the style: a read makes no new color.
    #expect(Theme.Chat.agentText === Theme.Chat.agentText)
    Theme.style = nil
    #expect(Theme.Chat.columnWidth == 680 && !Theme.Chat.webLook)
}

@MainActor @Test func a912_inTheDockTheOwnersMessageIsABubbleAtTheRight() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pane = try #require(scene.controller.chat).pane
    try shoot(scene.root, size: scene.root.bounds.size, as: "a912-dock-graphite.png")

    let text = try #require(textView(pane, startingWith: "Nice. Start the dev server"))
    // The text view, its block, the bubble, the row.
    let bubble = try #require(text.superview?.superview)
    let row = try #require(bubble.superview)
    #expect(abs(bubble.frame.maxX - row.bounds.width) < 0.5, "right aligned")
    #expect(bubble.frame.minX > row.bounds.width * 0.2 - 0.5, "no wider than the web's 80 percent")
    #expect(bubble.frame.width <= row.bounds.width * Theme.Chat.bubbleMaxShare + 0.5)
    #expect(bubble.layer?.backgroundColor == Theme.Color.raised.cgColor)
    #expect(bubble.layer?.cornerRadius == Theme.Chat.bubbleRadius)
    #expect(text.frame.minX + (text.superview?.frame.minX ?? 0) == Theme.Chat.bubblePaddingX)
    // The message's text is the web's: 13.5 with `leading-[1.55]`.
    let font = try #require(text.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(font.pointSize == 13.5)
    // The time under the bubble, at the right: no "You" line.
    #expect(!shownText(row).contains("You"))
    #expect(shownText(row).contains("2:21 PM"))
}

@MainActor @Test func a912_inTheDockTheAgentsTextHasTheWebsSizeAndLineHeight() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pane = try #require(scene.controller.chat).pane
    let text = try #require(textView(pane, startingWith: "I want to start the web app"))
    let storage = try #require(text.textStorage)
    let font = try #require(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    let style = try #require(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    let color = try #require(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
    #expect(font.pointSize == 13.5)
    #expect(style.minimumLineHeight == 13.5 * 1.6 && style.maximumLineHeight == 13.5 * 1.6)
    #expect(color == StyleTokens.of("graphite").text.color())
    // Its lines lie in the web's column: as wide as the group allows, up to 1080 less 56.
    let table = try #require(find(pane, ChatListID.table))
    #expect(text.bounds.width <= min(1080, table.bounds.width) - 56 + 0.5)
}

@MainActor @Test func a912_inTheDockAllowIsThePillOfTheWebAndDenyIsAtTheRight() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let pane = try #require(scene.controller.chat).pane
    let allow = try #require(find(pane, ChatBlockID.allow("req-1")))
    let deny = try #require(find(pane, ChatBlockID.deny("req-1")))
    #expect(allow.frame.height == 30)
    #expect(allow.layer?.cornerRadius == 8)
    #expect(allow.layer?.backgroundColor == Theme.Color.text.cgColor)
    let card = try #require(allow.superview)
    #expect(card.frame.width <= 720)
    #expect(abs(deny.frame.maxX - (card.bounds.width - 1 - Theme.Chat.approvalPadding)) < 0.5, "Deny ends at the card's inner right edge")
    #expect(deny.frame.minY == allow.frame.minY)
    // No hint of the keys: Deny stands in its place.
    #expect(find(pane, ChatBlockID.hint) == nil)
}

@MainActor @Test func a912_inTheDockAnOpenToolGroupSitsInTheWebsSoftBox() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    let pane = chat.pane
    let head = try #require(findAll(pane, prefix: "chat.toolsToggle.").first { (($0 as? NSButton)?.subviews.compactMap { ($0 as? NSTextField)?.stringValue } ?? []).contains("4 tool calls") })
    let id = try #require(head.identifier?.rawValue)
    // The head reaches out of the column at its left: its chevron is in line with the text.
    let row = try #require(head.superview)
    #expect(head.frame.minX == -Theme.Chat.toolHeadInset && head.frame.maxX == row.bounds.width)
    #expect(press(pane, id))
    // A window off the screen does not move the table's rows to their new
    // heights (design 15's list neither): the chat is shown again, and its
    // new list measures the open group from the start.
    let pointer = A905Pointer(window: scene.window)
    try pointer.click(at: scene.tab(DockChatHost.panelID(Fixture.chatIDs[1])), in: scene.dock)
    try pointer.click(at: scene.tab(DockChatHost.panelID(Fixture.chatIDs[0])), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    pane.applyOffScreen()
    let open = try #require(find(pane, id)?.superview)
    let cell = try #require(open.superview)
    #expect(cell.bounds.height >= open.frame.maxY - 0.5, "the row is as tall as the open group")
    // The lines sit in a box on `toolBox`, with the web's corners.
    let box = try #require(open.subviews.first { $0.layer?.backgroundColor == Theme.Chat.toolBox.cgColor })
    #expect(box.layer?.cornerRadius == 10)
    let lines = findAll(open, prefix: "chat.toolLine.")
    #expect(lines.count == 4)
    for line in lines {
        #expect(line.frame.height == 28 && line.frame.minX == Theme.Chat.toolBoxPaddingX)
        #expect(box.frame.contains(line.convert(line.bounds, to: open)))
    }
    try shoot(scene.root, size: scene.root.bounds.size, as: "a912-tools-open.png")
}

@MainActor @Test func a912_theComposerAt440_600And900HasNoTwoControlsOverlapping() throws {
    defer { Theme.style = nil }
    Theme.style = StyleTokens.of("graphite")
    let ids = [ComposerID.model, ComposerID.effort, ComposerID.account, ComposerID.attach, ComposerID.host, ComposerID.dictate, ComposerID.send]
    var shown: [CGFloat: [String]] = [:]
    for width in [CGFloat(440), 600, 900, 320] {
        let composer = dockComposer()
        let size = NSSize(width: width, height: composer.preferredHeight)
        let window = host(composer, size: size)
        try shoot(composer, size: size, as: "a912-composer-\(Int(width)).png")
        let box = try #require(find(composer, ComposerID.box))
        let controls = ids.compactMap { id in find(composer, id).map { (id, $0) } }.filter { !$0.1.isHiddenOrHasHiddenAncestor }
        shown[width] = controls.map(\.0)
        for (index, (id, view)) in controls.enumerated() {
            #expect(box.bounds.contains(view.frame), "\(id) lies in the box at \(width)")
            for (other, otherView) in controls[(index + 1)...] {
                #expect(!view.frame.intersects(otherView.frame), "\(id) and \(other) overlap at \(width)")
            }
        }
        // The web's row: no agent chip and no dot before "Runs on".
        #expect(find(composer, ComposerID.agent) == nil && find(composer, ComposerID.hostDot) == nil)
        #expect(text(composer, ComposerID.placeholder) == "Ask for a change")
        withExtendedLifetime(window) {}
    }
    #expect(shown[900] == ids, "all of them when there is room")
    // Narrower, they go in the web's order: "Runs on" first; send and the model always stay.
    #expect(shown[440]?.contains(ComposerID.host) == false)
    for width in [CGFloat(440), 600, 900, 320] {
        #expect(shown[width]?.contains(ComposerID.send) == true && shown[width]?.contains(ComposerID.model) == true)
    }
}

@MainActor @Test func a912_inTheDockTheModelPickerOpensTheWebsMenuAndAPickDoesWhatItDid() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    let pane = chat.pane
    let composer = try #require(find(pane, ComposerID.box)?.superview as? ComposerView)
    var seen: [ComposerAction] = []
    let owner = composer.onAction
    composer.onAction = { action in
        seen.append(action)
        owner?(action)
    }
    let pill = try #require(find(pane, ComposerID.model))
    let pointer = A905Pointer(window: scene.window)
    try pointer.click(at: CGPoint(x: pill.bounds.midX, y: pill.bounds.midY), in: pill)
    scene.root.layoutSubtreeIfNeeded()

    // Drawn in the window over the pane, above the box, its text in line with the picker's.
    let menu = try #require(find(scene.root, ComposerID.menu))
    #expect(!menu.isDescendant(of: pane))
    let box = try #require(find(pane, ComposerID.box))
    let boxTop = topFrame(box, in: scene.root).minY
    let menuFrame = topFrame(menu, in: scene.root)
    #expect(abs(menuFrame.maxY - (boxTop - Theme.Chat.menuGap)) < 0.5)
    #expect(abs(menuFrame.minX - (topFrame(pill, in: scene.root).minX - Theme.Chat.menuShift)) < 0.5)
    #expect(menuFrame.width == 348)
    let words = shownText(menu)
    for word in ["Claude Code", "Default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"] {
        #expect(words.contains(word), "\(word)")
    }
    try shoot(scene.root, size: scene.root.bounds.size, as: "a912-model.png")

    // A pick is the pick of the item of the picker's menu: `.pickModel`.
    let items = try #require(pill.menu?.items)
    let sonnet = try #require(items.firstIndex { $0.representedObject as? String == "sonnet" })
    let row = try #require(find(menu, ComposerID.menuItem(sonnet)))
    try pointer.click(at: CGPoint(x: row.bounds.midX, y: row.bounds.midY), in: row)
    #expect(seen.contains(.pickModel("sonnet")))
    #expect(find(scene.root, ComposerID.menu) == nil, "the menu closed")

    // A second click on the pill closes an open menu.
    let again = try #require(find(pane, ComposerID.model))
    try pointer.click(at: CGPoint(x: again.bounds.midX, y: again.bounds.midY), in: again)
    #expect(find(scene.root, ComposerID.menu) != nil)
    let still = try #require(find(pane, ComposerID.model))
    try pointer.click(at: CGPoint(x: still.bounds.midX, y: still.bounds.midY), in: still)
    #expect(find(scene.root, ComposerID.menu) == nil)
}

@MainActor @Test func a912_whileTheWebsMenuIsOpenEscapeAndReturnAreTheMenusNotTheApprovals() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chat = try #require(scene.controller.chat)
    let pane = chat.pane
    let composer = try #require(find(pane, ComposerID.box)?.superview as? ComposerView)
    var seen: [ComposerAction] = []
    let owner = composer.onAction
    composer.onAction = { action in
        seen.append(action)
        owner?(action)
    }
    let escape = try #require(keyEvent("\u{1b}", code: 53))
    let enter = try #require(keyEvent("\r", code: 36))
    let down = try #require(keyEvent("", code: 125))
    let pill = try #require(find(pane, ComposerID.effort))
    try A905Pointer(window: scene.window).click(at: CGPoint(x: pill.bounds.midX, y: pill.bounds.midY), in: pill)
    let menu = try #require(find(scene.root, ComposerID.menu))
    #expect(scene.window.firstResponder === menu, "the menu has the keyboard")
    // The chat answers the approval only for keys that its pane has.
    #expect(!chat.handleKey(escape) && !chat.handleKey(enter))
    #expect(isShown(pane, ChatBlockID.allow("req-1")), "the approval still waits")
    // The arrows and Return pick, as in a system menu.
    menu.keyDown(with: down)
    menu.keyDown(with: enter)
    #expect(seen.contains(.pickEffort("")), "the first effort, Default")
    #expect(find(scene.root, ComposerID.menu) == nil)
    // Escape closes the menu and picks nothing.
    let again = try #require(find(pane, ComposerID.effort))
    try A905Pointer(window: scene.window).click(at: CGPoint(x: again.bounds.midX, y: again.bounds.midY), in: again)
    let count = seen.count
    try #require(find(scene.root, ComposerID.menu)).keyDown(with: escape)
    #expect(find(scene.root, ComposerID.menu) == nil && seen.count == count)
}

@MainActor @Test func a912_anEmptyNewChatInTheDockAsksWhatToChange() throws {
    defer { Theme.style = nil }
    let graphite = StyleTokens.of("graphite")
    Theme.style = graphite
    let pane = ChatPaneView()
    pane.list.emptyText = "New chat in Standings tie-break. Ask for a change."
    var model = ComposerModel()
    model.modelID = "opus"
    model.effort = "xhigh"
    model.hostName = "Home Mac"
    pane.composer.model = model
    let size = NSSize(width: 980, height: 760)
    let window = host(pane, size: size)
    pane.layoutSubtreeIfNeeded()
    try shoot(pane, size: size, as: "a912-empty.png")
    #expect(isShown(pane, ChatListID.emptyTitle) && isShown(pane, ChatListID.empty))
    let title = try #require(find(pane, ChatListID.emptyTitle) as? NSTextField)
    #expect(title.stringValue == "What should we change?")
    // The two lines sit in the middle of the list, the title above.
    let list = pane.list
    let subtitle = try #require(find(pane, ChatListID.empty))
    #expect(title.frame.maxY <= subtitle.frame.minY)
    let middle = (title.frame.minY + subtitle.frame.maxY) / 2
    #expect(abs(middle - (list.bounds.height - Theme.Chat.bottomPadding) / 2) < 2)
    withExtendedLifetime(window) {}
}

@MainActor @Test func a912_theMetaLineUnderAnAnswerIsTheWebsSentence() {
    func row(_ model: String, _ time: String, _ duration: String, _ status: String? = nil) -> TurnEndRow {
        TurnEndRow(id: "turn-1", gapAbove: .block, model: model, time: time, duration: duration, status: status, isError: status != nil)
    }
    #expect(ChatListView.turnEndSentence(row("Opus 5.5", "2:15 PM", "48s")) == ("Opus 5.5 at 2:15 PM, worked for 48s", nil))
    #expect(ChatListView.turnEndSentence(row("Opus 5.5", "2:21 PM", "")) == ("Opus 5.5 at 2:21 PM", nil))
    #expect(ChatListView.turnEndSentence(row("", "2:21 PM", "2m 5s")) == ("2:21 PM, worked for 2m 5s", nil))
    #expect(ChatListView.turnEndSentence(row("", "", "48s")) == ("Worked for 48s", nil))
    #expect(ChatListView.turnEndSentence(row("Opus 5.5", "2:21 PM", "3s", "Stopped")) == ("Opus 5.5 at 2:21 PM, worked for 3s", ". Stopped"))
    #expect(ChatListView.turnEndSentence(row("", "", "", "Failed")) == ("", "Failed"))
}

@MainActor @Test func a912_design15sWindowDrawsAsBeforeThisCard() throws {
    Theme.style = nil
    let fixture = try Fixture.chatWindow()
    let size = Theme.Metric.referenceSize
    // As `PitwallApp --fixture --screenshot` draws it.
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = fixture.shell
    let png = try shoot(fixture.shell, size: size, as: "a912-design15.png")
    // The pixels of this picture, taken with the sources before this card.
    #expect(try pixelDigest(png) == "3024x1890 d6434c0b8700df0c")
    withExtendedLifetime((fixture, window)) {}
}
