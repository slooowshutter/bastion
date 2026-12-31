import BastionKit
import SwiftUI

// Card A3004 (CONTRACTS-30.md 10.5 rules 2 to 6). The plan in front, in the
// right pane: its state and title with the owner's yes (Start, or "Yes, go
// on", the only filled button of the page) and "Stop the plan"; under them
// why Start is off, or what only one lane waits for; a host's refusal in its
// own words; "Chief changed the plan" above the graph of a running plan that
// waits for a yes; the graph, which scrolls sideways when it is wider than
// the pane; then the items that are not tasks, with the field of an answer,
// and the cost line.

/// The lengths of the plan in front.
enum PlanFrontMetrics {
    static let inset: CGFloat = 20
    static let top: CGFloat = 20
    static let bottom: CGFloat = 28
    static let section: CGFloat = 20
    /// Around the graph, inside its canvas.
    static let canvasPad: CGFloat = 10
    static let dotStep: CGFloat = 16
    static let buttonHeight: CGFloat = 30

    /// The room of the graph in a pane `width` wide.
    static func graphWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - 2 * inset - 2 * canvasPad)
    }
}

/// The plan in front, as wide as its pane.
struct PlanFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let row: DashboardPlanRow
    /// The pane's width.
    let width: CGFloat
    /// Where the graph's canvas is in the scroll of the pane: above its top, the heads of the lanes stay there.
    @State private var graphTop: CGFloat = 0
    /// Where the graph is in its sideways scroll.
    @State private var graphFrame: CGRect = .zero

    var body: some View {
        let look = model.look
        let plan = row.plan
        let layout = PlanLayout(plan)
        let session = MacChiefWork.session(row.id.hostID, thread: plan.threadID, app: model.registeredApp()) {
            [weak model, weak plans, key = row.id] in
            model?.page == .plans && plans?.front?.id == key
        }
        let context = PlanContext(key: row.id, plan: plan, plans: plans, look: look, host: plans.host(row.id.hostID), session: session)
        let laneWidth = PlanGraphMetrics.laneWidth(in: PlanFrontMetrics.graphWidth(width), lanes: layout.columns.count)
        VStack(alignment: .leading, spacing: 0) {
            PlanFrontHead(model: model, plans: plans, context: context, layout: layout)
            if plan.requiresWorkerReports {
                ReportedPlanControls(plan: plan, session: session)
                    .id(session?.id)
                    .padding(.top, PlanFrontMetrics.section)
                    .foregroundStyle(look.body)
                    .tint(look.accent)
            }
            if PlanWords.waitsForYes(plan) {
                PlanChangedLine(model: model, plan: plan).padding(.top, PlanFrontMetrics.section)
            }
            if layout.columns.isEmpty {
                Text("This plan has no lane.").font(look.ui(13)).foregroundStyle(look.soft).padding(.top, PlanFrontMetrics.section)
            } else {
                let canvas = max(0, width - 2 * PlanFrontMetrics.inset)
                ScrollView(.horizontal, showsIndicators: true) {
                    PlanGraphView(context: context, layout: layout, laneWidth: laneWidth, stick: max(0, -graphTop - PlanFrontMetrics.canvasPad))
                        .padding(PlanFrontMetrics.canvasPad)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlanID.graphSpace)) } action: { graphFrame = $0 }
                        // A graph narrower than its canvas sits in its middle.
                        .frame(minWidth: canvas)
                }
                .coordinateSpace(.named(PlanID.graphSpace))
                .fixedSize(horizontal: false, vertical: true)
                .overlay { PlanEdgeFades(look: look, more: PlanEdgeFades.more(graphFrame, canvas: canvas)) }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(PlanID.paneSpace)).minY } action: { graphTop = $0 }
                .background(PlanCanvas(look: look))
                .clipShape(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                .padding(.top, PlanFrontMetrics.section)
                .accessibilityIdentifier(PlanID.graphScroll)
            }
            if !layout.notTasks.isEmpty {
                PlanNotTasks(model: model, plans: plans, context: context, layout: layout).padding(.top, PlanFrontMetrics.section + 4)
            }
            if !plan.cost.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 11, weight: .medium)).foregroundStyle(look.muted)
                    Text(plan.cost).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .font(look.ui(12.5)).foregroundStyle(look.soft)
                .padding(.top, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
                .padding(.top, PlanFrontMetrics.section)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(PlanID.cost)
            }
        }
        .padding(.horizontal, PlanFrontMetrics.inset)
        .padding(.top, PlanFrontMetrics.top)
        .padding(.bottom, PlanFrontMetrics.bottom)
        .frame(width: max(0, width), alignment: .leading)
        .sheet(item: $plans.stopReview) { review in
            ChiefStopReview(session: review.session, plan: review.plan, laneID: review.laneID ?? "", stop: {
                guard plans.stopReview?.id == review.id, plans.front?.id == review.key else { return }
                plans.stopReview = nil
                plans.stopConfirmed(review.key, laneID: review.laneID)
            }, close: { plans.stopReview = nil })
            .frame(width: 440, height: 360)
        }
        .onAppear { plans.frontShown(row.id) }
        .onChange(of: row.id) { _, key in plans.frontShown(key) }
    }
}

