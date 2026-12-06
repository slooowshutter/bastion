import AppKit
import BastionKit
import SwiftUI

// Card A3002 (CONTRACTS-30.md 10.3 rules 1 to 3). The strip above the
// message box of a chat: what Chief does, where the owner types. In a
// thread of Chief: each held action with a ring that empties over the hold
// and Undo, each draft with Send, Edit and Drop, each action that failed in
// the last minute with its problem, and each plan that is proposed or runs
// with its cost and Open. In any other chat: the drafts that wait for that
// chat, while its workspace is at "Chief drafts".
//
// The strip takes no room with no row. It sits right above the message box
// and grows upward from it, at most `Theme.ChiefChat.rowsShown` rows high,
// then scrolls. The most pressing row is nearest the box: the plans at the
// top, then the failures, the drafts, and the held actions last.
//
// The rows are values (`ChiefStripRows.rows`, from the host's store and
// what the controller keeps of the owner's clicks); the view draws them and
// reports each click (`ChiefStripAction`). A held row reads the clock of
// the host at each tick: its ring and its "Sends in 3 s" come from
// `runs_at_ms`, never from a timer started when the row came, so they are
// right after the Mac wakes. At its end the row says "Sending…" until the
// host says DONE and the store drops it.

/// The IDs that the tests and the pictures find the strip by. A row and
/// its parts carry the ID of their action, or of their plan.
enum ChiefStripID {
    static let strip = "chief.strip"
    static func row(_ id: String) -> String { "chief.strip.row.\(id)" }
    static func head(_ id: String) -> String { "chief.strip.head.\(id)" }
    static func text(_ id: String) -> String { "chief.strip.text.\(id)" }
    static func ring(_ id: String) -> String { "chief.strip.ring.\(id)" }
    static func undo(_ id: String) -> String { "chief.strip.undo.\(id)" }
    static func send(_ id: String) -> String { "chief.strip.send.\(id)" }
    static func edit(_ id: String) -> String { "chief.strip.edit.\(id)" }
    static func drop(_ id: String) -> String { "chief.strip.drop.\(id)" }
    static func cancel(_ id: String) -> String { "chief.strip.cancel.\(id)" }
    static func open(_ id: String) -> String { "chief.strip.open.\(id)" }

    // Who wrote a prompt (10.3 rule 4), in the list of the chat, by the ID of the row of the prompt.

    /// The line above a bubble that the owner did not write: the author's mark or sign, and name.
    static func author(_ rowID: String) -> String { "chief.author.\(rowID)" }
    /// The head of a voice message, drawn smaller and quiet.
    static func voiceHead(_ rowID: String) -> String { "chief.author.voiceHead.\(rowID)" }
    /// A fenced block of a voice message, drawn as a quoted passage: 0 the owner's own words, 1 the voice agent's reading.
    static func voicePassage(_ rowID: String, _ index: Int) -> String { "chief.author.voicePassage.\(rowID).\(index)" }
    /// The line that opens a folded wake, or closes it.
    static func fold(_ rowID: String) -> String { "chief.author.fold.\(rowID)" }
}

/// A row of the strip: an action of Chief, or a plan, on one host.
struct ChiefStripKey: Hashable, Sendable {
    var hostID: String
    /// The action's ID, or the plan's.
    var id: String
}

/// What one row shows.
struct ChiefStripRow: Equatable {
    enum Kind: Equatable {
        /// It runs at `runsAtMs` on the host's clock unless the owner undoes it.
        case held(createdMs: UInt64, runsAtMs: UInt64)
        case draft
        case failed
        case plan
    }

    /// Where the owner's click is.
    enum State: Equatable {
        case ready
        /// A click went to the host, or the host said yes and the row is
        /// still in the store: "Sending…", its buttons off.
        case sending
        /// The host said no: its words, on the row. The buttons are on again.
        case refused(String)
        /// Its text is in the message box (Edit): Send sends that text.
        case editing
    }

