import BastionKit
import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1 rule 3, the rules of 10.3 rules 1 to 3).
// The strip of what Chief does, above the message box. In a thread: each
// held action with the ring of its hold and Undo, each draft with Send, Edit
// and Drop, each action that failed in the last minute with its problem, and
// each plan that is proposed or runs with its cost line and Open. In any
// other chat: the drafts that wait for that chat, while its workspace is at
// "Chief drafts". The rows are values; the composer keeps what was tapped
// (`ChatComposer`), so a double tap sends once.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChiefStrip

/// One row of the strip.
struct ChiefStripRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// It runs at `runsAtMs` unless the owner undoes it. Both times are the host's.
        case held(createdMs: UInt64, runsAtMs: UInt64)
        /// It waits for the owner's Send.
        case draft
        /// It failed at `endedMs`: `problem` says why, in one sentence for the owner.
        case failed(problem: String, endedMs: UInt64)
        /// A plan of the thread: its word and its tone, and Open.
        case plan(PlanWord)
    }

    /// The action, or the plan.
    var id: String
    var kind: Kind
    /// "→ Bastion / beijing / Fix the login", "Draft → Bastion / tokyo / Billing page", the title of a plan.
    var place: String
    /// The same with the project left out, for a narrow row (`ChiefWhere.short`).
    var shortPlace: String
    /// The first line of the text; the cost line of a plan.
    var line: String
    /// The whole text of a draft: what Edit puts in the message box.
    var text: String = ""

    var isPlan: Bool { if case .plan = kind { true } else { false } }
}

extension ChiefStripRow {
    /// The rows of a thread, in the order of 10.3 rule 1: the held actions,
    /// the drafts, the actions that failed in the last minute before
    /// `nowMs`, then the plans.
    static func thread(_ chief: ChiefState, threadID: String, nowMs: UInt64) -> [ChiefStripRow] {
        chief.held(ofThread: threadID).map { row($0, inItsChat: false) }
            + chief.drafts(ofThread: threadID).map { row($0, inItsChat: false) }
            + chief.failed(ofThread: threadID, nowMs: nowMs).map { row($0, inItsChat: false) }
            + chief.plans(ofThread: threadID).map(row)
    }

    /// The rows of a chat that is not a thread: the drafts for it, while its
    /// workspace is at "Chief drafts".
    static func drafts(forChat chatID: String, in work: WorkState) -> [ChiefStripRow] {
        work.chiefDrafts(forChat: chatID).map { row($0, inItsChat: true) }
    }

    /// The row of an action. `inItsChat`: a draft above the box of the chat
    /// that it is for, which needs no "→" line.
    static func row(_ action: BNChiefAction, inItsChat: Bool) -> ChiefStripRow {
        let kind: Kind
        switch action.state {
        case .held: kind = .held(createdMs: action.createdMs, runsAtMs: action.runsAtMs)
        case .failed: kind = .failed(problem: action.problem, endedMs: action.endedMs)
        default: kind = .draft
        }
        let what = Self.what(action.kind)
        let draft = kind == .draft ? "Draft" : ""
        let place = inItsChat ? draftHere : joined([draft, what, ChiefWhere.line(action)])
        let short = inItsChat ? draftHere : joined([draft, what, ChiefWhere.short(action)])
        let first = firstLine(action.text)
        return ChiefStripRow(
            id: action.actionID, kind: kind, place: place, shortPlace: short,
            line: first.isEmpty && action.kind == .stopChat ? stopLine : first, text: action.text)
    }

    /// The row of a plan: its title, its word, and its cost line.
    static func row(_ plan: BNPlan) -> ChiefStripRow {
        // A plan that waits for the owner's yes says so in the color of "Needs you".
        let word =
            PlanWords.waitsForYes(plan)
            ? PlanWord(PlanWords.changedLine, .needsYou) : plan.state == .proposed ? PlanWord(waitsForStart, .needsYou) : PlanWords.word(plan.state)
        let title = plan.title.isEmpty ? "Plan" : plan.title
        return ChiefStripRow(id: plan.planID, kind: .plan(word), place: title, shortPlace: title, line: plan.cost)
    }

