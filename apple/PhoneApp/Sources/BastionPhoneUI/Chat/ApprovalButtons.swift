import BastionKit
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
    /// The phone's word for the option, or the label of the choice as
    /// `ApprovalButtons.shownLabel` cleans it.
    var label: String
    /// The `decision` of `answer_approval`: the option, or for a choice the
    /// `kind` of that choice.
    var decision: BNApprovalOption
    /// The `choice_id` for a request with `choices`; empty for one with
    /// `options`.
    var choiceID: String
    /// Drawn filled (`text` on `bg`), as "Allow" in the approved look: the
    /// button whose decision allows once (`ALLOW_ONCE`, or a choice whose
    /// `kind` is `ALLOW_ONCE`, CONTRACTS-5.md 9.3). Chosen by what it does,
    /// never by its place. When no button allows once, none is filled.
    var filled: Bool

    /// Unique within one request: `buttons(for:)` refuses a repeated choice
    /// ID or option.
    var id: String { choiceID.isEmpty ? "option.\(decision.rawValue)" : "choice.\(choiceID)" }
}

/// How one button is drawn.
enum ApprovalButtonLook: Equatable, Sendable {
    /// It answers when tapped.
    case on
    /// Off: the chat catches up, or another answer is on its way.
    case off
    /// Its answer is on its way: off too, and the heaviest shape of the card.
    case sending
}

/// The buttons of one approval. It holds no state of its own: the same
/// values always draw the same card.
struct ApprovalButtons: View {
    /// The line in place of the buttons for a request that the phone cannot
    /// answer (9.1), word for word.
    static let answerOnMac = "Answer this on your Mac."
    /// Card A725. In place of `answerOnMac` when the request holds an option
    /// or a kind of choice that this build does not know (CONTRACTS-7.md 2.6).
    static let needsNewerApp = "This request needs a newer Bastion. Answer it on the Mac, or update this phone."
    /// The line under the buttons when the last answer failed (the lead's
    /// words, card A716 round 2).
    static let answerFailedLine = "Your answer did not reach your Mac. Try again."

    private struct Live {
        var chatID: String
        var request: BNApprovalRequested
        var catchingUp: Bool
        var answering: PhoneApprovalAnswer?
        var answerFailed: Bool
        var answer: @MainActor @Sendable (String, String, BNApprovalOption, String) -> Void
    }

    /// Nil: the two buttons of the sample of card A701, which answer nothing.
    private let live: Live?

    /// The sample of card A701: "Deny" and "Allow", as the approved pictures
    /// show them.
    init() {
        live = nil
    }

    /// The buttons of `request` in the chat `chatID` (9.1): with `choices`,
    /// one button for each choice, in its order, with its `label`, answered
    /// with its `choice_id`; else one for each value of `options`, in its
    /// order, labeled "Allow once", "Allow for this chat", "Deny", "Deny and
    /// stop", "Always allow", answered with that `decision`. A request with a
    /// value of `options` or a `kind` of a choice that the phone does not
    /// know (2.5), or more than `Limits.approvalChoicesMax` choices, shows no
    /// button and the line `answerOnMac` (also for the faults of
    /// `buttons(for:)`); card A725: `needsNewerApp` in its place when a value
    /// is unknown (`ApprovalChoices.needsNewerApp`). Every button is off while `catchingUp` (section 10)
    /// and while `answering` is set (`PhoneModel.answersOnTheirWay`): the
    /// button of that answer shows that it is sent. `answerFailed`
    /// (`PhoneModel.failedAnswers`) shows `answerFailedLine` under the
    /// buttons. A tap calls `tap(_:)`, which calls `answer(chatID,
    /// requestID, decision, choiceID)` once. Simulator test of card A718:
    /// `a718_simApprovalButtonsAnswer`.
    init(
        chatID: String, request: BNApprovalRequested, catchingUp: Bool, answering: PhoneApprovalAnswer?, answerFailed: Bool,
        answer: @escaping @MainActor @Sendable (String, String, BNApprovalOption, String) -> Void
    ) {
        live = Live(
            chatID: chatID, request: request, catchingUp: catchingUp, answering: answering, answerFailed: answerFailed, answer: answer)
    }

