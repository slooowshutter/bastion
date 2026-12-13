import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private typealias Look = Theme.Chat

private func a3134Approval(cut: Bool = false) -> ApprovalRow {
    ApprovalRow(
        id: "approval-test", gapAbove: .block, requestID: "test", itemID: "tool",
        summary: ApprovalSummary(title: "Use tool", box: "List", boxIsCommand: false, detail: "Read a file", inputCut: cut),
        isFirst: true)
}

@MainActor private func a3134Buttons(_ view: NSView, ids: [String]) throws -> [NSButton] {
    let card = try #require(view.subviews.first)
    let buttons = try ids.map { id in try #require(find(view, id) as? NSButton) }
    var previous: NSRect?
    for button in buttons {
        let frame = topFrame(button, in: card)
        #expect(!button.isHiddenOrHasHiddenAncestor && card.bounds.contains(frame))
        if let prior = previous {
            #expect(frame.minY >= prior.maxY + Look.approvalButtonGap || (frame.minY == prior.minY && frame.minX >= prior.maxX + Look.approvalButtonGap))
        }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        #expect(card.hitTest(card.convert(center, to: view)) === button)
        previous = frame
    }
    return buttons
}

@MainActor @Test func a3134_bothChoicesInsideThe940PointDock() throws {
    let appearance = AppearanceSettings.current
    defer { AppearanceSettings.current = appearance }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.showSidebarSample()
    scene.window.setContentSize(NSSize(width: 940, height: 680))
    scene.root.layoutSubtreeIfNeeded()
    let allow = try #require(find(scene.root, ChatBlockID.allow("req-1")) as? NSButton)
    let deny = try #require(find(scene.root, ChatBlockID.deny("req-1")) as? NSButton)
    let card = try #require(allow.superview)
    #expect(deny.superview === card)
    #expect(card.bounds.contains(allow.frame) && card.bounds.contains(deny.frame))
    #expect(deny.frame.minY >= allow.frame.maxY + Look.approvalButtonGap)
    #expect(deny.frame.maxY + Look.approvalPadding <= card.bounds.maxY)
    Attachment.record(try scene.png(), named: "a3134-dock.png")
}

@MainActor @Test func a3134_pairWrapsAtItsMeasuredWidthWithoutChangingAnswers() throws {
    let ids = [ChatBlockID.allow("test"), ChatBlockID.deny("test")]
    let inset = 1 + Look.approvalPadding
    let row = ChatRow.approval(a3134Approval())
    for width: CGFloat in [110, 150, 194, 360, 648, 900] {
        let seen = Seen<ChatListAction>()
        let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: homeMac) { seen.actions.append($0) }
        let buttons = try a3134Buttons(view, ids: ids)
        let inner = min(width, Look.approvalMaxWidth) - 2 * inset
        let together = buttons[0].frame.width + Look.approvalButtonGap + buttons[1].frame.width <= inner
        #expect((buttons[0].frame.minY == buttons[1].frame.minY) == together)
        #expect(buttons[0].frame.minX == inset && buttons[1].frame.maxX == inset + inner)
        #expect(buttons[1].frame.maxY + inset == ChatBlockViews.height(for: row, width: width, expanded: []))
        #expect(view.frame.height == buttons[1].frame.maxY + inset)
        #expect(buttons.allSatisfy { $0.frame.width >= $0.attributedTitle.size().width })
        for button in buttons { button.performClick(nil) }
        #expect(seen.actions == [.answer(requestID: "test", allow: true), .answer(requestID: "test", allow: false)])
    }
    let cut = ChatRow.approval(a3134Approval(cut: true))
    let seen = Seen<ChatListAction>()
    let view = ChatBlockViews.makeView(for: cut, width: 110, expanded: [], host: homeMac) { seen.actions.append($0) }
    let buttons = try a3134Buttons(view, ids: ids)
    #expect(text(view, ChatBlockID.approvalCutNote("test")) == ChatBlockViews.inputCutNote)
    #expect(!buttons[0].isEnabled && buttons[0].alphaValue == Look.approvalOffOpacity)
    #expect(!press(view, ids[0]) && press(view, ids[1]))
    #expect(seen.actions == [.answer(requestID: "test", allow: false)])
    let moved = ChatBlockViews.makeView(for: row, width: 110, expanded: [], host: homeMac, off: "Moving") { seen.actions.append($0) }
    let disabled = try a3134Buttons(moved, ids: ids)
    #expect(disabled.allSatisfy { !$0.isEnabled && $0.toolTip == "Moving" })
}

