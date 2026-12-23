import BastionKit
import SwiftUI

// Card A959. The Dashboard's page "Needs you" (testing-ui/app/dashboard/pages/needs-you.tsx), from the app's own
// data. On the left, every agent that is stopped on the owner, in the web's order: the ones that ask first, then
// the ones whose last turn failed, each the longest wait first; under them, what was answered from here
// ("Done today"). On the right, the item in front, in the web's block for its kind (`NeedsYouFront.swift`), with
// exactly the buttons of the chat's own card. From 820 wide the two sit side by side, each scrolling; narrower,
// the item goes under the list. Card A3111 filters the list by kind and moves between its rows with the arrows.
//
// Card A1712 (CONTRACTS-17.md 10). After the agents, "To test" (each OPEN test item of every workspace, the oldest
// first) and "To do" (a setup that failed, a machine that needs an update), whose cards are in
// NeedsYouTestsFront.swift and keep the A959 blocker's rules; under the list, "Workspaces by stage"
// (NeedsYouStages.swift). The head of the list and the page's count count them too.
//
// Card A3003 (CONTRACTS-30.md 10.4). Chief's open items come first of all, under a head with Chief's mark, "From
// Chief", the oldest first; their cards are in NeedsYouChiefFront.swift and keep the A959 blocker's rules too. The
// head of the list, the page's count and the Sidebar's count them.

