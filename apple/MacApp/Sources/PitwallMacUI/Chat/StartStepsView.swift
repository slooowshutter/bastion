import AppKit
import PitwallKit
import QuartzCore

// Card A1201. The steps of the start of a chat in its list (CONTRACTS-12.md
// 8): the `.working` row with a `start`. While the start runs, the head is
// the step that runs with its time counting, and the six steps under it when
// the owner opened them (the app's setting, `ChatSettings.opensStartSteps`);
// open, the head is the whole start ("Starting Claude Code · 46 s"), quiet, and
// the step that runs has the accent in the list under it.
// Once it ended, the row is one folded line of the transcript, opened by a
// click (`expanded` holds its ID). The look of GitHub Actions' steps, with
// the chat's own fonts and colors: the accent only for the step that runs
// and the time of the slowest step past `START_SLOWEST_ACCENT_AFTER`, red
// only for a failed step, everything else the theme's secondary (`soft`) and
// tertiary (`mute`) text. No fill, no tint, no gradient.

extension Theme.Chat {
    /// Card A1201. The head of the steps, as high as the head of a tool group.
    static let startHeadHeight: CGFloat = 28
    /// One step.
    static let startStepHeight: CGFloat = 24
    /// A hook, a server, a group of servers, a retry, "Show all".
    static let startChildHeight: CGFloat = 22
    /// The box of the mark before a step (and of the spinner).
    static let startMark: CGFloat = 12
    /// The label of a step, from the left of the row: after the mark.
    static let startLabelX: CGFloat = 20
    /// The lines under a step, from the left of the row.
    static let startChildX: CGFloat = 34
    /// The servers under the head of their group: one step further in.
    static let startServerX: CGFloat = 48
    /// Between a label and its detail.
    static let startDetailGap: CGFloat = 7
    /// Above the first step and under the last.
    static let startListTop: CGFloat = 2
    static let startListBottom: CGFloat = 6
    /// The line of the cause (CONTRACTS-12.md 8.6): room for its button.
    static let startCauseHeight: CGFloat = 32
    /// The sizes of the texts.
    static let startTitleSize: CGFloat = 13
    static let startStepSize: CGFloat = 13
    static let startSmallSize: CGFloat = 12
    static let startCauseSize: CGFloat = 12.5
    /// The chevron at the right of the head, and the one of a group.
    static let startChevron: CGFloat = 10
    static let startGroupChevron: CGFloat = 8.5
    /// Card A1205. The line of "Full log" under the open steps: a step's
    /// height and a little more, so it stands apart from the last step.
    static let startFootHeight: CGFloat = 28
    /// The arrow after "Full log": it opens elsewhere.
    static let startFootArrow: CGFloat = 8
    static let startFootArrowGap: CGFloat = 1
    /// Card A1206. The corners of the keyboard's ring around a control of the steps.
    static let startFocusRadius: CGFloat = 4
}

/// The identifiers of the views of the steps: `view.identifier?.rawValue`.
/// `key` is `StartRow.key` ("start-<start_id>").
public enum StartStepsID {
    /// The head: a control that opens or closes the steps.
    public static func head(_ key: String) -> String { "chat.startHead.\(key)" }
    /// The line of the head: a label, with the time of the step that runs, counting.
    public static func headTitle(_ key: String) -> String { "chat.startHeadTitle.\(key)" }
    /// The line of one step.
    public static func step(_ key: String, _ stepID: String) -> String { "chat.startStep.\(key).\(stepID)" }
    /// The time of one step: a label.
    public static func time(_ key: String, _ stepID: String) -> String { "chat.startTime.\(key).\(stepID)" }
    /// The head of a group of servers: a control.
    public static func group(_ key: String, _ status: String) -> String { "chat.startGroup.\(key).\(status)" }
    /// "Show all <n>" under the servers: a control.
    public static func showAll(_ key: String) -> String { "chat.startShowAll.\(key)" }
    /// The line of the cause: a label.
    public static func cause(_ key: String) -> String { "chat.startCause.\(key)" }
    /// "MCP servers…" of the cause: a control.
    public static func servers(_ key: String) -> String { "chat.startServers.\(key)" }
    /// Card A1205. "Full log" under the open steps: a control.
    public static func fullLog(_ key: String) -> String { "chat.startFullLog.\(key)" }
    /// Card A1205. "No log for this start" beside it: a label.
    public static func noLog(_ key: String) -> String { "chat.startNoLog.\(key)" }
}

