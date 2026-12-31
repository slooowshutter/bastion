import BastionKit
import SwiftUI
import os

// Card A3012 (CONTRACTS-30.md 11.2 rule 1, as 10.4 rule 2). The cards of
// Chief's items on "Needs you", in the blocks of the test card of card A1713:
// where it is (the workspace that it names opens from there) and since when,
// its title, then its whole text and its answers:
//
// - a question: its body, its choices (one tap answers), and "Answer in your
//   own words", a sheet whose Send is off until there are some; a question
//   with no choice has only that, as its filled button;
// - a result: the body, the PR, "What Chief decided for you" (each question
//   and its answer), the cost line, then "Something is wrong", which asks for
//   the note first, and "Looks right";
// - a test of a lane: what its lane did, the PR, its plan (a tap opens it),
//   then "Does not work", which asks for the note first, and "Works".
//
// While its answer is on its way, the button sent says "Sending…" and every
// button of the card is off.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias N = PhoneTheme.NeedsYou

/// The head of Chief's group, first in the list: Chief's mark, "From
/// Chief", and the count.
struct NeedsYouChiefHead: View {
    var count: Int

    var body: some View {
        HStack(spacing: N.chiefMarkGap) {
            PhoneChiefMark(size: N.chiefMark)
                .accessibilityHidden(true)
            Text(NeedsYouChiefWords.head)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.mute)
            Spacer()
            Text("\(count)")
                .phoneFont(W.groupSize)
                .foregroundStyle(C.faint)
        }
        // In line with the content of the cards under it.
        .padding(.horizontal, PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside)
        .padding(.top, W.groupTopFirst)
        .padding(.bottom, W.groupBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("needsYou.chief.head")
    }
}

/// A replacement can reuse the same ID. Retained buttons also lose their
/// authority when the question disappears and later comes back.
struct ChiefAnswerArm<Content: View>: View {
    private struct Draw: Equatable {
        let chief: NeedsYouChief
        let visit: UUID?
        let position: CGRect?

        static func == (left: Draw, right: Draw) -> Bool {
            left.visit == right.visit && left.position == right.position && left.chief.samePresentation(as: right.chief)
        }
    }

    let chief: NeedsYouChief
    let visit: UUID?
    let content: (@escaping @MainActor () -> Bool) -> Content
    @State private var position: CGRect?
    @State private var ready: Draw?
    @State private var token = UUID()

    var body: some View {
        let draw = Draw(chief: chief, visit: visit, position: position)
        let stamp = token
        content { visit != nil && ready == draw && token == stamp }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: { position = $0 }
            .task(id: draw) {
                ready = nil
                token = UUID()
                guard visit != nil, position != nil else { return }
                do {
                    try await Task.sleep(for: .seconds(Limits.chiefAnswerArmDelay))
                    if !Task.isCancelled { ready = draw }
                } catch is CancellationError {
                    return
                } catch {
                    Logger(subsystem: "com.marclamy.bastion", category: "needs-you")
                        .error("Chief answer delay failed: \(String(describing: type(of: error)), privacy: .public)")
                }
            }
            .onDisappear { ready = nil; token = UUID() }
    }
}

/// One item of Chief.
struct NeedsYouChiefCard: View {
    var chief: NeedsYouChief
    var manyMachines: Bool
    /// An answer that needs no words: a choice of a question, "Looks right",
    /// "Works".
    var answer: @MainActor (_ choiceID: String) -> Void
    /// An answer that needs the owner's words opens their sheet: "" for a
    /// question's own answer.
    var note: @MainActor (_ choiceID: String) -> Void
    /// Opens the workspace that the item names. Nil: its name only shows.
    var openWorkspace: (@MainActor () -> Void)?
    var openPlan: @MainActor () -> Void = {}
    var blocked = false
    var workSession: ChiefWorkSession?

    @Environment(\.openURL) private var openURL

    private var item: BNChiefItem { chief.item }
    private var sending: Bool { chief.sending != nil }