    var key: ChiefStripKey
    var kind: Kind
    /// The quiet words after the first line's label: "→ project / workspace
    /// / chat", the thread of a draft in its own chat, the cost of a plan.
    var place: String
    /// The second line: the first line of the action's text, the problem of
    /// a failure, the title of a plan.
    var text: String
    /// A plan's label and tone.
    var plan: PlanWord?
    /// A draft shown in the chat it waits for, not in a thread.
    var inItsChat = false
    var state: State = .ready
    /// True while this draft is bound to the composer box (kept even when `state` is `.refused`).
    var isEditing = false

    /// The label of the first line at `nowMs` on the host's clock.
    func label(nowMs: UInt64) -> String {
        if case .refused(let words) = state { return words }
        switch kind {
        case .held(_, let runsAtMs):
            if state != .ready || nowMs >= runsAtMs { return ChiefStripWords.sending }
            return ChiefStripWords.sendsIn(msLeft: runsAtMs - nowMs)
        case .draft:
            switch state {
            case .sending: return ChiefStripWords.sending
            case .editing: return ChiefStripWords.editing
            default: return inItsChat ? ChiefStripWords.draftHere : ChiefStripWords.draft
            }
        case .failed: return ChiefStripWords.failed
        case .plan: return plan?.label ?? ""
        }
    }

    /// The share of the hold that is left at `nowMs`, 1 to 0. 1 for a row that holds nothing.
    func ringLeft(nowMs: UInt64) -> Double {
        guard case .held(let createdMs, let runsAtMs) = kind, runsAtMs > createdMs else { return 0 }
        guard nowMs < runsAtMs, state == .ready || isRefused else { return 0 }
        let left = Double(runsAtMs - max(nowMs, createdMs)) / Double(runsAtMs - createdMs)
        return min(1, max(0, left))
    }

    /// Undo, Send and Drop take a click: no click is on its way, and a held action still waits.
    func takesClick(nowMs: UInt64) -> Bool {
        guard state == .ready || state == .editing || isRefused else { return false }
        if case .held(_, let runsAtMs) = kind { return nowMs < runsAtMs }
        return true
    }

    var isRefused: Bool {
        if case .refused = state { return true }
        return false
    }
}

/// The words of the strip.
enum ChiefStripWords {
    static let sending = "Sending…"
    static let editing = "Editing in the message box"
    static let draft = "Draft"
    static let draftHere = "Draft from Chief"
    static let failed = "Failed"
    static let undo = "Undo"
    static let send = "Send"
    static let edit = "Edit"
    static let drop = "Drop"
    static let cancel = "Cancel"
    static let open = "Open"
    static let planWaits = "Plan waits for your yes"
    /// The second line of a draft while its text is in the message box.
    static let editingHint = "Send sends the message box as this draft. Cancel puts back what you had typed."
    /// The thread that wrote a draft, on the row in its chat: "“Get the login fix moving”". Empty: no title.
    static func thread(_ title: String) -> String {
        title.isEmpty ? "" : "“\(title)”"
    }
    /// The label of a refusal: what did not happen, then the host's words.
    static func notUndone(_ words: String) -> String { "Not undone: \(words)" }
    static func notSent(_ words: String) -> String { "Not sent: \(words)" }
    static func notDropped(_ words: String) -> String { "Not dropped: \(words)" }

    /// "Sends in 3 s": the whole seconds left, rounded up, so the count never says 0 before the end.
    static func sendsIn(msLeft: UInt64) -> String {
        let (sum, over) = msLeft.addingReportingOverflow(999)
        let seconds = over ? (msLeft / 1000) : (sum / 1000)
        return "Sends in \(seconds) s"
    }

    /// The label of a plan: one that waits for the owner's yes says so (a proposed plan its Start, a running one
    /// that Chief changed its "Yes, go on"), else its state.
    static func plan(_ plan: BNPlan) -> PlanWord {
        if plan.state == .proposed { return PlanWord(planWaits, .needsYou) }
        if PlanWords.waitsForYes(plan) { return PlanWord(PlanWords.changedLine, .needsYou) }
        let word = PlanWords.word(plan.state)
        return PlanWord("\(word.label) plan", word.tone)
    }

