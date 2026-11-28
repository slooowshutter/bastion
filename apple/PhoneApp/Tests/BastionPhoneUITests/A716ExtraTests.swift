import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Extra tests of card A716: each branch that refuses, each limit at its limit
// and one past it, the labels, the row of two, and the states that come
// from values alone.

private func a716x_request(
    id: String = "req-x", options: [BNApprovalOption] = [], choices: [(String, String, BNApprovalOption)] = []
) -> BNApprovalRequested {
    var request = BNApprovalRequested()
    request.requestID = id
    request.options = options
    request.choices = choices.map { id, label, kind in
        var choice = BNApprovalChoice()
        choice.id = id
        choice.label = label
        choice.kind = kind
        return choice
    }
    return request
}

@MainActor private func a716x_view(
    _ request: BNApprovalRequested, catchingUp: Bool = false, answering: PhoneApprovalAnswer? = nil, _ answers: A716Answers
) -> ApprovalButtons {
    ApprovalButtons(chatID: "chat-x", request: request, catchingUp: catchingUp, answering: answering, answerFailed: false) {
        answers.add($0, $1, $2, $3)
    }
}

@MainActor @Test func a716_extraNoOptionsNoChoicesAnswersOnMac() {
    #expect(ApprovalButtons.buttons(for: a716x_request()) == nil)
}

@MainActor @Test func a716_extraUnspecifiedOptionIsUnknown() {
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.unspecified, .deny])) == nil)
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: [("c", "Yes", .unspecified)])) == nil)
}

@MainActor @Test func a716_extraChoicesAtTheLimitAndOnePast() {
    let max = Limits.approvalChoicesMax
    let at = (0..<max).map { ("c\($0)", "Choice \($0)", BNApprovalOption.deny) }
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: at))?.count == max)
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: at + [("x", "One more", .deny)])) == nil)
}

@MainActor @Test func a716_extraEmptyChoiceIDAnswersOnMac() {
    // With no `choice_id` the engine takes the first choice of the kind:
    // "Yes, only the first" would allow "all".
    let request = a716x_request(choices: [("all", "Yes, run all three commands", .allowOnce), ("", "Yes, only the first", .allowOnce)])
    #expect(ApprovalButtons.buttons(for: request) == nil)
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: [("", "No", .deny)])) == nil)
}

@MainActor @Test func a716_extraRepeatedChoiceIDAnswersOnMac() {
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: [("x", "No", .deny), ("x", "Yes", .allowOnce)])) == nil)
    #expect(ApprovalButtons.buttons(for: a716x_request(choices: [("x", "No", .deny), ("y", "Yes", .allowOnce)]))?.count == 2)
}

@MainActor @Test func a716_extraUnknownOptionBesideChoicesAnswersOnMac() {
    let choices: [(String, String, BNApprovalOption)] = [("c", "Yes", .allowOnce)]
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.allowOnce, .UNRECOGNIZED(9)], choices: choices)) == nil)
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.allowOnce], choices: choices))?.count == 1)
}

@MainActor @Test func a716_extraRepeatedOptionAnswersOnMac() {
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.allowOnce, .deny, .allowOnce])) == nil)
    let choices: [(String, String, BNApprovalOption)] = [("a", "Yes", .allowOnce), ("b", "No", .deny)]
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.deny, .deny], choices: choices)) == nil)
    #expect(ApprovalButtons.buttons(for: a716x_request(options: [.allowOnce, .deny, .allowSession, .denyAndStop, .allowAlways]))?.count == 5)
}

@MainActor @Test func a716_extraLabelsAreCleaned() throws {
    let cases: [(String, BNApprovalOption, String)] = [
        ("", .allowOnce, "Allow once"),
        (" ", .deny, "Deny"),
        ("\u{200B}", .allowSession, "Allow for this chat"),
        ("\n", .deny, "Deny"),
        ("\u{202E}\u{200B}\t", .allowOnce, "Allow once"),
        ("\u{0301}", .deny, "Deny"),
        ("\n\n\n\n\nAllow", .allowOnce, "Allow"),
        ("  Yes,\nrun\r\n\tit  ", .allowOnce, "Yes, run it"),
        ("\u{0007}No\u{0000}", .deny, "No"),
        ("\u{202E}Deny", .allowOnce, "Deny"),
        ("Café 👩‍💻", .allowOnce, "Café 👩‍💻"),
    ]
    for (label, kind, shown) in cases {
        #expect(ApprovalButtons.shownLabel(label, kind: kind) == shown, "\(label.debugDescription)")
    }
    let buttons = try #require(ApprovalButtons.buttons(for: a716x_request(choices: [("a", "\n", .allowOnce), ("b", " No\n", .deny)])))
    #expect(buttons.map(\.label) == ["Allow once", "No"])
}

