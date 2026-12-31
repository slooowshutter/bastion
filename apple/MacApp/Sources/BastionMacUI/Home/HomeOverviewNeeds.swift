import BastionKit
import SwiftUI

// Part 22, card A2207 (CONTRACTS-22.md 7 rule 2). "Needs you" on Home's Overview: the lines of the page "Needs
// you" (what stops an agent, then To test, then To do, `NeedsYouEntry.all`), as one short list of at most four
// rows and "N more", each answered in its row (the web's `NeedRow`).
//
// A row is answered through the page's own models and by its rules (cards A959, A1712), never a second path:
// - each row's card is registered with `DashboardModel` as the page's card is (`noteNeedsYouShown` with a token
//   of its own, its words, its place in the scrolled content, and its words and buttons in view), so its buttons
//   take a click only 0.8 s after it shows, and wait again when its words change, when it moves, when it leaves
//   the view or the page comes forward;
// - a click goes through `DashboardModel.perform` or `NeedsYouWork`, which read the host again and send only if
//   it still shows that very request, with the same words, keyed by host, chat and request;
// - "Sending…" shows until the host answers, and the row answered stays in the list meanwhile;
// - a request is shown whole (its box, its body, its detail line), never its first line; one the row cannot show
//   whole has no "allow" here: the row offers "Open", which shows it on the page "Needs you".
//
// Chief's items come first. Only a checked question with all its choices visible can be answered
// here. Open always takes the owner to the full card, including its note editor.

private typealias M = HomeOverviewMetrics

/// The space of the scrolled content of `NeedsYouScroll`, where a row's buttons are placed (its
/// `NeedsYouPlace.space`, NeedsYouFront.swift).
private let contentSpace = "needs-you-content"

/// "Needs you": its head with the kinds, then the short list.
struct HomeNeeds: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @State private var all = false
    @Environment(\.notionTokens) private var tokens

    /// What the list says while nothing waits.
    static let empty = "Nothing needs you right now."

    var body: some View {
        let entries = NeedsYouEntry.all(model: model, work: work)
        let answering = Set(entries.filter(isAnswering).map(\.id))
        let shown = HomeOverviewData.shown(entries, all: all, rows: M.needRows, answering: answering)
        VStack(alignment: .leading, spacing: 0) {
            HomeOverviewHead(title: Quiet.on ? "For review" : "Needs you", count: entries.count, button: ("Open Needs you", HomeOverviewID.openNeedsYou, { [visit = model.overviewVisit] in
                if model.acceptsOverviewAction(visit) { model.page = .needsYou }
            })) {
                DashboardFlow(spacing: M.tagGap, lineSpacing: M.tagGap) {
                    ForEach(HomeOverviewData.kinds(entries), id: \.kind) { kind in
                        NotionTag("\(kind.count) \(kind.kind.label.lowercased())", tone: kind.kind.tone)
                    }
                }
            }
            if entries.isEmpty {
                Text(Self.empty)
                    .font(tokens.ui(NotionMetrics.bodyFont))
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.top, M.listTop)
                    .accessibilityIdentifier(HomeOverviewID.needsEmpty)
            } else {
                HomeOverviewList {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        HomeNeedRow(model: model, work: work, entry: entry)
                            .homeOverviewDivider(tokens, first: index == 0)
                    }
                    if entries.count > shown.count {
                        HomeMoreRow(count: entries.count - shown.count) { all = true }
                            .homeOverviewDivider(tokens, first: false)
                    }
                }
                .padding(.top, M.listTop)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(HomeOverviewID.needs)
    }

    /// The answer of a line is on its way: it stays in the list until the host answers.
    private func isAnswering(_ entry: NeedsYouEntry) -> Bool {
        switch entry {
        case .agent(let item): item.frontKey.map { model.needsYouAnswer($0).sending } ?? false
        case .test(let test): work.sending[test.id] != nil
        case .todo(let todo): work.sending[todo.id] != nil
        case .chief(let item): work.sending[item.id] != nil
        }
    }
}

/// "4 more": opens the whole list in place.
private struct HomeMoreRow: View {
    let count: Int
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(count) more")
                .font(tokens.ui(Quiet.on ? Quiet.text : M.moreFont))
                .foregroundStyle(Color(tokens.soft))
                .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset + SidebarMetrics.iconBox + SidebarMetrics.rowInnerGap : M.rowInsetX)
                .frame(maxWidth: .infinity, minHeight: Quiet.on ? Quiet.row + 4 : M.moreHeight, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Quiet.on ? Quiet.radius : 0).fill(hovering ? tokens.tintShade : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.moves ? .easeOut(duration: M.hoverTime) : nil, value: hovering)
        .accessibilityIdentifier(HomeOverviewID.more)
    }
}

