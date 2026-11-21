import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A38: the approval card of part 5 and the output
// of a running tool call in its card. The rules are in the doc comments of
// `Chat/ChatBlockViews.swift` ("The buttons of part 5") and of
// `ApprovalChoices`. CONTRACTS-5.md 18.3.

private let width: CGFloat = 648
private typealias Look = Theme.Chat

private let choices = [
    ApprovalButton(id: "once", title: "Allow once", style: .allow, answer: .choice(id: "once", kind: .allowOnce)),
    ApprovalButton(id: "always", title: "Always allow", style: .allow, answer: .choice(id: "always", kind: .allowSession)),
    ApprovalButton(id: "reject", title: "Reject", style: .deny, answer: .choice(id: "reject", kind: .deny)),
]
private let denyNote = "This agent ends its turn after a deny."

private func card(_ request: String, buttons: [ApprovalButton], note: String?, detail: String? = nil, cut: Bool = false, first: Bool = true) -> ChatRow {
    var row = ApprovalRow(
        id: "approval-\(request)", gapAbove: .block, requestID: request, itemID: "x",
        summary: ApprovalSummary(title: "Use edit", box: "{\n  \"filePath\" : \"web/components/TieBadge.tsx\"\n}", boxIsCommand: false, detail: detail, inputCut: cut),
        isFirst: first)
    row.buttons = buttons
    row.denyNote = note
    return .approval(row)
}

@MainActor
private func make(_ row: ChatRow, seen: Seen<ChatListAction>? = nil) -> NSView {
    let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: homeMac) { seen?.actions.append($0) }
    view.layoutSubtreeIfNeeded()
    return view
}

@MainActor
private func fits(_ view: NSView, _ row: ChatRow) -> Bool {
    let said = ChatBlockViews.height(for: row, width: width, expanded: [])
    return abs(view.frame.width - width) < 0.5 && abs(view.frame.height - said) < 0.5 && cutLabels(view).isEmpty && strays(view).isEmpty
}

/// The height of a card with a box of `lines` lines and no detail, up to the end of the box.
private func upToTheBox(lines: Int) -> CGFloat {
    2 * (1 + Look.approvalPadding) + Look.approvalTitleHeight + Look.approvalBoxTop + 2 * Look.approvalBoxPaddingY + CGFloat(lines) * Look.approvalBoxLineHeight
}

@MainActor @Test func a38_aCardWithTheChoicesOfTheAgent() throws {
    let row = card("0:0", buttons: choices, note: denyNote)
    let said = ChatBlockViews.height(for: row, width: width, expanded: [])
    #expect(abs(said - (upToTheBox(lines: 3) + Look.approvalButtonsTop + Look.approvalButtonHeight + Look.approvalDenyNoteTop + Look.approvalNoteHeight)) < 0.5)
    let seen = Seen<ChatListAction>()
    let view = make(row, seen: seen)
    #expect(fits(view, row), "\(cutLabels(view)) \(strays(view))")
    #expect(find(view, ChatBlockID.allow("0:0")) == nil && find(view, ChatBlockID.deny("0:0")) == nil)

    // One button for each choice, in order, in one row.
    let frames = try choices.map { topFrame(try #require(find(view, ChatBlockID.choice("0:0", $0.id))), in: view) }
    #expect(choices.map { shownText(find(view, ChatBlockID.choice("0:0", $0.id))) } == ["Allow once", "Always allow", "Reject"])
    #expect(abs(frames[0].minX - 1 - Look.approvalPadding) <= 0.5 && abs(frames[1].minX - frames[0].maxX - Look.approvalButtonGap) <= 0.5 && abs(frames[2].minX - frames[1].maxX - Look.approvalButtonGap) <= 0.5)
    #expect(frames.allSatisfy { abs($0.height - Look.approvalButtonHeight) <= 0.5 && abs($0.minY - frames[0].minY) <= 0.5 })

    // The note under the first button that denies.
    let note = topFrame(try #require(find(view, ChatBlockID.denyNote("0:0"))), in: view)
    #expect(text(view, ChatBlockID.denyNote("0:0")) == denyNote && textColor(view, ChatBlockID.denyNote("0:0")) == Theme.Color.mute)
    #expect(abs(note.minX - frames[2].minX) <= 0.5 && abs(note.minY - frames[2].maxY - Look.approvalDenyNoteTop) <= 0.5 && abs(note.height - Look.approvalNoteHeight) <= 0.5)

    // A click sends the answer and changes nothing.
    for choice in choices { #expect(press(view, ChatBlockID.choice("0:0", choice.id))) }
    #expect(seen.actions == choices.map { .choose(requestID: "0:0", answer: $0.answer) })

    let (page, size) = blackPage(view, size: view.frame.size, inset: 16)
    let png = try shoot(page, size: size, as: "a38-choices.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 16 + frames[0].minX + Look.approvalButtonHeight / 2, y: 16 + frames[0].midY + 8)), Theme.Color.text), "the look of Allow")
    // Card A921: the web's card is a warm wash; nothing is behind Deny, so it shows the card beside it.
    let beside = Snapshotter.color(in: png, at: NSPoint(x: 16 + frames[2].maxX + 3, y: 16 + frames[2].midY))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 16 + frames[2].minX + 3, y: 16 + frames[2].midY)), beside ?? .clear, tolerance: 2), "the look of Deny: nothing behind")
}

@MainActor @Test func a38_theCardOfCodexWithItsReasonAndDenyAndStop() throws {
    let buttons = [
        ApprovalButton(id: "allowOnce", title: "Allow", style: .allow, answer: .decision(.allowOnce)),
        ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny)),
        ApprovalButton(id: "denyAndStop", title: "Deny and stop", style: .deny, answer: .decision(.denyAndStop)),
    ]
    let reason = "May I access the linked Git worktree metadata to stage and commit note.txt?"
    let row = card("0:2", buttons: buttons, note: nil, detail: reason)
    let seen = Seen<ChatListAction>()
    let view = make(row, seen: seen)
    #expect(fits(view, row), "\(cutLabels(view)) \(strays(view))")
    #expect(abs(view.frame.height - (upToTheBox(lines: 3) + Look.approvalDetailTop + Look.approvalDetailHeight + Look.approvalButtonsTop + Look.approvalButtonHeight)) < 0.5)
    #expect(text(view, ChatBlockID.approvalDetail("0:2")) == reason, "the reason is above the input")
    #expect(find(view, ChatBlockID.denyNote("0:2")) == nil)
    #expect(press(view, ChatBlockID.choice("0:2", "denyAndStop")) && seen.actions == [.choose(requestID: "0:2", answer: .decision(.denyAndStop))])
    try shoot(blackPage(view, size: view.frame.size, inset: 16).page, size: NSSize(width: width + 32, height: view.frame.height + 32), as: "a38-deny-and-stop.png")
}

