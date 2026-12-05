import BastionKit
import SwiftUI

// Card A3004 (CONTRACTS-30.md 10.5). The Dashboard's page "Plans": every plan
// of Chief on every connected Mac. On the left the plans, newest first, each
// with its title, its state and its time; on the right the plan in front as
// the graph of `PlanLayout`, with the words of `PlanWords` (`Dashboard/Plans/`).
// The list is narrower than the other pages' so that three lanes fit beside
// it at the window's usual size, as GitHub draws a run beside its jobs. Read
// when the page comes forward and on Refresh; a plan that runs follows the
// host's events (`DashboardPlansData.swift`).

extension DashboardPage {
    static let plans = DashboardPage(id: .plans, title: "Plans") { model in AnyView(DashboardPlansPage(model: model)) }
}

/// What `ChiefActions.showPlan` asks of the page.
@MainActor
enum DashboardPlansFront {
    /// Puts the plan `planID` in front on the page of `model`, which the window just opened: at once when the page
    /// holds it, else once a host gives it.
    static func show(_ planID: String, in model: DashboardModel) {
        DashboardPlans.of(model).show(planID: planID)
    }
}

/// The ids that the tests and the pictures find the parts by.
enum PlanID {
    static let page = "dashboard.page.plans"
    static let list = "plans-list"
    static let front = "plans-item"
    static let empty = "plans-empty"
    static let refresh = "plans.refresh"
    static let failure = "plans.failure"
    static func row(_ key: DashboardRowKey) -> String { "plans.row.\(key.hostID).\(key.id)" }

    static let meta = "plan.meta"
    static let title = "plan.title"
    static let start = "plan.start"
    static let startLine = "plan.startLine"
    static let stopPlan = "plan.stop"
    static let changed = "plan.changed"
    static let graph = "plan.graph"
    static let graphScroll = "plan.graphScroll"
    static let notTasks = "plan.notTasks"
    static let cost = "plan.cost"
    /// The vertical scroll of the plan in front, for heads that stay at its top.
    static let paneSpace = "plan.pane"
    /// The sideways scroll of the graph.
    static let graphSpace = "plan.graphSpace"

    static func head(_ laneID: String) -> String { "plan.head.\(laneID)" }
    static func why(_ laneID: String) -> String { "plan.why.\(laneID)" }
    static func waits(_ laneID: String) -> String { "plan.waits.\(laneID)" }
    static func problem(_ laneID: String) -> String { "plan.problem.\(laneID)" }
    static func stopLane(_ laneID: String) -> String { "plan.stopLane.\(laneID)" }
    /// A box, by its ID in `PlanLayout`.
    static func box(_ boxID: String) -> String { "plan.box.\(boxID)" }
    static func drop(_ taskID: String) -> String { "plan.drop.\(taskID)" }
    static func step(_ laneID: String, _ kind: BNPlanStepKind) -> String { "plan.step.\(laneID).\(kind == .review ? "review" : "test")" }
    static func notTask(_ number: UInt32) -> String { "plan.notTask.\(number)" }
    static func answered(_ number: UInt32) -> String { "plan.answered.\(number)" }
    static func answerField(_ number: UInt32) -> String { "plan.answer.\(number)" }
    static func answerSend(_ number: UInt32) -> String { "plan.answerSend.\(number)" }
}

/// The page's own lengths; the rest are "Needs you"'s.
enum PlansPageMetrics {
    /// The list of plans: narrower than "Needs you"'s, so the graph has the room of three lanes.
    static let listMin: CGFloat = 248
    static let listMax: CGFloat = 268
    static let listShare: CGFloat = 0.23
}

struct DashboardPlansPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if DashboardCommands.of(model) != nil {
                DashboardPlansBody(model: model, plans: DashboardPlans.of(model))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(PlanID.page)
    }
}