    /// The phone's word for an option it knows, or nil.
    static func word(for option: BNApprovalOption) -> String? {
        switch option {
        case .allowOnce: "Allow once"
        case .allowSession: "Allow for this chat"
        case .deny: "Deny"
        case .denyAndStop: "Deny and stop"
        case .allowAlways: "Always allow"
        case .unspecified, .UNRECOGNIZED: nil
        }
    }

    private static func known(_ option: BNApprovalOption) -> Bool { word(for: option) != nil }

    /// The label of a choice as the card shows it: control characters,
    /// direction marks and line breaks out, each run of white space one
    /// space, the outer white space cut. A label with no visible character
    /// left is the phone's word for `kind`, so that no button is empty.
    static func shownLabel(_ label: String, kind: BNApprovalOption) -> String {
        var kept = String.UnicodeScalarView()
        var gap = false
        for scalar in label.unicodeScalars {
            let properties = scalar.properties
            if properties.isBidiControl { continue }
            if properties.isWhitespace || properties.generalCategory == .control {
                gap = true
                continue
            }
            if gap && !kept.isEmpty { kept.append(" ") }
            gap = false
            kept.append(scalar)
        }
        let shown = String(kept)
        let unseen: Set<Unicode.GeneralCategory> = [.format, .nonspacingMark, .enclosingMark, .unassigned, .surrogate]
        let visible = shown.unicodeScalars.contains {
            !$0.properties.isDefaultIgnorableCodePoint && !unseen.contains($0.properties.generalCategory)
        }
        return visible ? shown : (word(for: kind) ?? shown)
    }

    /// The buttons of `request` by the rule above, in order, with `filled`
    /// set, or nil when the request shows `answerOnMac`. Nil also for a fault
    /// of the host, where a tap could answer another thing than its label:
    /// a choice with an empty ID (the engine would take the first choice of
    /// its kind), two choices with the same ID, and a value of `options`
    /// that is unknown or comes twice, also beside `choices`.
    static func buttons(for request: BNApprovalRequested) -> [ApprovalButton]? {
        guard request.options.allSatisfy(known), Set(request.options).count == request.options.count else { return nil }
        if !request.choices.isEmpty {
            let ids = request.choices.map(\.id)
            guard request.choices.count <= Limits.approvalChoicesMax, request.choices.allSatisfy({ known($0.kind) }),
                !ids.contains(""), Set(ids).count == ids.count
            else { return nil }
            return request.choices.map {
                ApprovalButton(
                    label: shownLabel($0.label, kind: $0.kind), decision: $0.kind, choiceID: $0.id, filled: $0.kind == .allowOnce)
            }
        }
        guard !request.options.isEmpty else { return nil }
        return request.options.compactMap { option in
            word(for: option).map { ApprovalButton(label: $0, decision: option, choiceID: "", filled: option == .allowOnce) }
        }
    }

    // MARK: Rules

    /// The row of two (as the approved look): exactly two buttons of which
    /// exactly one allows once. That one is on the right, filled, with two
    /// thirds of the width; the other on the left, whatever the order of the
    /// request. Nil for any other set: the buttons stack in the order of the
    /// request.
    static func row(_ buttons: [ApprovalButton]) -> (left: ApprovalButton, right: ApprovalButton)? {
        guard buttons.count == 2, buttons.filter(\.filled).count == 1 else { return nil }
        return buttons[0].filled ? (buttons[1], buttons[0]) : (buttons[0], buttons[1])
    }

    /// How `button` is drawn: `sending` when `answering` is its answer; else
    /// `off` while the chat catches up or another answer is on its way;
    /// else `on`.
    static func look(of button: ApprovalButton, catchingUp: Bool, answering: PhoneApprovalAnswer?) -> ApprovalButtonLook {
        if let answering, answering.decision == button.decision, answering.choiceID == button.choiceID { return .sending }
        return catchingUp || answering != nil ? .off : .on
    }