    /// The first line of a text that has something on it, without its spaces at both ends.
    static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }
}

/// What the controller keeps of the owner's clicks on the rows of one
/// controller, by row: the rows draw it.
struct ChiefStripMarks: Equatable {
    /// A click went to the host and its answer did not come.
    var sending: Set<ChiefStripKey> = []
    /// The host said yes; the row stays "Sending…" until the store drops it.
    var answered: Set<ChiefStripKey> = []
    /// The host said no: the words of the row.
    var refused: [ChiefStripKey: String] = [:]
    /// The drafts whose text is in a message box.
    var editing: Set<ChiefStripKey> = []

    func state(_ key: ChiefStripKey) -> ChiefStripRow.State {
        if sending.contains(key) || answered.contains(key) { return .sending }
        if let words = refused[key] { return .refused(words) }
        if editing.contains(key) { return .editing }
        return .ready
    }
}

/// The rows of the strip of a chat. Pure.
enum ChiefStripRows {
    /// The rows of chat `chatID` of host `hostID` at `nowMs` on the host's
    /// clock, from the top down. A thread of Chief: its plans, its actions
    /// that failed in the last `Limits.chiefFailedShown`, its drafts and its
    /// held actions. Any other chat: the drafts for it, while its workspace
    /// is at "Chief drafts" (`WorkState.chiefDrafts(forChat:)`).
    static func rows(in work: WorkState, hostID: String, chatID: String, nowMs: UInt64, marks: ChiefStripMarks) -> [ChiefStripRow] {
        let chief = work.chief
        func row(_ action: BNChiefAction, _ kind: ChiefStripRow.Kind, text: String, place: String? = nil, here: Bool = false) -> ChiefStripRow {
            let key = ChiefStripKey(hostID: hostID, id: action.actionID)
            return ChiefStripRow(
                key: key, kind: kind, place: place ?? ChiefWhere.line(action), text: text, inItsChat: here,
                state: kind == .failed ? .ready : marks.state(key),
                isEditing: kind == .draft && marks.editing.contains(key))
        }
        guard work.isChiefThread(chatID) else {
            return work.chiefDrafts(forChat: chatID).map { action in
                // In its own chat, the place is the thread that wrote it.
                let thread = work.chats.first { $0.chatID == action.threadID }?.title ?? ""
                return row(action, .draft, text: ChiefStripWords.firstLine(action.text), place: ChiefStripWords.thread(thread), here: true)
            }
        }
        let plans = chief.plans(ofThread: chatID).map { plan in
            ChiefStripRow(
                key: ChiefStripKey(hostID: hostID, id: plan.planID), kind: .plan, place: plan.cost, text: plan.title, plan: ChiefStripWords.plan(plan))
        }
        let failed = chief.failed(ofThread: chatID, nowMs: nowMs).map { row($0, .failed, text: $0.problem) }
        let drafts = chief.drafts(ofThread: chatID).map { row($0, .draft, text: ChiefStripWords.firstLine($0.text)) }
        let held = chief.held(ofThread: chatID).map { action in
            row(action, .held(createdMs: action.createdMs, runsAtMs: action.runsAtMs), text: ChiefStripWords.firstLine(action.text))
        }
        return plans + failed + drafts + held
    }

    /// When the first failed row of `rows` leaves the strip, on the host's clock. `nil`: none shows.
    static func nextExpiry(in work: WorkState, chatID: String, nowMs: UInt64) -> UInt64? {
        guard work.isChiefThread(chatID) else { return nil }
        let shownMs = UInt64(Limits.chiefFailedShown * 1000)
        return work.chief.failed(ofThread: chatID, nowMs: nowMs).map {
            let (end, over) = $0.endedMs.addingReportingOverflow(shownMs)
            return over ? .max : end
        }.min()
    }
}