private struct DashboardPlansBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans

    var body: some View {
        let look = model.look
        let rows = plans.rows
        let front = plans.front
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            if proxy.size.width >= NeedsYouMetrics.splitFrom {
                let listWidth = min(PlansPageMetrics.listMax, max(PlansPageMetrics.listMin, inner * PlansPageMetrics.listShare))
                VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                    PlansTop(model: model, plans: plans, count: rows.count)
                    if rows.isEmpty {
                        PlansEmpty(model: model, plans: plans).frame(maxWidth: .infinity, maxHeight: .infinity).needsYouSurface(look)
                    } else {
                        HStack(alignment: .top, spacing: NeedsYouMetrics.gap) {
                            ScrollView(.vertical) { PlansList(model: model, plans: plans, rows: rows, front: front?.id) }
                                .frame(width: listWidth)
                                .frame(maxHeight: .infinity, alignment: .top)
                                .needsYouSurface(look)
                            ScrollView(.vertical) {
                                if let front { frontView(front, width: inner - listWidth - NeedsYouMetrics.gap) }
                            }
                            .coordinateSpace(.named(PlanID.paneSpace))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .needsYouSurface(look)
                        }
                    }
                }
                .frame(width: inner)
                .padding(.top, NeedsYouMetrics.top)
                .padding(.bottom, NeedsYouMetrics.bottom)
                .dashboardColumn()
            } else {
                // A narrow tab: the plan under the list, the page scrolling; the graph scrolls sideways.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                        PlansTop(model: model, plans: plans, count: rows.count)
                        if rows.isEmpty {
                            PlansEmpty(model: model, plans: plans).frame(maxWidth: .infinity).frame(minHeight: 320).needsYouSurface(look)
                        } else {
                            PlansList(model: model, plans: plans, rows: rows, front: front?.id).needsYouSurface(look)
                            if let front { frontView(front, width: inner).needsYouSurface(look) }
                        }
                    }
                    .frame(width: inner)
                    .padding(.top, NeedsYouMetrics.top)
                    .padding(.bottom, NeedsYouMetrics.bottom)
                    .dashboardColumn()
                }
                .coordinateSpace(.named(PlanID.paneSpace))
            }
        }
        // Read each time the page comes forward: shown, its tab in front again, the app there at last.
        .onAppear { plans.refresh() }
        .onChange(of: model.forward) { _, _ in plans.refresh() }
        .onChange(of: model.appGeneration) { _, _ in plans.refresh() }
        .onChange(of: model.state) { _, _ in plans.sync() }
    }

    private func frontView(_ row: DashboardPlanRow, width: CGFloat) -> some View {
        PlanFront(model: model, plans: plans, row: row, width: width)
            .id(row.id)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(PlanID.front)
    }
}

// MARK: - The bar

/// The head of the page: how many plans, where from, Refresh; under it the Macs that could not be read, and a
/// command of a plan that the host refused, in its words.
private struct PlansTop: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let count: Int

    var body: some View {
        let look = model.look
        let notes = plans.lists.notes("plans")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        headline(look)
                        Text(PlanPageWords.from).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                    }
                    headline(look)
                }
                Spacer(minLength: 12)
                DashboardRefreshButton(look: look, isLoading: plans.lists.isLoading, id: PlanID.refresh) { plans.refresh(again: true) }
            }
            .frame(minHeight: 32)
            if let failure = plans.failure, failure.key == plans.front?.id {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 11.5, weight: .medium))
                    Text(failure.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .font(look.ui(12.5)).foregroundStyle(look.red)
                .padding(.horizontal, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(PlanID.failure)
            }
            if !notes.isEmpty, count > 0 { DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 4) }
        }
    }

    private func headline(_ look: DashboardLook) -> some View {
        let words = !plans.lists.asked || (count == 0 && plans.lists.isLoading) ? PlanPageWords.reading
            : count == 0 ? PlanPageWords.emptyTitle : PlanPageWords.count(count)
        return Text(words).font(look.ui(DashboardMetrics.titleFont - 1, .medium)).foregroundStyle(look.strong).fixedSize()
    }
}

// MARK: - The list

