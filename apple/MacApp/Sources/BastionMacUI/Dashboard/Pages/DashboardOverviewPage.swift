import AppKit
import BastionKit
import SwiftUI

// Card A955. Overview (testing-ui/app/dashboard/pages/overview.tsx): what is
// happening across everything, right now, from the app's own data. On top,
// Mission Control (mission-control-clean.tsx): the day and the time, one filter,
// "Since you looked", every lead agent as a card joined to its sub-agents, and
// what needs an answer (a click opens that chat). Under it, the lanes of the
// last three hours (agent-lanes-clean.tsx) share verified turn times with the cards.
// Spend shows only the costs agents reported, and compares periods on request.

extension DashboardPage {
    static let overview = DashboardPage(id: .overview, title: "Overview") { model in AnyView(DashboardOverviewPage(model: model)) }
}

/// The ids that the tests and the pictures find the blocks by (the web's `data-demo`).
enum DashboardOverviewID {
    /// Card A955d. The state of a card: its word, or its dot in a card too narrow for the name and the word.
    static let badgeWord = "dashboard.badge.word"
    static let badgeDot = "dashboard.badge.dot"
    static let mission = "overview-mission"
    static let timeline = "overview-timeline"
    static let spend = "overview-spend"
}

struct DashboardOverviewPage: View {
    @ObservedObject var model: DashboardModel
    @State private var curve = DashboardCurveHover()
    @State private var history = OverviewTurnHistory()
    @State private var branch = OverviewBranchUsage()
    @State private var reviews = OverviewReviews()

    /// Explanation for hosts without per-turn reports.
    static let spendLeftOut = "Bastion does not keep what each turn costs, so the spend of the day is not shown here. Usage asks each Mac for it."
    /// What the lanes say of the time they know.
    static let lanesNote = "Bars show elapsed time in the current turn, including waits. Other marks show current status or the last reported change."

    var body: some View {
        VStack(spacing: 0) {
            if model.layout() == .notion || model.showingProjects {
                HomeOverview(model: model)
            } else {
                ScrollViewReader { reader in
                    classic
                        .environment(reviews)
                        .onChange(of: reviews.reveal) { _, visit in
                            guard let visit else { return }
                            reader.scrollTo(visit, anchor: .top)
                            reviews.reveal = nil
                        }
                        .onChange(of: reviews.revealFailure) { _, key in
                            guard let key else { return }
                            if reviews.failure?.key == key { reader.scrollTo(key, anchor: .top) }
                            reviews.revealFailure = nil
                        }
                }
            }
            if let destination = model.talkDestination {
                let visit = model.overviewVisit
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        model.openOverviewTalk(destination, visit: visit)
                    } label: {
                        Label("Talk…", systemImage: "mic")
                    }
                    .accessibilityLabel("Talk…")
                    .accessibilityIdentifier("overview.talk")
                    .help("Open the Talk panel to choose a Mac and start a conversation")
                }
                .padding(.vertical, DashboardMetrics.pageItemPadding)
                .dashboardColumn()
            }
        }
    }

    private var classic: some View {
        let turns = DashboardRunningTurn.onOverview(in: model)
        return GeometryReader { proxy in
            let inner = min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset
            NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                    MissionTop(model: model)
                    SinceYouLooked(model: model)
                    if inner >= DashboardMetrics.rowFrom {
                        HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                            Fleet(model: model, visit: model.overviewVisit, turns: turns, width: inner - DashboardMetrics.inboxWidth - DashboardMetrics.gap)
                            Inbox(model: model).frame(width: DashboardMetrics.inboxWidth)
                        }
                    } else {
                        Fleet(model: model, visit: model.overviewVisit, turns: turns, width: inner)
                        Inbox(model: model)
                    }
                    HomeAgendaView(model: model)
                    if model.filter == .all, !model.isFixture, let controller = model.owner?.work,
                       let work = NeedsYouWork.of(model) {
                        OverviewShipping(model: model, work: work, controller: controller, wide: inner >= DashboardMetrics.rowFrom)
                    }
                    if proxy.size.width >= DashboardMetrics.lanesFrom {
                        HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                            Timeline(model: model, turns: turns, width: inner - DashboardMetrics.spendWidth - DashboardMetrics.gap)
                            DashboardSpend(model: model, usage: DashboardUsage.of(model)).frame(width: DashboardMetrics.spendWidth)
                        }
                    } else {
                        Timeline(model: model, turns: turns, width: inner)
                        DashboardSpend(model: model, usage: DashboardUsage.of(model))
                    }
                    DashboardHourlyActivity(model: model)
                }
                .frame(width: max(0, inner), alignment: .leading)
                .padding(.top, DashboardMetrics.pageTop)
                .padding(.bottom, DashboardMetrics.pageBottom)
                .dashboardColumn()
            }
            .scrollIndicators(.automatic)
        }
        .environment(curve)
        .environment(history)
        .environment(branch)
        .background(NeedsYouCoverWatch(model: model, onRestart: { [weak curve, weak history, weak branch, weak reviews] in
            curve?.clear()
            history?.clear()
            branch?.clear()
            reviews?.failure = nil
        }))
        .onChange(of: model.forward) { model.restartNeedsYouDelays() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.page.overview")
    }
}

// MARK: - The top: the day, and the filter

struct MissionTop: View {
    @ObservedObject var model: DashboardModel
    @FocusState private var focused: DashboardFilter?

    var body: some View {
        let look = model.look
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                title(look)
                Spacer(minLength: 0)
                filters(look)
            }
            VStack(alignment: .leading, spacing: 10) {
                title(look)
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) { filters(look) }
                        .onChange(of: focused) { _, value in
                            if let value { reader.scrollTo(value) }
                        }
                        .onChange(of: model.filter) { _, value in
                            if focused == nil { reader.scrollTo(value) }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            if width > 0 { reader.scrollTo(focused ?? model.filter) }
                        }
                }
            }
        }
        .frame(minHeight: 32)
        .accessibilityIdentifier(DashboardOverviewID.mission)
    }

    private func title(_ look: DashboardLook) -> some View {
        Text(model.title)
            .font(look.ui(DashboardMetrics.titleFont, .medium))
            .foregroundStyle(look.strong)
            .fixedSize()
    }

    private func filters(_ look: DashboardLook) -> some View {
            HStack(spacing: 2) {
                ForEach(DashboardFilter.allCases, id: \.self) { filter in
                    let on = model.filter == filter
                    Button { [visit = model.overviewVisit] in
                        guard model.acceptsOverviewAction(visit) else { return }
                        model.filter = filter
                    } label: {
                        HStack(spacing: 6) {
                            Text(filter.label).foregroundStyle(on ? look.strong : look.body)
                            Text("\(model.count(filter))").monospacedDigit().foregroundStyle(look.muted)
                        }
                        .font(look.ui(DashboardMetrics.bodyFont))
                        .padding(.horizontal, 10)
                        .frame(height: DashboardMetrics.filterHeight)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: DashboardMetrics.filterItemRadius, style: .continuous).fill(look.card)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DashboardMetrics.filterItemRadius, style: .continuous).strokeBorder(look.hairlineStrong, lineWidth: 0.5)
                                    )
                                    .shadow(color: look.shade(0.5), radius: 2, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("overview.filter.\(filter.rawValue)")
                    .modifier(DashboardChoiceButton(id: filter, keys: model.filterKeys, focus: $focused,
                                                    tint: look.accent, radius: DashboardMetrics.filterItemRadius))
                    .id(filter)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous).fill(look.wash))
            .fixedSize()
    }
}

// MARK: - Since you looked