// MARK: - A row

/// One line: an agent stopped on the owner, a test item, or a to-do, each with the card the page registers.
private struct HomeNeedRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let entry: NeedsYouEntry

    var body: some View {
        Group {
            switch entry {
            case .agent(let item):
                HomeAgentCard(model: model, item: item)
            case .test(let test):
                HomeDrawn(model: model, key: test.id, card: .test(test.card)) { token in
                    HomeTestRow(model: model, work: work, test: test, token: token)
                }
                .id(test.id)
            case .todo(let todo):
                HomeDrawn(model: model, key: todo.id, card: .todo(todo)) { token in
                    HomeToDoRow(model: model, work: work, todo: todo, token: token)
                }
                .id(todo.id)
            case .chief(let item):
                HomeChiefRow(model: model, work: work, chief: item)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(HomeOverviewID.need(entry.id))
    }
}

/// Both layouts register the same whole request and buttons. A Classic disclosure can also close
/// while a retained control is waiting to run.
struct HomeAgentCard: View {
    let model: DashboardModel
    let item: NeedsYouItem
    var reviewIsOpen: (() -> Bool)?

    var body: some View {
        if let key = item.frontKey, let card = item.frontCard {
            HomeDrawn(model: model, key: key, card: card) { token in
                HomeAgentRow(model: model, item: item, key: key, token: token, reviewIsOpen: reviewIsOpen)
            }
            .id(item.drawingID(key))
        } else if reviewIsOpen == nil {
            HomeAgentRow(model: model, item: item, key: nil, token: nil)
        }
    }
}

/// An agent stopped on the owner: a request to allow, a failure, or a wait whose chat the app does not hold.
private struct HomeAgentRow: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    /// The card's key and token: nil for a line with no button of an answer (its chat is not held).
    let key: String?
    let token: UUID?
    var reviewIsOpen: (() -> Bool)?

    var body: some View {
        let failed = !item.waits
        HomeNeedFrame(tone: failed ? .red : .orange, symbol: failed ? "exclamationmark.circle" : "hand.raised",
                      problems: problems, stackButtons: reviewIsOpen != nil) {
            words.background(seen(.request))
        } actions: {
            actions.background(placeWatch).background(seen(.buttons))
        }
    }

    /// The workspace of the chat, and how long it has waited.
    private var placeWords: String {
        [item.agent.name, model.waited(item).map { "waiting \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder
    private var words: some View {
        if let approval = item.approval {
            let request = HomeOverviewData.request(approval)
            HomeNeedWords(
                title: item.hostName.isEmpty ? request.title : "\(request.title) on \(item.hostName)", kind: .decide, place: placeWords,
                request: request, notes: notes(approval, request))
        } else {
            HomeNeedWords(title: item.title, kind: .decide, place: placeWords, request: nil, notes: [])
        }
    }

    /// The chat card's notes on what it shows, and why the row shows less than the request.
    private func notes(_ approval: ApprovalRow, _ request: HomeOverviewData.Request) -> [String] {
        var notes = ChatBlockViews.notes(of: ChatBlockViews.shownSummary(approval.summary))
        if !request.whole, !approval.summary.inputCut { notes.append(HomeNeedWords.tooLong) }
        return notes
    }

    /// Why it is off, why a click sent nothing, or the error of an answer the host did not take.
    private var problems: [HomeProblem] {
        var out: [HomeProblem] = []
        if let off = item.offReason { out.append(HomeProblem(text: off, tone: nil)) }
        if let key {
            if let error = model.needsYouAnswer(key).error { out.append(HomeProblem(text: "The answer was not sent: \(error)", tone: .red)) }
            if let refusal = model.needsYou.refusal, refusal.key == key { out.append(HomeProblem(text: refusal.text, tone: .orange)) }
        }
        return out
    }

    @ViewBuilder
    private var actions: some View {
        DashboardFlow(spacing: M.actionsGap, lineSpacing: M.actionsGap) {
            if let key, model.needsYouAnswer(key).sending {
                HomeSending()
            } else if let key, model.needsYou.tooTall.contains(key) {
                openOnPage
            } else if let key {
                let request = item.approval.map(HomeOverviewData.request)
                let armed = model.needsYouArmed(key)
                if let request, !request.whole { openOnPage }
                ForEach(HomeOverviewData.buttons(item, request: request)) { button in
                    NotionButton(button.title, kind: Self.kind(button.look), small: true) { [item, visit = model.overviewVisit] in
                        guard model.acceptsOverviewAction(visit) else { return }
                        if let reviewIsOpen {
                            guard reviewIsOpen(), let token, model.needsYou.shown[key]?.token == token else { return }
                        }
                        model.perform(button.action, for: item)
                    }
                    .disabled(!(button.isOn && armed))
                    .help(button.isOn ? (model.needsYouWaitNote(key) ?? "") : (item.offReason ?? ""))
                    .accessibilityIdentifier(HomeOverviewID.button(button.id))
                }
                if !item.waits { setAside }
            } else {
                NotionButton("Open the chat", small: true) { [visit = model.overviewVisit] in
                    if model.acceptsOverviewAction(visit) { model.openChat(item.agent) }
                }
                    .accessibilityIdentifier(HomeOverviewID.button("\(item.id).openChat"))
                if !item.waits { setAside }
            }
        }
    }

    /// The page "Needs you", with this item in front: it shows the request whole.
    private var openOnPage: some View {
        NotionButton("Open", kind: .primary, small: true) { [visit = model.overviewVisit] in
            guard model.acceptsOverviewAction(visit) else { return }
            model.pickNeedsYou(item.id)
            model.page = .needsYou
        }
        .help("Show it whole on Needs you")
        .accessibilityIdentifier(HomeOverviewID.button("\(item.id).open"))
    }

    @ViewBuilder private var setAside: some View {
        if reviewIsOpen == nil, model.page == .overview, model.layout() == .notion,
           item.agent.lastTurn?.eligibleFailure != nil, !model.showingProjects,
           model.needsYou.projectID == nil || model.needsYou.projectID == item.agent.project?.id,
           let failure = AtWorkFailure(item.agent, in: model, duringDraw: true) {
            NotionButton("Review failure", small: true) {
                guard model.activeAtWorkMenu == nil, model.page == .overview, model.layout() == .notion,
                      !model.showingProjects,
                      model.needsYou.projectID == nil || model.needsYou.projectID == item.agent.project?.id,
                      AtWorkFailure(item.agent, in: model) == failure,
                      let (current, drawn, live, _) = model.currentAgent(item.agent, target: failure.target),
                      drawn == item.agent, live == item.agent, model.needsYouItems.contains(item),
                      current.asks.contains(item) else { return }
                model.pickNeedsYou(item.id)
                model.page = .needsYou
            }
            .accessibilityIdentifier(HomeOverviewID.button("\(item.id).reviewFailure"))
        }
        NotionButton("Later", kind: .ghost, small: true) { [visit = model.overviewVisit] in
            if model.acceptsOverviewAction(visit) { model.setAside(item) }
        }
            .help("Move to the end of this list without changing the failure on the Mac")
            .accessibilityIdentifier(HomeOverviewID.button("\(item.id).setAside"))
    }

    @ViewBuilder
    private func seen(_ part: NeedsYouPart) -> some View {
        if let key, let token {
            HomeSeen(model: model, key: key, token: token, part: part, registered: model.needsYou.shown[key]?.token == token)
        }
    }

    @ViewBuilder
    private var placeWatch: some View {
        if let key, let token {
            HomeRowPlace(model: model, key: key, token: token, registered: model.needsYou.shown[key]?.token == token)
        }
    }

    /// The chat card's first "allow" is the main button, the others have a hairline, as the web's Allow and Deny.
    static func kind(_ look: NeedsYouButton.Look) -> NotionButtonKind {
        look == .solid ? .primary : .secondary
    }
}

/// A test item: its page, and "Works".
private struct HomeTestRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let test: NeedsYouTest
    let token: UUID

    var body: some View {
        let key = test.id
        let registered = model.needsYou.shown[key]?.token == token
        HomeNeedFrame(tone: HomeNeedKind.test.tone, symbol: "flask", problems: problems) {
            HomeNeedWords(title: test.title, kind: .test, place: test.workspace, request: nil, notes: [])
                .background(HomeSeen(model: model, key: key, token: token, part: .request, registered: registered))
        } actions: {
            DashboardFlow(spacing: M.actionsGap, lineSpacing: M.actionsGap) {
                link
                if work.sending[key] != nil {
                    HomeSending()
                } else {
                    // "Starting…" is narrower than "Start the dev server": "Works" moves under the pointer, so it
                    // takes no click while the server starts, and waits its delay anew once the button settles.
                    NotionButton("Works", kind: .ghost, small: true) {
                        guard model.currentWorkCard(key, token: token) else { return }
                        _ = work.answer(test, .works)
                    }
                        .disabled(!model.needsYouArmed(key) || work.starting.contains(key) || !work.canAnswer(test))
                        .help(model.needsYouWaitNote(key) ?? "")
                        .accessibilityIdentifier(HomeOverviewID.button("\(key).works"))
                }
            }
            .background(HomeRowPlace(model: model, key: key, token: token, registered: registered))
            .background(HomeSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
            .onChange(of: work.starting.contains(key)) { model.restartNeedsYouDelays() }
        }
    }

    private var problems: [HomeProblem] {
        var out: [HomeProblem] = []
        if let error = work.linkError[test.id] { out.append(HomeProblem(text: error, tone: .red)) }
        if let error = work.failed[test.id] { out.append(HomeProblem(text: "The answer was not sent: \(error)", tone: .red)) }
        if let refusal = model.needsYou.refusal, refusal.key == test.id { out.append(HomeProblem(text: refusal.text, tone: .orange)) }
        return out
    }

    /// The way to its page: its path on the workspace's dev server, its full address, or the dev server to start.
    @ViewBuilder
    private var link: some View {
        let open = NeedsYouTestActions(model: model, work: work, test: test, token: token).open
        switch test.link {
        case .page(let path, _): HomeLinkButton(word: "Open", code: path, id: "\(test.id).open", action: open)
        case .address(let url, let shown): HomeLinkButton(word: "Open", code: NeedsYouLink.label(url, shown: shown), id: "\(test.id).open", action: open)
        case .start:
            NotionButton(work.starting.contains(test.id) ? "Starting…" : "Start the dev server", small: true) { open() }
                .disabled(work.starting.contains(test.id))
                .accessibilityIdentifier(HomeOverviewID.button("\(test.id).start"))
        case .none, .held: EmptyView()
        }
    }
}

/// A to-do: a setup that failed ("Try again"), or a machine to update ("Update…").
private struct HomeToDoRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let todo: NeedsYouToDo
    let token: UUID

    var body: some View {
        let key = todo.id
        let registered = model.needsYou.shown[key]?.token == token
        let armed = model.needsYouArmed(key)
        HomeNeedFrame(tone: HomeNeedKind.todo.tone, symbol: "checklist", problems: problems) {
            HomeNeedWords(title: todo.title, kind: .todo, place: todo.place, request: nil, notes: [])
                .background(HomeSeen(model: model, key: key, token: token, part: .request, registered: registered))
        } actions: {
            DashboardFlow(spacing: M.actionsGap, lineSpacing: M.actionsGap) {
                if work.sending[key] != nil {
                    HomeSending()
                } else {
                    switch todo.kind {
                    case .setup:
                        NotionButton("Try again", small: true) {
                            guard model.currentWorkCard(key, token: token) else { return }
                            _ = work.retry(todo)
                        }
                            .disabled(!armed)
                            .help(model.needsYouWaitNote(key) ?? "")
                            .accessibilityIdentifier(HomeOverviewID.button("\(key).retry"))
                    case .update:
                        NotionButton("Update…", small: true) {
                            guard model.currentWorkCard(key, token: token) else { return }
                            _ = work.update(todo)
                        }
                            .disabled(!armed)
                            .help(model.needsYouWaitNote(key) ?? "")
                            .accessibilityIdentifier(HomeOverviewID.button("\(key).update"))
                    }
                }
            }
            .background(HomeRowPlace(model: model, key: key, token: token, registered: registered))
            .background(HomeSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
        }
    }

    private var problems: [HomeProblem] {
        var out: [HomeProblem] = []
        if case .setup(_, let cause) = todo.kind, !cause.isEmpty { out.append(HomeProblem(text: cause, tone: nil)) }
        if let error = work.failed[todo.id] { out.append(HomeProblem(text: "The answer was not sent: \(error)", tone: .red)) }
        if let refusal = model.needsYou.refusal, refusal.key == todo.id { out.append(HomeProblem(text: refusal.text, tone: .orange)) }
        return out
    }
}

/// Card A3003. An item of Chief: Chief's mark, its title and kind, where it is, and "Open", which shows it whole in
/// front on "Needs you".
private struct HomeChiefRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let chief: NeedsYouChief
    @State private var review: Review?
    @Environment(\.notionTokens) private var tokens

    private struct Review {
        let id = UUID()
        let chief: NeedsYouChief
        let visit: UUID
        let projectVisit: UUID
    }

    private var sending: Bool { work.sending[chief.id] != nil }

    var body: some View {
        let allowed = sending || (chief.canReviewOnHome && model.homeChiefProjectAllows(chief, work: work))
        Group {
            if let review, review.chief == chief, review.visit == model.overviewVisit,
               review.projectVisit == model.needsYou.projectVisit, allowed {
                HomeDrawn(model: model, key: chief.id, card: .chief(chief.card)) { token in
                    question(review, token: token)
                }
                .id(review.id)
            } else {
                summary(canReview: allowed)
            }
        }
        .onChange(of: chief) { review = nil }
        .onChange(of: model.overviewVisit) { review = nil }
        .onChange(of: model.needsYou.projectVisit) { review = nil }
        .onChange(of: allowed) { if !allowed { review = nil } }
        .onDisappear { review = nil }
    }

    private func summary(canReview: Bool) -> some View {
        let kind = HomeNeedKind(.chief(chief))
        return HomeNeedFrame(tone: kind.tone, symbol: "", problems: problems, chief: true) {
            HomeNeedWords(title: chief.title, kind: kind, place: place, request: nil, notes: [])
        } actions: {
            if sending {
                HomeSending()
            } else {
                DashboardFlow(spacing: M.actionsGap, lineSpacing: M.actionsGap) {
                    if canReview, (work.notes[chief.id] ?? "").isEmpty {
                        NotionButton("Review choices", small: true) { [visit = model.overviewVisit, project = model.needsYou.projectVisit] in
                            guard review == nil, model.acceptsOverviewAction(visit), model.artifacts == nil, !sending,
                                  project == model.needsYou.projectVisit, model.homeChiefProjectAllows(chief, work: work),
                                  work.state.chief.contains(chief), let app = work.source.testApp?(),
                                  app === model.registeredApp(), NeedsYouCurrentChief(chief, in: app) == chief.current else { return }
                            review = Review(chief: chief, visit: visit, projectVisit: project)
                        }
                        .accessibilityIdentifier(HomeOverviewID.button("\(chief.id).review"))
                    }
                    open
                }
            }
        }
    }

    private var open: some View {
        NotionButton("Open", kind: .primary, small: true) { [visit = model.overviewVisit] in
            guard model.acceptsOverviewAction(visit), !sending else { return }
            model.pickNeedsYou(chief.id)
            model.page = .needsYou
        }
        .help("Show it whole on Needs you, and answer it there")
        .accessibilityIdentifier(HomeOverviewID.button("\(chief.id).open"))
    }

    private func question(_ shown: Review, token: UUID) -> some View {
        let key = chief.id
        let registered = model.currentWorkCard(key, token: token)
        let armed = registered && !sending && model.needsYouArmed(key, card: .chief(chief.card))
        let whereFrom = [chief.hostName, chief.workspace, chief.project].filter { !$0.isEmpty }.joined(separator: " · ")
        return HomeNeedFrame(tone: HomeNeedKind(.chief(chief)).tone, symbol: "", problems: problems, chief: true, stackButtons: true) {
            VStack(alignment: .leading, spacing: M.sublineTop) {
                Text(verbatim: "From Chief · \(whereFrom)").font(tokens.ui(NotionMetrics.smallFont)).foregroundStyle(Color(tokens.soft))
                Text(verbatim: chief.title).font(tokens.ui(NotionMetrics.bodyFont, .medium))
                Text(verbatim: chief.item.body).font(tokens.ui(NotionMetrics.bodyFont)).textSelection(.enabled)
            }
            .foregroundStyle(Color(tokens.text))
            .fixedSize(horizontal: false, vertical: true)
            .background(HomeSeen(model: model, key: key, token: token, part: .request, registered: registered))
        } actions: {
            VStack(alignment: .leading, spacing: M.actionsGap) {
                ForEach(Array(chief.item.choices.enumerated()), id: \.offset) { index, choice in
                    NeedsYouChiefOption(number: nil, title: choice.label, look: model.look, isOn: armed,
                                        id: HomeOverviewID.button("\(key).choice.\(index)")) {
                        guard armed, review?.id == shown.id, model.acceptsOverviewAction(shown.visit),
                              model.currentWorkCard(key, token: token) else { return }
                        work.answer(chief, choiceID: choice.choiceID, homeToken: token)
                    }
                }
                DashboardFlow(spacing: M.actionsGap, lineSpacing: M.actionsGap) {
                    if sending {
                        HomeSending()
                    } else {
                        NotionButton("Cancel", small: true) {
                            guard !sending, review?.id == shown.id else { return }
                            model.forgetNeedsYouShown(key, token: token)
                            review = nil
                        }
                        .accessibilityIdentifier(HomeOverviewID.button("\(key).cancel"))
                        open
                    }
                }
            }
            .background(HomeRowPlace(model: model, key: key, token: token, registered: registered))
            .background(HomeSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
        }
    }

    /// "From Chief · tokyo", "From Chief · Ten things from the walk".
    private var place: String {
        let at = chief.item.kind == .test && !chief.plan.isEmpty ? chief.plan : chief.workspace
        return at.isEmpty ? "From Chief" : "From Chief · \(at)"
    }

    private var problems: [HomeProblem] {
        if let error = work.failed[chief.id] { return [HomeProblem(text: "The answer was not sent: \(error)", tone: .red)] }
        if let refusal = model.needsYou.refusal, refusal.key == chief.id { return [HomeProblem(text: refusal.text, tone: .orange)] }
        guard review != nil, !sending else { return [] }
        if model.needsYou.tooTall.contains(chief.id) {
            return [HomeProblem(text: "Open Needs you to review all the choices.", tone: nil)]
        }
        return model.needsYouWaitNote(chief.id).map { [HomeProblem(text: $0, tone: nil)] } ?? []
    }
}

// MARK: - The parts of a row

/// A line under a row's words: quiet, or in a tone (red for an error, orange for a click that sent nothing).
private struct HomeProblem: Hashable {
    let text: String
    let tone: NotionTone?
}

/// A row: the kind's icon on its wash, then the words and the buttons, side by side while the words keep 220,
/// else the buttons under them; under both, why it is off or what went wrong. Those lines come and go under the
/// buttons, so the buttons never move for them (a move would start their delay again).
private struct HomeNeedFrame<Words: View, Actions: View>: View {
    let tone: NotionTone
    let symbol: String
    let problems: [HomeProblem]
    /// Card A3003. An item of Chief: Chief's mark in the place of the kind's icon.
    var chief = false
    // Keep the inbox buttons below the question. Moving a shorter “Sending…” beside it
    // would invalidate the card while the checked command waits for its turn.
    var stackButtons = false
    @ViewBuilder let words: Words
    @ViewBuilder let actions: Actions
    @Environment(\.notionTokens) private var tokens

    /// The quiet design: an agent that waits or failed is a dot of its state, a test or a to-do its small glyph.
    private var stops: Bool { tone == .orange || tone == .red }
    private var markBox: CGFloat { Quiet.on ? SidebarMetrics.iconBox : M.icon }
    private var markGap: CGFloat { Quiet.on ? SidebarMetrics.rowInnerGap : M.rowGap }

    var body: some View {
        VStack(alignment: .leading, spacing: M.sublineTop) {
            HStack(alignment: Quiet.on ? .top : .center, spacing: markGap) {
                Group {
                    if chief {
                        ChiefMark(color: Quiet.on ? tone.quietDot : tone.dot.color, size: NeedsYouChiefMetrics.mark(onTile: M.icon))
                    } else if Quiet.on, stops {
                        Circle().fill(tone.quietDot).frame(width: Quiet.dot, height: Quiet.dot)
                    } else {
                        Image(systemName: symbol).font(.system(size: Quiet.on ? 12 : M.glyph, weight: .regular))
                            .foregroundStyle(Quiet.on ? Color(tokens.soft) : tone.dot.color)
                    }
                }
                // As high as the row's buttons, so the mark sits on the line of the title beside them.
                .frame(width: markBox, height: Quiet.on ? NotionMetrics.smallButtonHeight : markBox)
                .background(RoundedRectangle(cornerRadius: M.iconRadius).fill(Quiet.on ? Color.clear : tone.wash.color))
                .accessibilityHidden(true)
                HomeNeedLayout(stackButtons: stackButtons) {
                    words
                    actions
                }
            }
            ForEach(problems, id: \.self) { problem in
                Text(problem.text)
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(problem.tone.map { $0.dot.color } ?? Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, markBox + markGap)
            }
        }
        .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset : M.rowInsetX)
        .padding(.vertical, Quiet.on ? 4 : M.rowInsetY)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The one filled block of the page: what an agent waits on.
        .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(Quiet.on && tone == .orange ? tokens.tintShade : .clear))
    }
}

/// The words beside the buttons while they keep `wordsMin` (the web's `min-w-[220px] flex-1` in a wrapping row),
/// each in the middle of the line; narrower, the buttons under the words, at the left.
private struct HomeNeedLayout: Layout {
    let stackButtons: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let actions = subviews[1].sizeThatFits(.unspecified)
        let width = proposal.width ?? subviews[0].sizeThatFits(.unspecified).width + M.wordsGap + actions.width
        if !stackButtons && Self.side(width, actions) {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: width - actions.width - M.wordsGap, height: nil))
            return CGSize(width: width, height: max(words.height, actions.height))
        }
        // Under the words, the buttons wrap in the width of the row.
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let wrapped = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: words.height + (wrapped.height > 0 ? M.wrapGap + wrapped.height : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let actions = subviews[1].sizeThatFits(.unspecified)
        if !stackButtons && Self.side(bounds.width, actions) {
            let width = bounds.width - actions.width - M.wordsGap
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY - words.height / 2), proposal: ProposedViewSize(width: width, height: words.height))
            subviews[1].place(at: CGPoint(x: bounds.maxX - actions.width, y: bounds.midY - actions.height / 2), proposal: ProposedViewSize(actions))
        } else {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let wrapped = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), proposal: ProposedViewSize(width: bounds.width, height: words.height))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + words.height + M.wrapGap), proposal: ProposedViewSize(width: bounds.width, height: wrapped.height))
        }
    }

    private static func side(_ width: CGFloat, _ actions: CGSize) -> Bool {
        width - actions.width - M.wordsGap >= M.wordsMin
    }
}

