import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Acceptance tests of card A716: the buttons of an approval card (CONTRACTS-7.md
// 9.1, CONTRACTS-5.md 9.3). Each test first asks `ApprovalButtons` for its
// buttons or makes one, so before the card it stops at `notBuilt("A716")`.

/// Every answer that the buttons gave, in order.
@MainActor
final class A716Answers {
    private(set) var all: [(chatID: String, requestID: String, decision: PWApprovalOption, choiceID: String)] = []
    func add(_ chatID: String, _ requestID: String, _ decision: PWApprovalOption, _ choiceID: String) {
        all.append((chatID, requestID, decision, choiceID))
    }
}

private func a716_request(options: [PWApprovalOption] = [], choices: [(String, String, PWApprovalOption)] = []) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = "req-1"
    request.toolName = "Bash"
    request.inputJson = #"{"command":"npm run dev -- --port 3000"}"#
    request.options = options
    request.choices = choices.map { id, label, kind in
        var choice = PWApprovalChoice()
        choice.id = id
        choice.label = label
        choice.kind = kind
        return choice
    }
    return request
}

@MainActor private func a716_buttons(
    _ request: PWApprovalRequested, catchingUp: Bool = false, answering: PhoneApprovalAnswer? = nil, failed: Bool = false,
    _ answers: A716Answers
) -> ApprovalButtons {
    ApprovalButtons(chatID: "chat-1", request: request, catchingUp: catchingUp, answering: answering, answerFailed: failed) {
        answers.add($0, $1, $2, $3)
    }
}

@MainActor @Test func a716_choicesInOrder() throws {
    let request = a716_request(
        options: [.allowOnce, .deny], choices: [("c-yes", "Yes, and don't ask again", .allowAlways), ("c-once", "Yes", .allowOnce), ("c-no", "No", .deny)])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    #expect(buttons.map(\.label) == ["Yes, and don't ask again", "Yes", "No"], "the choices win over the options, in their order")
    #expect(buttons.map(\.choiceID) == ["c-yes", "c-once", "c-no"])
    #expect(buttons.map(\.decision) == [.allowAlways, .allowOnce, .deny])
    let answers = A716Answers()
    let view = a716_buttons(request, answers)
    #expect(view.isEnabled)
    view.tap(buttons[2])
    #expect(answers.all.count == 1)
    #expect(answers.all.first?.chatID == "chat-1")
    #expect(answers.all.first?.requestID == "req-1")
    #expect(answers.all.first?.decision == .deny)
    #expect(answers.all.first?.choiceID == "c-no")
}

@MainActor @Test func a716_optionsInOrder() throws {
    let request = a716_request(options: [.deny, .allowOnce, .allowSession, .denyAndStop, .allowAlways])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    #expect(buttons.map(\.label) == ["Deny", "Allow once", "Allow for this chat", "Deny and stop", "Always allow"])
    #expect(buttons.map(\.decision) == [.deny, .allowOnce, .allowSession, .denyAndStop, .allowAlways])
    #expect(buttons.allSatisfy { $0.choiceID.isEmpty })
    let answers = A716Answers()
    a716_buttons(request, answers).tap(buttons[1])
    #expect(answers.all.map(\.decision) == [.allowOnce])
    #expect(answers.all.map(\.choiceID) == [""])
}

@MainActor @Test func a716_unknownAnswersOnMac() throws {
    #expect(ApprovalButtons.buttons(for: a716_request(options: [.allowOnce, .UNRECOGNIZED(9)])) == nil, "an option that the phone does not know")
    #expect(ApprovalButtons.buttons(for: a716_request(choices: [("c1", "Yes", .allowOnce), ("c2", "Maybe", .UNRECOGNIZED(7))])) == nil)
    let many = (0...Limits.approvalChoicesMax).map { ("c\($0)", "Choice \($0)", PWApprovalOption.allowOnce) }
    #expect(ApprovalButtons.buttons(for: a716_request(choices: many)) == nil, "more than APPROVAL_CHOICES_MAX choices")
    let most = Array(many.dropLast())
    #expect(ApprovalButtons.buttons(for: a716_request(choices: most))?.count == Limits.approvalChoicesMax)
    #expect(ApprovalButtons.answerOnMac == "Answer this on your Mac.")
}

@MainActor @Test func a716_offWhileCatchingUp() throws {
    let request = a716_request(options: [.allowOnce, .deny])
    let answers = A716Answers()
    let off = a716_buttons(request, catchingUp: true, answers)
    #expect(off.isEnabled == false)
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    off.tap(buttons[0])
    #expect(answers.all.isEmpty, "Allow is off while the chat catches up")
    a716_buttons(request, catchingUp: false, answers).tap(buttons[0])
    #expect(answers.all.map(\.decision) == [.allowOnce])
}