private struct SinceYouLooked: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        let look = model.look
        // Card A955c. What the curve draws, counted: the changes of the last three hours whose time is known. The
        // rest is said under it.
        let events = model.events
        let done = events.filter { $0.kind == .done }.count
        let needs = events.filter { $0.kind == .needs }.count
        let failed = events.filter { $0.kind == .failed }.count
        let left = model.notOnTheCurve
        VStack(alignment: .leading, spacing: 0) {
            let heading = VStack(alignment: .leading, spacing: 2) {
                Text("Since you looked").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong).fixedSize()
                Text("What finished, waits for you or failed").font(look.ui(14)).foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let counts = HStack(spacing: 16) {
                summary(.check, done, "done", look)
                summary(.person, needs, needs == 1 ? "needs you" : "need you", look)
                summary(.alert, failed, "failed", look)
            }
            let leftOut = left > 0
                ? Text(left == 1 ? "1 more is not on the curve: when it changed is not known, or was over 3 hours ago."
                    : "\(left) more are not on the curve: when they changed is not known, or was over 3 hours ago.")
                : nil
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    counts.padding(.top, 1)
                }
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    DashboardFlow(spacing: 16) {
                        summary(.check, done, "done", look)
                        summary(.person, needs, needs == 1 ? "needs you" : "need you", look)
                        summary(.alert, failed, "failed", look)
                    }
                }
            }
            if let leftOut {
                leftOut.font(look.ui(12)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    .accessibilityIdentifier("dashboard.since.left")
            }
            DashboardCurve(model: model)
                .frame(height: DashboardMetrics.sincePlot)
                .padding(.top, 16)
            HStack {
                Text(model.clock(of: Date(timeIntervalSince1970: Double(model.spanStartMs) / 1000)))
                Spacer()
                Text(model.clock(of: model.now))
            }
            .font(look.ui(12))
            .monospacedDigit()
            .foregroundStyle(look.faint)
            .padding(.top, 4)
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .dashboardCard(look)
    }

    private func summary(_ icon: DashboardIcon, _ count: Int, _ word: String, _ look: DashboardLook) -> some View {
        HStack(spacing: 6) {
            DashboardGlyph(icon: icon, size: 14, color: look.muted)
            Text("\(count)").font(look.ui(14, .medium)).monospacedDigit().foregroundStyle(look.strong)
            Text(word).font(look.ui(14)).foregroundStyle(look.muted)
        }
        .fixedSize()
    }
}

/// The web's curve of "Since you looked": a soft sum of each event (a bell around its time), with a dot at
/// each, over the last three hours.
struct DashboardCurve: View {
    @ObservedObject var model: DashboardModel
    @Environment(DashboardCurveHover.self) private var hover

    var body: some View {
        GeometryReader { proxy in
            let plot = DashboardCurvePlot(model: model, size: proxy.size)
            DashboardCurveDrawing(look: model.look, plot: plot)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hover.inspect(point, on: plot, in: model)
                    } else {
                        hover.clear()
                    }
                }
                .onChange(of: proxy.frame(in: .global)) { hover.clear() }
                .onChange(of: plot.dots) { hover.clear() }
        }
        .onChange(of: model.filter) { hover.clear() }
        .onChange(of: model.forward) { hover.clear() }
        .onChange(of: DashboardCurveHover.allowed(model)) { hover.clear() }
        .onDisappear { hover.clear() }
    }
}

private struct DashboardCurveDrawing: View {
    @Environment(DashboardCurveHover.self) private var hover
    let look: DashboardLook
    let plot: DashboardCurvePlot

    var body: some View {
        let match = hover.match
        let points = plot.points
        Canvas { context, size in
            let width = size.width
            let height = size.height
            // The grid: five lines.
            for step in 0...4 {
                let y = (Double(step) / 4) * (height - 0.5) + 0.25
                context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: width, y: y)) }, with: .color(look.wash), lineWidth: 1)
            }
            // A smooth line through the samples (Catmull-Rom as cubic curves), as the web draws it.
            var line = Path()
            line.move(to: points[0])
            for index in 0..<(points.count - 1) {
                let p0 = points[max(0, index - 1)]
                let p1 = points[index]
                let p2 = points[index + 1]
                let p3 = points[min(points.count - 1, index + 2)]
                line.addCurve(
                    to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                    control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
            }
            var area = line
            area.addLine(to: CGPoint(x: width, y: height))
            area.addLine(to: CGPoint(x: 0, y: height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [look.wash, look.wash.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
            context.stroke(line, with: .color(look.soft), lineWidth: 1.5)
            for mark in plot.dots {
                let center = mark.center
                let ring = Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
                let selected = match?.event == mark.event
                context.fill(ring, with: .color(look.card))
                if selected { context.stroke(ring, with: .color(look.accent), lineWidth: DashboardMetrics.pageMarkHeight) }
                let dot = Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7))
                let color: Color =
                    switch mark.event.kind {
                    case .done: DashboardLook.mix(look.tokens.text, 0.93, look.tokens.soft)
                    case .needs: look.amber
                    case .failed: look.red
                    }
                context.fill(dot, with: .color(match == nil || selected ? color : color.opacity(0.35)))
            }
        }
        .accessibilityLabel("\(plot.dots.count) changes in the last three hours")
        .overlay(alignment: .top) { DashboardCurvePointer(look: look, size: plot.size) }
    }
}

private struct DashboardCurvePointer: View {
    @Environment(DashboardCurveHover.self) private var hover
    let look: DashboardLook
    let size: CGSize