/// The words of a row: the title, then its kind as a tag, where it is and how long it waits, and a request whole
/// beside them when it fits, else under them; then the chat card's notes on it.
private struct HomeNeedWords: View {
    let title: String
    let kind: HomeNeedKind
    let place: String
    let request: HomeOverviewData.Request?
    let notes: [String]
    @Environment(\.notionTokens) private var tokens

    /// Why a request shows less here than on the page.
    static let tooLong = "Too long to show here whole. Open it on Needs you."

    var body: some View {
        if Quiet.on { quiet } else { classic }
    }

    /// The quiet design: the title and where it is on one line while they fit, then the request, whole.
    private var quiet: some View {
        let name = Text(title).font(tokens.ui(Quiet.text)).foregroundStyle(Color(tokens.text))
        let spot = Text(place).font(tokens.ui(Quiet.text)).foregroundStyle(Color(tokens.soft)).lineLimit(1).truncationMode(.tail)
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: M.rowGap) {
                    name.lineLimit(1).fixedSize()
                    if !place.isEmpty { spot.fixedSize() }
                }
                VStack(alignment: .leading, spacing: 2) {
                    name.fixedSize(horizontal: false, vertical: true)
                    if !place.isEmpty { spot }
                }
            }
            .frame(minHeight: NotionMetrics.smallButtonHeight)
            if let request, request.whole {
                code(request.box)
                if let body = request.body, !body.isEmpty { code(body) }
                if let detail = request.detail { soft(detail).fixedSize(horizontal: false, vertical: true) }
            }
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(NotionTone.orange.quietDot)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: M.sublineTop) {
            Text(title)
                .font(tokens.ui(NotionMetrics.bodyFont, .medium))
                .foregroundStyle(Color(tokens.text))
                .fixedSize(horizontal: false, vertical: true)
                .leading(NotionMetrics.bodyFont * M.titleLeading, font: tokens.font(NotionMetrics.bodyFont, .medium))
            subline
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(NotionTone.orange.dot.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var subline: some View {
        if let request, request.whole {
            ViewThatFits(in: .horizontal) {
                if request.isShort {
                    HStack(spacing: M.sublineGap) {
                        head(cut: false)
                        code(request.box).fixedSize()
                        if let detail = request.detail { soft(detail).fixedSize() }
                    }
                }
                VStack(alignment: .leading, spacing: M.sublineWrap) {
                    head(cut: true)
                    code(request.box)
                    if let body = request.body, !body.isEmpty { code(body) }
                    if let detail = request.detail { soft(detail).fixedSize(horizontal: false, vertical: true) }
                }
            }
        } else {
            head(cut: true)
        }
    }

    /// The kind's tag and where it is.
    private func head(cut: Bool) -> some View {
        HStack(spacing: M.sublineGap) {
            NotionTag(kind.label, tone: kind.tone).fixedSize()
            if !place.isEmpty {
                soft(place).lineLimit(1).truncationMode(.tail).fixedSize(horizontal: !cut, vertical: false)
            }
        }
    }

    /// A request in the code face on a dark wash, whole: it wraps, and it is never cut.
    private func code(_ text: String) -> some View {
        Text(text)
            .font(tokens.mono(NotionMetrics.codeFont))
            .foregroundStyle(Color(tokens.text))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, M.codeInsetX)
            .padding(.vertical, M.codeInsetY)
            .background(RoundedRectangle(cornerRadius: M.codeRadius).fill(DashboardLook(tokens).shade(M.codeShade)))
    }

    private func soft(_ text: String) -> Text {
        Text(text).font(tokens.ui(NotionMetrics.smallFont)).foregroundColor(Color(tokens.soft))
    }

}

