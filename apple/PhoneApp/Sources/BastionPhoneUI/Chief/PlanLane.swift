import BastionKit
import SwiftUI

// Card A3012 (CONTRACTS-30.md 11.2 rule 2, 10.5 rules 2, 4 and 5). One lane
// of a plan on the iPhone: a card with its head (title, state, project,
// agent and model, `waits`, `why`), then its boxes from `PlanLayout`, top to
// bottom with a line between them. A task box holds its number, title and
// size, its state, kind and risk, and what it waits for; a queue is one box
// with its tasks in it; a step is a dashed box ("Review by Codex", "You
// test"). A proposed plan has a cross on each task that did not start and a
// switch on each step; a running one, "Stop" on a lane that did not end.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias P = PhoneTheme.Plan

extension PhoneTheme {
    /// The plan screen (card A3012).
    enum Plan {
        static let headMark: CGFloat = 15
        static let headVertical: CGFloat = 6
        static let introTop: CGFloat = 12
        static let introLine: CGFloat = 19
        static let firstLaneTop: CGFloat = 14
        static let laneGap: CGFloat = 14
        static let laneVertical: CGFloat = 14
        static let laneTitleSize: CGFloat = 16.5
        static let laneTitleLine: CGFloat = 22
        static let headGap: CGFloat = 4
        static let metaSize: CGFloat = 12.5
        static let metaLine: CGFloat = 17
        static let noteSize: CGFloat = 13
        static let noteLine: CGFloat = 18
        static let noteIcon: CGFloat = 11.5
        static let noteGap: CGFloat = 6
        static let boxesTop: CGFloat = 14
        static let boxRadius: CGFloat = 10
        static let boxInside: CGFloat = 12
        static let boxVertical: CGFloat = 11
        /// The line between two boxes.
        static let link: CGFloat = 12
        static let linkWidth: CGFloat = 1.5
        static let dash: [CGFloat] = [5, 4]
        static let numberWidth: CGFloat = 22
        static let numberSize: CGFloat = 12.5
        static let taskSize: CGFloat = 15
        static let taskLine: CGFloat = 20
        static let taskLineGap: CGFloat = 3
        static let queueRowVertical: CGFloat = 10
        static let stepIcon: CGFloat = 13
        static let sizeSize: CGFloat = 11
        static let sizeSide: CGFloat = 6
        static let sizeHeight: CGFloat = 18
        static let sizeRadius: CGFloat = 5
        static let stateDot: CGFloat = 6
        /// The middle of a dot over the baseline, in parts of the text's size.
        static let dotLift: CGFloat = 0.33
        static let crossIcon: CGFloat = 18
        /// The switch of a step, drawn flat in the theme's colors.
        static let switchWidth: CGFloat = 42
        static let switchHeight: CGFloat = 26
        static let switchKnob: CGFloat = 20
        static let footerTop: CGFloat = 12
        static let footerGap: CGFloat = 16
        static let footerSize: CGFloat = 13.5
        static let footerIcon: CGFloat = 12
        static let chipButtonHeight: CGFloat = 30
        static let chipButtonSide: CGFloat = 12
        static let chipButtonSize: CGFloat = 13.5
        static let stopIcon: CGFloat = 11
        static let buttonIconGap: CGFloat = 6
        static let afterGap: CGFloat = 10
        static let afterLine: CGFloat = 7
        static let afterLineGap: CGFloat = 2
        static let afterIcon: CGFloat = 11
        static let afterSize: CGFloat = 13
        static let rowVertical: CGFloat = 12
        static let rowLineGap: CGFloat = 3
        static let costTop: CGFloat = 16
        static let stopPlanTop: CGFloat = 22
        static let buttonHeight: CGFloat = 48
        static let buttonRadius: CGFloat = 14
        static let buttonSize: CGFloat = 15.5
        static let bannerGap: CGFloat = 6
        static let bannerDot: CGFloat = 8
        static let bannerTitleSize: CGFloat = 15
        static let failureVertical: CGFloat = 10
        static let nothingGap: CGFloat = 10
        // The yes, at the bottom: as Resume of a talk.
        static let barTop: CGFloat = 10
        static let barBottom: CGFloat = 10
        static let yesHeight: CGFloat = 54
        static let yesRadius: CGFloat = 16
        static let yesSize: CGFloat = 17
        static let yesIcon: CGFloat = 15
        static let yesIconGap: CGFloat = 9
        static let dimmed: Double = 0.45
        /// A lane that will not run.
        static let ended: Double = 0.6
    }
}

