import BastionKit
import SwiftUI

// Card A3004 (CONTRACTS-30.md 10.5 rules 2, 4 and 5). The parts of the graph:
// the head of a lane, the band that marks a lane that waits for the owner's
// yes, and the three kinds of box. A task's box: its number, title and size,
// under it the project, the agent and the model, and the tone and the label of
// its state. A queue: one box with its tasks inside, in order. A step: a
// dashed box with the same corner. Each box is one element that an assistive
// app reads ("task 4, Start a workspace, size M, running"); a click opens its
// workspace, its PR or its item; it pulses once when its state changes while
// the plan runs, and not at all with less motion.

/// What the boxes of one plan share: the plan, its host's names, and the page's store.
@MainActor
struct PlanContext {
    let key: DashboardRowKey
    let plan: BNPlan
    let plans: DashboardPlans
    let look: DashboardLook
    /// The host's projects and agents, for their names.
    let host: WorkHost?
    var session: ChiefWorkSession?

    var isProposed: Bool { plan.state == .proposed }
    var isRunning: Bool { plan.state == .running }

    func project(_ projectID: String) -> String {
        host?.work.projects.first { $0.projectID == projectID }?.name ?? ""
    }

    var agents: [BNAgent] { host?.work.agents ?? [] }

    /// "Bastion · Claude Code · Opus 5.5" for a task of `lane`.
    func taskMeta(_ lane: BNPlanLane) -> String {
        PlanPageWords.taskMeta(
            project: project(lane.projectID), agent: AgentKinds.name(ofAgent: lane.agent, in: agents),
            model: plans.modelName(lane.model, agent: lane.agent, host: key.hostID))
    }
}

/// The colors of a tone: its words, its wash, and the ring of a box that shows it.
struct PlanToneColors {
    let text: Color
    let wash: Color
    /// The outline of a box in this tone; `nil`: the card's hairline.
    let ring: Color?

    /// In review is purple, as Home tags a workspace in review (`NotionTone.purple`); the others are the
    /// Dashboard's.
    static func of(_ tone: PlanTone, _ look: DashboardLook) -> PlanToneColors {
        switch tone {
        case .quiet: PlanToneColors(text: look.body, wash: look.wash, ring: nil)
        case .working: PlanToneColors(text: look.accent, wash: look.accentWash, ring: Color(look.tokens.accent, alpha: 0.55))
        case .needsYou: PlanToneColors(text: look.amber, wash: Color(DashboardLook.amber, alpha: 0.16), ring: Color(DashboardLook.amber, alpha: 0.6))
        case .inReview:
            PlanToneColors(text: NotionTone.purple.dot.color, wash: Color(NotionTone.purple.dot.rgb, alpha: 0.16), ring: nil)
        case .done: PlanToneColors(text: look.green, wash: Color(DashboardLook.green, alpha: 0.14), ring: nil)
        case .failed: PlanToneColors(text: look.red, wash: Color(DashboardLook.red, alpha: 0.15), ring: Color(DashboardLook.red, alpha: 0.6))
        }
    }
}

/// The mark of a state: a turning arc while it works, a person while it waits for the owner, the PR's mark in
/// review, a tick once done, a warning when it failed; a clock while it waits its turn, a bar when it will not run.
struct PlanStateGlyph: View {
    let tone: PlanTone
    /// A quiet state that will come: waiting, not dropped, off or stopped.
    let isWaiting: Bool
    let color: Color
    var size: CGFloat = 12