@MainActor @Test func a716_filledByWhatItDoes() throws {
    // The contract's order: the one that allows once is filled, not the last.
    let contract = try #require(ApprovalButtons.buttons(for: a716_request(options: [.allowOnce, .allowSession, .deny, .denyAndStop, .allowAlways])))
    #expect(contract.map(\.filled) == [true, false, false, false, false])
    // The fixture's order: "Allow" filled, "Deny" not, as the approved look.
    let fixture = try #require(ApprovalButtons.buttons(for: a716_request(options: [.allowOnce, .deny])))
    #expect(fixture.map(\.filled) == [true, false])
    let reversed = try #require(ApprovalButtons.buttons(for: a716_request(options: [.deny, .allowOnce])))
    #expect(reversed.map(\.filled) == [false, true])
    // A choice whose kind allows once.
    let choices = try #require(ApprovalButtons.buttons(for: a716_request(choices: [("c-no", "No", .deny), ("c-yes", "Yes", .allowOnce)])))
    #expect(choices.map(\.filled) == [false, true])
    // No button allows once: none is filled.
    let none = try #require(ApprovalButtons.buttons(for: a716_request(options: [.deny, .allowAlways])))
    #expect(none.allSatisfy { !$0.filled })
}

@MainActor @Test func a716_answerOnItsWayFromValues() throws {
    // The answer on its way comes from the model, as a value: the view keeps
    // nothing, so a new view of the same values is the same card.
    let request = a716_request(options: [.allowOnce, .deny])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    let sent = PhoneApprovalAnswer(decision: .deny, choiceID: "")
    let answers = A716Answers()
    for view in [a716_buttons(request, answering: sent, answers), a716_buttons(request, answering: sent, answers)] {
        #expect(view.isEnabled == false, "off while an answer is on its way")
        view.tap(buttons[0])
        view.tap(buttons[1])
    }
    #expect(answers.all.isEmpty, "no second answer while one is on its way")
    let looks = buttons.map { ApprovalButtons.look(of: $0, catchingUp: false, answering: sent) }
    #expect(looks == [.off, .sending], "Deny is being sent, Allow once is off")
    #expect(buttons.map { ApprovalButtons.look(of: $0, catchingUp: true, answering: sent) } == [.off, .sending])
    #expect(buttons.map { ApprovalButtons.look(of: $0, catchingUp: true, answering: nil) } == [.off, .off])
    #expect(buttons.map { ApprovalButtons.look(of: $0, catchingUp: false, answering: nil) } == [.on, .on])
    // The answer is gone (resolved, or failed): the same request is on again.
    a716_buttons(request, answers).tap(buttons[0])
    #expect(answers.all.map(\.decision) == [.allowOnce])
}

@MainActor @Test func a716_failedAnswerFromValues() throws {
    let request = a716_request(options: [.allowOnce, .deny])
    let buttons = try #require(ApprovalButtons.buttons(for: request))
    let answers = A716Answers()
    let failed = a716_buttons(request, failed: true, answers)
    #expect(failed.showsFailure, "the line under the buttons")
    #expect(failed.isEnabled, "the buttons are on again")
    failed.tap(buttons[0])
    #expect(answers.all.map(\.decision) == [.allowOnce], "the owner can try again")
    let retrying = a716_buttons(request, answering: PhoneApprovalAnswer(decision: .allowOnce, choiceID: ""), failed: true, answers)
    #expect(retrying.showsFailure == false, "a new answer on its way hides the old failure")
    #expect(a716_buttons(request, answers).showsFailure == false)
    #expect(ApprovalButtons.answerFailedLine == "Your answer did not reach your Mac. Try again.")
}

#if os(macOS)
@MainActor @Test func a716_pictureOfTheButtons() throws {
    let view = a716_buttons(a716_request(options: [.allowOnce, .allowSession, .deny]), A716Answers())
    expectThemePicture(try phonePicture(view.padding(16).background(PhoneTheme.Color.surface)), "the buttons of three options, on the card")
}

@MainActor @Test func a716_pictureOfAnswerOnMac() throws {
    let view = a716_buttons(a716_request(options: [.UNRECOGNIZED(9)]), A716Answers())
    expectThemePicture(try phonePicture(view.padding(16).background(PhoneTheme.Color.surface)), "the line Answer this on your Mac., on the card", colors: 3)
}
#endif
