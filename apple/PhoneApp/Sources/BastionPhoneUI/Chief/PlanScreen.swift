import BastionKit
import SwiftUI
import os

// Card A3012 (CONTRACTS-30.md 11.2 rule 2, which repeats 10.5 for the
// iPhone, and docs/TODO.md 93.5). A plan of Chief as one column: its lanes
// one under the other, in the order of `PlanLayout` (a lane comes right
// after the lane it is after), each a card with its head (title, project,
// agent and model, state, `waits`, `why`) and its boxes top to bottom with a
// line between them: a task, or a queue as one box with its tasks, then
// each step as a dashed box. "after <title>" stands above a lane that waits
// for another, in place of an arrow. Under the lanes: what is not a task,
// with the answer to a question, then the `cost` line.
//
// - PROPOSED: a cross on each task that drops it, a switch on each step,
//   and Start, the one filled button, at the bottom above the safe area.
// - RUNNING and not approved (Chief changed it after the yes): "Chief changed
//   the plan" above the lanes, the lanes that wait for the yes marked, and
//   "Yes, go on" in place of Start.
// - RUNNING: "Stop" on each lane that did not end, and "Stop the plan".
//
// One command at a time: while one is on its way its control says so and
// every other is off, so a double tap sends once. A drop and a stop ask
// first: neither can be undone from here. The root shows `PhonePlanLive`.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias P = PhoneTheme.Plan

private let planLog = Logger(subsystem: "com.marclamy.bastion", category: "plan")

// MARK: Values

/// What the owner sends about a plan.
enum PlanCommand: Equatable, Sendable {
    /// His yes: Start, or "Yes, go on" (`start_plan`).
    case start
    /// One lane, or with an empty ID the whole plan (`stop_plan`).
    case stop(laneID: String)
    /// A task that did not start (`change_plan`).
    case drop(taskID: String)
    /// A step of a lane, switched on or off (`change_plan`).
    case step(laneID: String, kind: BNPlanStepKind, on: Bool)
    /// His answer to a question of the plan (`change_plan`).
    case answer(number: UInt32, text: String)

    var edit: BNChangePlan.OneOf_Change? {
        switch self {
        case .drop(let taskID): return .dropTaskID(taskID)
        case .step(let laneID, let kind, let on):
            var step = BNPlanStepSwitch()
            step.laneID = laneID
            step.kind = kind
            step.on = on
            return .step(step)
        case .answer(let number, let text):
            var answer = BNPlanAnswer()
            answer.number = number
            answer.answer = text
            return .answer(answer)
        case .start, .stop: return nil
        }
    }

    func run(_ planID: String, on connection: Connection) async throws -> BNPlan {
        switch self {
        case .start: return try await connection.startPlan(planID)
        case .stop(let laneID): return try await connection.stopPlan(planID, laneID: laneID)
        default:
            guard let edit else { throw ConnectionError.stopped }
            return try await connection.changePlan(planID, edit)
        }
    }
}