@MainActor
enum StartStepsView {
    /// The key of `expanded` of the group of servers `status`.
    static func groupKey(_ start: StartRow, _ status: String) -> String { "\(start.key)#mcp.\(status)" }

    /// True when a group shows its servers: `failed` and `needs_auth` once
    /// the owner opened them, the others until he closes them.
    static func isOpen(_ group: StartServerGroup, of start: StartRow, expanded: Set<String>) -> Bool {
        expanded.contains(groupKey(start, group.id)) != !group.closedAtFirst
    }

    /// Card A1205. The key of `expanded` of a start whose "Full log" found
    /// no log: "No log for this start" shows beside the link.
    static func noLogKey(_ start: String) -> String { "\(start)#nolog" }

    /// The height of the view of `make`, exactly: the list caches it.
    /// `fullLog`: the list knows the host and the chat of the steps.
    static func height(_ start: StartRow, width: CGFloat, open: Bool, expanded: Set<String>, fullLog: Bool) -> CGFloat {
        var height = Theme.Chat.startHeadHeight
        if start.cause != nil { height += Theme.Chat.startCauseHeight }
        guard open else { return height }
        height += Theme.Chat.startListTop + lines(start, expanded: expanded).reduce(0) { $0 + $1.height } + Theme.Chat.startListBottom
        if fullLog { height += Theme.Chat.startFootHeight }
        return height
    }

    /// The view of the steps at the width of the column. `open`: the six
    /// steps show (the setting while the start runs; `expanded` holds the
    /// row's ID once it ended), with "Full log" under them when `fullLog`
    /// names the host and the chat of the list (card A1205). A click sends
    /// its action and changes nothing.
    static func make(
        _ row: WorkingRow, start: StartRow, width: CGFloat, open: Bool, expanded: Set<String>, fullLog: (hostID: String, chatID: String)?,
        onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let total = height(start, width: width, open: open, expanded: expanded, fullLog: fullLog != nil)
        let view = StartStepsContainer(frame: NSRect(x: 0, y: 0, width: width, height: total))
        var y: CGFloat = 0
        let head = makeHead(row, start: start, width: width, open: open, ticker: view, onAction: onAction)
        view.addSubview(head)
        y += Theme.Chat.startHeadHeight
        if let cause = start.cause {
            let line = makeCause(cause, start: start, width: width, onAction: onAction)
            line.frame.origin.y = y
            view.addSubview(line)
            y += Theme.Chat.startCauseHeight
        }
        guard open else { return view }
        y += Theme.Chat.startListTop
        for line in lines(start, expanded: expanded) {
            let made = makeLine(line, start: start, width: width, ticker: view, onAction: onAction)
            made.frame.origin.y = y
            view.addSubview(made)
            y += line.height
        }
        if let fullLog {
            let action = ChatListAction.fullLog(hostID: fullLog.hostID, chatID: fullLog.chatID, start: start.key)
            let foot = makeFoot(start, width: width, noLog: expanded.contains(noLogKey(start.key))) { onAction(action) }
            foot.frame.origin.y = y
            view.addSubview(foot)
        }
        return view
    }

    // MARK: - "Full log" (card A1205)