    var body: some View {
        Group {
            switch tone {
            case .working: DashboardGlyph(icon: .spinner, size: size, color: color, line: 1.5)
            case .needsYou: DashboardGlyph(icon: .person, size: size, color: color, line: 1.5)
            case .inReview:
                Image(systemName: "arrow.triangle.pull").font(.system(size: size - 2.5, weight: .semibold)).foregroundStyle(color)
                    .frame(width: size, height: size)
            case .done: DashboardGlyph(icon: .done, size: size, color: color, line: 1.6)
            case .failed: DashboardGlyph(icon: .alert, size: size, color: color, line: 1.5)
            case .quiet:
                if isWaiting {
                    DashboardGlyph(icon: .clock, size: size, color: color, line: 1.4)
                } else {
                    Image(systemName: "minus.circle").font(.system(size: size - 1.5, weight: .medium)).foregroundStyle(color)
                        .frame(width: size, height: size)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The badge of a state: its mark and its label on its wash (the Dashboard's `DashboardBadge`, in the tones of a plan).
struct PlanStatePill: View {
    let word: PlanWord
    let isWaiting: Bool
    let look: DashboardLook

    var body: some View {
        let colors = PlanToneColors.of(word.tone, look)
        HStack(spacing: 5) {
            PlanStateGlyph(tone: word.tone, isWaiting: isWaiting, color: colors.text)
            Text(word.label).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(colors.text).lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 7)
        .frame(height: DashboardMetrics.badgeHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(colors.wash))
        .fixedSize()
    }
}

/// The size of a task: "S", "M" or "L" on a small wash.
private struct PlanSize: View {
    let size: String
    let look: DashboardLook

    var body: some View {
        if !size.isEmpty {
            Text(size)
                .font(look.ui(11, .semibold)).foregroundStyle(look.soft)
                .frame(minWidth: 18, minHeight: 18)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
                .help("Size \(size)")
        }
    }
}

/// The number of a task: the items it comes from ("4", or "4, 5").
private struct PlanNumber: View {
    let number: String
    let look: DashboardLook

    var body: some View {
        Text(number)
            .font(look.ui(11.5, .medium)).monospacedDigit().foregroundStyle(look.soft)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 18)
            .background(Capsule(style: .continuous).fill(look.wash))
            .fixedSize()
    }
}

/// "waits for your answer to 9", in the color of what waits for the owner.
private struct PlanWaitsLine: View {
    let text: String
    let look: DashboardLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(look.amber).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(look.ui(12)).foregroundStyle(look.amber)
    }
}

// MARK: - The head of a lane

/// Over each lane: its title and state, its project and its PR, Stop while it runs, then its `why` and its
/// `waits` (10.5 rule 5), and a bar in the tone of its state.
struct PlanLaneHead: View {
    let context: PlanContext
    let column: PlanLayout.Column
    /// It stays at the top of the pane, over the boxes that scroll under it: it takes the canvas's fill.
    var stuck = false

    var body: some View {
        let look = context.look
        let lane = column.lane
        let word = PlanWords.word(lane.state)
        let colors = PlanToneColors.of(word.tone, look)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Text(lane.title.isEmpty ? "Lane" : lane.title)
                    .font(look.ui(13.5, .semibold)).foregroundStyle(look.strong)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlanStatePill(word: word, isWaiting: lane.state == .waiting || lane.state == .unspecified, look: look)
            }
            HStack(alignment: .center, spacing: 8) {
                Text(PlanPageWords.laneMeta(lane, project: context.project(lane.projectID)))
                    .font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if context.isRunning, !Self.ended(lane.state) { stop(look, lane) }
            }
            .frame(minHeight: 22)
            .padding(.top, 3)
            if !lane.why.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
                    Text(lane.why).fixedSize(horizontal: false, vertical: true)
                }
                .font(look.ui(12)).foregroundStyle(look.soft)
                .padding(.top, 5)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(PlanID.why(lane.laneID))
            }
            if !lane.waits.isEmpty {
                Group {
                    if lane.state == .needsYou || PlanWords.waitsForYes(lane, of: context.plan) {
                        PlanWaitsLine(text: lane.waits, look: look)
                    } else {
                        Text(lane.waits).font(look.ui(12)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 5)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(PlanID.waits(lane.laneID))
            }
            if lane.state == .failed, !lane.problem.isEmpty {
                Text(lane.problem)
                    .font(look.ui(12)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                    .accessibilityIdentifier(PlanID.problem(lane.laneID))
            }
            Spacer(minLength: 0)
            Capsule().fill(word.tone == .quiet ? look.hairlineStrong : colors.text.opacity(0.75)).frame(height: 2).padding(.top, 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if stuck {
                PlanCanvas.fill(look)
                    .padding(.horizontal, -PlanGraphMetrics.laneGap / 2)
                    .padding(.top, -PlanGraphMetrics.inset)
                    .padding(.bottom, -6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PlanPageWords.spoken(lane: lane))
        .accessibilityIdentifier(PlanID.head(lane.laneID))
    }

    private func stop(_ look: DashboardLook, _ lane: BNPlanLane) -> some View {
        let sending = context.plans.isSending(context.key, PlanAction.stop(lane.laneID))
        return PlanQuietButton(
            title: sending ? PlanPageWords.stopping : PlanPageWords.stop, glyph: "stop.circle", look: look, isOn: !sending,
            help: "Stop this lane: its turn is interrupted, and its workspace stays", id: PlanID.stopLane(lane.laneID)
        ) { context.plans.stop(context.key, laneID: lane.laneID) }
    }

    /// MERGED, FAILED, STOPPED or DROPPED: nothing to stop.
    static func ended(_ state: BNPlanLaneState) -> Bool {
        switch state {
        case .merged, .failed, .stopped, .dropped: true
        default: false
        }
    }
}

/// Behind a lane that waits for the owner's yes to a change (10.5 rule 4): a faint wash with a dashed edge.
struct PlanBand: View {
    let look: DashboardLook

    var body: some View {
        RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous)
            .fill(Color(DashboardLook.amber, alpha: 0.05))
            .overlay(
                RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous)
                    .strokeBorder(Color(DashboardLook.amber, alpha: 0.42), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .accessibilityHidden(true)
    }
}

// MARK: - The boxes

/// One box of the graph, of any kind.
struct PlanBoxView: View {
    let context: PlanContext
    let box: PlanLayout.Box
    let lane: BNPlanLane

    var body: some View {
        let target = PlanOpen.of(box, lane: lane, plan: context.plan)
        switch box.kind {
        case .task(let line):
            PlanBoxShell(
                context: context, box: box, target: target, state: "\(line.task.state.rawValue)", spoken: PlanPageWords.spoken(line),
                tone: PlanWords.word(line.task.state).tone
            ) {
                PlanTaskContent(context: context, line: line, lane: lane)
            }
        case .queue(let lines):
            PlanBoxShell(
                context: context, box: box, target: target, state: lines.map { "\($0.task.state.rawValue)" }.joined(separator: ","),
                spoken: PlanPageWords.spoken(queue: lines), tone: Self.tone(of: lines)
            ) {
                PlanQueueContent(context: context, lines: lines, lane: lane)
            }
        case .step(let step):
            let title = PlanPageWords.stepTitle(step, agents: context.agents)
            PlanBoxShell(
                context: context, box: box, target: target, state: "\(step.state.rawValue)", spoken: PlanPageWords.spoken(step: step, title: title),
                tone: PlanWords.word(step).tone
            ) {
                PlanStepContent(context: context, step: step, title: title, laneID: lane.laneID)
            }
        }
    }

    /// The ring of a queue: failed when a task failed, working while one runs, done once every task that was not
    /// dropped is done, else quiet.
    static func tone(of lines: [PlanLayout.TaskLine]) -> PlanTone {
        let states = lines.map(\.task.state)
        if states.contains(.failed) { return .failed }
        if states.contains(.running) { return .working }
        let kept = states.filter { $0 != .dropped }
        return !kept.isEmpty && kept.allSatisfy { $0 == .done } ? .done : .quiet
    }
}

/// When a box pulses: once, at a change of its state, while its plan runs, and only while things move.
enum PlanPulse {
    static func pulses(running: Bool, moves: Bool) -> Bool { running && moves }
}

/// The card of a box: its fill (none for a step, which is dashed), its ring in the tone of its state, the lift under
/// the pointer, the click, the element that an assistive app reads, and its pulse. A box of a plan that runs is one
/// button; a box of a proposed plan opens nothing, and holds its cross or its switch, each an element of its own.
private struct PlanBoxShell<Content: View>: View {
    let context: PlanContext
    let box: PlanLayout.Box
    let target: PlanOpen?
    /// What changes when its state changes.
    let state: String
    let spoken: String
    let tone: PlanTone
    @ViewBuilder var content: () -> Content
    @State private var hovering = false
    @State private var pulses = 0

    var body: some View {
        let look = context.look
        let colors = PlanToneColors.of(tone, look)
        element(look)
            .modifier(PlanPulseRing(pulses: pulses, color: colors.ring ?? colors.text, radius: look.innerRadius))
            .onChange(of: state) { _, _ in
                if PlanPulse.pulses(running: context.isRunning, moves: Motion.moves) { pulses += 1 }
            }
    }

    @ViewBuilder
    private func element(_ look: DashboardLook) -> some View {
        if let target {
            Button {
                context.plans.open(target, on: context.key)
            } label: {
                card(look)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(Self.help(target))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHint(Self.help(target))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(PlanID.box(box.id))
        } else {
            card(look)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier(PlanID.box(box.id))
        }
    }

    private func card(_ look: DashboardLook) -> some View {
        let radius = look.innerRadius
        let ring = PlanToneColors.of(tone, look).ring
        return content()
            .padding(.horizontal, PlanBoxMetrics.padX)
            .padding(.vertical, PlanBoxMetrics.padY)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                if box.isDashed {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hovering ? look.tint : Color.clear)
                }
            }
            .modifier(PlanCard(look: look, dashed: box.isDashed, lifted: hovering, radius: radius, ring: ring))
            .overlay {
                if let ring, !box.isDashed {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(ring, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    static func help(_ target: PlanOpen) -> String {
        switch target {
        case .workspace(_, let chatID): chatID.isEmpty ? "Open its workspace" : "Open its chat"
        case .pullRequest(let url): "Open \(PlanPageWords.pullRequest(url.absoluteString) ?? "its PR")"
        case .item: "Open its test on Needs you"
        case .answer(let number): "Answer \(number) under the plan"
        }
    }
}

/// The lengths of a box.
enum PlanBoxMetrics {
    static let padX: CGFloat = 12
    static let padY: CGFloat = 11
    static let gap: CGFloat = 7
    static let rowGap: CGFloat = 6
}

/// The pulse of a box: a ring that grows out of its edge and fades, once for each change of `pulses`.
private struct PlanPulseRing: ViewModifier {
    let pulses: Int
    let color: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: pulses) { view, phase in
            view.overlay {
                RoundedRectangle(cornerRadius: radius + 4 * phase, style: .continuous)
                    .stroke(color, lineWidth: 2)
                    .padding(-6 * phase)
                    .opacity(Double(1 - phase) * 0.85)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } keyframes: { _ in
            MoveKeyframe(0)
            CubicKeyframe(1, duration: 0.9)
        }
    }
}

/// A task's card, or a step's dashed edge with the same corner.
private struct PlanCard: ViewModifier {
    let look: DashboardLook
    let dashed: Bool
    let lifted: Bool
    let radius: CGFloat
    /// The edge of a step that works, waits for the owner or failed: in its tone.
    let ring: Color?

    func body(content: Content) -> some View {
        if dashed {
            content.overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(ring ?? Color(look.tokens.text, alpha: lifted ? 0.42 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            content.dashboardCard(look, radius: radius, lifted: lifted)
        }
    }
}

/// A task's box: its number, title and size (and its cross while the plan is proposed); under them the project,
/// the agent and the model; its state; what it waits for; why it failed.
private struct PlanTaskContent: View {
    let context: PlanContext
    let line: PlanLayout.TaskLine
    let lane: BNPlanLane

    var body: some View {
        let look = context.look
        let task = line.task
        let dropped = task.state == .dropped
        VStack(alignment: .leading, spacing: PlanBoxMetrics.gap) {
            HStack(alignment: .top, spacing: 8) {
                PlanNumber(number: line.number, look: look)
                Text(task.title)
                    .font(look.ui(13, .medium)).foregroundStyle(dropped ? look.muted : look.strong)
                    .strikethrough(dropped, color: look.muted)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 0.5)
                PlanSize(size: task.size, look: look)
                PlanCross(context: context, task: task)
            }
            Text(context.taskMeta(lane))
                .font(look.ui(12)).foregroundStyle(look.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                PlanStatePill(word: PlanWords.word(task.state), isWaiting: task.state == .waiting || task.state == .unspecified, look: look)
                if task.highRisk { PlanTag(text: "High risk", color: look.amber, look: look) }
            }
            .accessibilityHidden(true)
            if !line.waits.isEmpty, !dropped { PlanWaitsLine(text: line.waits, look: look).accessibilityHidden(true) }
            if task.state == .failed, !task.problem.isEmpty {
                Text(task.problem).font(look.ui(12)).foregroundStyle(look.red).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .opacity(dropped ? 0.7 : 1)
    }
}

/// A queue's box: its tasks in the order they run, each with the mark of its state once the plan runs (and its
/// cross while it is proposed), then the project, the agent and the model, and the count of its states.
private struct PlanQueueContent: View {
    let context: PlanContext
    let lines: [PlanLayout.TaskLine]
    let lane: BNPlanLane

    var body: some View {
        let look = context.look
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.muted)
                Text("Queue").font(look.ui(12, .medium)).foregroundStyle(look.soft)
                Text("of \(lines.count) \(lines.count == 1 ? "task" : "tasks")").font(look.ui(12)).foregroundStyle(look.muted)
            }
            .lineLimit(1)
            .help("One chat runs them in order, one commit each, and the queue opens one PR")
            .padding(.bottom, 4)
            .accessibilityHidden(true)
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                row(line, look)
                    .padding(.vertical, PlanBoxMetrics.rowGap)
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(look.line).frame(height: 0.5) }
                    }
            }
            Text(context.taskMeta(lane))
                .font(look.ui(12)).foregroundStyle(look.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .accessibilityHidden(true)
            Text(PlanPageWords.queueStates(lines)).font(look.ui(12)).foregroundStyle(look.soft).padding(.top, 3)
                .accessibilityHidden(true)
        }
    }

    private func row(_ line: PlanLayout.TaskLine, _ look: DashboardLook) -> some View {
        let task = line.task
        let word = PlanWords.word(task.state)
        let dropped = task.state == .dropped
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 7) {
                if !context.isProposed {
                    PlanStateGlyph(
                        tone: word.tone, isWaiting: task.state == .waiting || task.state == .unspecified,
                        color: PlanToneColors.of(word.tone, look).text
                    )
                    .padding(.top, 3)
                    .help(word.label)
                }
                PlanNumber(number: line.number, look: look)
                Text(task.title)
                    .font(look.ui(13, .medium)).foregroundStyle(dropped ? look.muted : look.strong)
                    .strikethrough(dropped, color: look.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 0.5)
                PlanSize(size: task.size, look: look)
                PlanCross(context: context, task: task)
            }
            Group {
                if !line.waits.isEmpty, !dropped { PlanWaitsLine(text: line.waits, look: look) }
                if task.state == .failed, !task.problem.isEmpty {
                    Text(task.problem).font(look.ui(12)).foregroundStyle(look.red).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, context.isProposed ? 0 : 19)
            .accessibilityHidden(true)
        }
        .opacity(dropped ? 0.7 : 1)
    }
}

/// A step's dashed box: "Review by Codex" or "You test" (and its switch while the plan is proposed), its state, the
/// rounds of a review and its last note.
private struct PlanStepContent: View {
    let context: PlanContext
    let step: BNPlanStep
    let title: String
    let laneID: String

    var body: some View {
        let look = context.look
        let off = step.state == .off
        VStack(alignment: .leading, spacing: PlanBoxMetrics.gap) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: step.kind == .ownerTest ? "person" : "eye")
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(look.soft)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title).font(look.ui(13, .medium)).foregroundStyle(off ? look.muted : look.strong)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                PlanStepSwitch(context: context, step: step, laneID: laneID)
            }
            HStack(spacing: 6) {
                PlanStatePill(word: PlanWords.word(step), isWaiting: step.state == .waiting || step.state == .unspecified, look: look)
                if step.kind == .review, step.rounds > 0 {
                    Text(step.rounds == 1 ? "1 round" : "\(step.rounds) rounds").font(look.ui(12)).foregroundStyle(look.muted)
                }
            }
            .accessibilityHidden(true)
            if !step.note.isEmpty, !off {
                Text(step.note).font(look.ui(12)).foregroundStyle(look.soft).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(step.note)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The cross of a task that did not start, while the plan is proposed: it drops the task (`change_plan`).
private struct PlanCross: View {
    let context: PlanContext
    let task: BNPlanTask
    @State private var hovering = false

    var body: some View {
        if context.isProposed, task.state == .waiting || task.state == .unspecified, !task.taskID.isEmpty {
            let look = context.look
            let sending = context.plans.isSending(context.key, PlanAction.drop(task.taskID))
            Button {
                context.plans.drop(context.key, taskID: task.taskID, context: context)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hovering ? look.strong : look.muted)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hovering ? look.tint : Color.clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sending)
            .onHover { hovering = $0 }
            .help("Drop task \(PlanWords.number(of: task)) from the plan")
            .accessibilityLabel("Drop task \(PlanWords.number(of: task))")
            .accessibilityIdentifier(PlanID.drop(task.taskID))
        }
    }
}

/// The switch of a step while the plan is proposed: on, it runs; off, the lane goes on without it (`change_plan`).
/// Drawn by the page, so it keeps the theme's accent in a window that is not in front.
private struct PlanStepSwitch: View {
    let context: PlanContext
    let step: BNPlanStep
    let laneID: String
    @State private var hovering = false

    var body: some View {
        // Only a lane that waits has its steps switched (8.2): a dropped one is over. `UNSPECIFIED` reads as waiting.
        let waits = context.plan.lanes.first { $0.laneID == laneID }.map { $0.state == .waiting || $0.state == .unspecified } ?? true
        if context.isProposed, waits {
            let look = context.look
            let on = step.state != .off
            let sending = context.plans.isSending(context.key, PlanAction.step(laneID, step.kind))
            Button {
                context.plans.switchStep(context.key, laneID: laneID, kind: step.kind, on: !on, context: context)
            } label: {
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule(style: .continuous)
                        .fill(on ? look.accent : Color(look.tokens.text, alpha: hovering ? 0.2 : 0.14))
                    // Flat, from the theme: the knob is the page's ink on the accent, the text's tone when off.
                    Circle()
                        .fill(on ? look.ink : Color(look.tokens.text, alpha: 0.85))
                        .padding(2)
                }
                .frame(width: 26, height: 15)
                .contentShape(Rectangle())
                .animation(Motion.moves ? .easeOut(duration: 0.15) : nil, value: on)
            }
            .buttonStyle(.plain)
            .disabled(sending)
            .opacity(sending ? 0.6 : 1)
            .onHover { hovering = $0 }
            .help(on ? "Leave this step out" : "Put this step back")
            .accessibilityLabel(step.kind == .review ? "Review" : "Your test")
            .accessibilityValue(on ? "on" : "off")
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier(PlanID.step(laneID, step.kind))
        }
    }
}

/// A small word with an edge: "High risk".
private struct PlanTag: View {
    let text: String
    let color: Color
    let look: DashboardLook

    var body: some View {
        Text(text)
            .font(look.ui(11.5, .medium)).foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color.opacity(0.45), lineWidth: 0.75))
            .fixedSize()
    }
}

/// A quiet button of the plan: a word and a mark, a wash under the pointer.
struct PlanQuietButton: View {
    let title: String
    let glyph: String
    let look: DashboardLook
    let isOn: Bool
    let help: String
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: glyph).font(.system(size: 10, weight: .semibold))
                Text(title).font(look.ui(12, .medium))
            }
            .foregroundStyle(hovering && isOn ? look.strong : look.body)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering && isOn ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityIdentifier(id)
    }
}