/// What the plan screen shows.
struct PlanValues: Equatable, Sendable {
    /// The plan, as its Mac holds it. Nil while it is read, or when the Mac
    /// does not have it.
    var plan: BNPlan?
    /// With no plan: why ("This plan is not on Home Mac."). Nil: it is read.
    var missing: String?
    /// Its Mac.
    var machine = PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute)
    /// Under the title of each lane, by lane ID: "Queue of 4 · Bastion ·
    /// Claude Code · Sonnet".
    var laneLines: [String: String] = [:]
    /// The title of each step's box, by `PlanLayout.Box.id`: "Review by
    /// Codex", "You test".
    var stepTitles: [String: String] = [:]
    /// The names of the workspaces of its lanes that the Mac lists, by ID:
    /// each opens from its lane.
    var workspaces: [String: String] = [:]
    /// Its Mac is not connected now, or catches up: nothing can be sent.
    var off = false
    /// The command on its way, or nil.
    var sending: PlanCommand?
    /// Why the last command was not taken, or nil.
    var failure: String?

    init() {}

    /// The values of `plan` of the Mac `recordID`, whose lists are `work`.
    @MainActor
    static func of(
        plan: BNPlan?, missing: String?, work: WorkState, recordID: String, models: ModelLists, machine: PhoneMachine, off: Bool,
        sending: PlanCommand?, failure: String?
    ) -> PlanValues {
        var values = PlanValues()
        values.plan = plan
        values.missing = missing
        values.machine = machine
        values.off = off
        values.sending = sending
        values.failure = failure
        guard let plan else { return values }
        let projects = Dictionary(work.projects.map { ($0.projectID, $0.name) }, uniquingKeysWith: { first, _ in first })
        for lane in plan.lanes {
            let agent = AgentKinds.name(ofAgent: lane.agent, in: work.agents)
            // "Default" says nothing here: the lane takes its agent's own model.
            let model = lane.model.isEmpty ? "" : models.name(of: lane.model, agent: AgentKinds.orClaude(lane.agent), host: recordID)
            let queue = lane.queue ? "Queue of \(lane.tasks.count)" : ""
            values.laneLines[lane.laneID] = [queue, projects[lane.projectID] ?? "", agent, model].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        for column in PlanLayout(plan).columns {
            for box in column.boxes {
                guard case .step(let step) = box.kind else { continue }
                let agent = step.agent.isEmpty ? "" : AgentKinds.name(ofAgent: step.agent, in: work.agents)
                values.stepTitles[box.id] = PlanWords.title(of: step, agentName: agent)
            }
        }
        let lanes = Set(plan.lanes.map(\.workspaceID).filter { !$0.isEmpty })
        for space in work.workspaces where lanes.contains(space.workspaceID) && PhoneRoot.isListed(space) {
            values.workspaces[space.workspaceID] = space.name.isEmpty ? "New workspace" : space.name
        }
        return values
    }
}

/// What the plan screen does. A screen drawn alone (a picture) does nothing.
struct PlanActions: Sendable {
    /// Sends a command about the plan.
    var send: @MainActor @Sendable (PlanCommand) -> Void = { _ in }
    /// Opens the workspace of a lane. Nil: its name only shows.
    var openWorkspace: (@MainActor @Sendable (_ workspaceID: String) -> Void)?
}

/// The words of the screen that are not in `PlanWords`.
enum PlanScreenWords {
    static let proposed = "Chief proposes this plan. Nothing runs until you tap Start."
    static let done = "This plan is done."
    static let stopped = "This plan was stopped."
    static let stopPlan = "Stop the plan"
    static let notTasks = "Not tasks"

    /// Under "Chief changed the plan": what waits for the yes, and what goes on.
    static func changed(_ plan: BNPlan) -> String {
        let waiting = plan.lanes.filter { PlanWords.waitsForYes($0, of: plan) }.map(\.title)
        guard !waiting.isEmpty else { return "Nothing new starts until you say yes. The lanes that started go on." }
        let verb = waiting.count == 1 ? "waits" : "wait"
        return "\(list(waiting)) \(verb) for your yes. The lanes that started go on."
    }

    /// "A", "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The line over the yes when nothing can be sent: "Start needs Home Mac."
    static func needs(_ yes: String, _ machine: String) -> String {
        "\(yes) needs \(machine.isEmpty ? "your Mac" : machine)."
    }

    /// What a command says when it did not reach the Mac.
    static func notSent(_ machine: String) -> String {
        "It did not reach \(machine.isEmpty ? "your Mac" : machine). Try again."
    }

    /// In place of the plan, while its Mac is away and the phone has none.
    static func away(_ machine: String) -> String {
        "\(machine.isEmpty ? "Its Mac" : machine) is not connected. The plan shows once it is."
    }

    /// In place of the plan when its Mac is not paired any more.
    static let noMac = "The Mac of this plan is not paired with this phone any more."

