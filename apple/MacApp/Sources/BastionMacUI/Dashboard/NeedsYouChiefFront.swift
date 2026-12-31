import BastionKit
import SwiftUI

// Card A3003 (CONTRACTS-30.md 10.4). An item of Chief in front of "Needs you",
// in the blocks of card A1712's test item (NeedsYouTestsFront.swift): Chief's
// mark, with the workspace that the item names as a link (it opens from
// there) and where it is; the line of what waits and since when; then the
// card. Every card shows its whole text, never a first line, and a long one
// scrolls inside the card, so the card with its answers fits the page:
//
// - a question: its title and body, its choices (one click answers), and the
//   owner's own words, sent with a choice or alone; a question with no choice
//   is answered with those words, and "Send" is off until there are some;
// - a result: the body, the PR, "What Chief decided for you" (each question
//   and its answer), the cost line, then "Looks right", and "Something is
//   wrong", which is off until the note says what;
// - a test of a lane: its tasks, the PR, its plan with "Open the plan", then
//   "Works", and "Does not work", off until the note says what.
//
// The card keeps the A959 blocker's rules through the page's own model: it
// takes a click only once it has been in front for the delay, wholly in view
// and uncovered, its words and its place unchanged; an answer shows
// "Sending…" and is pinned in front until the host answers, and a double
// click sends once (NeedsYouTestsModel.swift).

/// The lengths of these cards beyond card A1712's.
enum NeedsYouChiefMetrics {
    /// Past this height the text of a card scrolls inside it, so the card and its answers fit a window.
    static let contentMax: CGFloat = 300
    /// The note's field: three lines, the same while the owner types, so the buttons never move under the pointer.
    static let noteHeight: CGFloat = 64
    static let optionHeight: CGFloat = 36
    static let optionGap: CGFloat = 6
    static let optionPadX: CGFloat = 12
    static let optionPadY: CGFloat = 8
    static let optionRadius: CGFloat = 8
    static let optionFont: CGFloat = 14
    static let footGap: CGFloat = 14
    static let decisionGap: CGFloat = 12
    static let bullet: CGFloat = 3.5
    static let bulletWidth: CGFloat = 16
    static let countSize: CGFloat = 18
    static let countRadius: CGFloat = 5
    static let countFont: CGFloat = 11
    static let metaFont: CGFloat = 12
    static let lineDot: CGFloat = 6
    /// Chief's mark in the group's head of the list.
    static let headMark: CGFloat = 10

    /// The side of Chief's mark on a tile: the size of an agent's pattern on a tile of that side (`DashboardAgentMark`).
    static func mark(onTile tile: CGFloat) -> CGFloat { tile >= 26 ? 12 : 10 }
}

/// Chief's mark on a tile, as the page draws an agent's mark (`DashboardAgentMark`), in the accent.
struct NeedsYouChiefMark: View {
    let look: DashboardLook
    var size: CGFloat = 20

    var body: some View {
        let radius = size * 0.27
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(look.tokens.raised), DashboardLook.mix(look.tokens.raised, 0.52, look.tokens.sheet)], startPoint: .top,
                        endPoint: .bottom)
                )
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(look.hairline, lineWidth: 1))
            ChiefMark(color: look.accent, size: NeedsYouChiefMetrics.mark(onTile: size))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - The item in front

/// An item of Chief in front: Chief and the workspace it names, what waits, then its card.
struct NeedsYouChiefFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief

    var body: some View {
        let look = model.look
        let line = NeedsYouChiefWords.line(chief.item, nowMs: model.nowMs)
        VStack(alignment: .leading, spacing: 0) {
            NeedsYouOwnHead(
                model: model, markID: "", machine: false, name: chief.opensWorkspace ? chief.workspace : "Chief", place: place, chief: true,
                open: chief.opensWorkspace ? { work.openWorkspace(chief.hostID, chief.item.workspaceID) } : nil)
            HStack(alignment: .firstTextBaseline, spacing: NeedsYouOwnMetrics.dotGap) {
                Circle().fill(look.amber).frame(width: NeedsYouChiefMetrics.lineDot, height: NeedsYouChiefMetrics.lineDot)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
                (Text(line.words).foregroundColor(look.strong) + Text(line.since).foregroundColor(look.soft))
                    .font(look.ui(NeedsYouOwnMetrics.smallFont))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, NeedsYouOwnMetrics.lineTop)
            .padding(.bottom, NeedsYouOwnMetrics.lineBottom)
            // Inside the identity of the item: another item in the same place is a card drawn anew.
            NeedsYouOwnDrawn(model: model, key: chief.id, card: .chief(chief.card)) { token in
                NeedsYouChiefCardView(model: model, work: work, chief: chief, token: token)
            }
            .id(chief.id)
        }
        .padding(.horizontal, NeedsYouMetrics.frontInset)
        .padding(.top, NeedsYouOwnMetrics.frontTop)
        .padding(.bottom, NeedsYouOwnMetrics.frontBottom)
    }

    /// Where it is: the project of its workspace and its machine, else its machine.
    private var place: String {
        guard chief.opensWorkspace, !chief.project.isEmpty else { return "On \(chief.hostName)" }
        return "\(chief.project), on \(chief.hostName)"
    }
}