    var body: some View {
        ZStack(alignment: .top) {
            if let x = hover.x {
                Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                .stroke(look.mark, lineWidth: 1)
            }
            if let match = hover.match {
                let width = size.width
                let height = DashboardMetrics.tile
                let y = match.center.y
                let gap = DashboardMetrics.smallFont
                Text(verbatim: match.title)
                    .font(look.ui(DashboardMetrics.bodyFont)).lineLimit(1)
                    .foregroundStyle(look.card)
                    .padding(.horizontal, DashboardMetrics.pageItemPadding)
                    .frame(height: height)
                    .background(look.strong, in: RoundedRectangle(cornerRadius: DashboardMetrics.filterItemRadius))
                    .alignmentGuide(HorizontalAlignment.center) { box in
                        let center = DashboardCurveHover.tipCenter(x: match.center.x, width: box.width, plotWidth: width)
                        return width / 2 + box.width / 2 - center
                    }
                    .offset(y: y >= gap + height ? y - gap - height : min(y + gap, size.height - height))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The agents

/// Where each card of the tree is, for the lines from the open lead to its sub-agents.
private struct CardFrames: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension DashboardRunningTurn {
    /// The timeline and the cards use the same snapshot. Only the open lead shows its children.
    @MainActor static func onOverview(in model: DashboardModel) -> [String: Self] {
        guard model.page == .overview, model.layout() == .classic, !model.showingProjects,
              !model.needsYou.windowHidden, let owner = model.owner, let board = owner.dashboard,
              board.model === model, board.belongs(to: owner), board.isInHome || board.isInFront,
              !board.view.isHiddenOrHasHiddenAncestor, board.presentationWindow != nil else { return [:] }
        let children = model.openLead.map { model.subAgents(of: $0) } ?? []
        return readings(model.shownLeads + children, in: model)
    }
}

private struct Fleet: View {
    @Environment(OverviewBranchUsage.self) private var usage
    @ObservedObject var model: DashboardModel
    let visit: UUID
    let turns: [String: DashboardRunningTurn]
    /// The width of the block: narrower than `treeFrom`, sub-agents go under their lead.
    let width: CGFloat

    var body: some View {
        let look = model.look
        let leads = model.shownLeads
        let open = model.openLead
        let revision = usage.revision
        let target = usage.displayed(in: model)
        let report = target == nil ? nil : usage.report
        let stopped = DashboardLastTurn.stoppedOnOverview(in: model, visit: visit)
        let subs = leads.flatMap { model.subAgents(of: $0) }
        // Card A955c. One kind of count: the agents this view shows.
        let shown = leads + subs
        let side = width >= DashboardMetrics.treeFrom
        VStack(alignment: .leading, spacing: 0) {
            let counts = [
                "\(leads.count) \(leads.count == 1 ? "agent" : "agents") / \(subs.count) \(subs.count == 1 ? "sub-agent" : "sub-agents")",
                "\(shown.filter { $0.status == .running }.count) running", DashboardModel.needYou(shown.filter { $0.status == .needsYou }.count),
            ]
            let head = HStack(spacing: 10) {
                DashboardGlyph(icon: .sparkle, size: 14, color: look.accent)
                Text("Agents").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong).fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    head
                    Spacer(minLength: 8)
                    HStack(spacing: 12) { ForEach(counts, id: \.self) { Text($0).fixedSize() } }
                        .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                }
                .frame(minHeight: DashboardMetrics.blockHead)
                VStack(alignment: .leading, spacing: 4) {
                    head
                    DashboardFlow(spacing: 12) { ForEach(counts, id: \.self) { Text($0).fixedSize() } }
                        .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                }
                .padding(.vertical, 10)
            }
            .padding(.horizontal, 16)
            .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5) }

            if leads.isEmpty {
                Text(model.state.leads.isEmpty ? "No agent yet. A chat you start shows here." : "No agent in this view")
                    .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                    .frame(maxWidth: .infinity, minHeight: 96)
            } else if side, !leads.contains(where: { !model.subAgents(of: $0).isEmpty }) {
                // No lead here started a sub-agent: the leads fill both columns, none of them dimmed.
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top)], spacing: 8) {
                    ForEach(leads) { lead in
                        LeadCard(model: model, agent: lead, stopped: stopped.contains(lead.id), turn: turns[lead.id],
                                 isOpen: true, usage: target, report: report)
                    }
                }
                .padding(16)
            } else if side {
                HStack(alignment: .top, spacing: DashboardMetrics.treeGap) {
                    VStack(spacing: 8) {
                        ForEach(leads) { lead in
                            LeadCard(model: model, agent: lead, stopped: stopped.contains(lead.id), turn: turns[lead.id],
                                     isOpen: lead.id == open?.id, usage: target, report: report)
                                .anchorPreference(key: CardFrames.self, value: .bounds) { ["lead:\(lead.id)": $0] }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .layoutPriority(311)
                    VStack(spacing: 8) {
                        let kids = open.map { model.subAgents(of: $0) } ?? []
                        if kids.isEmpty {
                            Text((open?.children.isEmpty ?? true) ? "No sub-agents yet" : "No sub-agents in this view")
                                .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                                .frame(maxWidth: .infinity).padding(.vertical, 24)
                        } else {
                            ForEach(kids) { kid in
                                SubCard(model: model, agent: kid, stopped: stopped.contains(kid.id), turn: turns[kid.id], report: report)
                                    .anchorPreference(key: CardFrames.self, value: .bounds) { ["sub:\(kid.id)": $0] }
                            }
                        }
                    }
                    .frame(width: max(0, (width - 32 - DashboardMetrics.treeGap) * 272 / 583))
                }
                .padding(16)
                .overlayPreferenceValue(CardFrames.self) { frames in
                    GeometryReader { proxy in
                        if let open, let from = frames["lead:\(open.id)"] {
                            let lead = proxy[from]
                            let kids = model.subAgents(of: open).compactMap { frames["sub:\($0.id)"].map { proxy[$0] } }
                            if !kids.isEmpty { Links(from: lead, to: kids, look: look) }
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(leads) { lead in
                        LeadCard(model: model, agent: lead, stopped: stopped.contains(lead.id), turn: turns[lead.id],
                                 isOpen: lead.id == open?.id, usage: target, report: report)
                        let kids = model.subAgents(of: lead)
                        if lead.id == open?.id, !kids.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(kids) { SubCard(model: model, agent: $0, stopped: stopped.contains($0.id), turn: turns[$0.id], report: report) }
                            }
                            .padding(.leading, 20)
                            .overlay(alignment: .leading) { Rectangle().fill(look.accent).frame(width: 1.5) }
                            .padding(.leading, 18)
                        }
                    }
                }
                .padding(16)
            }
        }
        .dashboardCard(look)
        .onChange(of: target == nil) { _, unavailable in
            if unavailable, usage.revision == revision, usage.target != nil { usage.clear() }
        }
        .onAppear { usage.refresh(target, in: model) }
        .onReceive(model.owner?.work?.objectWillChange ?? model.objectWillChange) {
            // A child's cursor can change without changing any visible labels.
            usage.refresh(target, in: model)
        }
        .onReceive(model.objectWillChange) {
            if model.needsYou.windowHidden { usage.clear() }
        }
        .onReceive(model.$chosenLead) { selection in
            if let selection, let target, target.request.rootID != selection,
               model.shownLeads.contains(where: { $0.id == selection }) { usage.clear() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in usage.setBackground(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in usage.setBackground(false) }
        .onDisappear { usage.clear() }
    }
}

/// The line from the open lead's right edge to each of its sub-agents, with a node where it starts.
private struct Links: View {
    let from: CGRect
    let to: [CGRect]
    let look: DashboardLook

    var body: some View {
        let x0 = from.maxX
        let y0 = from.midY
        ZStack(alignment: .topLeading) {
            Path { path in
                for target in to {
                    let x1 = target.minX
                    let y1 = target.minY + 26
                    let mid = x0 + (x1 - x0) * 0.5
                    let dy = y1 - y0
                    let r = min(10, abs(dy) / 2, (x1 - x0) / 2)
                    path.move(to: CGPoint(x: x0, y: y0))
                    if abs(dy) < 1 {
                        path.addLine(to: CGPoint(x: x1, y: y0))
                    } else {
                        let s: CGFloat = dy > 0 ? 1 : -1
                        path.addLine(to: CGPoint(x: mid - r, y: y0))
                        path.addQuadCurve(to: CGPoint(x: mid, y: y0 + s * r), control: CGPoint(x: mid, y: y0))
                        path.addLine(to: CGPoint(x: mid, y: y1 - s * r))
                        path.addQuadCurve(to: CGPoint(x: mid + r, y: y1), control: CGPoint(x: mid, y: y1))
                        path.addLine(to: CGPoint(x: x1, y: y1))
                    }
                }
            }
            .stroke(look.accent, lineWidth: 1.5)
            Circle().fill(look.card).overlay(Circle().stroke(look.accent, lineWidth: 1.5)).frame(width: 8, height: 8).position(x: x0, y: y0)
        }
        .allowsHitTesting(false)
    }
}

/// The head of a card: the agent's mark, its name and model, its state; under it what it works on.
struct DashboardAgentBody: View {
    let agent: DashboardAgent
    let look: DashboardLook
    var stopped = false

    var statusWord: String { stopped ? "Stopped" : agent.status.word }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Card A955c, A955d. The state shows in words whenever the card holds them beside the name, the name then
            // truncating down to `nameRoom`; only a card too narrow for that shows a dot of the state's color, with
            // the word as its tooltip and its label.
            ViewThatFits(in: .horizontal) {
                head(room: Self.nameRoom) {
                    if stopped {
                        Text(verbatim: statusWord)
                            .font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.body)
                            .padding(.horizontal, DashboardAgentsMetrics.cardGap)
                            .frame(height: DashboardMetrics.badgeHeight)
                            .background(look.wash, in: RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous))
                            .accessibilityIdentifier(DashboardOverviewID.badgeWord)
                    } else {
                        DashboardBadge(status: agent.status, look: look).accessibilityIdentifier(DashboardOverviewID.badgeWord)
                    }
                }
                head(room: 0) {
                    Circle().fill(stopped ? look.body : look.tone(agent.status).text).frame(width: 7, height: 7).padding(.horizontal, 4)
                        .help(statusWord)
                        .accessibilityElement()
                        .accessibilityLabel(statusWord)
                        .accessibilityIdentifier(DashboardOverviewID.badgeDot)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(agent.task)
                .font(agent.taskIsCode ? look.mono(12) : look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(look.body)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.top, 10)
        .padding(.horizontal, 10)
        .padding(.bottom, 2)
    }

    /// The least room of the name beside the state's word: a card narrower than its mark, this and the word shows
    /// a dot.
    static let nameRoom: CGFloat = 120

    /// The mark, the name and model (at least `room` wide, truncating past it, taking the room left), and the state
    /// at the right.
    private func head(room: CGFloat, @ViewBuilder state: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 9) {
            DashboardAgentMark(id: agent.id, look: look)
            VStack(alignment: .leading, spacing: 0) {
                Text(agent.name).font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong).lineLimit(1).truncationMode(.tail)
                Text(agent.model).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted).lineLimit(1)
            }
            .frame(minWidth: room, idealWidth: room, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            state().fixedSize().frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private extension DashboardAgentBody {
    @ViewBuilder func timing(_ turn: DashboardRunningTurn?, in model: DashboardModel) -> some View {
        if let turn {
            VStack(alignment: agent.parentID == nil ? .trailing : .leading, spacing: 0) {
                Text(verbatim: "Turn \(turn.elapsed)")
                    .foregroundStyle(look.body)
                    .help(turn.label)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: turn.label))
                    .accessibilityIdentifier("dashboard.elapsed." + agent.id)
                if let at = agent.changedMs {
                    let ago = model.ago(at)
                    let label = "Last change \(ago)"
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: label).fixedSize()
                        Text(verbatim: ago)
                    }
                    .foregroundStyle(look.muted)
                    .help(label)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: label))
                    .accessibilityIdentifier("dashboard.activity." + agent.id)
                }
            }
            .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().lineLimit(1)
        } else if let at = agent.changedMs {
            Text(model.ago(at)).font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.muted).lineLimit(1)
        }
    }
}

