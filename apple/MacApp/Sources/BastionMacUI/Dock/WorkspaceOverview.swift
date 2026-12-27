import AppKit
import BastionKit

/// The quiet design's panel of a workspace: what the agent did, what waits for the owner, and one row for
/// each thing that the tools' tabs show in full. It covers the tools' group until a row opens a tab.
@MainActor
final class WorkspaceOverview: NSView {
    /// What the owner can take out of the panel.
    enum Block: String, CaseIterable {
        case summary, decisions, workspace, actions

        var title: String {
            switch self {
            case .summary: "Summary"
            case .decisions: "Decisions"
            case .workspace: "Workspace"
            case .actions: "Pull request and commit"
            }
        }
    }

    /// The blocks that the owner turned off, by their names.
    static let hiddenKey = "bastion.quiet.hiddenBlocks"
    static let newChatID = "overview.newChat"

    struct Answer: Equatable {
        var title: String
        var answer: ApprovalAnswer
        var allows: Bool
        var isOn: Bool
    }

    /// One request that waits. With no `requestID`, the app holds no stream of the chat: only its count is known.
    struct Decision: Equatable {
        var hostID: String
        var workspaceID: String
        var chatID: String
        var chat: String
        var requestID = ""
        var title: String
        var box = ""
        var answers: [Answer] = []
    }

    struct Line: Equatable {
        var id: String
        var symbol: String
        var name: String
        var value = ""
        var diff: Diff?
    }

    struct Diff: Equatable {
        var added: Int
        var removed: Int
    }

    /// All that the panel shows. The views are made again only when it changes.
    struct Shown: Equatable {
        var lead = ""
        /// A workspace that is ready and has no chat: a button makes one.
        var startsChat = false
        var source = ""
        var text = ""
        var decisions: [Decision] = []
        var lines: [Line] = []
        var hidden: Set<String> = []
    }

    private weak var owner: DockWindowController?
    private let scroll = NSScrollView()
    private let body = Flipped()
    private var shown = Shown()
    /// The views of the body from top to bottom, each with how it is laid out.
    private var pieces: [Piece] = []
    /// The review's state of the workspace, in the foot while the panel shows.
    private weak var actions: NSView?
    private var actionsWidth: CGFloat = 0
    private var timer: Timer?

    private static let inset: CGFloat = 20
    private static let foot: CGFloat = 48