/// A click on a row.
enum ChiefStripAction: Equatable {
    /// Undo, Send and Drop: a command to the host.
    var sendsToTheHost: Bool {
        switch self {
        case .undo, .send, .drop: true
        case .edit, .cancelEdit, .openPlan: false
        }
    }

    case undo(ChiefStripKey)
    /// Send a draft: as it is, or while it is edited the text of the message box.
    case send(ChiefStripKey)
    case edit(ChiefStripKey)
    case drop(ChiefStripKey)
    /// The edit ends: the message box gets back what it had.
    case cancelEdit(ChiefStripKey)
    case openPlan(ChiefStripKey)
}

// MARK: - The strip

/// The strip: its rows one under the other in a view that scrolls past
/// `rowsShown` rows, showing its bottom (the box's side) first.
@MainActor
final class ChiefStripView: FlippedView {
    /// Every click of a row.
    var onAction: (@MainActor (ChiefStripAction) -> Void)?
    /// The clock of the host, in milliseconds since 1970. The controller gives it.
    var nowMs: @MainActor () -> UInt64 = { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }

    private let scroll = NSScrollView()
    private let content = FlippedView()
    /// Over the top edge while rows are scrolled out above it: they are there.
    private let fade = StageFadeView()
    private(set) var rowViews: [ChiefStripRowView] = []
    private var ticker: Timer?