    /// The line under the steps: "Full log ↗" in the secondary text, in the
    /// column of the labels, the text color under the pointer as the other
    /// controls of the steps; "No log for this start" after it, tertiary,
    /// once a click found none.
    private static func makeFoot(_ start: StartRow, width: CGFloat, noLog: Bool, onClick: @escaping @MainActor () -> Void) -> NSView {
        let height = Theme.Chat.startFootHeight
        let line = StartFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let title = label("Full log", font: smallFont, color: Theme.Color.soft)
        let arrow = symbol("arrow.up.right", size: Theme.Chat.startFootArrow, weight: .semibold, color: Theme.Color.soft)
        let control = StartControl(id: StartStepsID.fullLog(start.key))
        control.frame = NSRect(x: Theme.Chat.startLabelX, y: 0, width: title.frame.width + Theme.Chat.startFootArrowGap + arrow.frame.width, height: height)
        fit(title, x: 0, room: title.frame.width, in: height)
        place(arrow, x: title.frame.maxX + Theme.Chat.startFootArrowGap, in: height)
        control.addSubview(title)
        control.addSubview(arrow)
        control.hoverViews = [title, arrow]
        control.setAccessibilityLabel("Full log")
        control.toolTip = "Claude's own log of this chat's latest start"
        control.onClick = onClick
        line.addSubview(control)
        if noLog {
            let x = control.frame.maxX + Theme.Chat.startDetailGap
            let note = label("No log for this start", font: smallFont, color: Theme.Color.mute, truncating: true)
            note.identifier = NSUserInterfaceItemIdentifier(StartStepsID.noLog(start.key))
            fit(note, x: x, room: width - x, in: height)
            line.addSubview(note)
        }
        return line
    }

    // MARK: - The lines of the open steps

    private enum Line {
        case step(StartStepLine)
        case child(StartChildLine)
        case group(StartServerGroup, open: Bool)
        case server(StartChildLine)
        /// "Show all <n>": the groups that are closed.
        case showAll(count: Int, closed: [StartServerGroup])

        var height: CGFloat {
            if case .step = self { return Theme.Chat.startStepHeight }
            return Theme.Chat.startChildHeight
        }
    }

    private static func lines(_ start: StartRow, expanded: Set<String>) -> [Line] {
        var lines: [Line] = []
        for step in start.steps {
            lines.append(.step(step))
            lines += step.children.map { .child($0) }
            var closed: [StartServerGroup] = []
            for group in step.groups {
                let open = isOpen(group, of: start, expanded: expanded)
                lines.append(.group(group, open: open))
                if open { lines += group.servers.map { .server($0) } } else { closed.append(group) }
            }
            if !closed.isEmpty { lines.append(.showAll(count: step.groups.reduce(0) { $0 + $1.servers.count }, closed: closed)) }
        }
        return lines
    }

    // MARK: - The head