    /// The sheet of the owner's answer to the question `item` of `plan`.
    static func answer(_ item: BNPlanItem, plan: BNPlan?) -> NeedsYouNoteWords {
        let tasks = (plan?.lanes ?? []).flatMap(\.tasks).filter { $0.waitsForItem == item.number && $0.state != .dropped }
        let waiting = list(tasks.map { PlanWords.number(of: $0) })
        let hint =
            tasks.isEmpty
            ? "It goes into the plan, and Chief reads it."
            : "It goes into the plan: \(tasks.count == 1 ? "task" : "tasks") \(waiting) \(tasks.count == 1 ? "waits" : "wait") for it, and Chief reads it."
        let ask = item.note.isEmpty ? "“\(item.said)”" : item.note
        return NeedsYouNoteWords(title: "Answer \(item.number)", ask: ask, placeholder: "Your answer…", hint: hint, field: "Your answer")
    }
}

/// What the screen asks before it sends: neither can be undone from here.
enum PlanAsk: Identifiable, Equatable {
    case drop(BNPlanTask)
    case stopLane(BNPlanLane)
    case stopPlan

    var id: String {
        switch self {
        case .drop(let task): "drop/" + task.taskID
        case .stopLane(let lane): "stop/" + lane.laneID
        case .stopPlan: "stop"
        }
    }

    var title: String {
        switch self {
        case .drop(let task): "Drop \(PlanWords.number(of: task)), “\(task.title)”?"
        case .stopLane(let lane): "Stop “\(lane.title)”?"
        case .stopPlan: "Stop the plan?"
        }
    }

    var message: String {
        switch self {
        case .drop: "It will not run. Chief can bring it back only in a new version of the plan, which you approve."
        case .stopLane: "Its agent stops now, and nothing more runs in it. Its workspace stays."
        case .stopPlan: "Every lane that did not end stops now. Their workspaces stay."
        }
    }

    var button: String {
        switch self {
        case .drop: "Drop it"
        case .stopLane: "Stop the lane"
        case .stopPlan: PlanScreenWords.stopPlan
        }
    }

    var command: PlanCommand {
        switch self {
        case .drop(let task): .drop(taskID: task.taskID)
        case .stopLane(let lane): .stop(laneID: lane.laneID)
        case .stopPlan: .stop(laneID: "")
        }
    }
}

/// A question of the plan whose answer is being written.
struct PlanQuestion: Identifiable {
    let item: BNPlanItem
    let plan: BNPlan
    var id: UInt32 { item.number }

    func matches(_ current: BNPlan?) -> Bool {
        guard let current, plan.planID == current.planID,
              plan.requiresWorkerReports == current.requiresWorkerReports else { return false }
        guard plan.requiresWorkerReports else { return true }
        return !plan.workRevision.isEmpty && plan.workRevision == current.workRevision
            && item.answer.isEmpty && current.items.contains(item)
    }
}

// MARK: The screen

/// One plan, over the Chief tab. Drawn alone it shows the sample that
/// runs (`PlanSample`).
struct PlanScreen: View {
    var values = PlanSample.running
    var actions = PlanActions()
    var workSession: ChiefWorkSession?
    var back: (@MainActor @Sendable () -> Void)? = {}

    @State private var asking: PlanAsk?
    @State private var reviewingStop: PlanAsk?
    @State private var answering: PlanQuestion?
    @State private var moved = false

    private static let space = "plan.list"