/// The state and the title of the plan, its buttons, and the line under them.
private struct PlanFrontHead: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let context: PlanContext
    let layout: PlanLayout

    var body: some View {
        let look = model.look
        let plan = context.plan
        let key = context.key
        let yes = plan.requiresWorkerReports ? nil : PlanWords.yes(plan)
        let hostName = context.host?.chip.name ?? "This Mac"
        let off = yes == nil ? nil : PlanPageWords.startOff(plan, hostName: hostName, ready: plans.isReady(key.hostID))
        let starting = plans.isSending(key, PlanAction.start)
        let stopping = plans.isSending(key, PlanAction.stop(nil))
        let word = PlanWords.waitsForYes(plan) ? PlanWord(PlanPageWords.waitsForYes, .needsYou) : PlanWords.word(plan.state)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        PlanStateGlyph(tone: word.tone, isWaiting: plan.state == .proposed, color: PlanToneColors.of(word.tone, look).text, size: 12)
                        Text(PlanPageWords.meta(plan, in: model)).lineLimit(1).truncationMode(.tail)
                    }
                    .font(look.ui(12.5)).foregroundStyle(look.soft)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(PlanID.meta)
                    Text(plan.title.isEmpty ? "A plan of Chief" : plan.title)
                        .font(look.ui(18, .medium)).foregroundStyle(look.strong)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier(PlanID.title)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if plan.state == .running {
                        PlanButton(
                            title: stopping ? PlanPageWords.stopping : PlanPageWords.stopPlan, glyph: "stop.circle", look: look, style: .plain,
                            isOn: !stopping && plans.isReady(key.hostID), id: PlanID.stopPlan
                        ) { plans.stop(key) }
                        .help("Stop every lane: the turns that run are interrupted, and the workspaces stay")
                    }
                    if let yes {
                        PlanButton(
                            title: starting ? PlanPageWords.starting : yes, glyph: nil, look: look, style: .solid, isOn: off == nil && !starting,
                            id: PlanID.start
                        ) { plans.start(key) }
                        .help(yes == PlanWords.start ? "Start the plan: your yes for every lane, its pushes and its PRs" : "Say yes to this version of the plan")
                    }
                }
                .padding(.top, 14)
            }
            if yes != nil {
                let lines = off.map { [$0] } ?? PlanPageWords.waitLines(layout)
                if !lines.isEmpty {
                    VStack(alignment: .trailing, spacing: 3) {
                        ForEach(lines, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(off == nil ? look.amber : look.muted).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                                Text(line)
                            }
                        }
                    }
                    .font(look.ui(12)).foregroundStyle(off == nil ? look.amber : look.soft)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(lines.joined(separator: ". "))
                    .accessibilityIdentifier(PlanID.startLine)
                }
            }
        }
    }
}

/// "Chief changed the plan": above the graph of a running plan that waits for the owner's yes to a change.
private struct PlanChangedLine: View {
    @ObservedObject var model: DashboardModel
    let plan: BNPlan

    var body: some View {
        let look = model.look
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(look.amber)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(DashboardLook.amber, alpha: 0.16)))
            VStack(alignment: .leading, spacing: 2) {
                Text(PlanWords.changedLine).font(look.ui(13, .medium)).foregroundStyle(look.strong)
                Text(PlanPageWords.changed(plan, in: model)).font(look.ui(12.5)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous).fill(Color(DashboardLook.amber, alpha: 0.07)))
        .overlay(RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous).strokeBorder(Color(DashboardLook.amber, alpha: 0.32), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(PlanID.changed)
    }
}