/// Selecting the lead and pressing its Open button are separate keyboard destinations.
@MainActor
struct OverviewLeadKeys {
    enum Focus: Hashable { case card, open, usage }

    let target: DashboardAgentTarget?
    private let model: DashboardModel
    private let lead: DashboardAgent
    private let visit: UUID
    private let placement: UUID?
    private let appID: ObjectIdentifier?
    private let generation: Int?
    private let epoch: UInt32?
    private let project: AgentsProject.ID?
    private let chosenLead: String?

    init(_ lead: DashboardAgent, in model: DashboardModel) {
        self.lead = lead
        self.model = model
        target = model.destination(for: lead)
        visit = model.overviewVisit
        placement = model.owner?.dashboard?.placement
        let app = model.registeredApp()
        appID = app.map(ObjectIdentifier.init)
        generation = app?.dashboardGeneration(lead.hostID)
        epoch = app?.hosts[lead.hostID]?.state.epoch
        project = model.needsYou.projectID
        chosenLead = model.chosenLead
    }

    func handle(_ key: KeyEquivalent, modifiers: EventModifiers, phase: KeyPress.Phases,
                focus: Focus?, visible: Bool) -> Bool {
        guard focus == .card, phase == .down, modifiers.isEmpty, key == .return || key == .space,
              !(model.owner?.dashboard?.presentationWindow?.firstResponder is NSTextView) else { return false }
        return press(visible: visible)
    }

    @discardableResult
    func press(visible: Bool) -> Bool {
        guard current(visible: visible) != nil else { return false }
        model.chosenLead = lead.id
        return true
    }

    func canReview(_ follow: NeedsYouFollow, visible: Bool) -> Bool {
        canReview(lead, follow: follow, visible: visible)
    }

    func canReviewChild(_ child: DashboardAgent, parent: DashboardAgentTarget,
                        follow: NeedsYouFollow, visible: Bool) -> Bool {
        matchesChild(child, parent: parent, route: follow.source.route, visible: visible)
            && canReview(child, follow: follow, visible: visible)
    }

    fileprivate func canReviewChild(_ child: DashboardAgent, parent: DashboardAgentTarget,
                                    failure: OverviewFailure, visible: Bool) -> Bool {
        matchesChild(child, parent: parent, route: failure.target, visible: visible)
            && current(visible: visible) != nil && failure.current(child, in: model)
    }

    private func matchesChild(_ child: DashboardAgent, parent: DashboardAgentTarget,
                              route: DashboardAgentTarget, visible: Bool) -> Bool {
        // The fleet flattens nested children under the lead. The immediate caller
        // can be another child, including one hidden by the current filter.
        guard visible, model.chosenLead == chosenLead, model.openLead == lead,
              model.subAgents(of: lead).filter({ $0.id == child.id }) == [child],
              let caller = child.parentID, caller.utf8.elementsEqual(parent.shown.chatID.utf8),
              child.hostID == lead.hostID, child.workspaceID == lead.workspaceID,
              parent.shown.hostID == lead.hostID, parent.shown.workspaceID == lead.workspaceID,
              model.destination(for: child) == route,
              model.agentTargets[caller] == parent else { return false }
        let live = model.agentDestinations()
        return live[caller] == parent && live[child.id] == route
    }

    private func canReview(_ agent: DashboardAgent, follow: NeedsYouFollow, visible: Bool) -> Bool {
        guard !model.isFixture, model.artifacts == nil, model.needsYou.projectID == project,
              let item = model.inboxApproval(for: agent), item.follow == follow,
              let key = item.frontKey, !model.needsYouAnswer(key).sending,
              let state = current(visible: visible) else { return false }
        return state.asks.filter { $0.id == item.id } == [item]
    }

    private func current(visible: Bool) -> DashboardState? {
        let app = model.registeredApp()
        guard visible, model.layout() == .classic, model.acceptsOverviewAction(visit),
              let board = model.owner?.dashboard, board.placement == placement,
              board.view.window === board.presentationWindow, appID == app.map(ObjectIdentifier.init),
              app?.stopping != true, generation == app?.dashboardGeneration(lead.hostID),
              epoch == app?.hosts[lead.hostID]?.state.epoch,
              let target, target.parent.isEmpty, model.shownLeads.contains(lead),
              let (state, drawn, current, _) = model.currentAgent(lead, target: target),
              drawn == lead, current == lead else { return nil }
        return state
    }
}