/// The card of an item: what it is, its whole text, then its answers.
private struct NeedsYouChiefCardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief
    /// The token of the card drawn.
    let token: UUID
    @FocusState private var noteFocused: Bool

    var body: some View {
        let look = model.look
        let key = chief.id
        let answers = NeedsYouChiefAnswers(model: model, work: work, chief: chief, token: token, noteFocus: $noteFocused)
        let registered = model.needsYou.shown[key]?.token == token
        VStack(alignment: .leading, spacing: 0) {
            // What the owner answers about: its head and its whole text, which must be in view with the answers.
            VStack(alignment: .leading, spacing: 0) {
                NeedsYouOwnCardHead(look: look, symbol: Self.symbol(chief.item.kind), title: chief.title, kind: kindLine)
                    .overlay(alignment: .topLeading) {
                        if model.page == .needsYou, chief.hasQuestionKeys || chief.hasTestNoteKey, work.sending[key] == nil,
                           !model.needsYou.tooTall.contains(key) {
                            NeedsYouChiefKeys(model: model, work: work, chief: chief, token: token,
                                             choose: { answers.action(for: $0)() }, focusNote: { noteFocused = true })
                                .frame(width: NeedsYouOwnMetrics.icon, height: NeedsYouOwnMetrics.icon)
                                .padding(NeedsYouOwnMetrics.cardInset)
                        }
                    }
                NeedsYouChiefContent(model: model, work: work, chief: chief)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            }
            .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .request, registered: registered))
            VStack(alignment: .trailing, spacing: NeedsYouOwnMetrics.buttonGap) {
                NeedsYouOwnStatus(model: model, work: work, key: key)
                if model.needsYou.tooTall.contains(key) {
                    NeedsYouOwnTooShort(look: look)
                        .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                } else {
                    answers
                        .background(NeedsYouOwnPlace(model: model, key: key, token: token, registered: registered))
                        .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                    NeedsYouOwnWait(model: model, work: work, key: key).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(NeedsYouOwnMetrics.cardInset)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .needsYouOwnCard(look)
    }

    /// What kind of item it is, under its title.
    private var kindLine: String {
        switch chief.item.kind {
        case .result: return "A result from Chief, who steered it"
        case .test: return chief.plan.isEmpty ? "To test, from a plan of Chief" : "To test, from the plan \(chief.plan)"
        default: return chief.opensWorkspace ? "A question from Chief, about \(chief.workspace)" : "A question from Chief"
        }
    }

    static func symbol(_ kind: BNChiefItemKind) -> String {
        switch kind {
        case .result: "checkmark.seal"
        case .test: "flask"
        default: "questionmark.bubble"
        }
    }
}

// MARK: - Its text