    private static func makeHead(
        _ row: WorkingRow, start: StartRow, width: CGFloat, open: Bool, ticker: StartStepsContainer, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let height = Theme.Chat.startHeadHeight
        let head = StartControl(id: StartStepsID.head(start.key))
        head.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let rowID = row.id
        head.onClick = { onAction(start.done ? .toggle(rowID) : .startSteps(open: !open)) }
        // Open or closed in words too, not only by the chevron.
        head.setAccessibilityExpanded(open)

        let chevron = symbol(open ? "chevron.up" : "chevron.down", size: Theme.Chat.startChevron, weight: .medium, color: Theme.Color.mute)
        chevron.frame.origin = NSPoint(x: width - chevron.frame.width, y: ((height - chevron.frame.height) / 2).rounded())
        head.addSubview(chevron)
        head.hoverViews = [chevron]
        let room = chevron.frame.minX - Theme.Chat.startDetailGap - Theme.Chat.startLabelX

        let titleFont = Theme.Font.ui(Theme.Chat.startTitleSize)
        // Its times in monospaced digits (CONTRACTS-12.md 8.3): the system font with fixed digits.
        let digits = NSFont.monospacedDigitSystemFont(ofSize: Theme.Chat.startTitleSize, weight: .regular)
        if start.done {
            let mark = markView(start.failed ? .failed : .done)
            place(mark, x: 0, in: height)
            head.addSubview(mark)
            let base = start.failed ? Theme.Color.del : Theme.Color.soft
            let text = NSMutableAttributedString(string: start.title, attributes: [.font: digits, .foregroundColor: base])
            if !start.titleAccent.isEmpty, start.title.hasSuffix(start.titleAccent) {
                let length = (start.titleAccent as NSString).length
                text.addAttribute(.foregroundColor, value: Theme.Color.blue, range: NSRange(location: text.length - length, length: length))
            }
            let title = label("", font: digits, color: base, truncating: true)
            title.identifier = NSUserInterfaceItemIdentifier(StartStepsID.headTitle(start.key))
            title.attributedStringValue = text
            fit(title, x: Theme.Chat.startLabelX, room: room, in: height)
            head.addSubview(title)
            head.setAccessibilityLabel(start.title)
            return head
        }

        if open, let clock = start.clock {
            // Open: the head is the whole start, in the secondary text with
            // the spinner of the app's working row; the step that runs has
            // the accent in the list under it.
            let spinner = StartSpinner(frame: NSRect(x: 0, y: 0, width: Theme.Chat.startMark, height: Theme.Chat.startMark), color: Theme.Color.soft)
            place(spinner, x: 0, in: height)
            head.addSubview(spinner)
            // The working row's own text: "Starting" and the agent's name.
            let wholeStart = start.head.isEmpty ? start.title : start.head
            let title = label(wholeStart, font: titleFont, color: Theme.Color.soft, truncating: true)
            title.identifier = NSUserInterfaceItemIdentifier(StartStepsID.headTitle(start.key))
            fit(title, x: Theme.Chat.startLabelX, room: room, in: height)
            head.addSubview(title)
            head.setAccessibilityLabel(wholeStart)
            ticker.follow(title, clock: clock, start: start.startID, step: "start") { [weak title, weak head] text in
                guard let title else { return }
                let line = NSMutableAttributedString(string: wholeStart, attributes: [.font: titleFont, .foregroundColor: Theme.Color.soft])
                line.append(NSAttributedString(string: " · \(text)", attributes: [.font: digits, .foregroundColor: Theme.Color.mute]))
                title.attributedStringValue = line
                title.toolTip = nil
                fit(title, x: Theme.Chat.startLabelX, room: room, in: height)
                head?.setAccessibilityLabel(line.string)
            }
            return head
        }

        let current = start.currentStep
        let mark = markView(current?.mark ?? .pending)
        place(mark, x: 0, in: height)
        head.addSubview(mark)
        let color: NSColor =
            switch current?.mark {
            case .running?: Theme.Color.blue
            case .failed?: Theme.Color.del
            default: Theme.Color.soft
            }
        let title = label(start.title, font: titleFont, color: color, truncating: true)
        title.identifier = NSUserInterfaceItemIdentifier(StartStepsID.headTitle(start.key))
        fit(title, x: Theme.Chat.startLabelX, room: room, in: height)
        head.addSubview(title)
        head.setAccessibilityLabel(start.title)
        if let current, let clock = current.clock {
            // "Connecting MCP servers · 12 s": the time in the secondary text, counting.
            ticker.follow(title, clock: clock, start: start.startID, step: current.id) { [weak title, weak head] text in
                guard let title else { return }
                let line = NSMutableAttributedString(string: start.title, attributes: [.font: titleFont, .foregroundColor: color])
                line.append(NSAttributedString(string: " · \(text)", attributes: [.font: digits, .foregroundColor: Theme.Color.soft]))
                title.attributedStringValue = line
                title.toolTip = nil
                fit(title, x: Theme.Chat.startLabelX, room: room, in: height)
                head?.setAccessibilityLabel(line.string)
            }
        }
        return head
    }

    // MARK: - The cause

    private static func makeCause(_ cause: StartCause, start: StartRow, width: CGFloat, onAction: @escaping @MainActor (ChatListAction) -> Void) -> NSView {
        let height = Theme.Chat.startCauseHeight
        let line = StartFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        var textEnd = width
        if cause.opensServers {
            let font = Theme.Font.ui(Theme.Chat.noticeButtonSize, .medium)
            let title = label("MCP servers…", font: font, color: Theme.Color.text)
            let buttonWidth = ceil(title.fittingSize.width) + 2 * Theme.Chat.noticeButtonPaddingX
            let button = StartControl(id: StartStepsID.servers(start.key))
            button.frame = NSRect(x: width - buttonWidth, y: ((height - Theme.Chat.noticeButtonHeight) / 2).rounded(), width: buttonWidth, height: Theme.Chat.noticeButtonHeight)
            button.wantsLayer = true
            button.layer?.cornerRadius = Theme.Chat.noticeButtonRadius
            button.layer?.backgroundColor = Theme.Color.raised.cgColor
            title.frame.origin = NSPoint(x: ((buttonWidth - title.frame.width) / 2).rounded(), y: ((button.frame.height - title.frame.height) / 2).rounded())
            button.addSubview(title)
            button.setAccessibilityLabel("MCP servers…")
            button.onClick = { onAction(.mcpServers) }
            line.addSubview(button)
            textEnd = button.frame.minX - Theme.Chat.noticeButtonGap
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: Theme.Chat.startCauseSize, weight: .regular)
        let text = label(cause.text, font: font, color: Theme.Color.mute, truncating: true)
        text.identifier = NSUserInterfaceItemIdentifier(StartStepsID.cause(start.key))
        fit(text, x: Theme.Chat.startLabelX, room: textEnd - Theme.Chat.startLabelX, in: height)
        line.addSubview(text)
        return line
    }