extension DashboardPage {
    static let needsYou = DashboardPage(id: .needsYou, title: "Needs you") { model in AnyView(DashboardNeedsYouPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by (the web's `data-demo`).
enum NeedsYouID {
    static let page = "dashboard.page.needs-you"
    static let list = "needs-you-list"
    static let front = "needs-you-item"
    static let done = "needs-you-done"
    static let empty = "needs-you-empty"
    static func row(_ id: String) -> String { "needs-you.row.\(id)" }
    static func button(_ id: String) -> String { "needs-you.button.\(id)" }
    /// Card A959h. A note of a card (its "Ready in a moment.").
    static func note(_ id: String) -> String { "needs-you.note.\(id)" }
    /// Card A1712. A field of a card (the note of "Does not work").
    static func field(_ id: String) -> String { "needs-you.field.\(id)" }
    /// Card A1712. "Workspaces by stage", and one workspace in it.
    static let stages = "needs-you-stages"
    static func stage(_ id: String) -> String { "needs-you.stage.\(id)" }
}

/// The page's lengths, each the web's.
enum NeedsYouMetrics {
    /// The two panes side by side from this width of the tab (`@[820px]`).
    static let splitFrom: CGFloat = 820
    /// The list: `clamp(300px, 36%, 400px)`.
    static let listMin: CGFloat = 300
    static let listMax: CGFloat = 400
    static let listShare: CGFloat = 0.36
    static let gap: CGFloat = 12
    static let top: CGFloat = 8
    static let bottom: CGFloat = 12
    /// The item in front: 640 at most, with 20 at each side.
    static let front: CGFloat = 640
    static let frontInset: CGFloat = 20
    static let rowRadius: CGFloat = 8
    static let groupHead: CGFloat = 32
    /// Card A1712. The list's rows sit this far in from its pane (the web's `px-1.5`).
    static let listInset: CGFloat = 6
}

struct DashboardNeedsYouPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        // Card A1712: the test items and the to-dos of the hosts (none before the window is the app's).
        ScrollViewReader { reader in
            NeedsYouPageBody(model: model, work: NeedsYouWork.of(model) ?? NeedsYouWork.empty, reader: reader)
        }
    }
}

private struct NeedsYouDetail: Equatable {
    // Keep detail identity separate from the list row targeted by the arrow keys.
    enum Anchor: Hashable { case top, item(String) }
    let id: String
    let request: String?

    init(_ entry: NeedsYouEntry) {
        id = entry.id
        if case .agent(let item) = entry { request = item.frontKey } else { request = nil }
    }
}

private struct NeedsYouAdvance: Equatable {
    let detail: NeedsYouDetail?
    let answered: Int?
    let done: String?
    let later: String?
    let kind: HomeNeedKind?
    let project: AgentsProject.ID?
}

private struct NeedsYouPageBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork

    let reader: ScrollViewProxy
    @State private var kind: HomeNeedKind?
    @State private var reveal: NeedsYouDetail?
    @State private var detailVisible = false

    /// A reply can arrive after a click but before SwiftUI draws the new filter.
    private var kindSelection: Binding<HomeNeedKind?> {
        Binding(get: { kind }, set: { next in
            guard next != kind else { return }
            model.needsYou.cancelAdvance()
            work.reopen.select(next)
            work.chiefHistory.select(next)
            kind = next
        })
    }

    private func showDetail() {
        guard model.page == .needsYou, !model.needsYou.windowHidden, !model.needsYou.cover.covered else { return }
        reader.scrollTo(NeedsYouDetail.Anchor.top, anchor: .top)
    }

    private func position(of front: NeedsYouEntry?, in rows: [NeedsYouEntry]) -> NeedsYouModel.Position? {
        guard case .agent(let item) = front, item.approval != nil, let key = item.frontKey,
              let next = NeedsYouEntry.next(after: item.id, in: rows) else { return nil }
        return .init(id: item.id, request: key, next: next)
    }

    private func workPosition(of front: NeedsYouEntry?, in rows: [NeedsYouEntry]) -> NeedsYouModel.WorkPosition? {
        guard let front else { return nil }
        if case .agent = front { return nil }
        guard let id = NeedsYouEntry.next(after: front.id, in: rows), let next = rows.first(where: { $0.id == id }) else { return nil }
        return .init(id: front.id, next: next, kind: kind, project: model.needsYou.projectID)
    }

    var body: some View {
        let projects = NeedsYouProjects(work.source.hosts())
        let filter = projects.filter(NeedsYouEntry.all(model: model, work: work), projectID: model.needsYou.projectID, kind: kind)
        let rows = filter.rows
        let front = model.needsYouFrontEntry(in: rows)
        let detail = front.map(NeedsYouDetail.init)
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            Group {
                if proxy.size.width >= NeedsYouMetrics.splitFrom {
                    let list = min(NeedsYouMetrics.listMax, max(NeedsYouMetrics.listMin, inner * NeedsYouMetrics.listShare))
                    HStack(alignment: .top, spacing: NeedsYouMetrics.gap) {
                        // Card A1712: "Workspaces by stage" under the list, in its pane.
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 0) {
                                NeedsYouList(model: model, work: work, projects: projects.choices, filter: filter, front: front, kind: kindSelection, reader: reader)
                                NeedsYouStages(model: model, work: work)
                                    .overlay(alignment: .top) { Rectangle().fill(model.look.line).frame(height: 0.5) }
                            }
                        }
                        .defaultScrollAnchor(work.startsAtStages ? .bottom : .top)
                        .frame(width: list)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .needsYouSurface(model.look)
                        .quietPaneLine(model.look)
                        Group {
                            if front == nil {
                                NeedsYouPane(model: model, work: work, front: front, kind: kindSelection)
                            } else {
                                NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                                    NeedsYouPane(model: model, work: work, front: front, kind: kindSelection)
                                        .id(NeedsYouDetail.Anchor.top)
                                }
                                .onChange(of: detail) { showDetail() }
                            }
                        }
                        .modifier(NeedsYouSteps(model: model, rows: rows, front: front))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .needsYouSurface(model.look)
                    }
                    .frame(width: inner)
                    .padding(.top, NeedsYouMetrics.top)
                    .padding(.bottom, NeedsYouMetrics.bottom)
                    .dashboardColumn()
                } else {
                    // A narrow tab: the item under the list, the page scrolling; the stages under the item.
                    let advance = NeedsYouAdvance(detail: detail, answered: model.needsYou.advancedTag,
                                                  done: model.needsYou.advancedWork, later: model.needsYou.later.last,
                                                  kind: kind, project: model.needsYou.projectID)
                    NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                        VStack(spacing: NeedsYouMetrics.gap) {
                            NeedsYouList(model: model, work: work, projects: projects.choices, filter: filter, front: front, kind: kindSelection, reader: reader,
                                         activate: { reveal = $0 })
                                .needsYouSurface(model.look)
                            NeedsYouPane(model: model, work: work, front: front, kind: kindSelection).needsYouSurface(model.look)
                                .background(GeometryReader { pane in
                                    let frame = pane.frame(in: .named(NeedsYouScroll<EmptyView>.viewport))
                                    Color.clear.onChange(of: frame.maxY > 0 && frame.minY < proxy.size.height, initial: true) {
                                        _, visible in detailVisible = visible
                                    }
                                })
                                .id(NeedsYouDetail.Anchor.top)
                            if !work.state.stages.isEmpty {
                                NeedsYouStages(model: model, work: work).needsYouSurface(model.look)
                            }
                        }
                        .frame(width: inner)
                        .padding(.top, NeedsYouMetrics.top)
                        .padding(.bottom, NeedsYouMetrics.bottom)
                        .dashboardColumn()
                    }
                    .onChange(of: reveal) { _, requested in
                        guard let requested else { return }
                        reveal = nil
                        if requested == detail { showDetail() }
                    }
                    .onChange(of: advance) { old, new in
                        // Only an answer here or Later may follow the reader. A host refresh, a
                        // programmatic pick or a change of filter should leave the list alone.
                        guard detailVisible, let previous = old.detail, new.detail != nil, old.detail != new.detail,
                              old.kind == new.kind, old.project == new.project else { return }
                        let answered = old.answered != new.answered || previous.request.map { key in
                            guard case .sent? = model.needsYou.answers[key]?.state else { return false }
                            return model.needsYouDone.contains { $0.id == key }
                        } == true
                        let finished = old.done != new.done && new.done?.hasPrefix(previous.id + "#") == true
                        let later = old.later != new.later && new.later == previous.id
                        if answered || finished || later { showDetail() }
                    }
                }
            }
        }
        .background(NeedsYouCoverWatch(model: model, onRestart: { [weak model, weak work] in
            model?.needsYou.cancelAdvance()
            work?.reopen.leave()
            work?.chiefHistory.close()
        }))
        .onChange(of: model.needsYou.projectID) { work.reopen.refresh(); work.chiefHistory.close() }
        .onChange(of: model.needsYou.windowHidden) { work.reopen.refresh(); work.chiefHistory.close() }
        .onChange(of: model.overviewVisit) { work.reopen.refresh(); work.chiefHistory.close() }
        .onChange(of: model.now) { work.reopen.refresh(); work.chiefHistory.refresh() }
        .onChange(of: workPosition(of: front, in: rows), initial: true) { _, position in
            model.needsYou.workPosition = position
        }
        .onChange(of: position(of: front, in: rows), initial: true) { _, position in
            model.needsYou.position = position
            if let pending = model.needsYou.pendingQuestion, !pending.removed {
                if let position, position.request == pending.position.request {
                    model.needsYou.pendingQuestion?.position = position
                } else {
                    model.needsYou.pendingQuestion = nil
                }
            }
        }
        // Pin only what is drawn. An empty filter must also release the previous pin.
        .onChange(of: front?.id, initial: true) { _, id in model.pinNeedsYou(id) }
        .onChange(of: projects.choices) { _, _ in model.syncNeedsYouProject(projects) }
        .onChange(of: model.layout()) { _, _ in model.followNeedsYouProject(work) }
        .onChange(of: ObjectIdentifier(work), initial: true) { _, _ in model.followNeedsYouProject(work) }
        .onAppear {
            work.reopen.select(kind)
            work.chiefHistory.select(kind)
            work.watch(true)
        }
        .onDisappear {
            work.reopen.leave()
            work.chiefHistory.close()
            model.needsYou.position = nil
            model.needsYou.workPosition = nil
            model.needsYou.cancelAdvance()
            work.watch(false)
        }
        // Card A3003: each part a container, so the IDs of its rows and buttons stay theirs (an ID on a plain stack
        // goes to every element in it).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(NeedsYouID.page)
    }
}