@MainActor @Test func a716_extraRowOfTwoPutsAllowOnceOnTheRight() throws {
    for options in [[BNApprovalOption.allowOnce, .deny], [.deny, .allowOnce]] {
        let buttons = try #require(ApprovalButtons.buttons(for: a716x_request(options: options)))
        let row = try #require(ApprovalButtons.row(buttons))
        #expect(row.left.decision == .deny, "\(options)")
        #expect(row.right.decision == .allowOnce && row.right.filled, "\(options)")
        #expect(row.right.label == "Allow once")
    }
    let choices = try #require(ApprovalButtons.buttons(for: a716x_request(choices: [("y", "Yes", .allowOnce), ("n", "No", .denyAndStop)])))
    #expect(ApprovalButtons.row(choices).map { [$0.left.choiceID, $0.right.choiceID] } == ["n", "y"])
}

@MainActor @Test func a716_extraOtherSetsStackInOrder() throws {
    let three = try #require(ApprovalButtons.buttons(for: a716x_request(options: [.deny, .allowOnce, .allowSession])))
    #expect(ApprovalButtons.row(three) == nil)
    let noneFilled = try #require(ApprovalButtons.buttons(for: a716x_request(options: [.deny, .allowAlways])))
    #expect(ApprovalButtons.row(noneFilled) == nil)
    let one = try #require(ApprovalButtons.buttons(for: a716x_request(options: [.deny])))
    #expect(ApprovalButtons.row(one) == nil)
    // Two choices that both allow once: both filled, by what they do.
    let twice = try #require(ApprovalButtons.buttons(for: a716x_request(choices: [("a", "Yes, all", .allowOnce), ("b", "Yes, one", .allowOnce)])))
    #expect(twice.map(\.filled) == [true, true])
    #expect(ApprovalButtons.row(twice) == nil)
}

@MainActor @Test func a716_extraCaughtUpTurnsTheButtonsOnAgain() throws {
    // The same request, first while the chat catches up, then once it is
    // current: the values alone turn the buttons back on.
    let request = a716x_request(options: [.allowOnce, .deny])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    let answers = A716Answers()
    let behind = a716x_view(request, catchingUp: true, answers)
    #expect(behind.isEnabled == false)
    behind.tap(buttons[1])
    #expect(answers.all.isEmpty)
    let current = a716x_view(request, catchingUp: false, answers)
    #expect(current.isEnabled)
    current.tap(buttons[1])
    #expect(answers.all.map(\.decision) == [.deny])
}