    // MARK: - One line

    private static func makeLine(
        _ line: Line, start: StartRow, width: CGFloat, ticker: StartStepsContainer, onAction: @escaping @MainActor (ChatListAction) -> Void
    ) -> NSView {
        let height = line.height
        let small = smallFont
        switch line {
        case .step(let step):
            let view = StartFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.identifier = NSUserInterfaceItemIdentifier(StartStepsID.step(start.key, step.id))
            let mark = markView(step.mark)
            place(mark, x: 0, in: height)
            view.addSubview(mark)
            // One element for VoiceOver, its state in words: "First reply, failed, 9.4 s".
            let spoken = { (time: String) in spokenStep(step, done: start.done, time: time) }
            let time = timeLabel(step, start: start, width: width, height: height, ticker: ticker) { [weak view] text in
                view?.setAccessibilityLabel(spoken(text))
            }
            let end = width - max(time.frame.width, timeColumn) - Theme.Chat.startDetailGap
            let color: NSColor =
                switch step.mark {
                case .running: Theme.Color.blue
                case .failed: Theme.Color.del
                case .done: Theme.Color.soft
                case .pending: Theme.Color.mute
                }
            let name = label(step.label, font: Theme.Font.ui(Theme.Chat.startStepSize), color: color, truncating: true)
            fit(name, x: Theme.Chat.startLabelX, room: end - Theme.Chat.startLabelX, in: height)
            view.addSubview(name)
            if !step.detail.isEmpty {
                let x = name.frame.maxX + Theme.Chat.startDetailGap
                let detail = label(step.detail, font: small, color: Theme.Color.mute, truncating: true)
                fit(detail, x: x, room: end - x, in: height)
                view.addSubview(detail)
            }
            view.addSubview(time)
            for part in view.subviews { part.setAccessibilityElement(false) }
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.group)
            view.setAccessibilityLabel(spoken(time.stringValue))
            return view
        case .child(let child):
            return childLine(child, x: Theme.Chat.startChildX, width: width, height: height)
        case .server(let server):
            return childLine(server, x: Theme.Chat.startServerX, width: width, height: height)
        case .group(let group, let open):
            let control = StartControl(id: StartStepsID.group(start.key, group.id))
            control.frame = NSRect(x: 0, y: 0, width: width, height: height)
            let key = groupKey(start, group.id)
            control.onClick = { onAction(.toggle(key)) }
            let chevron = symbol(open ? "chevron.down" : "chevron.right", size: Theme.Chat.startGroupChevron, weight: .semibold, color: Theme.Color.mute)
            chevron.frame.origin = NSPoint(
                x: Theme.Chat.startLabelX + ((Theme.Chat.startChildX - Theme.Chat.startLabelX - chevron.frame.width) / 2).rounded(),
                y: ((height - chevron.frame.height) / 2).rounded())
            control.addSubview(chevron)
            control.hoverViews = [chevron]
            let title = label(group.title, font: small, color: Theme.Color.soft)
            fit(title, x: Theme.Chat.startChildX, room: width - Theme.Chat.startChildX, in: height)
            control.addSubview(title)
            let count = label("\(group.servers.count)", font: small, color: Theme.Color.mute)
            fit(count, x: title.frame.maxX + Theme.Chat.startDetailGap, room: width, in: height)
            control.addSubview(count)
            control.setAccessibilityLabel("\(group.title), \(group.servers.count)")
            control.setAccessibilityExpanded(open)
            return control
        case .showAll(let count, let closed):
            let control = StartControl(id: StartStepsID.showAll(start.key))
            control.frame = NSRect(x: 0, y: 0, width: width, height: height)
            let keys = closed.map { groupKey(start, $0.id) }
            control.onClick = { for key in keys { onAction(.toggle(key)) } }
            let title = label("Show all \(count)", font: small, color: Theme.Color.mute)
            fit(title, x: Theme.Chat.startChildX, room: width - Theme.Chat.startChildX, in: height)
            control.addSubview(title)
            control.hoverViews = [title]
            control.setAccessibilityLabel("Show all \(count)")
            return control
        }
    }

    private static func childLine(_ child: StartChildLine, x: CGFloat, width: CGFloat, height: CGFloat) -> NSView {
        let view = StartFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let small = smallFont
        var end = width
        var time: NSTextField?
        if !child.time.isEmpty {
            let field = label(child.time, font: small, color: Theme.Color.mute)
            field.alignment = .right
            fit(field, x: width - field.fittingSize.width, room: width, in: height)
            end = width - max(field.frame.width, timeColumn) - Theme.Chat.startDetailGap
            time = field
        }
        let name = label(child.name, font: small, color: Theme.Color.soft, truncating: true)
        fit(name, x: x, room: end - x, in: height)
        view.addSubview(name)
        if !child.detail.isEmpty {
            let x = name.frame.maxX + Theme.Chat.startDetailGap
            let detail = label(child.detail, font: small, color: Theme.Color.mute, truncating: true)
            fit(detail, x: x, room: end - x, in: height)
            view.addSubview(detail)
        }
        // Read after the name, as it is seen.
        if let time { view.addSubview(time) }
        return view
    }

    /// What VoiceOver says of a step: its label, its detail, its state in
    /// words and its time, as they are seen ("MCP servers, 2 connected,
    /// running, 12 s"; "First reply, failed, 9.4 s").
    static func spokenStep(_ step: StartStepLine, done: Bool, time: String) -> String {
        let state =
            switch step.mark {
            case .done: "done"
            case .running: "running"
            case .failed: "failed"
            case .pending: done ? "not reached" : "waiting"
            }
        // The counts of `mcp` are said as a list, not with their dots.
        let detail = step.detail.replacingOccurrences(of: " · ", with: ", ")
        return [step.label, detail, state, time].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The time at the right of a step: its duration, or the time of the
    /// step that runs, counting (`counted` gets it at each tick). A step
    /// that waits has none.
    private static func timeLabel(
        _ step: StartStepLine, start: StartRow, width: CGFloat, height: CGFloat, ticker: StartStepsContainer,
        counted: @escaping @MainActor (String) -> Void
    ) -> NSTextField {
        let font = smallFont
        let color = step.timeAccent ? Theme.Color.blue : (step.mark == .running ? Theme.Color.soft : Theme.Color.mute)
        let time = label(step.time, font: font, color: color)
        time.identifier = NSUserInterfaceItemIdentifier(StartStepsID.time(start.key, step.id))
        time.alignment = .right
        let place: @MainActor (NSTextField) -> Void = { field in
            let size = field.fittingSize
            field.frame = NSRect(x: width - size.width, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
        place(time)
        if let clock = step.clock {
            ticker.follow(time, clock: clock, start: start.startID, step: step.id) { [weak time] text in
                guard let time else { return }
                time.stringValue = text
                place(time)
                counted(text)
            }
        }
        return time
    }

    /// The width of the widest time of a step, so the labels of the steps
    /// end at one line whatever their times.
    private static var timeColumn: CGFloat {
        ceil(label("88.8 s", font: smallFont, color: Theme.Color.mute).fittingSize.width)
    }

    /// The small texts: details, hooks, servers, retries and times. The
    /// system font of the chat with monospaced digits (CONTRACTS-12.md 8.3),
    /// so times and counts line up ("Retry 1 of 10", "Retry 2 of 10").
    private static var smallFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: Theme.Chat.startSmallSize, weight: .regular)
    }

    // MARK: - Small views

    /// The mark of a step: ✓, a spinner, ✕ or ○, in a box of `startMark`.
    private static func markView(_ mark: StartStepMark) -> NSView {
        let side = Theme.Chat.startMark
        switch mark {
        case .running:
            return StartSpinner(frame: NSRect(x: 0, y: 0, width: side, height: side), color: Theme.Color.blue)
        case .done:
            return symbol("checkmark", size: 10, weight: .semibold, color: Theme.Color.mute, box: side)
        case .failed:
            return symbol("xmark", size: 9.5, weight: .semibold, color: Theme.Color.del, box: side)
        case .pending:
            let view = StartFlipView(frame: NSRect(x: 0, y: 0, width: side, height: side))
            view.wantsLayer = true
            let ring = CAShapeLayer()
            let diameter: CGFloat = 7
            ring.path = CGPath(ellipseIn: NSRect(x: (side - diameter) / 2, y: (side - diameter) / 2, width: diameter, height: diameter), transform: nil)
            ring.fillColor = nil
            ring.lineWidth = 1.2
            ring.strokeColor = Theme.Color.mute.cgColor
            view.layer?.addSublayer(ring)
            return view
        }
    }

    private static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, box: CGFloat? = nil) -> NSImageView {
        let side = box ?? size + 4
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
        view.contentTintColor = color
        view.imageScaling = .scaleNone
        view.imageAlignment = .alignCenter
        return view
    }

    private static func label(_ text: String, font: NSFont, color: NSColor, truncating: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = 1
        field.lineBreakMode = truncating ? .byTruncatingTail : .byClipping
        field.isEditable = false
        field.isSelectable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.cell?.usesSingleLineMode = true
        field.frame.size = field.fittingSize
        return field
    }

    /// Puts a label of one line at `x`, centered in a line of `height`, at
    /// most `room` wide: a text that does not fit ends in "…" and is its tooltip.
    private static func fit(_ field: NSTextField, x: CGFloat, room: CGFloat, in height: CGFloat) {
        let size = field.fittingSize
        let width = max(0, min(size.width, room))
        if width < size.width { field.toolTip = field.stringValue }
        field.frame = NSRect(x: x, y: ((height - size.height) / 2).rounded(), width: width, height: size.height)
    }

    private static func place(_ view: NSView, x: CGFloat, in height: CGFloat) {
        view.frame.origin = NSPoint(x: x, y: ((height - view.frame.height) / 2).rounded())
    }
}