/// The whole text of an item, which scrolls inside the card past `contentMax`: the body; for a result its PR, what
/// Chief decided and the cost; for a test its tasks, its PR and its plan.
private struct NeedsYouChiefContent: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief

    var body: some View {
        ScrollView(.vertical) {
            sections
                .padding(NeedsYouOwnMetrics.cardInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: NeedsYouChiefMetrics.contentMax)
        // As tall as its text up to the most: a short text takes no more room than it needs.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(NeedsYouID.note("chief.text"))
    }

    private var sections: some View {
        let look = model.look
        let item = chief.item
        return VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.sectionGap) {
            if let session = MacChiefWork.session(chief.hostID, thread: item.threadID, app: model.registeredApp(), visible: {
                [weak model] in model?.page == .needsYou
            }) {
                ChiefDecisionLinks(item: item, session: session).id(session.id).tint(look.accent)
            }
            if item.kind == .test {
                let tasks = PlanWords.testTasks(item.body)
                if !tasks.isEmpty {
                    VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
                        NeedsYouOwnLabel(look: look, text: "What its lane did")
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(tasks.enumerated()), id: \.offset) { _, task in
                                HStack(alignment: .firstTextBaseline, spacing: 0) {
                                    bullet(look)
                                    Text(task)
                                        .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.strong)
                                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
            } else if !item.body.isEmpty {
                Text(item.body)
                    .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.strong)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            // Card A3012: the host's address opens only when `ChiefLinks` takes it; else it is plain text.
            if item.kind == .result || item.kind == .test, let link = ChiefLinks.pullRequest(item.pullRequestURL) {
                HStack(spacing: NeedsYouOwnMetrics.linkGap) {
                    NeedsYouOwnButton(
                        title: "Open \(link.label)", look: look, style: .soft, isOn: true, arrow: true,
                        id: NeedsYouID.button("chief.pullRequest")
                    ) { work.openAddress(item.pullRequestURL) }
                    Text(NeedsYouChiefWords.shown(link.url.absoluteString))
                        .font(look.mono(NeedsYouOwnMetrics.codeFont)).foregroundStyle(look.soft)
                        .lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                }
            } else if item.kind == .result || item.kind == .test, !item.pullRequestURL.isEmpty {
                Text(item.pullRequestURL)
                    .font(look.mono(NeedsYouOwnMetrics.codeFont)).foregroundStyle(look.soft)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .accessibilityIdentifier(NeedsYouID.note("chief.pullRequestText"))
            }
            if item.kind == .result, !item.decisions.isEmpty {
                NeedsYouChiefDecisions(model: model, decisions: item.decisions)
            }
            if item.kind == .result, !item.cost.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "clock").font(.system(size: 11, weight: .regular)).accessibilityHidden(true)
                    Text(item.cost).fixedSize(horizontal: false, vertical: true)
                }
                .font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft)
                .accessibilityIdentifier(NeedsYouID.note("chief.cost"))
            }
            if item.kind == .test, !item.planID.isEmpty {
                VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
                    NeedsYouOwnLabel(look: look, text: "Its plan")
                    HStack(spacing: NeedsYouOwnMetrics.linkGap) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 12)).foregroundStyle(look.soft)
                            .accessibilityHidden(true)
                        Text(chief.plan.isEmpty ? "A plan of Chief" : chief.plan)
                            .font(look.ui(NeedsYouOwnMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        NeedsYouOwnButton(title: "Open the plan", look: look, style: .soft, isOn: true, arrow: true, id: NeedsYouID.button("chief.plan")) {
                            work.openPlan(chief)
                        }
                    }
                }
            }
        }
    }

    private func bullet(_ look: DashboardLook) -> some View {
        Circle().fill(look.muted).frame(width: NeedsYouChiefMetrics.bullet, height: NeedsYouChiefMetrics.bullet)
            .frame(width: NeedsYouChiefMetrics.bulletWidth, alignment: .leading)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
    }
}