/// A lead: a click shows its sub-agents at its right, at once; "Open" opens its chat (card A955c: no double click,
/// so a single click waits for nothing).
private struct LeadCard: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let stopped: Bool
    let turn: DashboardRunningTurn?
    let isOpen: Bool
    let usage: OverviewBranchTarget?
    let report: AgentBranchReport?
    @State private var hovering = false
    @State private var visible = false
    @FocusState private var focus: OverviewLeadKeys.Focus?

    var body: some View {
        let look = model.look
        let keys = OverviewLeadKeys(agent, in: model)
        let header = DashboardAgentBody(agent: agent, look: look, stopped: stopped)
        let viewport = NeedsYouScroll<EmptyView>.viewport
        let kids = agent.children
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 8) {
                note(kids, look)
                Spacer(minLength: 0)
                header.timing(turn, in: model)
                DashboardSmallButton(title: "Open", look: look) { [visit = model.overviewVisit] in
                    if model.acceptsOverviewAction(visit) { model.openChat(agent) }
                }
                    .focused($focus, equals: .open)
                    .accessibilityIdentifier("dashboard.lead.open.\(agent.id)")
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.bottom, 2)
            .frame(minHeight: DashboardMetrics.footHeight)
            if let usage, usage.request.rootID == agent.id {
                OverviewBranchButton(model: model, target: usage, agent: agent)
                    .focused($focus, equals: .usage)
                if let report { OverviewBranchAmount(agent: agent, report: report, look: look) }
            }
        }
        .dashboardCard(look, radius: look.innerRadius, lifted: isOpen || hovering)
        .opacity(isOpen || hovering || focus == .card ? 1 : 0.76)
        .overlay { DashboardCurveAccent(agent: agent, look: look) }
        .overlay {
            if focus == .card {
                RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
                    .strokeBorder(look.accent, lineWidth: SettingsMetrics.cardOutlineOn)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { [visit = model.overviewVisit] in
            if model.acceptsOverviewAction(visit) { model.chosenLead = agent.id }
        }
        .onHover { hovering = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onGeometryChange(for: Bool.self) { proxy in
            guard let page = proxy.bounds(of: .named(viewport)) else { return false }
            return page.intersects(CGRect(origin: .zero, size: proxy.size))
        } action: { visible = $0 }
        .onKeyPress(keys: [.return, .space], phases: .down) { event in
            keys.handle(event.key, modifiers: event.modifiers, phase: event.phase,
                        focus: focus, visible: visible) ? .handled : .ignored
        }
        .onChange(of: keys.target) { focus = nil }
        .onDisappear {
            visible = false
            focus = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(agent.name), \(header.statusWord)"))
        .accessibilityAddTraits(model.chosenLead == agent.id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { keys.press(visible: visible) }
        .accessibilityIdentifier("dashboard.lead.\(agent.id)")
    }

    @ViewBuilder
    private func note(_ kids: [DashboardAgent], _ look: DashboardLook) -> some View {
        let needs = kids.filter { $0.status == .needsYou }.count
        let fails = kids.filter { $0.status == .failed }.count
        let runs = kids.filter { $0.status == .running }.count
        HStack(spacing: 6) {
            if kids.isEmpty {
                Text("No sub-agents")
            } else if needs > 0 {
                DashboardGlyph(icon: .clock, size: 14, color: look.muted)
                Text(DashboardModel.needYou(needs))
            } else if fails > 0 {
                DashboardGlyph(icon: .stop, size: 14, color: look.muted)
                Text("\(fails) failed")
            } else {
                DashboardGlyph(icon: .clock, size: 14, color: look.muted)
                Text("\(runs)/\(kids.count) running")
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.muted)
        .lineLimit(1)
    }
}

/// A sub-agent: what it works on, when it last changed, and for one that waits or failed the button that opens it.
private struct SubCard: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let stopped: Bool
    let turn: DashboardRunningTurn?
    let report: AgentBranchReport?
    @Environment(OverviewReviews.self) private var reviews
    @State private var reviewVisible = false

    var body: some View {
        let look = model.look
        let header = DashboardAgentBody(agent: agent, look: look, stopped: stopped)
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 8) {
                header.timing(turn, in: model)
                Spacer(minLength: 0)
                if !model.isFixture, let caller = agent.parentID, let parent = model.agentTargets[caller],
                   let lead = model.openLead, model.destination(for: lead) != nil,
                   let item = model.inboxApproval(for: agent), let follow = item.follow,
                   let key = item.frontKey, !model.needsYouAnswer(key).sending {
                    let keys = OverviewLeadKeys(lead, in: model)
                    review {
                        guard keys.canReviewChild(agent, parent: parent, follow: follow, visible: reviewVisible) else { return }
                        reviews.expanded.insert(follow.visit)
                        reviews.reveal = follow.visit
                    }
                    .accessibilityLabel("Review request from \(agent.name)")
                    .accessibilityIdentifier("dashboard.sub.review.\(agent.id)")
                    .help("Review request in Needs you")
                    openChat("Open chat")
                } else if agent.status == .failed, let caller = agent.parentID,
                          let parent = model.agentTargets[caller], let lead = model.openLead,
                          model.destination(for: lead) != nil, let failure = OverviewFailure(agent, in: model) {
                    let keys = OverviewLeadKeys(lead, in: model)
                    review {
                        guard keys.canReviewChild(agent, parent: parent, failure: failure, visible: reviewVisible) else { return }
                        reviews.failure = failure
                        reviews.revealFailure = agent.chatKey
                    }
                    .accessibilityLabel("Review failure in \(agent.name)")
                    .accessibilityIdentifier("dashboard.sub.failure.\(agent.id)")
                    openChat("Open chat", failure: failure)
                } else if agent.status.needsOwner {
                    openChat(agent.status == .needsYou ? "Answer" : "Resolve")
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.bottom, 2)
            .frame(minHeight: DashboardMetrics.footHeight)
            if let report { OverviewBranchAmount(agent: agent, report: report, look: look) }
        }
        .dashboardCard(look, radius: look.innerRadius)
        .overlay { DashboardCurveAccent(agent: agent, look: look) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.sub.\(agent.id)")
    }

    private func review(_ action: @escaping () -> Void) -> some View {
        let viewport = NeedsYouScroll<EmptyView>.viewport
        return DashboardSmallButton(title: "Review", look: model.look, action: action)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let page = proxy.bounds(of: .named(viewport)) else { return false }
                return page.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: { reviewVisible = $0 }
            .onDisappear { reviewVisible = false }
    }

    private func openChat(_ title: String, failure: OverviewFailure? = nil) -> some View {
        DashboardSmallButton(title: title, look: model.look) { [visit = model.overviewVisit] in
            if let failure, !failure.current(agent, in: model) { return }
            if model.acceptsOverviewAction(visit) { model.openChat(agent) }
        }
    }
}

// MARK: - Needs you

private struct Inbox: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        let look = model.look
        let items = model.inbox
        // Card A955c. One kind of count per head: those that need you, as the status bar counts them, then those
        // that failed.
        let waiting = items.filter { $0.status == .needsYou }
        let failed = items.filter { $0.status == .failed }
        let missed = model.missedStarts
        VStack(alignment: .leading, spacing: 0) {
            head("Needs you", waiting.count, look)
            if items.isEmpty && missed.isEmpty {
                HStack(spacing: 8) {
                    DashboardGlyph(icon: .check, size: 14, color: look.muted)
                    Text("Nothing needs you right now").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                        .accessibilityIdentifier("dashboard.needs.empty")
                }
                .frame(maxWidth: .infinity, minHeight: 96)
            } else {
                VStack(spacing: 4) {
                    ForEach(waiting) { agent in InboxItem(model: model, agent: agent) }
                }
                if !failed.isEmpty {
                    head("Failed", failed.count, look).padding(.top, waiting.isEmpty ? 0 : 4)
                    VStack(spacing: 4) {
                        ForEach(failed) { agent in InboxItem(model: model, agent: agent).id(agent.chatKey) }
                    }
                }
                if !missed.isEmpty {
                    head("Couldn’t start", missed.count, look)
                    VStack(spacing: 4) {
                        ForEach(missed) { agent in InboxItem(model: model, agent: agent) }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .background(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(look.well))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.inbox")
        .onChange(of: model.overviewVisit, initial: true) { model.refreshInboxStarts() }
    }

    private func head(_ title: String, _ count: Int, _ look: DashboardLook) -> some View {
        HStack(spacing: 10) {
            DashboardGlyph(icon: .sparkle, size: 14, color: look.accent)
            Text(title).font(look.ui(12, .medium)).foregroundStyle(look.muted)
            Text("\(count)")
                .font(look.ui(12)).monospacedDigit().foregroundStyle(look.ink)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
                .padding(.leading, -4)
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(minHeight: 40)
    }
}

extension DashboardModel {
    /// Only the background watch has a checked send at the head of the command queue.
    /// Reuse its card without reading any more of the chat or opening a pane.
    func inboxApproval(for agent: DashboardAgent) -> NeedsYouItem? {
        guard page == .overview, layout() == .classic, !showingProjects,
              agent.status == .needsYou, filter.matches(agent.status),
              let target = destination(for: agent),
              inbox.contains(where: { destination(for: $0) == target && $0.status == agent.status }) else { return nil }
        let matches = state.asks.filter { $0.agent.id == agent.id && $0.agent.hostID == agent.hostID }
        guard matches.count == 1, let item = matches.first, item.waits, item.offReason == nil,
              destination(for: item.agent) == target, item.follow != nil,
              let key = item.frontKey, needsYouProjectAllows(key), let approval = item.approval,
              HomeOverviewData.buttons(item, request: HomeOverviewData.request(approval)).contains(where: \.isOn)
        else { return nil }
        return item
    }
}

/// There is one disclosure per live question, whether opened here or from its Timeline mark.
@MainActor @Observable private final class OverviewReviews {
    var expanded = Set<UUID>()
    var reveal: UUID?
    var failure: OverviewFailure?
    var revealFailure: ChatKey?
}

/// The inbox can contain a queued start or a completed turn. Neither can
/// authorize an action on a later failure in the same chat.
struct OverviewFailure: Equatable {
    private enum Source: Equatable {
        case start(AgentsAction, AgentsCall.Visit)
        case turn(AtWorkFailure)
    }
    private let source: Source
    let target: DashboardAgentTarget
    let key: ChatKey
    private let selection: UUID
    private let lead: String?
    private let forward: Int
    private let visit: UUID
    private let parent: DashboardAgentTarget?
    let reason: String
    let time: String

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel) {
        guard model.page == .overview, model.layout() == .classic, !model.showingProjects, !model.isFixture,
              model.artifacts == nil, model.filter.matches(.failed), !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              model.needsYou.projectID == nil || model.needsYou.projectID == agent.project?.id,
              let app = model.registeredApp(), let chat = model.owner?.chat, app.chat === chat,
              let route = model.destination(for: agent), let host = app.hosts[agent.hostID] else { return nil }
        target = route
        key = agent.chatKey
        selection = model.needsYou.failureVisit
        forward = model.forward
        visit = model.overviewVisit
        lead = model.chosenLead
        parent = agent.parentID.flatMap { model.agentTargets[$0] }
        guard agent.parentID == nil || parent != nil else { return nil }
        let at: UInt64
        if let start = model.inboxStarts[agent.chatKey] {
            guard let notice = start.failure, start.target == route, start.inbox?.visit == model.overviewVisit,
                  let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID),
                  let row = held.entries.last(where: { $0.id == notice.noticeID }),
                  case .notice(let value) = row.body, value == notice.notice else { return nil }
            source = .start(start, AgentsCall.Visit(start, link: AgentsLink.of(model), in: model))
            reason = "The agent couldn’t start. Your message is still queued."
            at = row.tsMs
        } else {
            guard let failure = AtWorkFailure(agent, in: model, duringDraw: true) else { return nil }
            source = .turn(failure)
            at = failure.record.lastTurn.completedMs
            // Error messages and notices can contain prompts, paths or credentials.
            if let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID),
               held.lastSeq == failure.record.lastSeq, held.chat == failure.record,
               let row = held.entries.last(where: { if case .turn = $0.body { true } else { false } }),
               case .turn(let turn) = row.body, let end = turn.completed, end.status == .failed {
                if end.limit { reason = "The agent reached its usage limit." }
                else if end.errorCategory == "process_exit" { reason = "The agent exited before finishing." }
                else if end.errorCategory == "agent" { reason = "The agent reported an error." }
                else { reason = "The last turn failed." }
            } else {
                reason = "The last turn failed."
            }
        }
        if let offset = host.verifiedClockOffset, offset.isFinite, at >= DashboardState.knownFrom,
           at >= route.chatCreated, at <= chat.hostNowMs(agent.hostID) {
            time = model.clock(of: Date(timeIntervalSince1970: Double(at) / 1000 - offset))
        } else {
            time = "Time unavailable"
        }
    }

    @MainActor func current(_ agent: DashboardAgent, in model: DashboardModel) -> Bool {
        guard model.acceptsOverviewAction(visit), Self(agent, in: model) == self,
              let (_, drawn, live, _) = model.currentAgent(agent, target: target), drawn == agent, live == agent,
              parent == agent.parentID.flatMap({ model.agentDestinations()[$0] }) else { return false }
        switch source {
        case .turn(let failure): return AtWorkFailure(agent, in: model) == failure && model.inbox.contains(agent)
        case .start(let start, _): return AgentsLink.of(model).inboxRetry(for: agent, in: model) == start
        }
    }
}

/// What waits, as a card: what the agent works on, why it waits or what failed, and since when. A click opens
/// its chat, where the owner answers.
private struct InboxItem: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    @State private var hovering = false
    @Environment(OverviewReviews.self) private var reviews

    var body: some View {
        let failure = agent.status == .needsYou ? nil : OverviewFailure(agent, in: model)
        let showingFailure = failure != nil && reviews.failure == failure
        VStack(alignment: .leading, spacing: 0) {
            openChat(failure, expanded: showingFailure)
            if let failure {
                Button {
                    guard failure.current(agent, in: model) else { return }
                    reviews.failure = showingFailure ? nil : failure
                } label: {
                    Label(showingFailure ? "Hide details" : "Review failure", systemImage: showingFailure ? "chevron.down" : "chevron.right")
                        .font(model.look.ui(DashboardMetrics.bodyFont, .medium))
                        .foregroundStyle(model.look.accent)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Review failure in \(agent.name)")
                .accessibilityValue(showingFailure ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("dashboard.needs.\(agent.id).failure")
                .onKeyPress(.escape) {
                    guard reviews.failure == failure else { return .ignored }
                    reviews.failure = nil
                    return .handled
                }
            }
            if let action = model.inboxStarts[agent.chatKey] {
                AgentsActionButton(model: model, link: AgentsLink.of(model), action: action)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            if agent.lastTurn?.eligibleFailure != nil {
                AgentsSetAside(model: model, agent: agent)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            if let item = model.inboxApproval(for: agent), let visit = item.follow?.visit, let key = item.frontKey {
                let expanded = reviews.expanded.contains(visit)
                Button {
                    guard model.inboxApproval(for: agent)?.follow == item.follow,
                          !model.needsYouAnswer(key).sending else { return }
                    if expanded { reviews.expanded.remove(visit) }
                    else { reviews.expanded.insert(visit) }
                } label: {
                    Label(expanded ? "Hide request" : "Review", systemImage: expanded ? "chevron.down" : "chevron.right")
                        .font(model.look.ui(DashboardMetrics.bodyFont, .medium))
                        .foregroundStyle(model.look.accent)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.needsYouAnswer(key).sending)
                .accessibilityLabel("Review request from \(agent.name)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("dashboard.needs.\(agent.id).review")
                .onDisappear { reviews.expanded.remove(visit) }
                .id(visit)
                if expanded {
                    HomeAgentCard(model: model, item: item) {
                        reviews.expanded.contains(visit) && model.inboxApproval(for: agent)?.follow == item.follow
                    }
                    .notionTokens(model.look.tokens)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("dashboard.needs.\(agent.id).request")
                }
            }
        }
        .dashboardCard(model.look, radius: model.look.innerRadius, lifted: hovering)
        .overlay { DashboardCurveAccent(agent: agent, look: model.look) }
        .onChange(of: failure) { previous, _ in
            if previous != nil && reviews.failure == previous { reviews.failure = nil }
        }
        .onDisappear { if showingFailure && reviews.failure == failure { reviews.failure = nil } }
    }

    private func openChat(_ failure: OverviewFailure?, expanded: Bool) -> some View {
        let look = model.look
        let start = model.inboxStarts[agent.chatKey] != nil
        let failed = agent.status == .failed || start
        let ask = failed ? "\(agent.ask) in \(agent.name)" : "\(agent.ask), in \(agent.name)"
        let detail = start ? (agent.taskIsCode ? "Open the chat" : agent.name) : ask
        return Button { [visit = model.overviewVisit] in
            if let failure, !failure.current(agent, in: model) { return }
            if model.acceptsOverviewAction(visit) { model.openChat(agent) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                DashboardGlyph(icon: .sparkle, size: 14, color: failed ? look.red : look.amber).padding(.top, 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(expanded ? "Stopped in \(agent.name)" : agent.taskIsCode ? agent.name : agent.task)
                        .font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(expanded ? failure?.reason ?? detail : detail)
                        .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.body)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        DashboardGlyph(icon: failed ? .fail : .warn, size: 12, color: failed ? look.red : look.amber, mark: look.onStatus)
                        if expanded, let failure {
                            Text(failure.time)
                            Text("Open chat").foregroundStyle(look.accent)
                        } else if failed {
                            Text(start ? "Couldn’t start" : "Failed")
                        } else if let at = agent.waitsSinceMs {
                            // Card A955c: only when the app knows when the wait began.
                            Text("Waiting for you · \(DashboardModel.span(Double(model.nowMs) / 1000 - Double(at) / 1000))")
                        } else {
                            Text("Waiting for you")
                        }
                    }
                    .font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.ink)
                    .frame(height: 22)
                    .padding(.top, 1)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 9)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dashboard.needs.\(agent.id)")
    }
}

// MARK: - The lanes

private struct Timeline: View {
    @Environment(OverviewTurnHistory.self) private var history
    @ObservedObject var model: DashboardModel
    let turns: [String: DashboardRunningTurn]
    let width: CGFloat

    var body: some View {
        let look = model.look
        let leads = model.shownLeads
        let moments = model.overviewMoments
        let targets = OverviewTurnTarget.targets(leads, in: model)
        let revision = history.revision
        // Card A955c. The agents this view shows, as the Agents block counts them.
        let shown = leads + leads.flatMap { model.subAgents(of: $0) }
        let running = shown.filter { $0.status == .running }.count
        let needs = shown.filter { $0.status == .needsYou }.count
        // The names take 248, or less of a narrow block, as the web's lanes do under 560.
        let names = min(DashboardMetrics.laneNames, max(136, (width - 32) * 0.42))
        let lane = max(60, width - names - 32)
        VStack(alignment: .leading, spacing: 0) {
            let lastHours = Text("Last 3h")
                .font(look.ui(DashboardMetrics.badgeFont, .medium)).foregroundStyle(look.strong)
                .padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                .fixedSize()
            let head = HStack(spacing: 10) {
                DashboardGlyph(icon: .sparkle, size: 14, color: look.accent)
                Text("Timeline").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong).fixedSize()
            }
            ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                head
                if running > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(look.accent).frame(width: 6, height: 6)
                        Text("\(running) running").foregroundStyle(look.muted)
                    }
                }
                if needs > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(look.amber).frame(width: 6, height: 6)
                        Text(DashboardModel.needYou(needs)).foregroundStyle(look.amber)
                    }
                }
                Spacer(minLength: 0)
                lastHours
            }
            HStack(spacing: 10) {
                head
                Spacer(minLength: 0)
                lastHours
            }
            }
            .font(look.ui(DashboardMetrics.bodyFont))
            .padding(.horizontal, 16)
            .frame(minHeight: DashboardMetrics.blockHead)
            .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5) }

            // The hours, from two and a half hours ago to now.
            HStack(spacing: 0) {
                Color.clear.frame(width: names)
                ZStack(alignment: .topLeading) {
                    // A narrow lane names every hour only: the half hours would run into each other.
                    ForEach(Self.ticks.filter { lane >= 360 || $0.label == "now" || !$0.label.contains("30m") }, id: \.label) { tick in
                        let x = lane * tick.at
                        if tick.label == "now" {
                            Text("now").font(look.ui(10.5, .medium)).foregroundStyle(look.strong)
                                .padding(.horizontal, 4).frame(height: 15)
                                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.wash))
                                .fixedSize()
                                .position(x: x - 14, y: 10)
                        } else {
                            Text(tick.label).font(look.ui(11.5)).monospacedDigit().foregroundStyle(look.faint).fixedSize().position(x: x, y: 10)
                        }
                    }
                }
                .frame(width: lane, height: 20)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            VStack(spacing: 0) {
                ForEach(leads) { agent in
                    let target = targets[agent.id]
                    LaneRow(model: model, agent: agent, names: names, lane: lane, turn: turns[agent.id],
                            moment: moments[agent.id] ?? OverviewLaneMoment(agent: agent), target: target, revision: revision)
                    if let target, history.target == target {
                        OverviewHistoryStrip(model: model, agent: agent, target: target, revision: revision, names: names, lane: lane)
                            .id(revision)
                    }
                }
            }
            .padding(.horizontal, 16)

            Text(DashboardOverviewPage.lanesNote)
                .font(look.ui(12.5)).foregroundStyle(look.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 14)
        }
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardOverviewID.timeline)
        .onAppear {
            let next = OverviewTurnTarget.targets(leads, in: model)
            if targets != next { history.refresh(next) }
        }
        .onChange(of: targets) { _, next in history.refresh(next) }
        .onReceive(model.owner?.work?.objectWillChange ?? model.objectWillChange) {
            let next = OverviewTurnTarget.targets(leads, in: model)
            if targets != next { history.refresh(next) }
        }
        .onReceive(model.objectWillChange) {
            if model.needsYou.windowHidden { history.clear() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in history.setBackground(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in history.setBackground(false) }
        .onDisappear { history.clear() }
    }

    /// The marks of the hours, as a share of the lane from three hours ago.
    static let ticks: [(label: String, at: CGFloat)] = [
        ("−2h 30m", 1 / 6), ("−2h", 2 / 6), ("−1h 30m", 3 / 6), ("−1h", 4 / 6), ("−30m", 5 / 6), ("now", 1),
    ]
}