    /// The word of a proposed plan: it waits for the owner's Start.
    static let waitsForStart = "Waits for your Start"

    /// The line of a draft above the box of its own chat.
    static let draftHere = "Chief's draft for this chat"
    /// The line of a stop, which has no text.
    static let stopLine = "Stops the turn that runs there."

    /// The word of a kind of action before its "→" line: nothing for a message.
    static func what(_ kind: BNChiefActionKind) -> String {
        switch kind {
        case .startWorkspace: "New workspace"
        case .startChat: "New chat"
        case .stopChat: "Stop"
        default: ""
        }
    }

    /// The first line of `text` that holds more than white space.
    static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }

    private static func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: The hold

    /// What is left of the hold of a held row at `date`, on the phone's
    /// clock: the share of the hold, 1 to 0, and the whole seconds, rounded
    /// up. Read from the clock at each frame, so the ring is right at once
    /// when the app comes back from the background.
    static func left(createdMs: UInt64, runsAtMs: UInt64, at date: Date) -> (share: Double, seconds: Int) {
        let now = RetryTicks.ms(date)
        guard runsAtMs > now else { return (0, 0) }
        let hold = max(runsAtMs > createdMs ? runsAtMs - createdMs : 0, 1)
        let rest = runsAtMs - now
        let (sum, over) = rest.addingReportingOverflow(999)
        let seconds = over ? (rest / 1000) : (sum / 1000)
        return (min(1, Double(rest) / Double(hold)), Int(min(seconds, UInt64(Int.max))))
    }

    /// The failed rows go a minute after their end (`Limits.chiefFailedShown`), on the host's clock.
    static func shown(_ rows: [ChiefStripRow], at date: Date) -> [ChiefStripRow] {
        let now = RetryTicks.ms(date)
        let shownMs = UInt64(Limits.chiefFailedShown * 1000)
        return rows.filter { row in
            guard case .failed(_, let endedMs) = row.kind else { return true }
            return now < shownMs || endedMs > now - shownMs
        }
    }
}

/// The buttons of a row.
enum ChiefStripButton: Equatable, Sendable {
    case undo, send, edit, drop, open

    var title: String {
        switch self {
        case .undo: "Undo"
        case .send: "Send"
        case .edit: "Edit"
        case .drop: "Drop"
        case .open: "Open"
        }
    }

    /// The decision that the button sends, or nil for Edit and Open.
    var decision: BNChiefDecisionKind? {
        switch self {
        case .undo: .undo
        case .send: .send
        case .drop: .drop
        case .edit, .open: nil
        }
    }
}

/// Where the decision of a row is (10.3 rule 3).
enum ChiefStripRowState: Equatable, Sendable {
    case idle
    /// On its way: the button says "Sending…" and every button of the row is off.
    case sending(BNChiefDecisionKind)
    /// The host took it: the row says so until it leaves the strip.
    case done(BNChiefDecisionKind)
    /// The host refused it, or did not answer: the row says why, and its buttons are on again.
    case failed(BNChiefDecisionKind, String)

    /// "Undone", "Sent", "Dropped".
    static func doneWord(_ decision: BNChiefDecisionKind) -> String {
        switch decision {
        case .undo: "Undone"
        case .drop: "Dropped"
        default: "Sent"
        }
    }

    /// "Not undone: …", "Not sent: …", "Not dropped: …".
    static func failedLine(_ decision: BNChiefDecisionKind, _ reason: String) -> String {
        let word = decision == .undo ? "Not undone" : decision == .drop ? "Not dropped" : "Not sent"
        return "\(word): \(PhoneModel.clause(reason))."
    }
}