    var body: some View {
        VStack(spacing: 0) {
            PlanHead(values: values, back: back)
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            if let failure = values.failure { failureLine(failure) }
            if let plan = values.plan {
                list(plan)
            } else {
                nothing
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .confirmationDialog(
            asking?.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible,
            presenting: asking
        ) { ask in
            Button(ask.button, role: .destructive) { actions.send(ask.command) }
            Button("Cancel", role: .cancel) {}
        } message: { ask in
            Text(ask.message)
        }
        .sheet(item: $reviewingStop) { action in
            if let workSession, let plan = values.plan, case .stop(let laneID) = action.command {
                ChiefStopReview(session: workSession, plan: plan, laneID: laneID, stop: {
                    guard reviewingStop == action else { return }
                    reviewingStop = nil
                    actions.send(action.command)
                }, close: { reviewingStop = nil })
                .id(plan.workRevision)
            } else {
                Button("Close") { reviewingStop = nil }
            }
        }
        .onChange(of: values.plan?.workRevision) {
            asking = nil
            answering = nil
            reviewingStop = nil
        }
        .onChange(of: workSession?.id) {
            if values.plan?.requiresWorkerReports == true {
                asking = nil
                answering = nil
                reviewingStop = nil
            }
        }
        .sheet(item: $answering) { question in
            NeedsYouNoteSheet(words: PlanScreenWords.answer(question.item, plan: question.plan)) { text in
                guard question.matches(values.plan) else { return }
                actions.send(.answer(number: question.item.number, text: text))
            }
            .disabled(!question.matches(values.plan))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.plan")
    }

    private func confirm(_ action: PlanAsk) {
        if case .stop = action.command, workSession != nil {
            reviewingStop = action
        } else {
            asking = action
        }
    }

    private func list(_ plan: BNPlan) -> some View {
        let layout = PlanLayout(plan)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                intro(plan)
                if plan.requiresWorkerReports {
                    ReportedPlanControls(plan: plan, session: workSession)
                        .id(workSession?.id)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, P.introTop)
                        .foregroundStyle(C.body)
                        .tint(C.accent)
                }
                ForEach(Array(layout.columns.enumerated()), id: \.element.id) { index, column in
                    if !column.afterTitle.isEmpty {
                        PlanAfter(title: column.afterTitle)
                            .accessibilityIdentifier("plan.after.\(column.lane.laneID)")
                    } else {
                        Color.clear.frame(height: index == 0 ? P.firstLaneTop : P.laneGap)
                    }
                    PlanLaneCard(
                        column: column, plan: plan, values: values, ask: confirm, send: actions.send,
                        openWorkspace: actions.openWorkspace)
                }
                if !layout.notTasks.isEmpty {
                    PlanNotTasks(layout: layout, plan: plan, values: values) { answering = PlanQuestion(item: $0, plan: plan) }
                }
                cost(plan)
                if plan.state == .running { stopPlan }
            }
            .padding(.bottom, W.listBottom)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ListOffsetKey.self, value: proxy.frame(in: .named(Self.space)).minY)
                }
            )
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(ListOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !plan.requiresWorkerReports, let yes = PlanWords.yes(plan) {
                PlanYesBar(title: yes, sending: values.sending == .start, busy: values.sending != nil, away: values.off, machine: values.machine.name) {
                    actions.send(.start)
                }
            }
        }
    }

    /// Over the lanes: what the plan waits for, or what became of it.
    @ViewBuilder private func intro(_ plan: BNPlan) -> some View {
        if PlanWords.waitsForYes(plan) {
            PlanChangedBanner(text: PlanScreenWords.changed(plan))
        } else {
            let line: String? =
                switch plan.state {
                case .proposed, .unspecified, .UNRECOGNIZED: PlanScreenWords.proposed
                case .done: PlanScreenWords.done
                case .stopped: PlanScreenWords.stopped
                case .running: nil
                }
            if let line {
                Text(line)
                    .phoneFont(W.detailSize, lineHeight: P.introLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside)
                    .padding(.top, P.introTop)
                    .accessibilityIdentifier("plan.intro")
            }
        }
    }

    @ViewBuilder private func cost(_ plan: BNPlan) -> some View {
        if !plan.cost.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: P.noteGap) {
                Image(systemName: "square.stack.3d.up")
                    .phoneFont(P.noteIcon)
                    .accessibilityHidden(true)
                Text(plan.cost)
                    .phoneFont(P.metaSize, lineHeight: P.metaLine)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(C.mute)
            .padding(.horizontal, PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside)
            .padding(.top, P.costTop)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.cost")
        }
    }

    private var stopPlan: some View {
        let stopping = values.sending == .stop(laneID: "")
        return Button { confirm(.stopPlan) } label: {
            HStack(spacing: P.buttonIconGap) {
                if stopping {
                    ProgressView().controlSize(.small).tint(C.del)
                } else {
                    Image(systemName: "stop.fill")
                        .phoneFont(P.stopIcon, .semibold)
                        .accessibilityHidden(true)
                }
                Text(stopping ? "Sending…" : PlanScreenWords.stopPlan)
                    .phoneFont(P.buttonSize, .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(PhoneTheme.NeedsYou.buttonMinScale)
            }
            .foregroundStyle(values.off || (values.sending != nil && !stopping) ? C.mute : C.del)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(P.buttonHeight, text: P.buttonSize)
            .background(RoundedRectangle(cornerRadius: P.buttonRadius, style: .continuous).fill(C.surface))
            .contentShape(RoundedRectangle(cornerRadius: P.buttonRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(values.off || values.sending != nil)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, P.stopPlanTop)
        .accessibilityLabel(PlanScreenWords.stopPlan)
        .accessibilityValue(stopping ? "Sending" : "")
        .accessibilityIdentifier("plan.stop")
    }

    /// No plan: it is read, or the Mac does not have it.
    private var nothing: some View {
        VStack(spacing: P.nothingGap) {
            if let missing = values.missing {
                Text(missing)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("plan.missing")
            } else {
                ProgressView().controlSize(.small).tint(C.soft)
                Text("Reading the plan…")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, PhoneTheme.Metric.side)
    }

    private func failureLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: P.noteGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .phoneFont(P.noteIcon)
                .accessibilityHidden(true)
            Text(text)
                .phoneFont(P.noteSize, .medium, lineHeight: P.noteLine)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(C.amber)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, P.failureVertical)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.failure")
    }
}

// MARK: Head

/// The way back, Chief's mark on the square of a head, the title, and the
/// state of the plan with its Mac.
private struct PlanHead: View {
    var values: PlanValues
    var back: (@MainActor @Sendable () -> Void)?

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            if let back { PhoneBackButton(action: { back() }) }
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.accent)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay { PhoneChiefMark(size: P.headMark, color: C.bg) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(values.plan?.title ?? "Plan")
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("plan.title")
                meta
                    .phoneFont(W.orgMetaSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("plan.state")
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: 0)
        }
        .padding(.leading, back == nil ? PhoneTheme.Metric.side : 0)
        .padding(.trailing, PhoneTheme.Metric.side)
        .padding(.vertical, P.headVertical)
        .frame(minHeight: W.headHeight)
    }

    /// "Running · Home Mac".
    private var meta: Text {
        let machine = values.machine.name
        guard let plan = values.plan else { return Text(machine).foregroundColor(C.mute) }
        let word = PlanWords.word(plan.state)
        let state = Text(PlanText.part(word.label)).foregroundColor(PlanColors.of(word.tone, quiet: C.soft))
        return machine.isEmpty ? state : state + Text(PlanText.dot).foregroundColor(C.faint) + Text(PlanText.part(machine)).foregroundColor(C.mute)
    }
}

