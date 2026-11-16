import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Own tests of card A38.

@MainActor @Test func a38_aCardWhoseButtonsAllDenyHasItsNoteAtTheFirstButton() throws {
    let buttons = [
        ApprovalButton(id: "reject", title: "Reject", style: .deny, answer: .choice(id: "reject", kind: .deny)),
        ApprovalButton(id: "stop", title: "Reject and stop", style: .deny, answer: .choice(id: "stop", kind: .deny)),
    ]
    var row = ApprovalRow(
        id: "approval-0:8", gapAbove: .block, requestID: "0:8", itemID: "x",
        summary: ApprovalSummary(title: "Use edit", box: "{}", boxIsCommand: false, detail: nil, inputCut: false),
        isFirst: true)
    row.buttons = buttons
    row.denyNote = "This agent ends its turn after a deny."
    let view = ChatBlockViews.makeView(for: .approval(row), width: 648, expanded: [], host: homeMac) { _ in }
    view.layoutSubtreeIfNeeded()
    let first = topFrame(try #require(find(view, ChatBlockID.choice("0:8", "reject"))), in: view)
    let note = topFrame(try #require(find(view, ChatBlockID.denyNote("0:8"))), in: view)
    #expect(abs(note.minX - first.minX) <= 0.5)
    #expect(abs(note.height - Theme.Chat.approvalNoteHeight) <= 0.5)
}