/// The IDs that the tests and the Simulator find the parts of Chief by.
enum ChiefPhoneID {
    static let tab = "screen.chief"
    static let thread = "screen.chief-thread"
    static let newThread = "chief.newThread"
    static let tryAgain = "chief.tryAgain"
    static let strip = "chief.strip"
    static let levelChip = "chat.level"
    static let levelSheet = "sheet.level"
    static let takeBack = "level.takeBack"
    static let editing = "composer.editingDraft"
    static let stopEditing = "composer.stopEditing"

    static func threadRow(_ recordID: String, _ chatID: String) -> String { "chief.thread.\(recordID).\(chatID)" }
    static func stripRow(_ id: String) -> String { "chief.strip.\(id)" }
    static func button(_ button: ChiefStripButton, _ id: String) -> String { "chief.strip.\(id).\(button.title.lowercased())" }
    static func level(_ level: BNWorkspaceLevel) -> String { "level.\(WorkspaceLevels.name(level).lowercased().replacingOccurrences(of: " ", with: "-"))" }
    static func author(_ id: String) -> String { "chat.author.\(id)" }
}

/// The strip: one card of rows, as wide as the composer, over it. Past
/// `tallest` of `height` it scrolls.
struct ChiefStripView: View {
    var rows: [ChiefStripRow]
    /// The draft whose text is in the message box now, if any.
    var editing: String?
    /// The state of each row's decision, by its ID; a row with none is idle.
    var states: [String: ChiefStripRowState] = [:]
    /// The clock of the ring and of the failed rows: a picture gives a fixed one.
    var now: @Sendable () -> Date
    /// The height of the screen above the keyboard: the strip takes at most a share of it.
    var height: CGFloat
    var tap: @MainActor (ChiefStripRow, ChiefStripButton) -> Void

    /// One more each second while a failed row shows: it leaves on the minute.
    @State private var tick = 0
    @Environment(\.phoneStillPicture) private var still

    var body: some View {
        let _ = tick
        let shown = ChiefStripRow.shown(rows, at: now())
        Group {
            if !shown.isEmpty { card(shown) }
        }
        .task(id: rows.map(\.id)) {
            guard !still else { return }
            while !Task.isCancelled,
                ChiefStripRow.shown(rows, at: now()).contains(where: { if case .failed = $0.kind { true } else { false } })
            {
                try? await Task.sleep(for: .seconds(1))
                tick += 1
            }
        }
    }

    private func card(_ shown: [ChiefStripRow]) -> some View {
        let shape = RoundedRectangle(cornerRadius: S.radius, style: .continuous)
        let list = VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                ChiefStripRowView(row: row, editing: editing == row.id, state: states[row.id] ?? .idle, now: now, tap: tap)
                    .overlay(alignment: .top) {
                        if index > 0 { PhoneHairline().padding(.leading, S.inside + S.glyph + S.glyphGap) }
                    }
                    .transition(.opacity)
            }
        }
        // The rows as high as they are; past the share of the screen, they scroll.
        return ViewThatFits(in: .vertical) {
            list
            ScrollView { list }
                // More rows under the fold: the card fades into its foot.
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [C.surface.opacity(0), C.surface], startPoint: .top, endPoint: .bottom)
                        .frame(height: PhoneTheme.Chat.fade)
                        .allowsHitTesting(false)
                }
        }
        .frame(maxHeight: max(S.glyph * 3, height * S.tallest))
        .fixedSize(horizontal: false, vertical: true)
        .background(shape.fill(C.surface))
        .clipShape(shape)
        .overlay(shape.strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .padding(.horizontal, PhoneTheme.Composer.side)
        .padding(.bottom, S.bottom)
        .animation(still ? nil : .snappy(duration: 0.25), value: shown.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ChiefPhoneID.strip)
    }
}

/// One row: its glyph, its place and line, and its buttons.
private struct ChiefStripRowView: View {
    var row: ChiefStripRow
    var editing: Bool
    var state: ChiefStripRowState
    var now: @Sendable () -> Date
    var tap: @MainActor (ChiefStripRow, ChiefStripButton) -> Void

    @Environment(\.dynamicTypeSize) private var setting