extension View {
    /// A pane of the page: raised at 16 percent over the sheet, a ring of the text at 8 percent, the panel's corner.
    func needsYouSurface(_ look: DashboardLook) -> some View {
        // The quiet design: a pane is the page itself, with no fill and no ring.
        background(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(Quiet.on ? Color.clear : DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet)))
            .overlay(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(Color(look.tokens.text, alpha: Quiet.on ? 0 : 0.08), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous))
    }
}

extension View {
    /// The quiet design: one hairline between the list and the item in front, in the middle of the space between them.
    func quietPaneLine(_ look: DashboardLook) -> some View {
        overlay(alignment: .trailing) {
            if Quiet.on { Rectangle().fill(look.line).frame(width: 1).offset(x: NeedsYouMetrics.gap / 2) }
        }
    }
}

/// "One", "Two": the web's numbers in words.
enum NeedsYouWords {
    static let numbers = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]

    static func word(_ n: Int) -> String { n >= 0 && n < numbers.count ? numbers[n] : "\(n)" }

    /// The web's `fmt.span`: "a moment", "38 min", "3 h 10 min", "2 days".
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        if minutes < 1 { return "a moment" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1440 { return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min" }
        return "\(Int((Double(minutes) / 1440).rounded())) days"
    }

    /// The top of the list: how many agents are stopped, and what else waits.
    /// Card A955d. One rule with the page list, the pill and the status bar: the head counts the agents that need
    /// you, and names the failed ones apart, as the Overview does.
    static func head(waiting: Int, failed: Int) -> (String, String) {
        let rest = failed == 0 ? "Nothing else waits." : "\(word(failed)) \(failed == 1 ? "agent" : "agents") failed."
        if waiting == 0 { return (failed == 0 ? "Nothing waits on you." : "No agent needs you.", failed == 0 ? "What comes up shows here." : rest) }
        return ("\(word(waiting)) \(waiting == 1 ? "agent needs" : "agents need") you.", rest)
    }

    /// Card A3003. The head with Chief's items first: "Three things from Chief.", then what else waits, in the words
    /// of A955d and A1712; with none of Chief's, theirs alone.
    static func head(chief: Int, waiting: Int, failed: Int, more: Int) -> (String, String) {
        guard chief > 0 else { return head(waiting: waiting, failed: failed, more: more) }
        var rest: [String] = []
        if waiting > 0 { rest.append("\(word(waiting)) \(waiting == 1 ? "agent needs" : "agents need") you.") }
        if failed > 0 { rest.append("\(word(failed)) \(failed == 1 ? "agent" : "agents") failed.") }
        if more > 0 { rest.append("\(word(more)) more \(more == 1 ? "thing" : "things") can wait.") }
        return ("\(word(chief)) \(chief == 1 ? "thing" : "things") from Chief.", rest.isEmpty ? "Nothing else waits." : rest.joined(separator: " "))
    }

    /// Card A1712. The head with `more` test items and to-dos: they can wait, as the web's "Three more things can
    /// wait."; with none, A955d's words.
    static func head(waiting: Int, failed: Int, more: Int) -> (String, String) {
        guard more > 0 else { return head(waiting: waiting, failed: failed) }
        let things = "\(word(more)) \(waiting + failed > 0 ? "more " : "")\(more == 1 ? "thing" : "things") can wait."
        let first = waiting == 0 ? "No agent needs you." : "\(word(waiting)) \(waiting == 1 ? "agent needs" : "agents need") you."
        let failures = failed == 0 ? "" : "\(word(failed)) \(failed == 1 ? "agent" : "agents") failed. "
        return (first, failures + things)
    }

    /// The empty state's line: what keeps working.
    static func empty(running: Int) -> String {
        guard running > 0 else { return "What the agents need from you comes here." }
        return "\(word(running)) \(running == 1 ? "agent keeps" : "agents keep") working. What they need from you comes here."
    }
}