/// A chat's last activity can be newer than the wait or result it reports.
struct OverviewLaneMoment: Equatable {
    let date: Date
    let title: String
    private let failedTurn: DashboardLastTurn?

    init?(agent: DashboardAgent, offset: TimeInterval? = nil, result: DashboardLastTurn? = nil, wait: UInt64? = nil) {
        guard agent.status != .running, let activity = agent.changedMs else { return nil }
        let correction = offset.flatMap { $0.isFinite ? $0 : nil }
        let millis: UInt64
        if correction != nil, agent.status == .needsYou, let wait, wait == agent.waitsSinceMs,
           wait >= DashboardState.knownFrom, wait <= activity {
            millis = wait
            title = "Waiting since"
            failedTurn = nil
        } else if correction != nil, let result, result == agent.lastTurn, !result.setAside,
                  result.outcome.completedMs >= DashboardState.knownFrom, result.outcome.completedMs <= activity,
                  (agent.status == .done && result.outcome.status == .completed) ||
                  (agent.status == .failed && result.outcome.status == .failed) {
            millis = result.outcome.completedMs
            title = agent.status == .done ? "Finished at" : "Failed at"
            failedTurn = agent.status == .failed ? result : nil
        } else {
            millis = activity
            title = "Last change"
            failedTurn = nil
        }
        let seconds = Double(millis) / 1000
        date = Date(timeIntervalSince1970: seconds - (correction ?? 0))
    }