@MainActor @Test func a3134_optionsKeepTheirTitlesAndNotesAndSendTheirOwnAnswers() throws {
    var approval = a3134Approval()
    approval.buttons = [
        ApprovalButton(id: "once", title: "Allow once", style: .allow, answer: .choice(id: "once", kind: .allowOnce)),
        ApprovalButton(id: "always", title: "Always allow", style: .allow, answer: .choice(id: "always", kind: .allowSession)),
        ApprovalButton(id: "stop", title: "Deny and stop", style: .deny, answer: .decision(.denyAndStop)),
    ]
    approval.denyNote = "This ends the turn."
    let row = ChatRow.approval(approval)
    for width: CGFloat in [110, 194, 648] {
        let seen = Seen<ChatListAction>()
        let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: homeMac) { seen.actions.append($0) }
        let buttons = try a3134Buttons(view, ids: approval.buttons.map { ChatBlockID.choice("test", $0.id) })
        #expect(buttons.map { $0.attributedTitle.string } == approval.buttons.map(\.title))
        #expect(view.frame.height == ChatBlockViews.height(for: row, width: width, expanded: []))
        let note = try #require(find(view, ChatBlockID.denyNote("test")))
        #expect(note.frame.minY == buttons[2].frame.maxY + Look.approvalDenyNoteTop)
        #expect(note.frame.maxY + Look.approvalPadding < view.frame.maxY)
        for button in buttons { button.performClick(nil) }
        #expect(seen.actions == approval.buttons.map { .choose(requestID: "test", answer: $0.answer) })
        let (page, size) = blackPage(view, size: view.frame.size, inset: Look.approvalPadding)
        Attachment.record(try Snapshotter.png(of: page, size: size), named: "a3134-options-\(Int(width)).png")
    }
}

@MainActor @Test func a3134_engineQuestionStillUsesItsOwnChoices() throws {
    var work = Fixture.chatWorkState()
    var chats = Fixture.chatStates()
    Fixture.addNestedSample(&work, &chats)
    let rows = chatRows(try #require(chats[Fixture.chatIDs[0]]))
    let row = try #require(rows.last { if case .approval(let value) = $0 { return value.engineQuestion != nil }; return false })
    let request = Fixture.engineRequestID
    let ids = [NestedRunID.allowOnce(request), NestedRunID.always(request), NestedRunID.deny(request)]
    let seen = Seen<ChatListAction>()
    let view = ChatBlockViews.makeView(for: row, width: 110, expanded: [], host: homeMac) { seen.actions.append($0) }
    view.layoutSubtreeIfNeeded()
    let options = try a3134Buttons(view, ids: ids)
    for button in options { button.performClick(nil) }
    #expect(seen.actions == [.decide(requestID: request, option: .allowOnce), .decide(requestID: request, option: .allowAlways),
                             .decide(requestID: request, option: .deny)])
    #expect(view.frame.height == ChatBlockViews.height(for: row, width: 110, expanded: []))
    let (page, size) = blackPage(view, size: view.frame.size, inset: Look.approvalPadding)
    Attachment.record(try Snapshotter.png(of: page, size: size), named: "a3134-engine.png")
}

@MainActor @Test func a3134_multilineAndMarkedTitlesReserveSpaceAndKeepCutInputDisabled() throws {
    var approval = a3134Approval(cut: true)
    let title = "Allow\nthis\u{202e} once"
    approval.buttons = [
        ApprovalButton(id: "once", title: title, style: .allow, answer: .decision(.allowOnce)),
        ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny)),
    ]
    let row = ChatRow.approval(approval)
    let seen = Seen<ChatListAction>()
    let view = ChatBlockViews.makeView(for: row, width: 110, expanded: [], host: homeMac) { seen.actions.append($0) }
    let ids = approval.buttons.map { ChatBlockID.choice("test", $0.id) }
    let buttons = try a3134Buttons(view, ids: ids)
    #expect(buttons[0].attributedTitle.string == ChatRows.mark(title))
    #expect(buttons[0].frame.height > Look.approvalButtonHeight && !buttons[0].isEnabled)
    #expect(!press(view, ids[0]) && press(view, ids[1]))
    #expect(seen.actions == [.choose(requestID: "test", answer: .decision(.deny))])
    #expect(buttons[1].frame.maxY + 1 + Look.approvalPadding == ChatBlockViews.height(for: row, width: 110, expanded: []))
}