extension DashboardModel {
    /// How long an item has waited, in the web's words; `nil` when the app does not know when its chat changed.
    func waited(_ item: NeedsYouItem) -> String? {
        guard let at = item.agent.changedMs else { return nil }
        return NeedsYouWords.span((Double(nowMs) - Double(at)) / 1000)
    }
}

// MARK: - The list

private struct NeedsYouList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let projects: [AgentsProject]
    let filter: NeedsYouFilter
    let front: NeedsYouEntry?
    @Binding var kind: HomeNeedKind?
    let reader: ScrollViewProxy
    var activate: (NeedsYouDetail) -> Void = { _ in }
    @FocusState private var focused: String?

    private func select(_ id: String, fromListKeys: Bool = false) {
        guard let entry = filter.rows.first(where: { $0.id == id }) else { return }
        model.pickNeedsYou(id)
        focused = id
        if !fromListKeys { activate(NeedsYouDetail(entry)) }
    }

    var body: some View {
        let look = model.look
        let chief = filter.chief, waiting = filter.waiting, failed = filter.failed
        let notion = model.layout() == .notion
        let tests = filter.tests, todos = filter.todos
        let noAgents = waiting.isEmpty && failed.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(filter.head).font(look.ui(13, .medium)).foregroundStyle(look.strong)
                Text(filter.rest).font(look.ui(12.5)).foregroundStyle(look.soft)
            }
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)
            let kinds = NotionSegmented<HomeNeedKind?>(
                "Kind of item",
                options: [.init(nil, "All")] + HomeNeedKind.allCases.map { .init($0, "\($0.label) \(filter.counts[$0, default: 0])") },
                value: kind
            ) { kind = $0 }
            .environment(\.notionTokens, look.tokens)
            let picker = NeedsYouProjectPicker(model: model, work: work, projects: projects)
            ViewThatFits(in: .horizontal) {
                HStack { kinds; Spacer(minLength: 0); picker }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { kinds; picker }
            }
            .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 0) {
                if !chief.isEmpty {
                    NeedsYouGroupHead(title: NeedsYouChiefWords.head, count: chief.count, look: look, chief: true, tone: notion ? .gray : nil).padding(.top, 6)
                    ForEach(chief) { item in
                        NeedsYouOwnRow(model: model, work: work, entry: .chief(item), isOn: front?.id == item.id) { select(item.id) }
                            .focusable().focused($focused, equals: item.id)
                    }
                }
                if !waiting.isEmpty {
                    NeedsYouGroupHead(title: "Needs you", count: waiting.count, look: look, tone: notion ? HomeNeedKind.decide.tone : nil)
                        .padding(.top, chief.isEmpty ? 6 : 12)
                    ForEach(waiting) { item in
                        NeedsYouRow(model: model, item: item, isOn: front?.id == item.id) { select(item.id) }
                            .focusable().focused($focused, equals: item.id)
                    }
                }
                if !failed.isEmpty {
                    NeedsYouGroupHead(title: "Failed", count: failed.count, look: look, tone: notion ? .red : nil)
                        .padding(.top, chief.isEmpty && waiting.isEmpty ? 6 : 12)
                    ForEach(failed) { item in
                        NeedsYouRow(model: model, item: item, isOn: front?.id == item.id) { select(item.id) }
                            .focusable().focused($focused, equals: item.id)
                    }
                }
                if !tests.isEmpty {
                    NeedsYouGroupHead(title: "To test", count: tests.count, look: look, tone: notion ? HomeNeedKind.test.tone : nil)
                        .padding(.top, chief.isEmpty && noAgents ? 6 : 12)
                    ForEach(tests) { test in
                        NeedsYouOwnRow(model: model, work: work, entry: .test(test), isOn: front?.id == test.id) { select(test.id) }
                            .focusable().focused($focused, equals: test.id)
                    }
                }
                if !todos.isEmpty {
                    NeedsYouGroupHead(title: "To do", count: todos.count, look: look, tone: notion ? HomeNeedKind.todo.tone : nil)
                        .padding(.top, chief.isEmpty && noAgents && tests.isEmpty ? 6 : 12)
                    ForEach(todos) { todo in
                        NeedsYouOwnRow(model: model, work: work, entry: .todo(todo), isOn: front?.id == todo.id) { select(todo.id) }
                            .focusable().focused($focused, equals: todo.id)
                    }
                }
                let done = (model.needsYouDone + work.doneToday(kind: kind)).sorted { $0.at > $1.at }
                let deadlines = Set(done.compactMap(\.expires))
                if deadlines.isEmpty {
                    completed(done)
                } else {
                    // A Later deadline can pass between updates of the Dashboard's minute clock.
                    TimelineView(.explicit([model.clock()] + deadlines.sorted())) { _ in
                        let now = model.clock()
                        completed(done.filter { $0.expires.map { $0 > now } ?? true })
                    }
                }
                NeedsYouReopenSection(model: model, work: work, reopen: work.reopen, kind: kind)
                if kind == nil, model.needsYou.projectID == nil, !model.isFixture, work.source.testApp?() != nil {
                    NeedsYouChiefHistorySection(model: model, history: work.chiefHistory)
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard let id = filter.neighbor(of: focused, key: key.key, modifiers: key.modifiers) else { return .ignored }
                select(id, fromListKeys: true)
                reader.scrollTo(id)
                return .handled
            }
            .padding(.horizontal, NeedsYouMetrics.listInset)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(NeedsYouID.list)
    }

    @ViewBuilder private func completed(_ rows: [NeedsYouDone]) -> some View {
        if !rows.isEmpty {
            NeedsYouGroupHead(title: "Done today", count: rows.count, look: model.look,
                              tone: model.layout() == .notion ? .green : nil).padding(.top, 12)
            VStack(spacing: 0) {
                ForEach(rows) { done in
                    if done.fromProgress {
                        DoneRow(model: model, done: done)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: "\(done.title), \(model.doneWords(done))"))
                    } else {
                        DoneRow(model: model, done: done)
                    }
                }
            }
            .accessibilityIdentifier(NeedsYouID.done)
        }
    }
}