/// The graph: the bands, the boxes, the arrows drawn from where the boxes are, and over them the heads, which stay
/// at the top of the pane while the boxes scroll under them.
struct PlanGraphView: View {
    let context: PlanContext
    let layout: PlanLayout
    let laneWidth: CGFloat
    /// How far the pane scrolled past the top of the graph.
    var stick: CGFloat = 0

    var body: some View {
        let look = context.look
        let lanes = Dictionary(layout.columns.map { ($0.lane.laneID, $0.lane) }, uniquingKeysWith: { first, _ in first })
        let columns = Array(layout.columns.enumerated())
        PlanGraphLayout(plan: layout, laneWidth: laneWidth, stick: stick) {
            ForEach(columns, id: \.offset) { index, column in
                if PlanWords.waitsForYes(column.lane, of: context.plan) {
                    PlanBand(look: look).layoutValue(key: PlanGraphPartKey.self, value: .band(index))
                }
            }
            ForEach(layout.columns.flatMap(\.boxes)) { box in
                PlanBoxView(context: context, box: box, lane: lanes[box.laneID] ?? BNPlanLane())
                    .anchorPreference(key: PlanBoxAnchors.self, value: .bounds) { [box.id: $0] }
                    .layoutValue(key: PlanGraphPartKey.self, value: .box(box.id))
            }
            ForEach(columns, id: \.offset) { index, column in
                PlanLaneHead(context: context, column: column, stuck: stick > 0).layoutValue(key: PlanGraphPartKey.self, value: .head(index))
            }
        }
        .backgroundPreferenceValue(PlanBoxAnchors.self) { anchors in
            // Behind the parts: an arrow ends at the edge of a box, and a head that stays at the top covers the arrows
            // that scroll under it.
            PlanArrows(arrows: layout.arrows, anchors: anchors, color: Color(look.tokens.text, alpha: 0.34))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PlanID.graph)
    }
}

/// At an edge of the canvas past which the graph goes on, its fill fading in: the lanes there are a scroll away.
private struct PlanEdgeFades: View {
    let look: DashboardLook
    let more: (leading: Bool, trailing: Bool)

    /// Which edges have more of the graph beyond them.
    static func more(_ graph: CGRect, canvas: CGFloat) -> (leading: Bool, trailing: Bool) {
        (graph.minX < -1, graph.width > 0 && graph.maxX > canvas + 1)
    }