/// A button to a page: its word, then the path in the code face ("Open /admin"), with a hairline, as the web's link.
private struct HomeLinkButton: View {
    let word: String
    let code: String
    let id: String
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: tokens.corner(tokens.spec.buttonRadius, height: NotionMetrics.smallButtonHeight))
        Button(action: action) {
            HStack(spacing: NotionMetrics.buttonGap) {
                Text(word).font(tokens.ui(NotionMetrics.smallFont)).foregroundStyle(Color(tokens.text))
                Text(code).font(tokens.mono(M.linkFont)).foregroundStyle(Color(tokens.soft))
            }
            .lineLimit(1)
            .padding(.horizontal, NotionMetrics.smallButtonInset)
            .frame(height: NotionMetrics.smallButtonHeight)
            .background(shape.fill(hovering ? tokens.tintShade : .clear))
            .overlay(shape.strokeBorder(tokens.lineShade, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Motion.moves ? .easeOut(duration: M.hoverTime) : nil, value: hovering)
        .accessibilityLabel("\(word) \(code)")
        .accessibilityIdentifier(HomeOverviewID.button(id))
    }
}

/// "Sending…" in place of the buttons, until the host answers.
private struct HomeSending: View {
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        HStack(spacing: NotionMetrics.buttonGap) {
            NotionSpinner(size: NotionMetrics.spinner, label: "")
            Text("Sending…").font(tokens.ui(NotionMetrics.smallFont)).foregroundStyle(Color(tokens.soft))
        }
        .frame(height: NotionMetrics.smallButtonHeight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(HomeOverviewID.button("sending"))
    }
}