struct NeedsYouGroupHead: View {
    let title: String
    let count: Int
    let look: DashboardLook
    /// Card A3003. Chief's group: Chief's mark before its title.
    var chief = false
    var tone: NotionTone?

    var body: some View {
        HStack(spacing: 6) {
            if chief { ChiefMark(color: look.accent, size: NeedsYouChiefMetrics.headMark) }
            if let tone {
                NotionStatus(title, tone: tone).environment(\.notionTokens, look.tokens)
            } else {
                Text(title)
            }
            Text("\(count)").monospacedDigit().opacity(0.7)
        }
        .font(look.ui(12))
        .foregroundStyle(look.soft)
        .padding(.leading, 10)
        .frame(height: NeedsYouMetrics.groupHead)
    }
}

/// One agent of the list: its mark, what stops it (two lines at most), its workspace and project, and how long it
/// has waited (in amber), or "Later" once set aside.
private struct NeedsYouRow: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    let isOn: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let later = model.needsYou.later.contains(item.id)
        Button(action: select) {
            HStack(alignment: .top, spacing: 10) {
                if model.layout() == .notion {
                    NeedsYouNotionTile(entry: .agent(item)).padding(.top, 2)
                } else {
                    DashboardAgentMark(id: item.agent.id, look: look, size: 20).padding(.top, 2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(look.ui(13)).foregroundStyle(later ? look.soft : look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Text([item.agent.name, item.project].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if later {
                    Text("Later").font(look.ui(12)).foregroundStyle(look.soft).padding(.top, 2)
                } else if let waited = model.waited(item) {
                    Text(waited).font(look.ui(12)).monospacedDigit().foregroundStyle(look.amber).padding(.top, 2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: NeedsYouMetrics.rowRadius, style: .continuous)
                    .fill(isOn ? Color(look.tokens.text, alpha: look.tokens.pressAlpha) : hovering ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(NeedsYouID.row(item.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Card A1712. A test item or a to-do of the list: its workspace's mark (a machine's alert for a machine), its title
/// (two lines at most), and its workspace and project; "Sending…" while its answer is on its way. Card A3003: an item
/// of Chief, with Chief's mark, its kind and where it is, and how long it has waited.
private struct NeedsYouOwnRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let entry: NeedsYouEntry
    let isOn: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        let look = model.look
        Button(action: select) {
            HStack(alignment: .top, spacing: 10) {
                if model.layout() == .notion {
                    NeedsYouNotionTile(entry: entry).padding(.top, 2)
                } else {
                    mark(look).padding(.top, 2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(look.ui(13)).foregroundStyle(look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(place).font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if work.sending[entry.id] != nil {
                    Text("Sending…").font(look.ui(12)).foregroundStyle(look.soft).padding(.top, 2)
                } else if case .chief(let item) = entry, let waited = NeedsYouChiefWords.waited(item.item, nowMs: model.nowMs) {
                    Text(waited).font(look.ui(12)).monospacedDigit().foregroundStyle(look.amber).padding(.top, 2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: NeedsYouMetrics.rowRadius, style: .continuous)
                    .fill(isOn ? Color(look.tokens.text, alpha: look.tokens.pressAlpha) : hovering ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(NeedsYouID.row(entry.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var place: String {
        switch entry {
        case .test(let test): [test.workspace, test.project].filter { !$0.isEmpty }.joined(separator: ", ")
        case .todo(let todo): todo.place
        case .agent(let item): [item.agent.name, item.project].filter { !$0.isEmpty }.joined(separator: ", ")
        case .chief(let item): item.place
        }
    }

    @ViewBuilder
    private func mark(_ look: DashboardLook) -> some View {
        switch entry {
        case .test(let test): DashboardAgentMark(id: test.markID, look: look, size: 20)
        case .todo(let todo):
            if case .update = todo.kind {
                DashboardGlyph(icon: .alert, size: 16, color: look.amber).frame(width: 20, height: 20)
            } else {
                DashboardAgentMark(id: todo.markID, look: look, size: 20)
            }
        case .agent(let item): DashboardAgentMark(id: item.agent.id, look: look, size: 20)
        case .chief: NeedsYouChiefMark(look: look, size: 20)
        }
    }
}

/// A local confirmation or a verified test result from another visit.
private struct DoneRow: View {
    @ObservedObject var model: DashboardModel
    let done: NeedsYouDone

    var body: some View {
        let look = model.look
        HStack(spacing: 10) {
            if model.layout() == .notion {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(NotionButton<EmptyView>.onAccent(look.tokens)))
                    .frame(width: 14, height: 14)
                    .background(RoundedRectangle(cornerRadius: 3).fill(look.accent))
                    .accessibilityLabel("Done")
            } else {
                DashboardGlyph(icon: .check, size: 14, color: look.green)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(done.title).strikethrough(model.layout() == .notion)
                    .font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                Text(model.doneWords(done)).font(look.ui(12)).foregroundStyle(look.soft).opacity(0.8).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 36)
        .help(done.title)
    }
}

// MARK: - The item in front

private struct NeedsYouPane: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let front: NeedsYouEntry?
    @Binding var kind: HomeNeedKind?

    var body: some View {
        if let front {
            // Card A959b: the item drawn in front is pinned there; a wait that arrives later takes nothing from it.
            // Card A1712: a test item or a to-do in its own block, pinned the same way; card A3003: an item of Chief too.
            Group {
                switch front {
                case .agent(let item): NeedsYouFront(model: model, item: item)
                case .test(let test): NeedsYouTestFront(model: model, work: work, test: test)
                case .todo(let todo): NeedsYouToDoFront(model: model, work: work, todo: todo)
                case .chief(let item): NeedsYouChiefFront(model: model, work: work, chief: item)
                }
            }
            .environment(\.needsYouTone, model.layout() == .notion ? front.notionTone : nil)
            .id(NeedsYouDetail.Anchor.item(front.id))
            .frame(maxWidth: NeedsYouMetrics.front)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(NeedsYouID.front)
        } else {
            NeedsYouEmpty(model: model, work: work, kind: $kind)
                .accessibilityIdentifier(NeedsYouID.empty)
        }
    }
}

/// The quiet design: above the item in front, where it stands in the list and a step to each neighbour.
private struct NeedsYouSteps: ViewModifier {
    @ObservedObject var model: DashboardModel
    let rows: [NeedsYouEntry]
    let front: NeedsYouEntry?

    func body(content: Content) -> some View {
        if Quiet.on, let at = rows.firstIndex(where: { $0.id == front?.id }), rows.count > 1 {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Text("\(at + 1) of \(rows.count)")
                        .font(model.look.ui(NotionMetrics.smallFont))
                        .monospacedDigit()
                        .foregroundStyle(model.look.muted)
                        .padding(.trailing, 6)
                    step("chevron.up", "Previous item", at > 0 ? rows[at - 1].id : nil)
                    step("chevron.down", "Next item", at + 1 < rows.count ? rows[at + 1].id : nil)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                content
            }
        } else {
            content
        }
    }

    private func step(_ symbol: String, _ label: String, _ id: String?) -> some View {
        NeedsYouStepButton(symbol: symbol, label: label, look: model.look) { if let id { model.pickNeedsYou(id) } }
            .disabled(id == nil)
    }
}

private struct NeedsYouStepButton: View {
    let symbol: String
    let label: String
    let look: DashboardLook
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(enabled ? look.soft : look.faint)
                .frame(width: NotionMetrics.smallButtonHeight, height: NotionMetrics.smallButtonHeight)
                .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(Color(look.tokens.text, alpha: hovered && enabled ? QuietWash.hover : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Nothing waits: the web's empty state, bare in the pane.
private struct NeedsYouEmpty: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork

    @Binding var kind: HomeNeedKind?

    var body: some View {
        let look = model.look
        VStack(spacing: 0) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: DashboardMetrics.emptyGlyph - 2, weight: .regular))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .frame(width: DashboardMetrics.emptyIcon, height: DashboardMetrics.emptyIcon)
                .background(RoundedRectangle(cornerRadius: DashboardMetrics.emptyIconRadius, style: .continuous).fill(look.wash))
            Text(kind != nil ? "Nothing of this kind waits" : model.needsYou.projectID == nil ? "Nothing waits on you" : "Nothing in this project waits")
                .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).padding(.top, 16)
            Text(NeedsYouWords.empty(running: model.state.running.count))
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: DashboardMetrics.emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if kind != nil || model.needsYou.projectID != nil {
                Button("Show everything") {
                    kind = nil
                    model.focusNeedsYouProject(nil, work: work)
                }
                    .padding(.top, 12)
                    .accessibilityIdentifier("needs-you.show-all")
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 320)
    }
}