    /// A queued start can occupy the inbox row for a previously failed turn.
    @MainActor private func marksFailure(_ agent: DashboardAgent, in model: DashboardModel) -> Bool {
        guard let failedTurn, failedTurn == agent.lastTurn, agent.parentID == nil,
              model.overviewMoments[agent.id] == self, model.inboxStarts[agent.chatKey] == nil else { return false }
        return model.inbox.filter { $0.chatKey == agent.chatKey } == [agent]
    }

    @MainActor func failure(for agent: DashboardAgent, in model: DashboardModel) -> OverviewFailure? {
        marksFailure(agent, in: model) ? OverviewFailure(agent, in: model) : nil
    }

    @MainActor func canReveal(_ failure: OverviewFailure, for agent: DashboardAgent, in model: DashboardModel,
                              lane: CGFloat, visible: Bool) -> Bool {
        guard visible, marksFailure(agent, in: model), position(in: model, lane: lane) != nil,
              model.shownLeads.contains(agent),
              let board = model.owner?.dashboard, board.view.window === board.presentationWindow,
              failure.current(agent, in: model) else { return false }
        return Self.readings([agent], in: model)[agent.id] == self
    }

    @MainActor func position(in model: DashboardModel, lane: CGFloat) -> (x: CGFloat, label: String, atEnd: Bool)? {
        let start = Double(model.spanStartMs)
        let now = Double(model.nowMs)
        let at = date.timeIntervalSince1970 * 1000
        guard now > start, at >= start, at <= now + 60_000 else { return nil }
        let x = CGFloat((min(at, now) - start) / (now - start)) * lane
        return (x, "\(title) \(model.clock(of: date))", x > lane * 0.6)
    }