/// A line of parts ("Queue of 4 · Bastion · Claude Code · Sonnet") that
/// breaks only after a dot, never inside a part nor before a dot.
enum PlanText {
    static let dot = "\u{00A0}· "

    static func whole(_ line: String) -> String {
        line.components(separatedBy: " · ").map(part).joined(separator: dot)
    }

    static func part(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}

/// The dot of a state in front of a line of text: as large as the text
/// grows, on the middle of its small letters.
private struct PlanDot: View {
    var color: Color
    var pulses: Bool

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        PhoneDot(color: color, size: P.stateDot * factor, pulses: pulses)
            .alignmentGuide(.firstTextBaseline) { $0.height / 2 + P.metaSize * factor * P.dotLift }
    }
}

/// The phone's color of each tone of `PlanWords`, as the dots of the
/// workspaces: amber works, orange waits on the owner, blue is in review,
/// green is done, red failed.
enum PlanColors {
    static func of(_ tone: PlanTone, quiet: Color = PhoneTheme.Color.mute) -> Color {
        switch tone {
        case .quiet: quiet
        case .working: C.amber
        case .needsYou: C.orange
        case .inReview: C.blue
        case .done: C.add
        case .failed: C.del
        }
    }
}

// MARK: A lane

struct PlanLaneCard: View {
    var column: PlanLayout.Column
    var plan: BNPlan
    var values: PlanValues
    var ask: @MainActor (PlanAsk) -> Void
    var send: @MainActor @Sendable (PlanCommand) -> Void
    var openWorkspace: (@MainActor @Sendable (_ workspaceID: String) -> Void)?

    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var setting

    private var lane: BNPlanLane { column.lane }
    private var proposed: Bool { plan.state == .proposed }
    private var waitsForYes: Bool { PlanWords.waitsForYes(lane, of: plan) }
    private var ended: Bool { PlanLaneCard.ended(lane.state) }
    /// Every control is off: the Mac is away, or a command is on its way.
    private var off: Bool { values.off || values.sending != nil }