@MainActor @Test func a38_noUsableChoiceAndACutInput() throws {
    // One "Deny", and the note.
    let deny = [ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny))]
    let lone = card("0:5", buttons: deny, note: denyNote)
    let view = make(lone)
    #expect(fits(view, lone))
    #expect(isOn(view, ChatBlockID.choice("0:5", "deny")) && findAll(view, prefix: "chat.choice.").count == 1)
    let button = topFrame(try #require(find(view, ChatBlockID.choice("0:5", "deny"))), in: view)
    let note = topFrame(try #require(find(view, ChatBlockID.denyNote("0:5"))), in: view)
    #expect(abs(note.minX - button.minX) <= 0.5)
    try shoot(blackPage(view, size: view.frame.size, inset: 16).page, size: NSSize(width: width + 32, height: view.frame.height + 32), as: "a38-deny-only.png")

    // A cut input: the buttons that allow are off, the ones that deny work.
    let cut = card("0:6", buttons: choices, note: denyNote, cut: true)
    let off = make(cut)
    #expect(fits(off, cut))
    #expect(!isOn(off, ChatBlockID.choice("0:6", "once")) && !isOn(off, ChatBlockID.choice("0:6", "always")) && isOn(off, ChatBlockID.choice("0:6", "reject")))
    #expect(abs((find(off, ChatBlockID.choice("0:6", "once"))?.alphaValue ?? 1) - Look.approvalOffOpacity) < 0.01)
}

@MainActor @Test func a38_manyChoicesWrapToASecondRow() throws {
    let many = (0..<8).map { ApprovalButton(id: "c\($0)", title: "A rather long choice \($0)", style: $0 < 4 ? .allow : .deny, answer: .choice(id: "c\($0)", kind: $0 < 4 ? .allowOnce : .deny)) }
    let row = card("0:7", buttons: many, note: denyNote)
    let view = make(row)
    #expect(fits(view, row), "\(cutLabels(view)) \(strays(view))")
    let frames = try many.map { topFrame(try #require(find(view, ChatBlockID.choice("0:7", $0.id))), in: view) }
    let rows = Set(frames.map { Int($0.minY.rounded()) }).sorted()
    #expect(rows.count >= 2, "the buttons wrap")
    #expect(frames.allSatisfy { $0.maxX <= width - 1 - Look.approvalPadding + 0.5 })
    if rows.count >= 2 { #expect(abs(CGFloat(rows[1] - rows[0]) - Look.approvalButtonHeight - Look.approvalButtonGap) <= 1) }
    let note = topFrame(try #require(find(view, ChatBlockID.denyNote("0:7"))), in: view)
    #expect(note.minY >= (frames.map(\.maxY).max() ?? 0) + Look.approvalDenyNoteTop - 0.5)
}