// MARK: - The views

/// A view whose y grows downwards.
private class StartFlipView: NSView {
    override var isFlipped: Bool { true }
}

/// The steps: they hold the labels whose time counts, and count them while
/// they are in a window. The time of a step counts from the moment the list
/// first saw it run, less its time when the host sent it (`StartClock`), so
/// a host whose clock is not the Mac's counts right, and a view made again
/// (a scroll, a new event) goes on from where it was.
@MainActor
final class StartStepsContainer: NSView {
    /// When a step that runs began, on this Mac's clock, and when a view
    /// last followed it (the oldest goes first).
    private struct Began {
        let start: String
        let at: Date
        var used: UInt64
    }

    /// When each step that runs began, by "<start_id>/<step id>". Kept for
    /// every list: the view of a row is made again at each event.
    private static var began: [String: Began] = [:]
    private static var uses: UInt64 = 0
    /// The steps of a few starts are kept: past this, the steps of the other
    /// starts go, the one followed longest ago first.
    private static let keptSteps = 32
    /// The clock of the list: a test gives its own.
    static var now: @MainActor () -> Date = { Date() }
    /// The longest time that a step that runs shows: 24 hours. The times
    /// come from the host; a bad one (near the end of `UInt64`) must count
    /// to this, never trap in a conversion.
    private static let longestLive: TimeInterval = 24 * 3_600