// MARK: - The card of a row, as the page registers its cards

/// A row's card, drawn with a token of its own (card A959d): drawn anew, it waits its delay; gone, it clears only
/// its own entry. Its words changed under the same key: it waits its delay again.
private struct HomeDrawn<Content: View>: View {
    let model: DashboardModel
    let key: String
    let card: NeedsYouCard
    @ViewBuilder let content: (UUID) -> Content
    @State private var token = UUID()

    var body: some View {
        content(token)
            .onAppear { model.noteNeedsYouShown(key, card: card, token: token, on: .overview) }
            .onChange(of: card) { _, card in model.noteNeedsYouShown(key, card: card, token: token, on: .overview) }
            .onDisappear { model.forgetNeedsYouShown(key, token: token) }
    }
}

/// Where a row's buttons are in the page's scrolled content (card A959d): a row that moves waits its delay again.
/// `registered`: the card is in the model's cards shown; a place told before that was dropped, so it is told again.
private struct HomeRowPlace: View {
    let model: DashboardModel
    let key: String
    let token: UUID
    let registered: Bool
    @Environment(\.needsYouScroll) private var scroll

    var body: some View {
        GeometryReader { proxy in
            let local = proxy.frame(in: .named(contentSpace)).origin
            let place = CGPoint(x: scroll.x + local.x, y: scroll.y + local.y)
            Color.clear
                .onAppear { model.noteNeedsYouPlace(key, place: place, token: token) }
                .onChange(of: place) { _, place in model.noteNeedsYouPlace(key, place: place, token: token) }
                .onChange(of: registered) { _, on in if on { model.noteNeedsYouPlace(key, place: place, token: token) } }
        }
    }
}

/// Where a part of a row (its words, its buttons) is in the visible part of the page (card A959g): the row takes a
/// click only while both are wholly in view.
private struct HomeSeen: View {
    let model: DashboardModel
    let key: String
    let token: UUID
    let part: NeedsYouPart
    let registered: Bool

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(NeedsYouScroll<EmptyView>.viewport))
            Color.clear
                .onAppear { model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
                .onChange(of: frame) { _, frame in model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
                .onChange(of: registered) { _, on in if on { model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) } }
        }
    }
}