    /// Check the current connection and reports once for all visible rows.
    @MainActor static func readings(_ agents: [DashboardAgent], in model: DashboardModel) -> [String: Self] {
        let passive = agents.filter { $0.status != .running }
        guard !passive.isEmpty, let app = model.registeredApp(), model.owner?.chat === app.chat else { return [:] }
        let hosts = app.chat.hosts()
        let targets = DashboardAgentTarget.targets(hosts, chat: app.chat, fixture: false)
        let outcomes = passive.contains { $0.lastTurn != nil } ? DashboardLastTurn.read(hosts, chat: app.chat) : [:]
        let groups = Dictionary(grouping: passive, by: \.hostID)
        var readings: [String: Self] = [:]
        for fact in app.machineFacts {
            guard let listed = groups[fact.id], let host = DashboardMachinesSource.readyHost(fact, in: app),
                  let offset = host.verifiedClockOffset, offset.isFinite, host.state.epoch != nil else { continue }
            let records = Dictionary(grouping: host.work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for agent in listed {
                guard let target = model.destination(for: agent), targets[agent.id] == target,
                      target.connection == ObjectIdentifier(host.connection),
                      let space = spaces[agent.workspaceID]?.first, space.createdMs > 0,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                      let chat = records[agent.id]?.first, target.matches(chat), chat.createdMs >= space.createdMs,
                      chat.activeMs == agent.changedMs, !app.chat.isBehind(ofChat: agent.id, onHost: fact.id) else { continue }
                var wait: UInt64?
                if agent.status == .needsYou, chat.state == .requiresAction, chat.pendingApprovals > 0,
                   let state = NeedsYouItem.heldState(target.shown, in: app.chat), target.matches(state.chat),
                   state.lastSeq == chat.lastSeq, state.sessionState == .requiresAction,
                   let entry = FeedWait.pending(in: state)?.entry, entry.tsMs >= chat.createdMs {
                    wait = entry.tsMs
                }
                readings[agent.id] = Self(agent: agent, offset: offset, result: outcomes[agent.id], wait: wait)
            }
        }
        return readings
    }
}

/// A lead's lane marks current work, a recorded event or the last reported activity.
private struct LaneRow: View {
    @Environment(OverviewReviews.self) private var reviews
    @State private var visible = false
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let names: CGFloat
    let lane: CGFloat
    let turn: DashboardRunningTurn?
    let moment: OverviewLaneMoment?
    let target: OverviewTurnTarget?
    let revision: UUID

    var body: some View {
        let look = model.look
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                if names >= DashboardMetrics.laneNames { DashboardAgentMark(id: agent.id, look: look) }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(agent.name).font(look.ui(13.5, .medium)).foregroundStyle(look.strong).lineLimit(1).truncationMode(.tail)
                        if agent.status != .running && agent.status != .done {
                            let tone = look.tone(agent.status)
                            Text(agent.status.word).font(look.ui(11.5)).foregroundStyle(tone.text).lineLimit(1)
                                .padding(.horizontal, 5).frame(height: 18)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tone.wash))
                                .fixedSize()
                        }
                    }
                    HStack(spacing: 0) {
                        Text(agent.taskIsCode ? agent.model : agent.task)
                            .font(look.ui(12)).foregroundStyle(look.muted).lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !model.isFixture {
                            OverviewHistoryButton(model: model, agent: agent, target: target, revision: revision)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DashboardOpenAgent(model: model, agent: agent)
            }
            .frame(width: names, alignment: .leading)
            ZStack(alignment: .leading) {
                ForEach(Array(Timeline.ticks.enumerated()), id: \.offset) { _, tick in
                    Path { path in
                        path.move(to: CGPoint(x: lane * tick.at, y: 0))
                        path.addLine(to: CGPoint(x: lane * tick.at, y: DashboardMetrics.laneRow))
                    }
                    .stroke(look.line, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                if let mark = mark() {
                    let tone = look.tone(agent.status)
                    let pill = Group {
                        if !model.isFixture, let item = model.inboxApproval(for: agent),
                           let follow = item.follow, let key = item.frontKey, !model.needsYouAnswer(key).sending {
                            review(follow, label: mark.label)
                        } else if let moment, let failure = moment.failure(for: agent, in: model) {
                            reviewButton(mark.label, failure: true) {
                                guard moment.canReveal(failure, for: agent, in: model, lane: lane, visible: visible) else { return }
                                reviews.failure = failure
                                reviews.revealFailure = failure.key
                            }
                            .focusable()
                        } else {
                            HStack(spacing: 6) {
                                if agent.status == .running { DashboardGlyph(icon: .spinner, size: 12, color: tone.text, line: 1.5) }
                                Text(mark.label).font(look.ui(12.5)).monospacedDigit().foregroundStyle(agent.status == .idle ? look.body : tone.text).lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: DashboardMetrics.laneMark)
                            .fixedSize()
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(agent.status == .idle ? look.wash : tone.wash))
                    .overlay(alignment: mark.atEnd ? .trailing : .leading) {
                        Rectangle().fill(agent.status == .idle ? look.muted : tone.text).frame(width: 2).padding(.vertical, 4)
                    }
                    // Its edge at its time: the right edge late in the lane, else the left one.
                    if mark.atEnd {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            pill
                        }
                        .frame(width: mark.x, alignment: .trailing)
                    } else {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: mark.x)
                            pill
                            Spacer(minLength: 0)
                        }
                        .frame(width: lane, alignment: .leading)
                    }
                }
            }
            .frame(width: lane, height: DashboardMetrics.laneRow, alignment: .leading)
            .overlay(alignment: .bottomTrailing) {
                if let turn {
                    let start = turn.measured.addingTimeInterval(-DashboardMetrics.laneSpan)
                    Capsule()
                        .fill(look.tone(.running).text)
                        .frame(width: lane * turn.fraction(from: start, to: turn.measured), height: 3)
                        .padding(.bottom, 3)
                        .accessibilityLabel(Text(verbatim: turn.label))
                        .accessibilityIdentifier("overview.turn." + agent.id)
                        .help(turn.label)
                }
            }
            .clipped()
        }
        .frame(height: DashboardMetrics.laneRow)
        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5).padding(.leading, names) }
    }

    private func review(_ follow: NeedsYouFollow, label: String) -> some View {
        let keys = OverviewLeadKeys(agent, in: model)
        return reviewButton(label, failure: false) {
            guard mark() != nil, moment == (model.overviewMoments[agent.id] ?? OverviewLaneMoment(agent: agent)),
                  keys.canReview(follow, visible: visible) else { return }
            reviews.expanded.insert(follow.visit)
            reviews.reveal = follow.visit
        }
    }

    private func reviewButton(_ label: String, failure: Bool, action: @escaping () -> Void) -> some View {
        let look = model.look
        return Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Text("Review · \(label)").fixedSize()
                Text("Review").fixedSize()
                Image(systemName: failure ? "exclamationmark.triangle" : "hand.raised")
            }
            .font(look.ui(12.5, .medium)).monospacedDigit()
            .foregroundStyle(look.tone(agent.status).text)
            .padding(.horizontal, 8)
            .frame(height: DashboardMetrics.laneMark)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier((failure ? "overview.failure." : "overview.review.") + agent.id)
        .accessibilityLabel(failure ? "Review failure in \(agent.name) · \(label)" : "Review request from \(agent.name) · \(label)")
        .help(failure ? "Review failure in Needs you · \(label)" : "Review request in Needs you · \(label)")
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    /// Where the mark goes, its words, and whether it ends at its time (late in the lane) or starts there.
    private func mark() -> (x: CGFloat, label: String, atEnd: Bool)? {
        if agent.status == .running { return (lane, turn?.elapsed ?? "Working now", true) }
        return moment?.position(in: model, lane: lane)
    }
}