    /// The rows, from the top down. A row of the same key keeps its view.
    var rows: [ChiefStripRow] = [] {
        didSet {
            guard rows != oldValue else { return }
            apply(from: oldValue)
        }
    }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChiefStripID.strip)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("What Chief does")
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.documentView = content
        addSubview(scroll)
        fade.isHidden = true
        addSubview(fade)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    @objc private func scrolled(_ note: Notification) {
        showFade()
    }

    private func showFade() {
        let hidden = scroll.contentView.bounds.minY < 1
        if fade.isHidden != hidden { fade.isHidden = hidden }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The height of its rows, at most `rowsShown` of them; 0 with none.
    var preferredHeight: CGFloat {
        Self.height(rows: min(rows.count, Theme.ChiefChat.rowsShown))
    }

    private static func height(rows count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * Theme.ChiefChat.rowHeight + CGFloat(count - 1) * Theme.ChiefChat.rowGap
    }

    /// True while its rows are more than it shows.
    var scrolls: Bool { rows.count > Theme.ChiefChat.rowsShown }

    private func apply(from old: [ChiefStripRow]) {
        let kept = Dictionary(rowViews.map { ($0.row.key, $0) }, uniquingKeysWith: { first, _ in first })
        var views: [ChiefStripRowView] = []
        for row in rows {
            if let view = kept[row.key], view.row.kind.sameShape(as: row.kind) {
                view.row = row
                views.append(view)
            } else {
                let view = ChiefStripRowView(row: row)
                view.onAction = { [weak self] action in self?.onAction?(action) }
                views.append(view)
            }
        }
        let keep = Set(views.map(ObjectIdentifier.init))
        for view in rowViews where !keep.contains(ObjectIdentifier(view)) { view.removeFromSuperview() }
        for view in views where view.superview !== content { content.addSubview(view) }
        rowViews = views
        let grew = rows.count > old.count || Set(rows.map(\.key)) != Set(old.map(\.key))
        refreshClock()
        needsLayout = true
        layoutSubtreeIfNeeded()
        // A new row shows: the bottom, nearest the box, is in view.
        if grew { scrollToBottom() }
        follow()
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let height = Self.height(rows: rows.count)
        content.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(height, bounds.height))
        var y = max(0, bounds.height - height)
        for view in rowViews {
            view.frame = NSRect(x: 0, y: y, width: bounds.width, height: Theme.ChiefChat.rowHeight)
            y += Theme.ChiefChat.rowHeight + Theme.ChiefChat.rowGap
        }
        fade.frame = NSRect(x: 0, y: 0, width: bounds.width, height: min(Theme.ChiefChat.fade, bounds.height))
        showFade()
    }

    func scrollToBottom() {
        let maxY = max(0, content.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Every row reads the host's clock again: the ring, "Sends in 3 s", and Undo at the end of a hold.
    func refreshClock() {
        let now = nowMs()
        for view in rowViews { view.show(nowMs: now) }
    }

    /// The colors of `Theme` again, after a change of the theme.
    func applyColors() {
        for view in rowViews { view.applyColors() }
        fade.applyColors()
        refreshClock()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        follow()
    }

    /// While a held row waits in a window, the ring moves at each tick; else nothing ticks.
    private func follow() {
        let now = nowMs()
        let waiting = rows.contains { row in
            guard case .held(_, let runsAtMs) = row.kind, row.state == .ready || row.isRefused else { return false }
            let (until, over) = runsAtMs.addingReportingOverflow(1000)
            return over || now < until
        }
        guard waiting, window != nil else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: Theme.ChiefChat.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.window?.isVisible == true {
                    self.refreshClock()
                }
                self.follow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    override func removeFromSuperview() {
        ticker?.invalidate()
        ticker = nil
        super.removeFromSuperview()
    }

    /// The view of a row, for the tests.
    func view(of id: String) -> ChiefStripRowView? {
        rowViews.first { $0.row.key.id == id }
    }
}

extension ChiefStripRow.Kind {
    /// Two kinds that a row view draws with the same parts.
    func sameShape(as other: Self) -> Bool {
        switch (self, other) {
        case (.held, .held), (.draft, .draft), (.failed, .failed), (.plan, .plan): true
        default: false
        }
    }
}

// MARK: - A row

/// One row: a slot at its left (the ring of a held action, Chief's mark,
/// the sign of a failure), the label and the place on the first line, the
/// text on the second, and its buttons at the right. A row of the queue,
/// grown to two lines.
@MainActor
final class ChiefStripRowView: FlippedView {
    var onAction: (@MainActor (ChiefStripAction) -> Void)?
    var row: ChiefStripRow {
        didSet {
            guard row != oldValue else { return }
            build()
        }
    }

    private let lead: NSView
    private let head = NSTextField(labelWithString: "")
    private let text = NSTextField(labelWithString: "")
    private(set) var buttons: [ChiefStripButton] = []
    private var shownNow: UInt64 = 0

    init(row: ChiefStripRow) {
        self.row = row
        let look = Theme.ChiefChat.self
        switch row.kind {
        case .held:
            let ring = ChiefStripRing(frame: NSRect(x: 0, y: 0, width: look.lead, height: look.lead))
            ring.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.ring(row.key.id))
            lead = ring
        case .draft, .plan:
            lead = ChiefMarkGlyph(side: look.markSize)
        case .failed:
            let sign = NSImageView()
            sign.imageScaling = .scaleNone
            lead = sign
        }
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChiefStripID.row(row.key.id))
        wantsLayer = true
        layer?.cornerRadius = Theme.Chat.queueRowRadius
        layer?.borderWidth = 1
        for field in [head, text] {
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.cell?.truncatesLastVisibleLine = true
            field.isSelectable = false
            field.drawsBackground = false
            field.isBezeled = false
            field.setAccessibilityElement(false)
        }
        head.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.head(row.key.id))
        text.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.text(row.key.id))
        addSubview(lead)
        addSubview(head)
        addSubview(text)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The buttons of its kind and state, made again; then the words at the last clock.
    private func build() {
        for button in buttons { button.removeFromSuperview() }
        buttons = makeButtons()
        for button in buttons { addSubview(button) }
        applyColors()
    }

    private func makeButtons() -> [ChiefStripButton] {
        let key = row.key
        let id = key.id
        func button(_ title: String, _ idOf: (String) -> String, primary: Bool, decides: Bool, _ action: ChiefStripAction) -> ChiefStripButton {
            let button = ChiefStripButton(title: title, id: idOf(id), primary: primary)
            button.onClick = { [weak self, weak button] in
                guard let self else { return }
                guard button?.isEnabled == true else { return }
                // A click counts once: Undo, Send and Drop turn the row's buttons off from now until the host answers.
                if decides, action.sendsToTheHost {
                    for other in self.buttons where other.decides { other.isEnabled = false }
                }
                self.onAction?(action)
            }
            button.decides = decides
            return button
        }
        switch row.kind {
        case .held:
            return [button(ChiefStripWords.undo, ChiefStripID.undo, primary: true, decides: true, .undo(key))]
        case .draft where row.state == .editing || row.isEditing:
            return [
                button(ChiefStripWords.send, ChiefStripID.send, primary: true, decides: true, .send(key)),
                button(ChiefStripWords.cancel, ChiefStripID.cancel, primary: false, decides: false, .cancelEdit(key)),
            ]
        case .draft:
            return [
                button(ChiefStripWords.send, ChiefStripID.send, primary: true, decides: true, .send(key)),
                button(ChiefStripWords.edit, ChiefStripID.edit, primary: false, decides: true, .edit(key)),
                button(ChiefStripWords.drop, ChiefStripID.drop, primary: false, decides: true, .drop(key)),
            ]
        case .plan:
            return [button(ChiefStripWords.open, ChiefStripID.open, primary: false, decides: false, .openPlan(key))]
        case .failed:
            return []
        }
    }

    /// The colors of `Theme`, and the words at the last clock.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.surface.cgColor
        layer?.borderColor = (row.kind == .failed ? Theme.Color.del.withAlphaComponent(0.35) : Theme.Color.line).cgColor
        if let sign = lead as? NSImageView {
            sign.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.ChiefChat.markSize, weight: .semibold))
            sign.contentTintColor = Theme.Color.del
        }
        lead.needsDisplay = true
        for button in buttons { button.applyColors() }
        show(nowMs: shownNow)
    }

    /// The words, the ring and the buttons at `nowMs` on the host's clock.
    func show(nowMs: UInt64) {
        shownNow = nowMs
        let label = row.label(nowMs: nowMs)
        let look = Theme.ChiefChat.self
        let labelColor: NSColor =
            switch (row.kind, row.state) {
            case (_, .refused), (.failed, _): Theme.Color.del
            case (.plan, _): row.plan.map { ChiefChatColors.tone($0.tone) } ?? Theme.Color.text
            case (.draft, .editing): ChiefChatColors.accent
            default: Theme.Color.text
            }
        let words = NSMutableAttributedString(
            string: label, attributes: [.font: Theme.Font.ui(look.headSize, .medium), .foregroundColor: labelColor])
        if !row.place.isEmpty, !row.isRefused {
            words.append(
                NSAttributedString(string: "  " + row.place, attributes: [.font: Theme.Font.ui(look.headSize), .foregroundColor: Theme.Color.soft]))
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
        if head.attributedStringValue != words { head.attributedStringValue = words }
        let body = row.state == .editing ? ChiefStripWords.editingHint : row.text
        if text.stringValue != body { text.stringValue = body }
        text.font = Theme.Font.ui(look.textSize)
        text.textColor = row.state == .editing ? Theme.Color.soft : Theme.Color.body
        head.toolTip = row.isRefused ? label : (row.place.isEmpty ? nil : row.place)
        text.toolTip = body
        if let ring = lead as? ChiefStripRing { ring.left = row.ringLeft(nowMs: nowMs) }
        let takes = row.takesClick(nowMs: nowMs)
        for button in buttons where button.decides { button.isEnabled = takes }
        setAccessibilityLabel([label, row.place, body].filter { !$0.isEmpty }.joined(separator: ", "))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let look = Theme.ChiefChat.self
        let height = bounds.height
        lead.frame = NSRect(x: look.rowPaddingX, y: ((height - look.lead) / 2).rounded(), width: look.lead, height: look.lead)
        var right = bounds.width - look.rowPaddingX
        for button in buttons.reversed() {
            let width = button.measuredWidth
            button.frame = NSRect(x: right - width, y: ((height - look.buttonHeight) / 2).rounded(), width: width, height: look.buttonHeight)
            right = button.frame.minX - look.buttonGap
        }
        if !buttons.isEmpty { right += look.buttonGap - look.buttonsGap }
        let x = look.rowPaddingX + look.lead + look.leadGap
        let room = max(0, right - x)
        let lines = look.headLine + look.textLine
        let top = ((height - lines) / 2).rounded()
        let headHeight = ceil(head.cell?.cellSize.height ?? look.headLine)
        head.frame = NSRect(x: x, y: top + ((look.headLine - headHeight) / 2).rounded(), width: room, height: headHeight)
        let textHeight = ceil(text.cell?.cellSize.height ?? look.textLine)
        text.frame = NSRect(x: x, y: top + look.headLine + ((look.textLine - textHeight) / 2).rounded(), width: room, height: textHeight)
    }

    /// The words of its first line, for the tests.
    var headText: String { head.stringValue }
    var bodyText: String { text.stringValue }
    func button(_ id: String) -> ChiefStripButton? { buttons.first { $0.identifier?.rawValue == id } }
}