private struct PlansList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let rows: [DashboardPlanRow]
    let front: DashboardRowKey?

    var body: some View {
        let open = rows.filter { ChiefState.isOpen($0.plan) }
        let ended = rows.filter { !ChiefState.isOpen($0.plan) }
        let many = Set(rows.map(\.id.hostID)).count > 1
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if !open.isEmpty {
                    DashboardListHead(title: "Open", count: open.count, look: model.look).padding(.top, 2)
                    ForEach(open) { row in
                        PlanRowView(model: model, plans: plans, row: row, isOn: row.id == front, manyMacs: many).id(row.id)
                    }
                }
                if !ended.isEmpty {
                    DashboardListHead(title: "Ended", count: ended.count, look: model.look).padding(.top, open.isEmpty ? 2 : 8)
                    ForEach(ended) { row in
                        PlanRowView(model: model, plans: plans, row: row, isOn: row.id == front, manyMacs: many).id(row.id)
                    }
                }
            }
            .padding(.horizontal, NeedsYouMetrics.listInset)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A plan opened from elsewhere: its row in sight, once the list holds it.
            .onAppear { reveal(proxy) }
            .onChange(of: plans.reveal) { _, _ in reveal(proxy) }
        }
        .accessibilityIdentifier(PlanID.list)
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let key = plans.reveal, rows.contains(where: { $0.id == key }) else { return }
        proxy.scrollTo(key, anchor: .center)
        plans.reveal = nil
    }
}

/// One plan: its title and its time; under them its state, its lanes and its tasks (and its Mac, with several).
private struct PlanRowView: View {
    @ObservedObject var model: DashboardModel
    let plans: DashboardPlans
    let row: DashboardPlanRow
    let isOn: Bool
    let manyMacs: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let plan = row.plan
        let word = PlanWords.waitsForYes(plan) ? PlanWord(PlanPageWords.waitsForYes, .needsYou) : PlanWords.word(plan.state)
        let colors = PlanToneColors.of(word.tone, look)
        Button {
            plans.pick(row.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(plan.title.isEmpty ? "A plan of Chief" : plan.title)
                        .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    let createdMs = Int64(min(plan.createdMs, UInt64(Int64.max)))
                    Text(DashboardDates.short(createdMs, in: model))
                        .font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft).fixedSize()
                        .help(DashboardDates.long(createdMs, in: model))
                }
                HStack(alignment: .center, spacing: 6) {
                    PlanStateGlyph(tone: word.tone, isWaiting: plan.state == .proposed, color: colors.text, size: 11)
                    Text(word.label).font(look.ui(12, .medium)).foregroundStyle(colors.text).fixedSize()
                    Text("·").foregroundStyle(look.faint)
                    Text(manyMacs ? "\(PlanPageWords.facts(plan)) · \(plans.host(row.id.hostID)?.chip.name ?? "")" : PlanPageWords.facts(plan))
                        .font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                }
                .font(look.ui(12))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardRow(look, isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(plan.title), \(word.label.lowercased()), \(PlanPageWords.facts(plan))")
        .accessibilityIdentifier(PlanID.row(row.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Nothing to list

private struct PlansEmpty: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans

    var body: some View {
        let look = model.look
        let loading = !plans.lists.asked || plans.lists.isLoading
        let notes = plans.lists.notes("plans")
        DashboardPaneEmpty(
            look: look, glyph: "point.3.connected.trianglepath.dotted", title: loading ? PlanPageWords.reading : PlanPageWords.emptyTitle,
            text: loading ? PlanPageWords.readingText : PlanPageWords.emptyText, isLoading: loading
        ) {
            if !loading {
                if !notes.isEmpty {
                    DashboardHostNotes(notes: notes, look: look).frame(maxWidth: DashboardMetrics.emptyText).padding(.top, 18)
                }
                DashboardGhostButton(title: PlanPageWords.openChief, glyph: "arrow.right", look: look, id: "plans.openChief") {
                    model.owner?.showChief(nil)
                }
                .padding(.top, 16)
            }
        }
        .accessibilityIdentifier(PlanID.empty)
    }
}