    var body: some View {
        let fill = PlanCanvas.fill(look)
        HStack(spacing: 0) {
            LinearGradient(colors: [fill, fill.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 36).opacity(more.leading ? 1 : 0)
            Spacer(minLength: 0)
            LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: .trailing)
                .frame(width: 36).opacity(more.trailing ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The canvas under the graph: the sheet, with a faint grid of dots (GitHub's run graph).
struct PlanCanvas: View {
    let look: DashboardLook

    var body: some View {
        Canvas { context, size in
            let step = PlanFrontMetrics.dotStep
            let dot = Path(ellipseIn: CGRect(x: -0.75, y: -0.75, width: 1.5, height: 1.5))
            var y = step / 2
            while y < size.height {
                var x = step / 2
                while x < size.width {
                    context.fill(dot.offsetBy(dx: x, dy: y), with: .color(Color(look.tokens.text, alpha: 0.07)))
                    x += step
                }
                y += step
            }
        }
        .background(Self.fill(look))
        .accessibilityHidden(true)
    }

    /// The canvas's own fill, without its dots: what a head that stays at the top lies on.
    static func fill(_ look: DashboardLook) -> Color {
        DashboardLook.mix(look.tokens.sheet, 0.6, look.tokens.window)
    }
}

/// Under the graph: each item that is not a task with where it went and the owner's words; a question for the owner
/// with the field of its answer.
private struct PlanNotTasks: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let context: PlanContext
    let layout: PlanLayout

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(PlanPageWords.notTasks).font(look.ui(13, .medium)).foregroundStyle(look.strong)
                Text("\(layout.notTasks.count)").font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft)
            }
            ForEach(layout.notTasks) { item in
                PlanNotTaskRow(model: model, plans: plans, context: context, item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PlanID.notTasks)
    }
}

private struct PlanNotTaskRow: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var plans: DashboardPlans
    let context: PlanContext
    let item: PlanLayout.NotTask
    @FocusState private var focused: Bool

    var body: some View {
        let look = model.look
        let said = item.item.said.trimmingCharacters(in: .whitespacesAndNewlines)
        let asks = item.item.kind == .questionForOwner
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: Self.glyph(item.item.kind))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(asks && item.item.answer.isEmpty ? look.amber : look.muted)
                    .frame(width: 14)
                Text(item.text).font(look.ui(13)).foregroundStyle(look.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(PlanID.notTask(item.id))
            if !said.isEmpty {
                Text("“\(said)”").font(look.ui(12)).italic().foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 23)
            }
            if asks, !item.item.answer.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    DashboardGlyph(icon: .done, size: 11, color: look.green, line: 1.6)
                    Text("Your answer: \(item.item.answer)").fixedSize(horizontal: false, vertical: true)
                }
                .font(look.ui(12.5)).foregroundStyle(look.body)
                .padding(.leading, 23)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(PlanID.answered(item.id))
            } else if asks, ChiefState.isOpen(context.plan) {
                field(look).padding(.leading, 23).padding(.top, 3)
            }
        }
        .onChange(of: plans.focusAnswer) { _, number in
            guard number == item.id else { return }
            focused = true
            plans.focusAnswer = nil
        }
    }

    private func field(_ look: DashboardLook) -> some View {
        let draft = PlanAction.draft(context.key, item.id, plan: context.plan)
        let text = Binding<String>(get: { plans.drafts[draft] ?? "" }, set: { plans.drafts[draft] = $0 })
        let sending = plans.isSending(context.key, PlanAction.answer(item.id))
        let empty = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(look.ui(13)).foregroundStyle(look.strong)
                .focused($focused)
                .onSubmit { plans.answer(context.key, number: item.id, context: context) }
                .id(draft)
                .disabled(sending)
                .background(alignment: .leading) {
                    // The field's own placeholder takes no color of the theme.
                    if text.wrappedValue.isEmpty {
                        Text(PlanPageWords.answerPlaceholder).font(look.ui(13)).foregroundStyle(look.faint).allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: PlanFrontMetrics.buttonHeight)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(look.wash))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(focused ? Color(look.tokens.accent, alpha: 0.6) : look.hairline, lineWidth: focused ? 1 : 0.5))
                .frame(maxWidth: 420)
                .accessibilityLabel("Your answer to \(item.id)")
                .accessibilityIdentifier(PlanID.answerField(item.id))
            PlanButton(title: PlanPageWords.send, glyph: nil, look: look, style: .soft, isOn: !empty && !sending && (!context.plan.requiresWorkerReports || context.session != nil), id: PlanID.answerSend(item.id)) {
                plans.answer(context.key, number: item.id, context: context)
            }
        }
    }

    static func glyph(_ kind: BNPlanItemKind) -> String {
        switch kind {
        case .idea: "lightbulb"
        case .questionToChief: "checkmark.bubble"
        case .questionForOwner: "questionmark.bubble"
        default: "exclamationmark.bubble"
        }
    }
}

/// A button of the page, 30 high (the buttons of "Needs you"): the light pill of the yes, a soft one, or a plain
/// word on the card.
struct PlanButton: View {
    enum Style { case solid, soft, plain }

    let title: String
    let glyph: String?
    let look: DashboardLook
    let style: Style
    let isOn: Bool
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let fill: Color =
            switch style {
            case .solid: hovering && isOn ? look.strong : look.ink
            case .soft: hovering && isOn ? Color(look.tokens.text, alpha: 0.12) : look.wash
            case .plain: hovering && isOn ? look.tint : look.card
            }
        Button(action: action) {
            HStack(spacing: 5) {
                if let glyph { Image(systemName: glyph).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(look.ui(13, .medium)).lineLimit(1)
            }
            .foregroundStyle(style == .solid ? DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet) : look.strong)
            .padding(.horizontal, style == .solid ? 16 : 12)
            .frame(height: PlanFrontMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(style == .plain ? (hovering && isOn ? look.hairlineStrong : look.hairline) : Color.clear, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : Theme.Chat.approvalOffOpacity)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}