    /// MERGED, FAILED, STOPPED or DROPPED (CONTRACTS-30.md 8.5).
    nonisolated static func ended(_ state: BNPlanLaneState) -> Bool {
        switch state {
        case .merged, .failed, .stopped, .dropped: true
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if !column.boxes.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(column.boxes.enumerated()), id: \.element.id) { index, box in
                        if index > 0 { PlanLink() }
                        boxView(box)
                    }
                }
                .padding(.top, P.boxesTop)
            }
            footer
        }
        .padding(.vertical, P.laneVertical)
        .padding(.horizontal, PhoneTheme.Metric.cardInside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous).fill(C.surface))
        .overlay {
            // 10.5 rule 4: a lane that waits for the owner's yes to a change is marked.
            if waitsForYes {
                RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous)
                    .strokeBorder(C.approvalBorder, lineWidth: PhoneTheme.Approval.border)
            }
        }
        .opacity(lane.state == .dropped || lane.state == .stopped ? P.ended : 1)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.lane.\(lane.laneID)")
    }

    // MARK: Its head

    private var head: some View {
        VStack(alignment: .leading, spacing: P.headGap) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Text(lane.title)
                    .phoneFont(P.laneTitleSize, .semibold, lineHeight: P.laneTitleLine)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                // A proposed plan has not run: every state is "Waiting", and says nothing.
                if !proposed || lane.state == .dropped { PlanChip(word: PlanWords.word(lane.state)) }
            }
            if let line = values.laneLines[lane.laneID], !line.isEmpty {
                Text(PlanText.whole(line))
                    .phoneFont(P.metaSize, lineHeight: P.metaLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(line)
                    .accessibilityIdentifier("plan.lane.\(lane.laneID).line")
            }
            if !lane.waits.isEmpty {
                PlanNote(icon: "hourglass", text: lane.waits, color: waitsOnOwner ? C.orange : C.soft)
                    .accessibilityIdentifier("plan.lane.\(lane.laneID).waits")
            }
            if lane.state == .failed, !lane.problem.isEmpty {
                PlanNote(icon: "exclamationmark.triangle.fill", text: lane.problem, color: C.del)
                    .accessibilityIdentifier("plan.lane.\(lane.laneID).problem")
            }
            if !lane.why.isEmpty {
                PlanNote(icon: "arrow.turn.down.right", text: lane.why, color: C.mute)
                    .accessibilityIdentifier("plan.lane.\(lane.laneID).why")
            }
        }
    }

    /// Its `waits` names the owner: his test, his answer, his yes.
    private var waitsOnOwner: Bool { lane.state == .needsYou || waitsForYes }

    // MARK: Its boxes

    @ViewBuilder private func boxView(_ box: PlanLayout.Box) -> some View {
        switch box.kind {
        case .task(let line):
            PlanTaskRow(line: line, proposed: proposed, sending: values.sending, off: off, drop: { ask(.drop(line.task)) })
                .padding(.horizontal, P.boxInside)
                .padding(.vertical, P.boxVertical)
                .planBox(dashed: false)
                .accessibilityIdentifier("plan.box.\(box.id)")
        case .queue(let lines):
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    PlanTaskRow(line: line, proposed: proposed, sending: values.sending, off: off, drop: { ask(.drop(line.task)) })
                        .padding(.vertical, P.queueRowVertical)
                        .overlay(alignment: .top) {
                            if index > 0 { PhoneHairline().padding(.leading, P.numberWidth * PhoneTheme.factor(setting) + W.detailGap) }
                        }
                }
            }
            .padding(.horizontal, P.boxInside)
            .padding(.vertical, P.boxVertical - P.queueRowVertical)
            .planBox(dashed: false)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("plan.box.\(box.id)")
        case .step(let step):
            PlanStepBox(
                step: step, title: values.stepTitles[box.id] ?? PlanWords.title(of: step), proposed: proposed,
                sending: values.sending == .step(laneID: lane.laneID, kind: step.kind, on: step.state == .off), off: off
            ) {
                send(.step(laneID: lane.laneID, kind: step.kind, on: step.state == .off))
            }
            .accessibilityIdentifier("plan.box.\(box.id)")
        }
    }

    // MARK: Its foot

    /// Its PR, its workspace, and Stop while it runs.
    @ViewBuilder private var footer: some View {
        let pullRequest = ChiefLinks.pullRequest(lane.pullRequestURL)
        let workspace = values.workspaces[lane.workspaceID]
        let stops = plan.state == .running && !ended
        if !lane.pullRequestURL.isEmpty || (workspace != nil && openWorkspace != nil) || stops {
            // On one line when it fits, else each link on its own line and Stop under them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: P.footerGap) {
                    links(pullRequest: pullRequest, workspace: workspace)
                    Spacer(minLength: 0)
                    if stops { stopButton }
                }
                VStack(alignment: .leading, spacing: P.footerGap / 2) {
                    links(pullRequest: pullRequest, workspace: workspace)
                    if stops { stopButton.frame(maxWidth: .infinity, alignment: .trailing) }
                }
            }
            .padding(.top, P.footerTop)
        }
    }

    /// Its PR, as `ChiefLinks` takes it; an address that it refuses shows
    /// as plain text and opens nothing.
    @ViewBuilder private func links(pullRequest: (url: URL, label: String)?, workspace: String?) -> some View {
        if let pullRequest {
            footerLink(pullRequest.label, icon: "arrow.triangle.pull", trailing: "arrow.up.right") { openURL(pullRequest.url) }
                .accessibilityIdentifier("plan.lane.\(lane.laneID).pullRequest")
        } else if !lane.pullRequestURL.isEmpty {
            Text(lane.pullRequestURL)
                .phoneFont(P.metaSize, mono: true)
                .foregroundStyle(C.mute)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .accessibilityIdentifier("plan.lane.\(lane.laneID).pullRequestText")
        }
        if let workspace, let openWorkspace {
            footerLink(workspace, icon: "rectangle.stack", trailing: "chevron.right") { openWorkspace(lane.workspaceID) }
                .accessibilityLabel("Open \(workspace)")
                .accessibilityIdentifier("plan.lane.\(lane.laneID).workspace")
        }
    }

    private func footerLink(_ title: String, icon: String, trailing: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: P.buttonIconGap) {
                Image(systemName: icon)
                    .phoneFont(P.footerIcon)
                    .accessibilityHidden(true)
                Text(PlanText.part(title))
                    .phoneFont(P.footerSize, .medium)
                    .fixedSize()
                Image(systemName: trailing)
                    .phoneFont(P.footerIcon - 1, .semibold)
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(C.soft)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: P.chipButtonHeight)
    }

    private var stopButton: some View {
        let sending = values.sending == .stop(laneID: lane.laneID)
        return Button { ask(.stopLane(lane)) } label: {
            HStack(spacing: P.buttonIconGap) {
                if sending {
                    ProgressView().controlSize(.mini).tint(C.del)
                } else {
                    Image(systemName: "stop.fill")
                        .phoneFont(P.stopIcon, .semibold)
                        .accessibilityHidden(true)
                }
                Text(sending ? "Sending…" : "Stop")
                    .phoneFont(P.chipButtonSize, .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(off && !sending ? C.mute : C.del)
            .padding(.horizontal, P.chipButtonSide)
            .phoneMinHeight(P.chipButtonHeight, text: P.chipButtonSize)
            .background(Capsule().fill(C.raised))
            .fixedSize()
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: P.chipButtonHeight)
        .disabled(off)
        .accessibilityLabel("Stop \(lane.title)")
        .accessibilityValue(sending ? "Sending" : "")
        .accessibilityIdentifier("plan.lane.\(lane.laneID).stop")
    }
}

// MARK: A task

/// One task: in a box of its own, or a row of a queue.
private struct PlanTaskRow: View {
    var line: PlanLayout.TaskLine
    var proposed: Bool
    var sending: PlanCommand?
    var off: Bool
    var drop: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    private var task: BNPlanTask { line.task }
    private var dropped: Bool { task.state == .dropped }
    /// A task that did not start can be dropped, while the plan is proposed.
    private var drops: Bool { proposed && (task.state == .waiting || task.state == .unspecified) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
            Text(line.number)
                .phoneFont(P.numberSize, .medium, mono: true)
                .foregroundStyle(C.mute)
                .frame(minWidth: P.numberWidth * PhoneTheme.factor(setting), alignment: .leading)
                .fixedSize()
            VStack(alignment: .leading, spacing: P.taskLineGap) {
                HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                    Text(task.title)
                        .phoneFont(P.taskSize, .medium, lineHeight: P.taskLine)
                        .foregroundStyle(dropped ? C.mute : C.text)
                        .strikethrough(dropped, color: C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !task.size.isEmpty { PlanSize(size: task.size) }
                }
                meta
                if !line.waits.isEmpty, !dropped {
                    PlanNote(icon: "hourglass", text: line.waits, color: C.orange)
                }
                if task.state == .failed, !task.problem.isEmpty {
                    PlanNote(icon: "exclamationmark.triangle.fill", text: task.problem, color: C.del)
                }
            }
            if drops { cross }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.task.\(task.taskID)")
    }

    /// Its state while the plan runs, its kind, and its risk.
    private var meta: some View {
        let word = PlanWords.word(task.state)
        let shows = !proposed || dropped
        return HStack(alignment: .firstTextBaseline, spacing: P.noteGap) {
            if shows { PlanDot(color: PlanColors.of(word.tone, quiet: C.faint), pulses: word.tone == .working) }
            details(word: shows ? word : nil)
                .phoneFont(P.metaSize, lineHeight: P.metaLine)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func details(word: PlanWord?) -> Text {
        let dot = Text(PlanText.dot).foregroundColor(C.faint)
        var parts: [Text] = []
        if let word { parts.append(Text(PlanText.part(word.label)).foregroundColor(PlanColors.of(word.tone, quiet: C.soft))) }
        if !task.kind.isEmpty { parts.append(Text(PlanText.part(task.kind)).foregroundColor(C.mute)) }
        if task.highRisk { parts.append(Text(PlanText.part("High risk")).foregroundColor(C.amber)) }
        guard let first = parts.first else { return Text("") }
        return parts.dropFirst().reduce(first) { $0 + dot + $1 }
    }

    /// Drops the task, once the owner said so.
    private var cross: some View {
        let sending = sending == .drop(taskID: task.taskID)
        // The icon grows with the text; its frame with it.
        let side = P.crossIcon * PhoneTheme.factor(setting)
        return Button(action: drop) {
            ZStack {
                if sending {
                    ProgressView().controlSize(.mini).tint(C.soft)
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .phoneFont(P.crossIcon)
                        .foregroundStyle(off ? C.faint : C.mute)
                }
            }
            .frame(width: side, height: side)
        }
        .buttonStyle(PhonePlainStyle())
        // The hit area is 44 by 44 at least; the row keeps its height.
        .tapTarget(width: side, height: side)
        .disabled(off)
        .accessibilityLabel("Drop \(line.number), \(task.title)")
        .accessibilityValue(sending ? "Sending" : "")
        .accessibilityIdentifier("plan.task.\(task.taskID).drop")
    }
}

// MARK: A step

/// A review or the owner's test: a dashed box. On a proposed plan the whole
/// box is its switch.
private struct PlanStepBox: View {
    var step: BNPlanStep
    var title: String
    var proposed: Bool
    var sending: Bool
    var off: Bool
    var toggle: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    private var isOff: Bool { step.state == .off }

    var body: some View {
        if proposed {
            Button(action: toggle) { content }
                .buttonStyle(PhonePlainStyle())
                .disabled(off)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(sending ? "Sending" : isOff ? "Off" : "On")
                .accessibilityHint(isOff ? "Switches the step on" : "Switches the step off")
                .accessibilityAddTraits(.isButton)
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: W.detailGap) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Image(systemName: step.kind == .ownerTest ? "hand.tap" : "eye")
                    .phoneFont(P.stepIcon, .medium)
                    .foregroundStyle(isOff ? C.faint : C.soft)
                    .frame(minWidth: P.numberWidth * PhoneTheme.factor(setting), alignment: .leading)
                    .accessibilityHidden(true)
                steps
            }
            if proposed { PlanSwitch(on: !isOff, sending: sending, off: off) }
        }
        .padding(.horizontal, P.boxInside)
        .padding(.vertical, P.boxVertical)
        .frame(minHeight: PhoneTheme.Metric.tap)
        .planBox(dashed: true)
        .contentShape(RoundedRectangle(cornerRadius: P.boxRadius, style: .continuous))
    }

    /// Its title, its state, and the review's points.
    private var steps: some View {
        VStack(alignment: .leading, spacing: P.taskLineGap) {
            Text(title)
                .phoneFont(P.taskSize, .medium, lineHeight: P.taskLine)
                .foregroundStyle(isOff ? C.mute : C.text)
                .fixedSize(horizontal: false, vertical: true)
            if let meta { meta.phoneFont(P.metaSize, lineHeight: P.metaLine).fixedSize(horizontal: false, vertical: true) }
            if !step.note.isEmpty, !proposed {
                Text(step.note)
                    .phoneFont(P.noteSize, lineHeight: P.noteLine)
                    .foregroundStyle(C.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Its state while the plan runs ("Done · 2 rounds"), or "Off".
    private var meta: Text? {
        let word = PlanWords.word(step)
        let shows = !proposed || isOff
        let rounds = step.kind == .review && step.rounds > 0 ? (step.rounds == 1 ? "1 round" : "\(step.rounds) rounds") : ""
        var parts: [Text] = []
        if shows { parts.append(Text(PlanText.part(word.label)).foregroundColor(PlanColors.of(word.tone, quiet: C.soft))) }
        if !rounds.isEmpty, !proposed { parts.append(Text(PlanText.part(rounds)).foregroundColor(C.mute)) }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { $0 + Text(PlanText.dot).foregroundColor(C.faint) + $1 }
    }
}

/// The switch of a step, flat in the theme: the accent when on.
private struct PlanSwitch: View {
    var on: Bool
    var sending: Bool
    var off: Bool

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = min(PhoneTheme.factor(setting), 1.3)
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule()
                .fill(on ? C.accent : C.hover)
                .frame(width: P.switchWidth * factor, height: P.switchHeight * factor)
            Circle()
                .fill(on ? C.bg : C.soft)
                .frame(width: P.switchKnob * factor, height: P.switchKnob * factor)
                .padding(.horizontal, (P.switchHeight - P.switchKnob) / 2 * factor)
                .overlay {
                    if sending { ProgressView().controlSize(.mini).tint(on ? C.accent : C.bg) }
                }
        }
        .opacity(off && !sending ? P.dimmed : 1)
        .animation(.snappy, value: on)
        .accessibilityHidden(true)
    }
}

// MARK: Parts

/// The line between two boxes of a lane.
private struct PlanLink: View {
    var body: some View {
        Rectangle()
            .fill(C.lineStrong)
            .frame(width: P.linkWidth, height: P.link)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

/// The state of a lane: its word in the color of its tone, on a wash of it.
private struct PlanChip: View {
    var word: PlanWord

    var body: some View {
        let color = PlanColors.of(word.tone)
        Text(word.label)
            .phoneFont(PhoneTheme.Stage.size, .medium)
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, PhoneTheme.Stage.side)
            .phoneMinHeight(PhoneTheme.Stage.height, text: PhoneTheme.Stage.size)
            .background(RoundedRectangle(cornerRadius: PhoneTheme.Stage.radius, style: .continuous).fill(color.opacity(PhoneTheme.Stage.wash)))
            .fixedSize()
    }
}

/// The size of a task: "S", "M" or "L".
private struct PlanSize: View {
    var size: String

    var body: some View {
        Text(size)
            .phoneFont(P.sizeSize, .semibold, mono: true)
            .foregroundStyle(C.soft)
            .padding(.horizontal, P.sizeSide)
            .phoneMinHeight(P.sizeHeight, text: P.sizeSize, mono: true)
            .overlay(RoundedRectangle(cornerRadius: P.sizeRadius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
            .fixedSize()
            .accessibilityLabel("Size \(size)")
    }
}

/// A line with a small icon: what a lane or a task waits for, why it is
/// after another, what failed.
struct PlanNote: View {
    var icon: String
    var text: String
    var color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: P.noteGap) {
            Image(systemName: icon)
                .phoneFont(P.noteIcon, .medium)
                .accessibilityHidden(true)
            Text(text)
                .phoneFont(P.noteSize, lineHeight: P.noteLine)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A box of a lane: `bg` on the card, a hairline around it; a step's is
    /// dashed and has no fill.
    fileprivate func planBox(dashed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: P.boxRadius, style: .continuous)
        return frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(dashed ? Color.clear : C.bg))
            .overlay(
                shape.strokeBorder(
                    dashed ? C.lineStrong : C.line, style: StrokeStyle(lineWidth: dashed ? P.linkWidth : PhoneTheme.Metric.hairline, dash: dashed ? P.dash : []))
            )
    }
}