// MARK: Above the lanes

/// 10.5 rule 4: a running plan that Chief changed after the yes.
private struct PlanChangedBanner: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: P.bannerGap) {
            HStack(spacing: P.noteGap) {
                PhoneDot(color: C.orange, size: P.bannerDot)
                Text(PlanWords.changedLine)
                    .phoneFont(P.bannerTitleSize, .semibold)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(text)
                .phoneFont(W.detailSize, lineHeight: P.introLine)
                .foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneTheme.Approval.inside)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous).fill(C.approvalFill))
        .overlay(
            RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous)
                .strokeBorder(C.approvalBorder, lineWidth: PhoneTheme.Approval.border)
        )
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, P.introTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.changed")
    }
}

/// In place of an arrow between two lanes: "after <title>".
private struct PlanAfter: View {
    var title: String

    var body: some View {
        HStack(alignment: .center, spacing: P.afterGap) {
            VStack(spacing: P.afterLineGap) {
                Rectangle().fill(C.lineStrong).frame(width: PhoneTheme.Metric.hairline, height: P.afterLine)
                Image(systemName: "arrow.down")
                    .phoneFont(P.afterIcon, .semibold)
                    .foregroundStyle(C.mute)
                Rectangle().fill(C.lineStrong).frame(width: PhoneTheme.Metric.hairline, height: P.afterLine)
            }
            .accessibilityHidden(true)
            Text(PlanWords.after(title))
                .phoneFont(P.afterSize, .medium)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside)
        .padding(.trailing, PhoneTheme.Metric.side)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Under the lanes

/// What is not a task: "7 → Ideas", "8 → answered: …", "9 → asked: …",
/// each with the owner's own words, and the answer to a question.
private struct PlanNotTasks: View {
    var layout: PlanLayout
    var plan: BNPlan
    var values: PlanValues
    var answer: @MainActor (BNPlanItem) -> Void

    private var open: Bool { ChiefState.isOpen(plan) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceGroupHead(title: PlanScreenWords.notTasks, count: layout.notTasks.count, first: false)
            ForEach(Array(layout.notTasks.enumerated()), id: \.element.id) { index, notTask in
                row(notTask)
                    .phoneCardRow(first: index == 0, last: index == layout.notTasks.count - 1)
                    .accessibilityIdentifier("plan.item.\(notTask.item.number)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.notTasks")
    }

    private func row(_ notTask: PlanLayout.NotTask) -> some View {
        let item = notTask.item
        return VStack(alignment: .leading, spacing: P.rowLineGap) {
            Text(notTask.text)
                .phoneFont(P.taskSize, lineHeight: P.taskLine)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
            if !item.said.isEmpty {
                Text("“\(item.said)”")
                    .phoneFont(P.metaSize, lineHeight: P.metaLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.kind == .questionForOwner {
                if !item.answer.isEmpty {
                    (Text("Your answer: ").foregroundColor(C.mute) + Text(item.answer).foregroundColor(C.body))
                        .phoneFont(P.metaSize, lineHeight: P.metaLine)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, P.rowLineGap)
                        .accessibilityIdentifier("plan.item.\(item.number).answered")
                } else if open {
                    answerButton(item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, P.rowVertical)
        .accessibilityElement(children: .contain)
    }

    private func answerButton(_ item: BNPlanItem) -> some View {
        let sending = values.sending.map { if case .answer(let number, _) = $0 { number == item.number } else { false } } ?? false
        let off = values.off || values.sending != nil
        return Button { answer(item) } label: {
            HStack(spacing: P.buttonIconGap) {
                if sending {
                    ProgressView().controlSize(.mini).tint(C.soft)
                } else {
                    Image(systemName: "square.and.pencil")
                        .phoneFont(P.noteIcon, .medium)
                        .accessibilityHidden(true)
                }
                Text(sending ? "Sending…" : "Answer \(item.number)")
                    .phoneFont(P.chipButtonSize, .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(off && !sending ? C.mute : C.text)
            .padding(.horizontal, P.chipButtonSide)
            .phoneMinHeight(P.chipButtonHeight, text: P.chipButtonSize)
            .background(Capsule().fill(C.raised))
            .fixedSize()
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: P.chipButtonHeight)
        .disabled(off)
        .padding(.top, P.rowLineGap + P.rowLineGap)
        .accessibilityHint("Opens a field for your answer")
        .accessibilityIdentifier("plan.item.\(item.number).answer")
    }
}

// MARK: The yes

/// Start, or "Yes, go on": the one filled button, at the bottom, above the
/// safe area.
private struct PlanYesBar: View {
    var title: String
    var sending: Bool
    /// A command is on its way: this one, or another.
    var busy: Bool
    /// Its Mac is not connected now.
    var away: Bool
    var machine: String
    var action: @MainActor () -> Void

    private var off: Bool { busy || away }

    var body: some View {
        VStack(spacing: 0) {
            if away {
                Text(PlanScreenWords.needs(title, machine))
                    .phoneFont(PhoneTheme.Ideas.noteSize)
                    .foregroundStyle(C.mute)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, P.barTop)
            }
            Button(action: action) {
                HStack(spacing: P.yesIconGap) {
                    if sending {
                        ProgressView().controlSize(.small).tint(C.bg)
                    } else {
                        Image(systemName: title == PlanWords.start ? "play.fill" : "checkmark")
                            .phoneFont(P.yesIcon, .semibold)
                            .accessibilityHidden(true)
                    }
                    Text(sending ? "Sending…" : title)
                        .phoneFont(P.yesSize, .semibold)
                        .lineLimit(1)
                }
                .foregroundStyle(C.bg)
                .frame(maxWidth: .infinity)
                .phoneMinHeight(P.yesHeight, text: P.yesSize)
                .background(RoundedRectangle(cornerRadius: P.yesRadius, style: .continuous).fill(C.accent))
                .contentShape(RoundedRectangle(cornerRadius: P.yesRadius, style: .continuous))
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(off)
            .opacity(off && !sending ? P.dimmed : 1)
            .accessibilityLabel(title)
            .accessibilityValue(sending ? "Sending" : "")
            .accessibilityIdentifier("plan.start")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, P.barTop)
        .padding(.bottom, P.barBottom)
        .background(C.bg.ignoresSafeArea(edges: .bottom))
        // The lanes fade into the bar, as a talk fades into Resume.
        .overlay(alignment: .top) {
            LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: .top, endPoint: .bottom)
                .frame(height: PhoneTheme.Chat.fade)
                .offset(y: -PhoneTheme.Chat.fade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: Live

/// Sends the commands of one plan screen to its Mac, one at a time, and
/// keeps the plan as the Mac last answered it.
@MainActor
@Observable
final class PlanSender {
    /// The command on its way, or nil.
    private(set) var sending: PlanCommand?
    /// Why the last command was not taken, or nil.
    private(set) var failure: String?
    /// The plan as the last answer or read gave it.
    private(set) var last: BNPlan?
    /// Why the plan could not be read, or nil.
    private(set) var missing: String?

    /// Sends `command` with `run` (nil: no connection). A second command
    /// while one is on its way does nothing.
    func send(_ command: PlanCommand, machine: String, checked: Bool = false, run: (@Sendable () async throws -> BNPlan)?) {
        guard sending == nil else { return }
        guard let run else {
            planLog.error("a command of a plan not sent: no connection to its Mac")
            failure = PlanScreenWords.notSent(machine)
            return
        }
        sending = command
        failure = nil
        Task {
            do {
                last = try await run()
            } catch let refused as CommandError {
                planLog.error("a command of a plan refused: \(refused.message, privacy: .public)")
                failure = refused.message.isEmpty ? PlanScreenWords.notSent(machine) : "Not taken: \(refused.message)"
            } catch {
                planLog.error("a command of a plan failed: \(String(describing: error), privacy: .public)")
                failure = checked ? "The Mac didn’t confirm the change. Review the current plan." : PlanScreenWords.notSent(machine)
            }
            sending = nil
        }
    }

    /// Reads a plan that the Mac no longer holds open: one that ended.
    func read(machine: String, run: @Sendable () async throws -> BNPlan) async {
        do {
            last = try await run()
            missing = nil
        } catch let refused as CommandError {
            planLog.error("read_plan refused: \(refused.message, privacy: .public)")
            missing = refused.code == .notFound ? "This plan is not on \(machine.isEmpty ? "your Mac" : machine)." : refused.message
        } catch {
            planLog.error("read_plan failed: \(String(describing: error), privacy: .public)")
            missing = PlanScreenWords.notSent(machine)
        }
    }

    /// The plan to show: the one the Mac holds open, unless an answer of
    /// this screen is newer (its event may come after it).
    nonisolated static func shown(open: BNPlan?, last: BNPlan?) -> BNPlan? {
        guard let last else { return open }
        guard let open else { return last }
        return version(last) > version(open) ? last : open
    }

    private nonisolated static func version(_ plan: BNPlan) -> UInt64 {
        max(plan.changedMs, plan.startedMs, plan.endedMs)
    }
}

/// A plan on the model of the app: the root shows it for
/// `PhoneChiefRoute.plan`.
struct PhonePlanLive: View {
    let model: PhoneModel
    let recordID: String
    let planID: String
    let back: @MainActor @Sendable () -> Void
    /// Opens a workspace of the Mac `recordID`. Nil: a lane's workspace
    /// only shows its name.
    var openWorkspace: (@MainActor @Sendable (_ recordID: String, _ workspaceID: String) -> Void)?

    @State private var sender = PlanSender()

    var body: some View {
        let host = model.hosts.first { $0.id == recordID }
        let open = host?.work.chief.plan(planID)
        let last = sender.last?.planID == planID ? sender.last : nil
        let ready = host.map { $0.state == .ready && !$0.catchingUp } ?? false
        let machine = host.map { PhoneRoot.machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: C.mute)
        let plan = PlanSender.shown(open: open, last: last)
        let missing = host == nil ? PlanScreenWords.noMac : plan == nil && !ready ? PlanScreenWords.away(machine.name) : sender.missing
        let values = PlanValues.of(
            plan: plan, missing: missing,
            work: host?.work ?? WorkState(), recordID: recordID, models: model.modelLists, machine: machine, off: !ready, sending: sender.sending,
            failure: sender.failure)
        let session = open.flatMap { plan in
            PhoneChiefWork.session(recordID, thread: plan.threadID, model: model) { [weak model, recordID, planID] in
                model?.hosts.first(where: { $0.id == recordID })?.work.chief.plan(planID) != nil
            }
        }
        PlanScreen(values: values, actions: actions(machine: machine.name, plan: plan, session: session), workSession: session, back: back)
            // A plan that left the open set (done, stopped) is read once, for its last state.
            .task(id: open == nil && ready) {
                guard open == nil, ready, let connection = model.connection(ofRecord: recordID) else { return }
                let planID = planID
                await sender.read(machine: machine.name) { try await connection.readPlan(planID) }
            }
    }

    private func actions(machine: String, plan: BNPlan?, session: ChiefWorkSession?) -> PlanActions {
        let connection = model.connection(ofRecord: recordID)
        let planID = planID
        let recordID = recordID
        var opens: (@MainActor @Sendable (String) -> Void)?
        if let openWorkspace { opens = { openWorkspace(recordID, $0) } }
        let send: @MainActor @Sendable (PlanCommand) -> Void = { [sender] command in
            var run: (@Sendable () async throws -> BNPlan)?
            if let plan, plan.requiresWorkerReports {
                if case .stop = command, let connection {
                    run = { try await command.run(planID, on: connection) }
                } else if let edit = command.edit, let session {
                    run = { try await session.changePlan(edit, on: plan) }
                }
            } else if let connection {
                run = { try await command.run(planID, on: connection) }
            }
            sender.send(command, machine: machine, checked: plan?.requiresWorkerReports == true && command.edit != nil, run: run)
        }
        return PlanActions(send: send, openWorkspace: opens)
    }
}