    private var buttons: [ChiefStripButton] {
        switch row.kind {
        case .held: [.undo]
        case .draft: [.send, .edit, .drop]
        case .failed: []
        case .plan: [.open]
        }
    }

    /// One button at the right of the text (Undo, Open); the three of a
    /// draft go under it, and every button does at the largest sizes, so
    /// the text has the whole width.
    private var under: Bool { buttons.count > 1 || setting.isAccessibilitySize }

    var body: some View {
        HStack(alignment: .top, spacing: S.glyphGap) {
            glyph
            VStack(alignment: .leading, spacing: 0) {
                if under {
                    words
                    controls.padding(.top, S.buttonsTop)
                } else {
                    HStack(alignment: .center, spacing: S.buttonGapToText) {
                        words
                        Spacer(minLength: 0)
                        controls
                    }
                }
                if case .failed(let decision, let reason) = state {
                    Text(ChiefStripRowState.failedLine(decision, reason))
                        .phoneFont(S.failureSize)
                        .foregroundStyle(C.del)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, S.failureTop)
                        .accessibilityIdentifier(ChiefPhoneID.stripRow(row.id) + ".error")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, S.inside)
        .padding(.vertical, S.rowVertical)
        .background(editing ? C.raised.opacity(0.55) : .clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ChiefPhoneID.stripRow(row.id))
    }

    // MARK: Glyph

    @ViewBuilder private var glyph: some View {
        let side = S.glyph * PhoneTheme.factor(setting)
        Group {
            switch row.kind {
            case .held(let createdMs, let runsAtMs):
                HoldRing(createdMs: createdMs, runsAtMs: runsAtMs, now: now)
            case .draft:
                icon("square.and.pencil", C.orange)
            case .failed:
                icon("exclamationmark", C.del)
            case .plan(let word):
                icon("rectangle.split.3x1", ChiefStripRowView.color(word.tone))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private func icon(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .phoneFont(S.glyphIcon, .semibold)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Circle().fill(color.opacity(PhoneTheme.Machines.glyphWash)))
    }

    /// The color of a tone of a plan.
    static func color(_ tone: PlanTone) -> Color {
        switch tone {
        case .quiet: C.mute
        case .working: C.amber
        case .needsYou: C.orange
        case .inReview: C.blue
        case .done: C.add
        case .failed: C.del
        }
    }

    // MARK: Words

    private var words: some View {
        VStack(alignment: .leading, spacing: S.lineGap) {
            place
            second
        }
        .accessibilityElement(children: .combine)
    }

    /// The whole "→" line when it fits on one line, else the short one, which wraps.
    @ViewBuilder private var place: some View {
        let weight: Font.Weight = row.isPlan ? .semibold : .medium
        let color = row.isPlan ? C.text : C.soft
        ViewThatFits(in: .horizontal) {
            Text(row.place).lineLimit(1).fixedSize()
            Text(row.shortPlace).lineLimit(1).fixedSize()
            Text(row.shortPlace).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .phoneFont(row.isPlan ? S.textSize : S.placeSize, weight)
        .foregroundStyle(color)
    }

    @ViewBuilder private var second: some View {
        switch row.kind {
        case .failed(let problem, _):
            Text(problem.isEmpty ? "It did not run." : problem)
                .phoneFont(S.textSize, lineHeight: S.textLine)
                .foregroundStyle(C.del)
                .fixedSize(horizontal: false, vertical: true)
        case .plan(let word):
            (Text(word.label).foregroundStyle(Self.color(word.tone)).fontWeight(.medium)
                + Text(row.line.isEmpty ? "" : " · " + row.line).foregroundStyle(C.mute))
                .phoneFont(S.placeSize, lineHeight: S.textLine)
                .fixedSize(horizontal: false, vertical: true)
        case .held, .draft:
            if !row.line.isEmpty {
                Text(row.line)
                    .phoneFont(S.textSize, lineHeight: S.textLine)
                    .foregroundStyle(C.body)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Buttons

    @ViewBuilder private var controls: some View {
        if case .done(let decision) = state {
            HStack(spacing: S.editGap) {
                Image(systemName: "checkmark").phoneFont(S.editIcon, .bold)
                Text(ChiefStripRowState.doneWord(decision)).phoneFont(S.buttonSize, .medium)
            }
            .foregroundStyle(C.add)
            .phoneMinHeight(S.buttonHeight, text: S.buttonSize)
            .fixedSize()
            .accessibilityElement(children: .combine)
        } else if case .held(_, let runsAtMs) = row.kind {
            // Once the hold is over the host runs it: Undo would come too late.
            ChiefTicking(every: 0.25) {
                button(.undo, over: RetryTicks.ms(now()) >= runsAtMs)
            }
        } else if under {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: S.buttonGap) { ForEach(buttons, id: \.title) { button($0) } }
                VStack(alignment: .leading, spacing: S.buttonGap) { ForEach(buttons, id: \.title) { button($0) } }
            }
        } else {
            ForEach(buttons, id: \.title) { button($0) }
        }
    }

    private var sending: BNChiefDecisionKind? {
        if case .sending(let decision) = state { decision } else { nil }
    }

    private func button(_ kind: ChiefStripButton, over: Bool = false) -> some View {
        let isSending = kind.decision != nil && kind.decision == sending
        // While a decision of the row is on its way, every button of the row is off.
        let off = over || sending != nil || (kind == .edit && editing)
        let filled = kind == .send
        let title = isSending ? "Sending…" : (kind == .edit && editing ? "Editing" : over ? "Sending…" : kind.title)
        return Button { tap(row, kind) } label: {
            HStack(spacing: S.editGap) {
                if isSending || over { ProgressView().controlSize(.mini).tint(filled ? C.bg : C.soft) }
                Text(title)
                    .phoneFont(S.buttonSize, filled ? .semibold : .medium)
                    .lineLimit(1)
            }
            .foregroundStyle(filled ? (off && !isSending ? C.soft : C.bg) : (off && !isSending && !over ? C.mute : C.text))
            .padding(.horizontal, S.buttonSide)
            .phoneMinHeight(S.buttonHeight, text: S.buttonSize)
            .background(Capsule().fill(filled ? (off && !isSending ? C.hover : C.text) : C.raised))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: S.buttonHeight)
        .disabled(off)
        .accessibilityLabel(kind.title)
        .accessibilityValue(isSending || over ? "Sending" : "")
        .accessibilityIdentifier(ChiefPhoneID.button(kind, row.id))
    }
}

/// The ring of a held action: it empties over the hold, clockwise, with
/// the seconds left inside. It reads the clock at each frame.
private struct HoldRing: View {
    var createdMs: UInt64
    var runsAtMs: UInt64
    var now: @Sendable () -> Date

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        ChiefTicking(every: 1.0 / 30) {
            let left = ChiefStripRow.left(createdMs: createdMs, runsAtMs: runsAtMs, at: now())
            let line = S.ringLine * PhoneTheme.factor(setting)
            ZStack {
                Circle().stroke(C.lineStrong, lineWidth: line)
                Circle()
                    .trim(from: 0, to: left.share)
                    .stroke(C.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // Clockwise from the top, as a clock's hand goes: the part that is left is the part not passed.
                    .scaleEffect(x: -1, y: 1)
                Text("\(left.seconds)")
                    .phoneFont(S.ringSize, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(C.text)
            }
            .padding(line / 2)
        }
    }
}

/// Draws `content` again every `every` seconds, from the clock that it
/// reads; a still picture draws it once.
private struct ChiefTicking<Content: View>: View {
    var every: TimeInterval
    @ViewBuilder var content: () -> Content

    @Environment(\.phoneStillPicture) private var still

    var body: some View {
        if still {
            content()
        } else {
            TimelineView(.periodic(from: .now, by: every)) { _ in content() }
        }
    }
}
