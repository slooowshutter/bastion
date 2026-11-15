import PitwallKit
import SwiftUI

// Card A716. The buttons of an approval card in the chat (CONTRACTS-7.md 9.1,
// CONTRACTS-5.md 9.3). The two buttons of the approved look of card A701
// (Deny, Allow) are the drawing of the sample, moved here from
// `ChatScreen.swift` unchanged, because the type `ApprovalButtons` is this
// card's (the contract names it).

private typealias C = PhoneTheme.Color
private typealias A = PhoneTheme.Approval

/// One button of an approval: its label, and what it answers.
struct ApprovalButton: Equatable, Sendable, Identifiable {
    var label: String
    /// The `decision` of `answer_approval`: the option, or for a choice the
    /// `kind` of that choice.
    var decision: PWApprovalOption
    /// The `choice_id` for a request with `choices`; empty for one with
    /// `options`.
    var choiceID: String
    /// Drawn filled (`text` on `bg`), as "Allow" in the approved look: the
    /// button whose decision allows once (`ALLOW_ONCE`, or a choice whose
    /// `kind` is `ALLOW_ONCE`, CONTRACTS-5.md 9.3). Chosen by what it does,
    /// never by its place. When no button allows once, none is filled.
    var filled: Bool

    var id: String { choiceID.isEmpty ? "option.\(decision.rawValue)" : "choice.\(choiceID)" }
}

/// The buttons of one approval.
struct ApprovalButtons: View {
    /// The line in place of the buttons for a request that the phone cannot
    /// answer (9.1), word for word.
    static let answerOnMac = "Answer this on your Mac."

    private struct Answering {
        var chatID: String
        var request: PWApprovalRequested
        var catchingUp: Bool
        var answer: @MainActor @Sendable (String, String, PWApprovalOption, String) -> Void
    }

    /// Nil: the two buttons of the sample of card A701, which answer nothing.
    private let answering: Answering?

    /// The sample of card A701: "Deny" and "Allow", as the approved pictures
    /// show them.
    init() {
        answering = nil
    }

    /// The buttons of `request` in the chat `chatID` (9.1): with `choices`,
    /// one button for each choice, in its order, with its `label`, answered
    /// with its `choice_id`; else one for each value of `options`, in its
    /// order, labeled "Allow once", "Allow for this chat", "Deny", "Deny and
    /// stop", "Always allow", answered with that `decision`. A request with a
    /// value of `options` or a `kind` of a choice that the phone does not
    /// know (2.5), or more than `Limits.approvalChoicesMax` choices, shows no
    /// button and the line `answerOnMac`. While `catchingUp` (section 10)
    /// every button is off. A tap calls `tap(_:)`, which calls
    /// `answer(chatID, requestID, decision, choiceID)` once. Simulator test of
    /// card A718: `a718_simApprovalButtonsAnswer`.
    init(
        chatID: String, request: PWApprovalRequested, catchingUp: Bool,
        answer: @escaping @MainActor @Sendable (String, String, PWApprovalOption, String) -> Void
    ) {
        notBuilt("A716")
    }

    /// The buttons of `request` by the rule above, in order, with `filled`
    /// set, or nil when the request shows `answerOnMac`.
    static func buttons(for request: PWApprovalRequested) -> [ApprovalButton]? {
        notBuilt("A716")
    }

    /// False while the chat catches up: every button is drawn off and a tap
    /// does nothing.
    var isEnabled: Bool {
        notBuilt("A716")
    }

    /// A tap on `button`: `answer` with its decision and choice, unless off.
    func tap(_ button: ApprovalButton) {
        notBuilt("A716")
    }

    var body: some View {
        if let answering {
            answered(answering)
        } else {
            sample
        }
    }

    /// The buttons of a real request, in the look of the sample: a button
    /// whose `filled` is true as "Allow" (`text` on `bg`), the others as
    /// "Deny" (`raised`); the line `answerOnMac` in `soft` text when there
    /// is none.
    private func answered(_ answering: Answering) -> EmptyView {
        notBuilt("A716")
    }

    private var sample: some View {
        // Deny has a third of the width, Allow the rest.
        PhoneSplitLayout(share: A.denyShare, gap: A.buttonGap) {
            Button {} label: {
                Text("Deny")
                    .phoneFont(A.buttonSize, .medium)
                    .foregroundStyle(C.body)
                    .frame(maxWidth: .infinity)
                    .phoneMinHeight(A.buttonHeight, text: A.buttonSize)
                    .background(Capsule().fill(C.raised))
                    .contentShape(Capsule())
            }
            .accessibilityIdentifier("approval.deny")
            Button {} label: {
                Text("Allow")
                    .phoneFont(A.buttonSize, .semibold)
                    .foregroundStyle(C.bg)
                    .frame(maxWidth: .infinity)
                    .phoneMinHeight(A.buttonHeight, text: A.buttonSize)
                    .background(Capsule().fill(C.text))
                    .contentShape(Capsule())
            }
            .accessibilityIdentifier("approval.allow")
        }
        .buttonStyle(PhonePlainStyle())
    }
}