    /// Each label that counts, with the moment its step began: a step that
    /// the table lets go counts on in the views made before.
    private var followed: [(since: Date, show: @MainActor (String) -> Void)] = []
    private var timer: Timer?

    override var isFlipped: Bool { true }

    /// `show` gets the time of the step `step` of the start `start` now
    /// (`StartSteps.time`), at once and at each tick while the view is in a
    /// window.
    func follow(_ field: NSTextField, clock: StartClock, start: String, step: String, show: @escaping @MainActor (String) -> Void) {
        let since = Self.since(start: start, step: step, clock: clock)
        followed.append((since, show))
        show(Self.text(since))
    }

    /// When the step began: as a view of it saw it before, else from its own
    /// clock, kept for the views made after.
    private static func since(start: String, step: String, clock: StartClock) -> Date {
        let key = "\(start)/\(step)"
        uses += 1
        if var known = began[key] {
            known.used = uses
            began[key] = known
            return known.at
        }
        let at =
            clock.atEventMs.map { now().addingTimeInterval(-min(Double($0) / 1000, longestLive)) }
            ?? Date(timeIntervalSince1970: Double(clock.sinceMs) / 1000)
        began[key] = Began(start: start, at: at, used: uses)
        // Only the steps of other starts go: this start's count on.
        let others = began.filter { $0.value.start != start }.sorted { $0.value.used < $1.value.used }.map(\.key)
        for key in others.prefix(max(0, began.count - keptSteps)) { began[key] = nil }
        return at
    }