// MARK: - The ring

/// The ring of a held action: the share of the hold that is left, in the
/// accent, from the top and clockwise, over a quiet track.
@MainActor
final class ChiefStripRing: NSView {
    var left: Double = 1 {
        didSet { if left != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let line = Theme.ChiefChat.ringLine
        let side = min(bounds.width, bounds.height)
        let radius = (side - line) / 2
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = line
        Theme.Color.line.setStroke()
        track.stroke()
        guard left > 0 else { return }
        // In a flipped view an angle that grows turns clockwise; -90 is the top.
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: -90, endAngle: -90 + 360 * CGFloat(left), clockwise: false)
        arc.lineWidth = line
        arc.lineCapStyle = .round
        ChiefChatColors.accent.setStroke()
        arc.stroke()
    }
}

// MARK: - A button

/// A button of a row, as the buttons under a notice: the first one in
/// `text` with its word in `bg`, the others on `raised` in `text`; off, on
/// `raised` in `mute`. Under the pointer a quiet one sits on `hover`.
@MainActor
final class ChiefStripButton: NSButton {
    var onClick: (@MainActor () -> Void)?
    /// Undo, Send, Edit and Drop: off while a click is on its way.
    var decides = false
    let primary: Bool
    private var pointed = false

    init(title: String, id: String, primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        self.title = title
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.ChiefChat.buttonRadius
        target = self
        action = #selector(fire)
        setAccessibilityLabel(title)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var isEnabled: Bool {
        didSet { if isEnabled != oldValue { applyColors() } }
    }

    var measuredWidth: CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.ChiefChat.buttonSize, .medium)).width + 2 * Theme.ChiefChat.buttonPaddingX
    }

    func applyColors() {
        let background: NSColor
        let foreground: NSColor
        if !isEnabled {
            background = Theme.Color.raised
            foreground = Theme.Color.mute
        } else if primary {
            background = Theme.Color.text
            foreground = Theme.Color.bg
        } else {
            background = pointed ? Theme.Color.hover : Theme.Color.raised
            foreground = Theme.Color.text
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.ChiefChat.buttonSize, .medium), .foregroundColor: foreground])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        pointed = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        pointed = false
        applyColors()
    }

    @objc private func fire() {
        guard isEnabled else { return }
        onClick?()
    }
}

// MARK: - The stub of Chief's place

/// Card A3000's stub, which the stub of Chief's place (card A3001) still
/// draws where a thread will have its message box. A thread's strip is the
/// one of every chat: `ChiefStripView`, above the message box of its pane.
struct ChiefStrip: View {
    let tokens: StyleTokens

    var body: some View {
        ChiefStub(card: "A3002", words: "The strip above the message box: what Chief holds, drafts and plans for this chat.", tokens: tokens)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(tokens.text, alpha: 0.05)))
            .accessibilityIdentifier(ChiefStripID.strip)
    }
}