    init(owner: DockWindowController) {
        self.owner = owner
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = body
        addSubview(scroll)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        refresh()
        // ponytail: one read a second. The chats and the status bar share no signal of a change; hang this
        // on their callbacks if the read ever shows in a profile.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: What it shows

    private var turnedOff: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []) }

    private var items: [StatusBarItem] { owner?.root.statusBar?.source.items ?? [] }

    /// Reads the workspace again, and makes the views again when something changed.
    func refresh() {
        let next = read()
        guard next != shown || pieces.isEmpty else { return }
        shown = next
        build()
    }

    private func read() -> Shown {
        var out = Shown(hidden: turnedOff)
        out.lines = Self.lines(of: items)
        guard let chat = owner?.chat, let selection = chat.selection() else { return out }
        let host = selection.hostID
        let workspace = selection.workspace.workspaceID
        let chats = chat.chats(ofWorkspace: workspace, onHost: host)
        // A chat whose history replays shows its old answers one after the other: it has nothing to say yet.
        var states: [(BNChat, ChatState?)] = chats.map {
            ($0, chat.replays(ofChat: $0.chatID, onHost: host) ? nil : chat.heldState(ofChat: $0.chatID, onHost: host))
        }
        // The chat in front first: the summary is of what the owner reads.
        if let front = chat.shown?.chatID, let index = states.firstIndex(where: { $0.0.chatID == front }) {
            states.insert(states.remove(at: index), at: 0)
        }
        for (record, state) in states {
            let name = record.title.isEmpty ? "Chat" : record.title
            if let state, !state.approvals.isEmpty {
                out.decisions += state.approvals.map { Self.decision($0, chat: name, record: record, host: host) }
            } else if record.pendingApprovals > 0 {
                let count = Int(record.pendingApprovals)
                out.decisions.append(Decision(
                    hostID: host, workspaceID: workspace, chatID: record.chatID, chat: name,
                    title: count == 1 ? "1 request waits" : "\(count) requests wait"))
            }
            if out.text.isEmpty, let text = state.flatMap(Self.lastWords) {
                out.text = text
                out.source = name
            }
        }
        out.lead = Self.lead(chats: chats, waiting: out.decisions.count)
        out.startsChat = chats.isEmpty && selection.workspace.state == .ready && chat.isReady(host)
            && !chat.openingFirstChat.contains(workspace)
        return out
    }

    /// One sentence for the state of the whole workspace.
    static func lead(chats: [BNChat], waiting: Int) -> String {
        if waiting > 0 { return waiting == 1 ? "1 decision waits for you" : "\(waiting) decisions wait for you" }
        let working = chats.filter { $0.state == .running || $0.state == .starting || $0.state == .compacting }.count
        if working > 0 { return working == 1 ? "The agent is working" : "\(working) agents are working" }
        if chats.contains(where: { $0.state == .limitWait }) { return "Waiting for the limit to start again" }
        return chats.isEmpty ? "No chat yet" : "Nothing is running"
    }

    /// The last text of the agent, as plain words.
    static func lastWords(_ state: ChatState) -> String? {
        for entry in state.entries.reversed() {
            guard case .item(let item) = entry.body, item.kind == .assistantText else { continue }
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let plain = (try? AttributedString(markdown: text, options: options)).map { String($0.characters) } ?? text
            return ChatRows.mark(plain)
        }
        return nil
    }

    /// The words and the answers of the chat's own card for this request.
    static func decision(_ approval: ChatApproval, chat: String, record: BNChat, host: String) -> Decision {
        var only = ChatState()
        only.approvals = [approval]
        var out = Decision(
            hostID: host, workspaceID: record.workspaceID, chatID: record.chatID, chat: chat, requestID: approval.id,
            title: approval.request.toolName)
        var buttons: [ApprovalButton] = []
        if case .approval(let row)? = ChatRows.make(only, timeZone: .gmt, locale: Locale(identifier: "en_US")).first {
            let summary = ChatBlockViews.shownSummary(row.summary)
            out.title = summary.title
            out.box = summary.box.isEmpty ? "" : (summary.boxIsCommand ? "$ " : "") + summary.box
            buttons = row.buttons
        }
        let engine = !approval.request.server.isEmpty
        out.answers = ChatController.offeredAnswers(approval.request).map { offered in
            Answer(title: title(of: offered.answer, buttons: buttons, engine: engine), answer: offered.answer, allows: offered.allows, isOn: offered.isOn)
        }
        return out
    }

    /// The word of an answer: the one of the card's button, else the one of its decision.
    static func title(of answer: ApprovalAnswer, buttons: [ApprovalButton], engine: Bool) -> String {
        if let button = buttons.first(where: { $0.answer == answer }) { return ChatRows.mark(button.title) }
        guard case .decision(let option) = answer else { return "Allow" }
        switch option {
        case .allowOnce: return engine ? "Allow once" : "Allow"
        case .allowAlways: return "Always"
        case .allowSession: return "Allow for this chat"
        case .denyAndStop: return "Deny and stop"
        default: return "Deny"
        }
    }

    /// The rows of the workspace: the limit, then what the tools' tabs show, then the branch and what runs.
    static func lines(of items: [StatusBarItem]) -> [Line] {
        func item(_ id: StatusBarItem.ID) -> StatusBarItem? { items.first { $0.id == id && !$0.text.isEmpty } }
        var out: [Line] = []
        if let usage = item(.usage) {
            let reset = item(.reset).map { ", resets at \($0.text)" } ?? ""
            out.append(Line(id: usage.id.rawValue, symbol: "bolt", name: "Limit", value: usage.text + reset))
        }
        let changes = item(.changes)
        out.append(Line(
            id: "changes", symbol: "chevron.left.forwardslash.chevron.right", name: "Changes",
            value: changes?.diff == nil ? changes?.text ?? "" : "", diff: changes?.diff.map { Diff(added: $0.added, removed: $0.removed) }))
        out.append(Line(id: "files", symbol: "folder", name: "Files"))
        out.append(Line(id: "checks", symbol: "checkmark.circle", name: "Checks", value: item(.checks)?.text ?? ""))
        for id in [StatusBarItem.ID.branch, .servers] {
            guard let found = item(id) else { continue }
            out.append(Line(id: id.rawValue, symbol: id.symbol, name: id == .servers ? "Running" : found.short, value: found.text))
        }
        return out
    }

    // MARK: What a click does

    private func run(_ line: String, from view: NSView) {
        guard let owner else { return }
        if let kind = DrawerKind(rawValue: line) {
            owner.reviewHost?.show(kind)
            return
        }
        guard let id = StatusBarItem.ID(rawValue: line), let item = items.first(where: { $0.id == id }) else { return }
        if let click = item.click {
            click(view)
        } else if item.menu != nil {
            owner.root.statusBar?.openMenu(of: id)
        }
    }

    private func open(_ decision: Decision) {
        owner?.chat?.pick(decision.chatID, inWorkspace: decision.workspaceID)
    }

    private func answer(_ decision: Decision, with answer: ApprovalAnswer) {
        guard let chat = owner?.chat else { return }
        // A guard of the chat refused (its stream is behind, the workspace moves): its own card says why.
        if !chat.answer(decision.requestID, with: answer, ofChat: decision.chatID, onHost: decision.hostID) { open(decision) }
        refresh()
    }

    /// The choice of the blocks, under the button of the bar.
    func showBlocks(from button: NSView) {
        let menu = NSMenu()
        let head = NSMenuItem(title: "Show in this panel", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        let off = turnedOff
        for block in Block.allCases {
            let item = NSMenuItem(title: block.title, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = block.rawValue
            item.state = off.contains(block.rawValue) ? .off : .on
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.maxX - 200, y: button.bounds.maxY + 6), in: button)
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let block = sender.representedObject as? String else { return }
        var off = turnedOff
        if off.remove(block) == nil { off.insert(block) }
        UserDefaults.standard.set(off.sorted(), forKey: Self.hiddenKey)
        refresh()
        // The bar takes the pull request and the commit back when their block goes.
        owner?.root.needsLayout = true
    }

    // MARK: The foot

    /// Takes the review's state of the workspace (the pull request, the commit, the counts) into the foot.
    /// False: the owner turned that block off, and the bar of the chats keeps it.
    func hosts(_ view: NSView, width: CGFloat) -> Bool {
        guard !turnedOff.contains(Block.actions.rawValue) else { return false }
        if view.superview !== self { addSubview(view) }
        if actions !== view || actionsWidth != width {
            actions = view
            actionsWidth = width
            needsLayout = true
        }
        return true
    }

    private var hosted: NSView? {
        guard let actions, actions.superview === self, !actions.isHidden, actionsWidth > 0 else { return nil }
        return actions
    }

    // MARK: The views

    private struct Piece {
        enum Kind {
            /// A fixed height, the whole width or inside the inset.
            case fixed(CGFloat, wide: Bool)
            /// A text that wraps inside the inset.
            case text(NSTextField)
            /// A text that wraps inside a box.
            case box(NSTextField)
            /// Buttons that share one row.
            case buttons([NSView])
        }

        var view: NSView
        var kind: Kind
        var gap: CGFloat = 0
    }

    private func build() {
        body.subviews.forEach { $0.removeFromSuperview() }
        pieces = []
        let off = shown.hidden
        if !off.contains(Block.summary.rawValue) {
            add(Head("Summary", detail: shown.source), .fixed(Quiet.row, wide: false), gap: 12)
            add(label(shown.lead, size: 15, weight: .semibold, color: Theme.Color.text, lines: 2), gap: 2)
            if !shown.text.isEmpty { add(label(shown.text, color: Theme.Color.soft, lines: 4), gap: 6) }
        }
        if shown.startsChat {
            let button = Pill("New chat", primary: true)
            button.identifier = NSUserInterfaceItemIdentifier(Self.newChatID)
            button.onPress = { [weak self] in self?.owner?.chat?.send(ChatTabsAction.new) }
            button.frame = CGRect(x: 0, y: 0, width: 96, height: 30)
            let row = Flipped()
            row.addSubview(button)
            add(row, .fixed(30, wide: false), gap: 12)
        }
        if !off.contains(Block.decisions.rawValue), !shown.decisions.isEmpty {
            add(Head("Decisions", detail: "\(shown.decisions.count)", color: Quiet.ask), .fixed(Quiet.row, wide: false), gap: 14)
            for decision in shown.decisions { add(decision) }
        }
        if !off.contains(Block.workspace.rawValue) {
            add(Head("Workspace"), .fixed(Quiet.row, wide: false), gap: 14)
            for line in shown.lines {
                let row = Row(line)
                row.onPress = { [weak self, weak row] in
                    guard let self, let row else { return }
                    self.run(line.id, from: row)
                }
                add(row, .fixed(Quiet.row, wide: true))
            }
        }
        needsLayout = true
    }

    private func add(_ decision: Decision) {
        let symbol = decision.box.hasPrefix("$ ") ? "terminal" : "bubble.left"
        let row = Row(Line(id: decision.requestID, symbol: symbol, name: decision.title, value: decision.chat))
        row.toolTip = "Open \(decision.chat)"
        row.onPress = { [weak self] in self?.open(decision) }
        add(row, .fixed(Quiet.row, wide: true), gap: 2)
        if !decision.box.isEmpty {
            let text = label(decision.box, size: 12, color: Theme.Color.text, lines: 3, mono: true)
            text.lineBreakMode = .byTruncatingTail
            let box = Box()
            box.addSubview(text)
            add(box, .box(text), gap: 4)
        }
        guard !decision.answers.isEmpty else { return }
        let buttons = decision.answers.map { answer in
            let button = Pill(answer.title, primary: answer.allows && answer == decision.answers.first)
            button.isEnabled = answer.isOn
            button.onPress = { [weak self] in self?.answer(decision, with: answer.answer) }
            return button
        }
        let row2 = Flipped()
        buttons.forEach(row2.addSubview)
        add(row2, .buttons(buttons), gap: 8)
        // The room under the buttons, before the next request.
        add(Flipped(), .fixed(6, wide: false))
    }

    private func add(_ view: NSView, _ kind: Piece.Kind, gap: CGFloat = 0) {
        body.addSubview(view)
        pieces.append(Piece(view: view, kind: kind, gap: gap))
    }

    private func add(_ text: NSTextField, gap: CGFloat = 0) {
        add(text, .text(text), gap: gap)
    }

    private func label(_ string: String, size: CGFloat = Quiet.text, weight: NSFont.Weight = .regular, color: NSColor, lines: Int, mono: Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = mono ? Theme.style.monoFont(size, weight) : Theme.style.font(size, weight)
        field.textColor = color
        field.maximumNumberOfLines = lines
        field.isSelectable = false
        field.lineBreakMode = .byWordWrapping
        field.cell?.truncatesLastVisibleLine = true
        return field
    }

    private static func height(of field: NSTextField, width: CGFloat) -> CGFloat {
        ceil(field.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0)
    }

    override func layout() {
        super.layout()
        let foot = hosted == nil ? 0 : Self.foot
        scroll.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - foot))
        if let hosted {
            let width = min(actionsWidth, max(0, bounds.width - 24))
            let tall = min(max(hosted.fittingSize.height, Quiet.button), Self.foot - 8)
            hosted.frame = CGRect(x: 12, y: (bounds.height - foot + (foot - tall) / 2).rounded(), width: width, height: tall)
        }
        let inset = Self.inset
        let inner = max(0, bounds.width - inset * 2)
        var y: CGFloat = 8
        for piece in pieces {
            y += piece.gap
            switch piece.kind {
            case .fixed(let height, let wide):
                piece.view.frame = wide
                    ? CGRect(x: 8, y: y, width: max(0, bounds.width - 16), height: height)
                    : CGRect(x: inset, y: y, width: inner, height: height)
                y += height
            case .text(let field):
                let height = Self.height(of: field, width: inner)
                // A label has two points of its own at each side.
                field.frame = CGRect(x: inset - 2, y: y, width: inner + 4, height: height)
                y += height
            case .box(let field):
                let height = Self.height(of: field, width: inner - 24)
                piece.view.frame = CGRect(x: inset, y: y, width: inner, height: height + 18)
                field.frame = CGRect(x: 10, y: 9, width: inner - 20, height: height)
                y += height + 18
            case .buttons(let buttons):
                piece.view.frame = CGRect(x: inset, y: y, width: inner, height: 30)
                let gap: CGFloat = 6
                let each = ((inner - gap * CGFloat(buttons.count - 1)) / CGFloat(max(buttons.count, 1))).rounded(.down)
                for (index, button) in buttons.enumerated() {
                    button.frame = CGRect(x: CGFloat(index) * (each + gap), y: 0, width: each, height: 30)
                }
                y += 30
            }
        }
        body.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(y + 12, scroll.frame.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hosted != nil else { return }
        Theme.Color.line.setFill()
        CGRect(x: 0, y: bounds.height - Self.foot, width: bounds.width, height: DockMetrics.line).fill()
    }

    // MARK: The parts

    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    /// The name of a block, and at the right what it counts or whose words follow.
    private final class Head: NSView {
        private let name: String
        private let detail: String
        private let color: NSColor?

        init(_ name: String, detail: String = "", color: NSColor? = nil) {
            self.name = name
            self.detail = detail
            self.color = color
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(detail.isEmpty ? name : "\(name), \(detail)")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let ground = Theme.Color.bg
            let left = QuietPaint.text(name, size: 12, color: Theme.Color.soft)
            let right = QuietPaint.text(detail, size: 12, color: color ?? Theme.Color.soft)
            let rightWidth = min(ceil(right.size().width), bounds.width / 2)
            QuietPaint.line(left, in: CGRect(x: 0, y: 0, width: bounds.width - rightWidth - 12, height: bounds.height), ground: ground)
            QuietPaint.line(right, in: CGRect(x: bounds.width - rightWidth, y: 0, width: rightWidth, height: bounds.height), ground: ground)
        }
    }

    /// One row: an icon, a name, a value, and under the pointer a wash and an arrow.
    private final class Row: HoverControl {
        private let line: Line

        init(_ line: Line) {
            self.line = line
            super.init()
            identifier = NSUserInterfaceItemIdentifier("quiet.overview.\(line.id)")
            setAccessibilityLabel(line.value.isEmpty ? line.name : "\(line.name), \(line.value)")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            let lit = isHovered || isHighlighted
            let base = Theme.Color.bg
            if lit { QuietPaint.wash(bounds, alpha: isHighlighted ? QuietWash.pressed : QuietWash.hover) }
            let ground = lit ? QuietPaint.ground(base, wash: isHighlighted ? QuietWash.pressed : QuietWash.hover) : base
            QuietPaint.symbol(line.symbol, in: CGRect(x: 12, y: 0, width: 16, height: bounds.height), size: 13, color: lit ? Theme.Color.text : Theme.Color.soft)
            var end = bounds.maxX - 12
            if lit {
                QuietPaint.symbol("chevron.right", in: CGRect(x: end - 10, y: 0, width: 10, height: bounds.height), size: 10, color: Theme.Color.soft)
                end -= 16
            }
            let value = NSMutableAttributedString()
            if let diff = line.diff {
                value.append(QuietPaint.text("+\(diff.added)", color: Quiet.done))
                value.append(QuietPaint.text(" −\(diff.removed)", color: Quiet.fail))
            } else {
                value.append(QuietPaint.text(line.value, color: Theme.Color.soft))
            }
            let name = QuietPaint.text(line.name, color: Theme.Color.text)
            let room = end - 38
            // The name keeps its words: the value takes what is left, and at least a third.
            let nameWidth = min(ceil(name.size().width), room * 2 / 3)
            let valueWidth = min(ceil(value.size().width), max(0, room - nameWidth - 12))
            QuietPaint.line(name, in: CGRect(x: 38, y: 0, width: nameWidth, height: bounds.height), ground: ground)
            QuietPaint.line(value, in: CGRect(x: end - valueWidth, y: 0, width: valueWidth, height: bounds.height), ground: ground)
        }
    }

    /// The ground of a command that waits.
    private final class Box: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            QuietPaint.wash(bounds, alpha: 0.04)
        }
    }

    /// One answer. The first that allows is the light one.
    private final class Pill: HoverControl {
        private let word: String
        private let primary: Bool

        init(_ word: String, primary: Bool) {
            self.word = word
            self.primary = primary
            super.init()
            setAccessibilityLabel(word)
            focusRingType = .exterior
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            let dim = isEnabled ? 1.0 : 0.4
            let lit = isHovered || isHighlighted
            let ground: NSColor
            if primary {
                ground = Theme.Color.text.withAlphaComponent((lit ? 0.86 : 1) * dim)
                ground.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: Quiet.radius, yRadius: Quiet.radius).fill()
            } else {
                let alpha = (isHighlighted ? 0.12 : lit ? 0.09 : 0.06) * dim
                QuietPaint.wash(bounds, alpha: alpha)
                ground = QuietPaint.ground(Theme.Color.bg, wash: alpha)
            }
            let color = (primary ? Theme.Color.bg : Theme.Color.text).withAlphaComponent(dim)
            let text = QuietPaint.text(word, weight: primary ? .medium : .regular, color: color)
            let width = min(ceil(text.size().width), bounds.width - 16)
            QuietPaint.line(text, in: CGRect(x: ((bounds.width - width) / 2).rounded(), y: 0, width: width, height: bounds.height), ground: ground)
        }
    }
}