    private static func text(_ since: Date) -> String {
        let elapsed = now().timeIntervalSince(since)
        // Between 0 and `longestLive`; NaN gives 0. So the conversion never traps.
        let seconds = elapsed.isNaN ? 0 : min(max(0, elapsed), longestLive)
        return StartSteps.time(UInt64(seconds * 1000))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil, !followed.isEmpty else { return }
        // A tenth of a second: the times under 10 s show their tenths.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Each time that counts, again. The timer calls it; a test too.
    func tick() {
        for item in followed { item.show(Self.text(item.since)) }
    }
}

/// A control with no border. A click calls `onClick` and changes nothing.
/// Under the pointer, its `hoverViews` take the theme's text color.
@MainActor
private final class StartControl: NSButton {
    var onClick: (@MainActor () -> Void)?
    var hoverViews: [NSView] = []
    private var restColors: [NSColor?] = []

    init(id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        bezelStyle = .regularSquare
        title = ""
        imagePosition = .noImage
        setButtonType(.momentaryChange)
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("StartControl is made in code") }

    @objc private func fire() { onClick?() }

    override var isFlipped: Bool { true }

    // The keyboard's ring around the whole control: a button with no title
    // and no border has nothing else to ring.
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius = max(layer?.cornerRadius ?? 0, Theme.Chat.startFocusRadius)
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        restColors = hoverViews.map(color(of:))
        for view in hoverViews { set(Theme.Color.text, on: view) }
    }

    override func mouseExited(with event: NSEvent) {
        for (view, color) in zip(hoverViews, restColors) { set(color, on: view) }
    }

    private func color(of view: NSView) -> NSColor? {
        (view as? NSImageView)?.contentTintColor ?? (view as? NSTextField)?.textColor
    }

    private func set(_ color: NSColor?, on view: NSView) {
        if let image = view as? NSImageView { image.contentTintColor = color }
        if let field = view as? NSTextField { field.textColor = color }
    }
}

/// The spinner of the step that runs: an arc in `color` (the accent; the
/// secondary text for the head of the open steps) on a ring in the theme's
/// line color, one turn in 1.6 seconds (still when the owner asked for less
/// motion). Its turn is set by the clock, so a spinner made again at the
/// next event goes on where the one before was.
@MainActor
private final class StartSpinner: NSView {
    init(frame: NSRect, color: NSColor) {
        super.init(frame: frame)
        wantsLayer = true
        let line: CGFloat = 1.5
        let path = CGPath(ellipseIn: bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let ring = CAShapeLayer()
        ring.frame = bounds
        ring.path = path
        ring.fillColor = nil
        ring.lineWidth = line
        ring.strokeColor = Theme.Color.line.cgColor
        let head = CAShapeLayer()
        head.frame = bounds
        head.path = path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = color.cgColor
        head.strokeStart = 0
        head.strokeEnd = 0.3
        head.lineCap = .round
        if Motion.moves {
            let duration: CFTimeInterval = 1.6
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = duration
            turn.repeatCount = .infinity
            turn.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: duration)
            head.add(turn, forKey: "turn")
        }
        layer?.addSublayer(ring)
        layer?.addSublayer(head)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("StartSpinner is made in code") }

    override var isFlipped: Bool { true }
}