    /// What VoiceOver says of a button besides its label: the state that
    /// the eye reads from its look.
    static func spokenState(of look: ApprovalButtonLook, catchingUp: Bool) -> String {
        switch look {
        case .on: ""
        case .sending: "Sending your answer"
        case .off: catchingUp ? "Off until the chat has caught up" : "Off while your answer is sent"
        }
    }

    /// False for the sample, while the chat catches up, and while an answer
    /// is on its way: every button is drawn off and a tap does nothing.
    var isEnabled: Bool {
        guard let live else { return false }
        return !live.catchingUp && live.answering == nil
    }

    /// True when the card shows `answerFailedLine`: the last answer failed
    /// and no new one is on its way.
    var showsFailure: Bool {
        guard let live else { return false }
        return live.answerFailed && live.answering == nil
    }

    /// A tap on `button`: `answer` with its decision and choice, unless off
    /// or `button` is not a button of this request.
    func tap(_ button: ApprovalButton) {
        guard let live, isEnabled, Self.buttons(for: live.request)?.contains(button) == true else { return }
        live.answer(live.chatID, live.request.requestID, button.decision, button.choiceID)
    }

    /// The identifier a Simulator test finds: the sample's two for the two
    /// options of the sample, else the decision or the choice.
    static func identifier(of button: ApprovalButton) -> String {
        if !button.choiceID.isEmpty { return "approval.choice.\(button.choiceID)" }
        switch button.decision {
        case .allowOnce: return "approval.allow"
        case .deny: return "approval.deny"
        case .allowSession: return "approval.allowSession"
        case .denyAndStop: return "approval.denyAndStop"
        case .allowAlways: return "approval.allowAlways"
        case .unspecified, .UNRECOGNIZED: return "approval.unknown"
        }
    }

    // MARK: Drawing

    var body: some View {
        if let live {
            answered(live)
        } else {
            sample
        }
    }

    /// The buttons of a real request in the look of the sample, and the line
    /// of a failed answer; or the line `answerOnMac` when there is none.
    @ViewBuilder
    private func answered(_ live: Live) -> some View {
        if let buttons = Self.buttons(for: live.request) {
            VStack(alignment: .leading, spacing: A.boxTop) {
                laidOut(buttons, live)
                    .buttonStyle(PhonePlainStyle())
                if showsFailure { failure }
            }
        } else {
            onMac(ApprovalChoices.needsNewerApp(live.request) ? Self.needsNewerApp : Self.answerOnMac)
        }
    }

    @ViewBuilder
    private func laidOut(_ buttons: [ApprovalButton], _ live: Live) -> some View {
        if let row = Self.row(buttons) {
            ApprovalRowLayout(share: A.denyShare, gap: A.buttonGap) {
                view(row.left, live)
                view(row.right, live)
            }
        } else {
            VStack(spacing: A.buttonGap) {
                ForEach(buttons) { view($0, live) }
            }
        }
    }

    private func view(_ button: ApprovalButton, _ live: Live) -> some View {
        let look = Self.look(of: button, catchingUp: live.catchingUp, answering: live.answering)
        let colors = ApprovalButtonColors(filled: button.filled, look: look)
        return Button {
            tap(button)
        } label: {
            HStack(spacing: A.titleGap) {
                if look == .sending { ApprovalSendingMark(color: colors.text) }
                Text(verbatim: button.label)
                    .phoneFont(A.buttonSize, button.filled ? .semibold : .medium)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(colors.text)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, A.inside)
            .padding(.vertical, A.buttonGap)
            .phoneMinHeight(A.buttonHeight, text: A.buttonSize)
            .background(shape.fill(colors.fill))
            .contentShape(shape)
        }
        .disabled(look != .on)
        .accessibilityLabel(Text(verbatim: button.label))
        .accessibilityValue(Text(Self.spokenState(of: look, catchingUp: live.catchingUp)))
        .accessibilityIdentifier(Self.identifier(of: button))
    }