/// "What Chief decided for you": each question that an agent asked in the workspace and Chief's answer, oldest first,
/// whole, with the time of each.
private struct NeedsYouChiefDecisions: View {
    @ObservedObject var model: DashboardModel
    let decisions: [BNChiefDecision]

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap + 2) {
            HStack(spacing: 6) {
                NeedsYouOwnLabel(look: look, text: "What Chief decided for you")
                Text("\(decisions.count)")
                    .font(look.ui(NeedsYouChiefMetrics.countFont, .medium)).monospacedDigit().foregroundStyle(look.ink)
                    .padding(.horizontal, 4)
                    .frame(minWidth: NeedsYouChiefMetrics.countSize, minHeight: NeedsYouChiefMetrics.countSize)
                    .overlay(
                        RoundedRectangle(cornerRadius: NeedsYouChiefMetrics.countRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            }
            VStack(alignment: .leading, spacing: NeedsYouChiefMetrics.decisionGap) {
                ForEach(Array(decisions.enumerated()), id: \.offset) { _, decision in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Circle().fill(look.muted).frame(width: NeedsYouChiefMetrics.bullet, height: NeedsYouChiefMetrics.bullet)
                            .frame(width: NeedsYouChiefMetrics.bulletWidth, alignment: .leading)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(decision.question)
                                .font(look.ui(NeedsYouOwnMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                            Text(decision.answer)
                                .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.body)
                        }
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        Spacer(minLength: 12)
                        if decision.atMs > 0 {
                            Text(model.clock(of: Date(timeIntervalSince1970: Double(decision.atMs) / 1000)))
                                .font(look.ui(NeedsYouChiefMetrics.metaFont)).monospacedDigit().foregroundStyle(look.soft)
                                .lineLimit(1).fixedSize()
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(NeedsYouID.note("chief.decisions"))
    }
}

// MARK: - Its answers

/// The answers of an item and the owner's note. A question: its choices, one click each, then the note and "Send";
/// a result or a test: the note, then its two answers, the one that needs the note off until there is one.
struct NeedsYouChiefAnswers: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief
    let token: UUID
    var noteFocus: FocusState<Bool>.Binding? = nil

    func action(for choiceID: String) -> () -> Void {
        let selection = model.needsYou.failureVisit
        let note = work.notes[chief.id] ?? ""
        return {
            guard model.page == .needsYou, model.needsYou.picked == chief.id, model.needsYou.failureVisit == selection,
                  model.currentWorkCard(chief.id, token: token),
                  (work.notes[chief.id] ?? "").utf8.elementsEqual(note.utf8) else { return }
            _ = work.answer(chief, choiceID: choiceID, note: note)
        }
    }

    var body: some View {
        let look = model.look
        let key = chief.id
        let item = chief.item
        let sending = work.sending[key] != nil
        let armed = model.needsYouArmed(key, card: .chief(chief.card)) && !sending
            && (work.source.testApp == nil || chief.current != nil)
        let note = work.notes[key] ?? ""
        let hasNote = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: NeedsYouChiefMetrics.footGap) {
            if item.kind == .result || item.kind == .test {
                NeedsYouChiefNote(model: model, work: work, chief: chief, token: token, noteFocus: noteFocus)
                HStack(spacing: NeedsYouOwnMetrics.buttonGap) {
                    Spacer(minLength: 0)
                    ForEach(NeedsYouChiefWords.answers(of: item)) { answer in
                        NeedsYouOwnButton(
                            title: answer.title, look: look, style: answer.look, isOn: armed && (!answer.needsNote || hasNote),
                            id: NeedsYouID.button("chief.\(answer.choiceID)"), action: action(for: answer.choiceID)
                        )
                    }
                }
            } else {
                let numbered = model.page == .needsYou && chief.hasQuestionKeys
                let shortcut: (Int) -> Int? = { numbered && String($0).utf8.count == 1 ? $0 : nil }
                if !item.choices.isEmpty {
                    VStack(spacing: NeedsYouChiefMetrics.optionGap) {
                        ForEach(Array(item.choices.enumerated()), id: \.offset) { index, choice in
                            NeedsYouChiefOption(
                                number: shortcut(index + 1),
                                title: NeedsYouChiefWords.label(choice.choiceID, of: item), look: look, isOn: armed,
                                id: NeedsYouID.button("chief.choice.\(choice.choiceID)"), action: action(for: choice.choiceID)
                            )
                        }
                    }
                }
                NeedsYouChiefNote(model: model, work: work, chief: chief, token: token, noteFocus: noteFocus,
                                  number: shortcut(item.choices.count + 1))
                HStack(spacing: NeedsYouOwnMetrics.buttonGap) {
                    Spacer(minLength: 0)
                    NeedsYouOwnButton(
                        title: item.choices.isEmpty ? "Send" : "Send your words", look: look, style: item.choices.isEmpty ? .solid : .soft,
                        isOn: armed && hasNote, id: NeedsYouID.button("chief.send"), action: action(for: "")
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The owner's note: his own answer to a question, or what is wrong. Its field keeps one height while he types, so
/// the answers under it never move.
private struct NeedsYouChiefNote: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief
    let token: UUID
    let noteFocus: FocusState<Bool>.Binding?
    var number: Int? = nil
    @FocusState private var focused: Bool

    var body: some View {
        let look = model.look
        let key = chief.id
        let text = Binding<String>(get: { work.notes[key] ?? "" }, set: { value in
            guard model.page == .needsYou, model.needsYou.picked == key, model.currentWorkCard(key, token: token),
                  model.needsYou.shown[key]?.card == .chief(chief.card), work.state.chief.contains(chief),
                  work.sending[key] == nil else { return }
            work.notes[key] = value
        })
        let words = Self.words(chief.item)
        let focus = noteFocus ?? $focused
        VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
            HStack(spacing: NeedsYouChiefMetrics.optionGap) {
                if let number { NeedsYouChiefNumber(number: number, look: look) }
                NeedsYouOwnLabel(look: look, text: words.label)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(look.ui(NeedsYouOwnMetrics.bodyFont))
                    .foregroundStyle(look.strong)
                    .tint(look.accent)
                    .scrollContentBackground(.hidden)
                    .focused(focus)
                    .disabled(work.sending[key] != nil || (work.source.testApp != nil && chief.current == nil))
                    .background {
                        if focus.wrappedValue, chief.item.kind == .question, work.sending[key] == nil {
                            NeedsYouChiefNoteKeys(model: model, work: work, chief: chief, token: token)
                        }
                    }
                    .accessibilityIdentifier(NeedsYouID.field("chief.note"))
                    .accessibilityHint(number.map { "With the question mark focused, press \($0) to write a note." } ?? "")
                if text.wrappedValue.isEmpty {
                    // The placeholder sits where the editor's first line starts (its line fragment padding).
                    Text(words.placeholder)
                        .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.faint)
                        .padding(.leading, NeedsYouOwnMetrics.noteInset - 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(NeedsYouOwnMetrics.noteInset)
            .frame(height: NeedsYouChiefMetrics.noteHeight)
            .background(RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.noteRadius, style: .continuous).fill(look.wash))
            .overlay(
                RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.noteRadius, style: .continuous)
                    .strokeBorder(focus.wrappedValue ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            Text(words.help)
                .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The field's label, its placeholder, and where the note goes.
    static func words(_ item: BNChiefItem) -> (label: String, placeholder: String, help: String) {
        switch item.kind {
        case .result:
            return ("Your note", "What is wrong, or what Chief should know…", "\"Something is wrong\" needs it. It goes to Chief with your answer.")
        case .test:
            return ("Your note", "What does not work…", "\"Does not work\" needs it: it goes to the agent of the lane, which works on it again.")
        default:
            if item.choices.isEmpty { return ("Your answer", "Write your answer…", "It goes to Chief. ⌘↩ sends it.") }
            return ("Or say it in your own words", "Your own answer…", "It goes to Chief with the choice you click, or alone. ⌘↩ sends it alone.")
        }
    }
}

/// A choice of a question: its whole label, as wide as the card, one click to answer.
struct NeedsYouChiefOption: View {
    let number: Int?
    let title: String
    let look: DashboardLook
    let isOn: Bool
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let lit = hovering && isOn
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let number { NeedsYouChiefNumber(number: number, look: look) }
                Text(title)
                    .font(look.ui(NeedsYouChiefMetrics.optionFont, .medium)).foregroundStyle(look.strong)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: NeedsYouOwnMetrics.arrowFont + 1, weight: .semibold)).foregroundStyle(look.soft)
                    .opacity(lit ? 1 : 0)
            }
            .padding(.horizontal, NeedsYouChiefMetrics.optionPadX)
            .padding(.vertical, NeedsYouChiefMetrics.optionPadY)
            .frame(maxWidth: .infinity, minHeight: NeedsYouChiefMetrics.optionHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: NeedsYouChiefMetrics.optionRadius, style: .continuous)
                    .fill(lit ? Color(look.tokens.text, alpha: 0.1) : look.wash))
            .overlay(
                RoundedRectangle(cornerRadius: NeedsYouChiefMetrics.optionRadius, style: .continuous)
                    .strokeBorder(lit ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : Theme.Chat.approvalOffOpacity)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityHint(number.map { "With the question mark focused, press \($0) to answer." } ?? "")
    }
}

private struct NeedsYouChiefNumber: View {
    let number: Int
    let look: DashboardLook

    var body: some View {
        Text("\(number)")
            .font(look.ui(NeedsYouChiefMetrics.countFont, .medium)).monospacedDigit()
            .foregroundStyle(look.soft)
            .frame(width: NeedsYouChiefMetrics.countSize, height: NeedsYouChiefMetrics.countSize)
            .background(look.wash, in: RoundedRectangle(cornerRadius: NeedsYouChiefMetrics.countRadius))
            .accessibilityHidden(true)
    }
}