@MainActor @Test func a716_extraNewRequestIsOnAfterATapOnTheOld() throws {
    let old = a716x_request(id: "req-old", options: [.allowOnce, .deny])
    let new = a716x_request(id: "req-new", options: [.allowOnce, .deny])
    let answers = A716Answers()
    let oldButtons = try #require(ApprovalButtons.buttons(for: old))
    a716x_view(old, answers).tap(oldButtons[0])
    // The model holds the old answer by its own request ID; the new request
    // comes with none on its way.
    let sentOld = PhoneApprovalAnswer(decision: .allowOnce, choiceID: "")
    #expect(a716x_view(old, answering: sentOld, answers).isEnabled == false)
    let newView = a716x_view(new, answers)
    #expect(newView.isEnabled)
    newView.tap(try #require(ApprovalButtons.buttons(for: new))[1])
    #expect(answers.all.map(\.requestID) == ["req-old", "req-new"])
}

@MainActor @Test func a716_extraTapOfAButtonOfAnotherRequestDoesNothing() {
    let answers = A716Answers()
    let view = a716x_view(a716x_request(options: [.deny]), answers)
    view.tap(ApprovalButton(label: "Allow once", decision: .allowOnce, choiceID: "", filled: true))
    view.tap(ApprovalButton(label: "Deny", decision: .deny, choiceID: "c-9", filled: false))
    #expect(answers.all.isEmpty)
}

@MainActor @Test func a716_extraSendingChoiceIsFoundByItsID() throws {
    let request = a716x_request(choices: [("a", "Yes, always", .allowSession), ("b", "Yes", .allowSession)])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    let sent = PhoneApprovalAnswer(decision: .allowSession, choiceID: "b")
    #expect(buttons.map { ApprovalButtons.look(of: $0, catchingUp: false, answering: sent) } == [.off, .sending])
}

@MainActor @Test func a716_extraSpokenStates() {
    #expect(ApprovalButtons.spokenState(of: .on, catchingUp: false) == "")
    #expect(ApprovalButtons.spokenState(of: .sending, catchingUp: true) == "Sending your answer")
    #expect(ApprovalButtons.spokenState(of: .off, catchingUp: true) == "Off until the chat has caught up")
    #expect(ApprovalButtons.spokenState(of: .off, catchingUp: false) == "Off while your answer is sent")
}

@MainActor @Test func a716_extraSampleAnswersNothing() throws {
    let sample = ApprovalButtons()
    #expect(sample.isEnabled == false)
    #expect(sample.showsFailure == false)
    sample.tap(ApprovalButton(label: "Allow", decision: .allowOnce, choiceID: "", filled: true))
}

@MainActor @Test func a716_extraChoiceWithoutAllowOnceHasNoFilledButton() throws {
    let request = a716x_request(choices: [("a", "Always", .allowSession), ("b", "No", .deny)])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    #expect(buttons.allSatisfy { !$0.filled })
    #expect(buttons.map(\.id) == ["choice.a", "choice.b"])
}

@MainActor @Test func a716_extraIdentifiers() throws {
    let all = try #require(ApprovalButtons.buttons(for: a716x_request(options: [.allowOnce, .deny, .allowSession, .denyAndStop, .allowAlways])))
    #expect(
        all.map(ApprovalButtons.identifier(of:))
            == ["approval.allow", "approval.deny", "approval.allowSession", "approval.denyAndStop", "approval.allowAlways"])
    let choice = try #require(ApprovalButtons.buttons(for: a716x_request(choices: [("a", "Yes", .allowOnce)])))
    #expect(choice.map(ApprovalButtons.identifier(of:)) == ["approval.choice.a"])
}

#if os(macOS)
/// The first and the last column of `bitmap` that hold the white of the
/// filled button.
private func a716x_whiteColumns(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int>? {
    var columns: [Int] = []
    for x in 0..<bitmap.pixelsWide {
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if c.redComponent > 0.93 && c.greenComponent > 0.93 && c.blueComponent > 0.93 {
                columns.append(x)
                break
            }
        }
    }
    guard let first = columns.first, let last = columns.last else { return nil }
    return first...last
}

@MainActor @Test func a716_extraRowOfTwoSplitsAThirdAndTwoThirds() throws {
    // The view across the whole phone width, with no margin: the filled
    // button starts after a third of the width and the gap.
    let width = Double(PhoneSnapshot.points.width)
    let scale = Double(PhoneSnapshot.scale)
    for options in [[BNApprovalOption.allowOnce, .deny], [.deny, .allowOnce]] {
        let view = a716x_view(a716x_request(options: options), A716Answers())
            .frame(width: width)
            .background(PhoneTheme.Color.surface)
        let bitmap = try phonePicture(view)
        let white = try #require(a716x_whiteColumns(bitmap), "\(options)")
        let start = (width / 3 + Double(PhoneTheme.Approval.buttonGap)) * scale
        #expect(abs(Double(white.lowerBound) - start) <= 2 * scale, "\(options): starts at \(white.lowerBound), not \(start)")
        #expect(abs(Double(white.upperBound) - width * scale) <= 2 * scale, "\(options): ends at \(white.upperBound)")
    }
}
#endif