    /// A capsule on one line; a label that wraps keeps the same corner, so the
    /// text never meets a curve.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: A.buttonHeight / 2, style: .continuous)
    }

    /// The line of a failed answer, in the warning color of the theme.
    private var failure: some View {
        HStack(alignment: .firstTextBaseline, spacing: A.dotGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .phoneFont(A.detailSize)
                .accessibilityHidden(true)
            Text(Self.answerFailedLine)
                .phoneFont(A.detailSize, .medium)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(C.amber)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("approval.failed")
    }

    /// In place of the buttons: a slot as high as a button, square enough to
    /// not read as one, with the mark of the card and the line in the main
    /// text color, so that the owner sees at once that this card has no
    /// button.
    private func onMac(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: A.titleGap) {
            Image(systemName: "laptopcomputer")
                .phoneFont(A.icon)
                .foregroundStyle(C.orange)
                .accessibilityHidden(true)
            Text(line)
                .phoneFont(A.buttonSize, .medium)
                .foregroundStyle(C.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, A.boxInside)
        .padding(.vertical, A.buttonGap)
        .frame(maxWidth: .infinity)
        .phoneMinHeight(A.buttonHeight, text: A.buttonSize)
        .background(RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous).fill(C.raised))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("approval.answerOnMac")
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

/// The colors of one button by its kind and its look. Off dims the fill and
/// the text apart, so that the label still reads; the button being sent
/// stays the heaviest shape of the card.
private struct ApprovalButtonColors {
    var fill: Color
    var text: Color

    init(filled: Bool, look: ApprovalButtonLook) {
        switch (filled, look) {
        case (true, .on), (true, .sending):
            (fill, text) = (C.text, C.bg)
        case (true, .off):
            (fill, text) = (C.hover, C.soft)
        case (false, .on):
            (fill, text) = (C.raised, C.body)
        case (false, .sending):
            (fill, text) = (C.faint, C.text)
        case (false, .off):
            (fill, text) = (C.raised, C.mute)
        }
    }
}

/// The mark of an answer on its way: a ring of rays in the color of the
/// label, at the size of the label, that turns. In its own place before the
/// label, so it never covers a word. Still in a picture and with Reduce
/// Motion.
private struct ApprovalSendingMark: View {
    var color: Color

    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false

    private var turns: Bool { !still && !reduceMotion }

    var body: some View {
        Image(systemName: "rays")
            .phoneFont(A.buttonSize, .bold)
            .foregroundStyle(color)
            .rotationEffect(.degrees(turned ? 360 : 0))
            .animation(
                turns ? .linear(duration: PhoneTheme.Metric.pulseRound).repeatForever(autoreverses: false) : nil, value: turned
            )
            .onAppear { turned = turns }
            .onChange(of: turns) { turned = turns }
            .accessibilityHidden(true)
    }
}

/// Two buttons in a row when both labels fit on one line, the first with
/// `share` of the width and the second with the rest, both as high as the
/// higher; else one under the other, each across the whole width, in the
/// same order.
private struct ApprovalRowLayout: Layout {
    var share: CGFloat
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(gap, +)
        if let columns = columns(width, subviews) {
            let height = zip(subviews, columns).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max()
            return CGSize(width: width, height: height ?? 0)
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let columns = columns(bounds.width, subviews) {
            var x = bounds.minX
            for (subview, width) in zip(subviews, columns) {
                subview.place(
                    at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: bounds.height))
                x += width + gap
            }
            return
        }
        var y = bounds.minY
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(
                at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + gap
        }
    }

    /// The two widths of the row, or nil when a label would not fit on one
    /// line in its part.
    private func columns(_ width: CGFloat, _ subviews: Subviews) -> [CGFloat]? {
        guard subviews.count == 2 else { return nil }
        let first = width * share
        let parts = [first, width - first - gap]
        let fits = zip(subviews, parts).allSatisfy { $0.sizeThatFits(.unspecified).width <= $1 }
        return fits ? parts : nil
    }
}