    /// The identifier of the card; its parts add ".choice.<id>", ".own" and so on.
    private var ids: String { "needsYou.chief.\(chief.recordID).\(item.itemID)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Text(chief.title)
                .phoneFont(N.titleSize, .semibold, lineHeight: N.titleLine)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, N.titleTop)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(ids + ".title")
            content
            if let workSession {
                ChiefDecisionLinks(item: item, session: workSession).id(workSession.id)
                    .padding(.top, N.titleTop)
                    .tint(C.accent)
            }
            answers.disabled(blocked)
            if let failure = chief.failure { failureLine(failure) }
        }
        .padding(.vertical, N.cardVertical)
        .phoneCardRow(first: true, last: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ids)
    }

    // MARK: Where and since when

    private var top: some View {
        HStack(alignment: .center, spacing: W.detailGap) {
            place
            Spacer(minLength: 0)
            Text(chief.age)
                .phoneFont(W.ageSize)
                .foregroundStyle(C.mute)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("Waiting for \(chief.age)")
        }
    }

    /// The workspace and its project: a tap opens the workspace.
    @ViewBuilder private var place: some View {
        let words = chief.place(manyMachines: manyMachines)
        if chief.opensWorkspace, let openWorkspace {
            Button(action: openWorkspace) {
                HStack(spacing: N.laterGap) {
                    Text(words)
                        .phoneFont(N.chatSize, .medium)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right")
                        .phoneFont(N.laterIcon, .semibold)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(C.soft)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .tapTarget(height: N.laterHeight)
            .accessibilityLabel("Open \(chief.workspace)")
            .accessibilityIdentifier(ids + ".workspace")
        } else if !words.isEmpty {
            Text(words)
                .phoneFont(N.chatSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Its text

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .test:
            tasks
            pullRequest
            plan
        case .result:
            bodyText(item.body)
            pullRequest
            decisions
            cost
        default:
            bodyText(item.body)
        }
    }

    @ViewBuilder private func bodyText(_ text: String) -> some View {
        if !text.isEmpty {
            Text(text)
                .phoneFont(N.stepSize, lineHeight: N.stepLine)
                .foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, N.bodyTop)
                .accessibilityIdentifier(ids + ".body")
        }
    }

    /// A test: the titles of its lane's tasks, one on each line of its body.
    @ViewBuilder private var tasks: some View {
        let lines = PlanWords.testTasks(item.body)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: N.labelGap) {
                label("What its lane did")
                VStack(alignment: .leading, spacing: N.stepGap) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(index + 1)")
                                .phoneFont(N.stepNumberSize, .medium, mono: true)
                                .foregroundStyle(C.mute)
                                .frame(width: N.stepNumberWidth, alignment: .leading)
                            Text(line)
                                .phoneFont(N.stepSize, lineHeight: N.stepLine)
                                .foregroundStyle(C.body)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.top, N.labelTop)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(ids + ".tasks")
        }
    }

    /// The PR, which opens in Safari. An address that `ChiefLinks` refuses
    /// is the host's word only: it shows as plain text and opens nothing.
    @ViewBuilder private var pullRequest: some View {
        if let link = ChiefLinks.pullRequest(item.pullRequestURL) {
            Button { openURL(link.url) } label: {
                LinkBox(
                    icon: "arrow.triangle.pull", path: link.label, place: NeedsYouChiefWords.shown(link.url.absoluteString), opens: true,
                    mono: false)
            }
            .buttonStyle(PhonePlainStyle())
            .padding(.top, N.linkTop)
            .accessibilityLabel("\(link.label). Opens in Safari")
            .accessibilityIdentifier(ids + ".pullRequest")
        } else if !item.pullRequestURL.isEmpty {
            Text(item.pullRequestURL)
                .phoneFont(N.placeSize, mono: true)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(.top, N.linkTop)
                .accessibilityIdentifier(ids + ".pullRequestText")
        }
    }

    /// "What Chief decided for you": each question that an agent asked in
    /// the workspace and Chief's answer, the oldest first, whole.
    @ViewBuilder private var decisions: some View {
        if !item.decisions.isEmpty {
            VStack(alignment: .leading, spacing: N.labelGap) {
                HStack(spacing: N.laterGap) {
                    label("What Chief decided for you")
                    Text("\(item.decisions.count)")
                        .phoneFont(N.countSize, .medium)
                        .foregroundStyle(C.soft)
                        .padding(.horizontal, N.countSide)
                        .phoneMinHeight(N.countHeight, text: N.countSize)
                        .background(RoundedRectangle(cornerRadius: N.countRadius, style: .continuous).fill(C.raised))
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: N.decisionsGap) {
                    ForEach(Array(item.decisions.enumerated()), id: \.offset) { index, decision in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(index + 1)")
                                .phoneFont(N.stepNumberSize, .medium, mono: true)
                                .foregroundStyle(C.mute)
                                .frame(width: N.stepNumberWidth, alignment: .leading)
                            VStack(alignment: .leading, spacing: N.decisionGap) {
                                Text(decision.question)
                                    .phoneFont(N.stepSize, .medium, lineHeight: N.stepLine)
                                    .foregroundStyle(C.text)
                                Text(decision.answer)
                                    .phoneFont(N.stepSize, lineHeight: N.stepLine)
                                    .foregroundStyle(C.body)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.top, N.labelTop)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(ids + ".decisions")
        }
    }

    /// One line: "14 turns in 1 h 12 min".
    @ViewBuilder private var cost: some View {
        if !item.cost.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: N.laterGap) {
                Image(systemName: "clock")
                    .phoneFont(N.costIcon)
                    .accessibilityHidden(true)
                Text(item.cost)
                    .phoneFont(N.metaSize)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(C.mute)
            .padding(.top, N.labelTop)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(ids + ".cost")
        }
    }

    /// A test: its plan, which opens over the Chief tab.
    @ViewBuilder private var plan: some View {
        if chief.opensPlan {
            VStack(alignment: .leading, spacing: N.labelGap) {
                label("Its plan")
                Button(action: openPlan) {
                    HStack(alignment: .center, spacing: N.linkGap) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .phoneFont(N.linkIcon)
                            .foregroundStyle(C.soft)
                            .frame(width: N.linkIconWidth)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: N.placeTop) {
                            Text(chief.plan)
                                .phoneFont(N.linkSize, .medium)
                                .foregroundStyle(C.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Open the plan")
                                .phoneFont(N.placeSize)
                                .foregroundStyle(C.mute)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .phoneFont(N.linkArrow, .semibold)
                            .foregroundStyle(C.soft)
                            .accessibilityHidden(true)
                    }
                    .padding(N.linkInside)
                    .background(RoundedRectangle(cornerRadius: N.linkRadius, style: .continuous).fill(C.bg))
                    .overlay(
                        RoundedRectangle(cornerRadius: N.linkRadius, style: .continuous)
                            .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Open the plan \(chief.plan)")
                .accessibilityIdentifier(ids + ".plan")
            }
            .padding(.top, N.labelTop)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .phoneFont(N.labelSize, .medium)
            .foregroundStyle(C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Its answers

    @ViewBuilder private var answers: some View {
        let pair = NeedsYouChiefWords.answers(of: item)
        if !pair.isEmpty {
            NeedsYouPairLayout(gap: N.buttonGap) { buttons(pair) }
                .padding(.top, N.buttonsTop)
        } else {
            if !item.choices.isEmpty {
                VStack(spacing: N.optionGap) {
                    ForEach(item.choices, id: \.choiceID) { choice in
                        NeedsYouChiefOption(
                            title: NeedsYouChiefWords.label(choice.choiceID, of: item), sending: chief.sending == choice.choiceID, off: sending
                        ) { answer(choice.choiceID) }
                        .accessibilityIdentifier(ids + ".choice.\(choice.choiceID)")
                    }
                }
                .padding(.top, N.optionsTop)
                ownWords
            } else {
                AnswerButton(title: "Answer", filled: true, sending: chief.sending == "", off: sending) { note("") }
                    .padding(.top, N.buttonsTop)
                    .accessibilityHint("Opens a field for your answer")
                    .accessibilityIdentifier(ids + ".own")
            }
        }
    }

    @ViewBuilder private func buttons(_ pair: [NeedsYouChiefAnswer]) -> some View {
        ForEach(pair) { one in
            AnswerButton(title: one.title, filled: one.filled, sending: chief.sending == one.choiceID, off: sending) {
                if one.needsNote { note(one.choiceID) } else { answer(one.choiceID) }
            }
            .accessibilityIdentifier(ids + "." + one.choiceID)
        }
    }

    /// A question with choices: the owner may answer in his own words instead.
    private var ownWords: some View {
        Button { note("") } label: {
            HStack(spacing: N.laterGap) {
                if chief.sending == "" {
                    ProgressView().controlSize(.mini).tint(C.soft)
                } else {
                    Image(systemName: "square.and.pencil")
                        .phoneFont(N.ownWordsIcon, .medium)
                        .accessibilityHidden(true)
                }
                Text(chief.sending == "" ? "Sending…" : "Answer in your own words")
                    .phoneFont(N.laterSize + 1, .medium)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(sending && chief.sending != "" ? C.mute : C.soft)
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(sending)
        .padding(.top, N.labelGap)
        .accessibilityIdentifier(ids + ".own")
    }

    private func failureLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: N.laterGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .phoneFont(N.failureSize)
                .accessibilityHidden(true)
            Text(text)
                .phoneFont(N.failureSize, .medium)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(C.amber)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, N.failureTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(ids + ".failed")
    }
}

/// A choice of a question: its whole label, as wide as the card; one tap
/// answers. While it is on its way it says so at its end.
struct NeedsYouChiefOption: View {
    var title: String
    var sending: Bool
    var off: Bool
    var action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Text(title)
                    .phoneFont(N.optionSize, .medium, lineHeight: N.optionLine)
                    .foregroundStyle(off && !sending ? C.mute : C.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if sending {
                    HStack(spacing: N.laterGap) {
                        ProgressView().controlSize(.mini).tint(C.soft)
                        Text("Sending…")
                            .phoneFont(N.laterSize, .medium)
                            .foregroundStyle(C.soft)
                    }
                    .fixedSize()
                } else {
                    Image(systemName: "arrow.right")
                        .phoneFont(N.optionIcon, .semibold)
                        .foregroundStyle(off ? C.faint : C.mute)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, N.optionSide)
            .padding(.vertical, N.optionVertical)
            .phoneMinHeight(N.optionHeight, text: N.optionSize)
            .background(RoundedRectangle(cornerRadius: N.optionRadius, style: .continuous).fill(sending ? C.hover : C.raised))
            .contentShape(RoundedRectangle(cornerRadius: N.optionRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .accessibilityLabel(title)
        .accessibilityValue(sending ? "Sending" : "")
    }
}

/// Two buttons side by side, each half the width, when both labels fit
/// their half whole; else one over the other, the second (the filled one)
/// on top.
struct NeedsYouPairLayout: Layout {
    var gap: CGFloat

    private func side(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        let half = (width - gap) / 2
        return subviews.allSatisfy { $0.sizeThatFits(.unspecified).width <= half }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(gap) { $0 + $1.sizeThatFits(.unspecified).width }
        if side(width, subviews) {
            let half = ProposedViewSize(width: (width - gap) / 2, height: nil)
            return CGSize(width: width, height: subviews.map { $0.sizeThatFits(half).height }.max() ?? 0)
        }
        let whole = ProposedViewSize(width: width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(whole).height }
        return CGSize(width: width, height: heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if side(bounds.width, subviews) {
            let half = (bounds.width - gap) / 2
            for (index, subview) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(index) * (half + gap)
                subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: half, height: bounds.height))
            }
            return
        }
        var y = bounds.minY
        for subview in subviews.reversed() {
            let proposal = ProposedViewSize(width: bounds.width, height: nil)
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: proposal)
            y += subview.sizeThatFits(proposal).height + gap
        }
    }
}
