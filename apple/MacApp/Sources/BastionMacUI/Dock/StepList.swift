import AppKit
import BastionKit

// Card A1703. The rows of a list of steps (CONTRACTS-17.md 3.4), moved here
// from "Add a machine" (card A802's `AddMachineListRow`): the checks and the
// steps of an install there, and the steps of a clone in "Add a project", are
// one row. A row is its mark, its name, its text, and for a step of a clone
// its time at the right in monospaced digits. Every word is the caller's,
// shown as text, never as Markdown or a link.

/// Where a step or a check stands, as its mark shows it.
enum StepMark: Equatable {
    case ok, fail, warn, run, skipped
    /// Not started yet: a ring in the tertiary color.
    case pending

    /// The mark of the dialogs for this state; `nil` for `pending`, which they do not have.
    var dialog: DialogMark.State? {
        switch self {
        case .ok: .ok
        case .fail: .fail
        case .warn: .warn
        case .run: .run
        case .skipped: .skipped
        case .pending: nil
        }
    }
}

/// The time at the right of a step.
enum StepTime: Equatable {
    /// A step that ended: its duration in milliseconds.
    case took(UInt64)
    /// A step that runs: it counts from this moment of this Mac's clock.
    case since(Date)

    /// The text of the time at `now`, as the steps of a chat's start write it (`StartSteps.time`): "0.4 s", "12 s".
    func text(at now: Date) -> String {
        switch self {
        case .took(let ms):
            return StartSteps.time(ms)
        case .since(let date):
            let elapsed = now.timeIntervalSince(date)
            // Between 0 and a day; NaN gives 0. So the conversion never traps.
            let seconds = elapsed.isNaN ? 0 : min(max(0, elapsed), StepMetric.longestLive)
            return StartSteps.time(UInt64(seconds * 1000))
        }
    }
}

/// The numbers of the rows that the dialog's parts do not give.
enum StepMetric {
    /// Ours (card A802): a row is 32 high for one line, its text 6 under its top.
    static let paddingY: CGFloat = 6
    /// Between the text and the box of its command.
    static let boxGap: CGFloat = 8
    /// The longest time that a step that runs shows: a day. A bad moment must count to this, never trap.
    static let longestLive: TimeInterval = 24 * 3_600
    /// A tenth of a second: the times under 10 s show their tenths.
    static let tick: TimeInterval = 0.1
    static let tickTolerance: TimeInterval = 0.02
}

/// One row of a list of steps or checks.
@MainActor
final class StepRow: FlippedView {
    /// What a row shows.
    struct Content: Equatable {
        enum Layout: Equatable {
            /// "Add a machine": the name in the code face in a column of `Theme.Dialog.nameWidth`, the text beside
            /// it, wrapped, and a failing one's command in the approval card's box under the text.
            case column
            /// A step of a clone: the name in the dialog's face, the time at the right, the text under the name.
            case stacked
        }

        /// How the text reads: quiet (`soft`), plain (`text`: it needs the owner), or a failure (`del`).
        enum Tone: Equatable {
            case quiet, plain, failure
        }

        var identifier: String
        var mark: StepMark
        var name: String
        var layout: Layout
        var text = ""
        var tone = Tone.quiet
        /// The one command that fixes it, in the approval card's box. Empty: no box.
        var command = ""
        var commandID = ""
        var copyID = ""
        var showsCopy = false
        var time: StepTime?
    }

    let content: Content
    private let icon: NSView
    private let nameField: NSTextField
    private let textField: DialogParagraph
    private let box: DialogCommandBox?
    /// The time at the right of a stacked row; `nil` for a step that waits.
    let timeField: NSTextField?
    /// The clock of the time that counts.
    var now: @MainActor () -> Date = { Date() }

    init(content: Content, copy: @escaping @MainActor (String) -> Void) {
        self.content = content
        if let state = content.mark.dialog {
            icon = DialogMark(state, name: content.name)
        } else {
            icon = StepPendingMark(name: content.name)
        }
        switch content.layout {
        case .column:
            let quiet = content.mark == .skipped
            nameField = DialogText.label(content.name, size: Theme.Dialog.codeSize, color: quiet ? Theme.Color.soft : Theme.Color.text, mono: true)
            textField = DialogText.wrapping(size: Theme.Dialog.textSize, color: StepRow.color(content.tone), line: Theme.Dialog.textLine)
        case .stacked:
            let waits = content.mark == .pending
            nameField = DialogText.label(content.name, size: Theme.Dialog.textSize, color: waits ? Theme.Color.soft : Theme.Color.text)
            textField = DialogText.wrapping(size: SettingsMetrics.descriptionFont, color: StepRow.color(content.tone), line: Theme.Dialog.detailLine)
        }
        textField.set(content.text)
        if content.command.isEmpty {
            box = nil
        } else {
            let box = DialogCommandBox(command: content.command, copy: content.showsCopy ? copy : nil)
            box.commandField.identifier = NSUserInterfaceItemIdentifier(content.commandID)
            box.copyButton?.identifier = NSUserInterfaceItemIdentifier(content.copyID)
            box.copyButton?.setAccessibilityLabel("Copy the command of \(content.name)")
            self.box = box
        }
        if content.layout == .stacked, content.time != nil {
            let field = DialogText.label("", size: SettingsMetrics.descriptionFont, color: content.mark == .run ? Theme.Color.soft : Theme.Color.mute)
            field.font = StepRow.digits(SettingsMetrics.descriptionFont)
            field.alignment = .right
            field.lineBreakMode = .byClipping
            timeField = field
        } else {
            timeField = nil
        }
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(content.identifier)
        for view in [icon, nameField, textField] { addSubview(view) }
        if let box { addSubview(box) }
        if let timeField { addSubview(timeField) }
        tick()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("StepRow is made in code")
    }

    /// The color of a text of this tone.
    static func color(_ tone: Content.Tone) -> NSColor {
        switch tone {
        case .quiet: Theme.Color.soft
        case .plain: Theme.Color.text
        case .failure: Theme.Color.del
        }
    }

    /// The dialog's face at `size` with digits of one width, so a time that counts does not move.
    static func digits(_ size: CGFloat) -> NSFont {
        let font = DialogText.font(size)
        let feature: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]), size: size) ?? font
    }

    /// True while the row's time counts.
    var counts: Bool {
        if case .since = content.time { return true }
        return false
    }

    /// Shows the time again, and says it with the row's state for VoiceOver.
    func tick() {
        guard content.layout == .stacked else { return }
        let time = content.time?.text(at: now()) ?? ""
        if let timeField, timeField.stringValue != time {
            timeField.stringValue = time
            needsLayout = true
        }
        let state: String
        switch content.mark {
        case .ok: state = "done"
        case .fail: state = "failed"
        case .run: state = "running"
        case .pending: state = "waiting"
        case .warn, .skipped: state = ""
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([content.name, state, content.text, time].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    // MARK: Layout

    private var textX: CGFloat {
        switch content.layout {
        case .column: Theme.Dialog.markSlot + Theme.Dialog.markGap + Theme.Dialog.nameWidth + Theme.Dialog.markGap
        case .stacked: Theme.Dialog.markSlot + Theme.Dialog.markGap
        }
    }

    private func textHeight(_ width: CGFloat) -> CGFloat {
        let line = content.layout == .column ? Theme.Dialog.textLine : Theme.Dialog.detailLine
        return textField.stringValue.isEmpty ? line : textField.height(forWidth: max(0, width - textX))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        switch content.layout {
        case .column:
            var inner = textHeight(width)
            if let box { inner += StepMetric.boxGap + box.height(forWidth: max(0, width - textX)) }
            return inner + 2 * StepMetric.paddingY
        case .stacked:
            let under = textField.stringValue.isEmpty ? 0 : SettingsMetrics.descriptionGap + textHeight(width)
            return Theme.Dialog.textLine + under + 2 * StepMetric.paddingY
        }
    }

    override func layout() {
        super.layout()
        let line = Theme.Dialog.textLine
        let top = StepMetric.paddingY
        let slot = Theme.Dialog.markSlot
        icon.frame = NSRect(x: 0, y: top + ((line - slot) / 2).rounded(), width: slot, height: slot)
        let name = fittedSize(nameField)
        let nameX = slot + Theme.Dialog.markGap
        let column = max(0, bounds.width - textX)
        switch content.layout {
        case .column:
            nameField.frame = NSRect(x: nameX, y: top + ((line - name.height) / 2).rounded(), width: Theme.Dialog.nameWidth, height: name.height)
            let height = textHeight(bounds.width)
            textField.frame = NSRect(x: textX, y: top, width: column, height: height)
            if let box {
                box.frame = NSRect(x: textX, y: top + height + StepMetric.boxGap, width: column, height: box.height(forWidth: column))
            }
        case .stacked:
            var right = bounds.width
            if let timeField {
                let size = fittedSize(timeField)
                timeField.frame = NSRect(x: bounds.width - size.width, y: top + ((line - size.height) / 2).rounded(), width: size.width, height: size.height)
                right = timeField.frame.minX - Theme.Dialog.markGap
            }
            nameField.frame = NSRect(x: nameX, y: top + ((line - name.height) / 2).rounded(), width: max(0, min(name.width, right - nameX)), height: name.height)
            if textField.stringValue.isEmpty {
                textField.frame = .zero
            } else {
                textField.frame = NSRect(x: textX, y: top + line + SettingsMetrics.descriptionGap, width: column, height: textHeight(bounds.width))
            }
        }
    }
}

/// The mark of a step that waits: a ring in the tertiary color, as big as
/// the arc of a step that runs. VoiceOver reads "<name>: Waiting".
@MainActor
final class StepPendingMark: FlippedView {
    init(name: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.Dialog.markSlot, height: Theme.Dialog.markSlot))
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(name): Waiting")
        let side = Theme.List.arc + 2
        let box = NSRect(x: (Theme.Dialog.markSlot - side) / 2, y: (Theme.Dialog.markSlot - side) / 2, width: side, height: side)
        let ring = CAShapeLayer()
        ring.frame = box
        ring.path = CGPath(ellipseIn: CGRect(origin: .zero, size: box.size).insetBy(dx: Theme.List.arcLine / 2, dy: Theme.List.arcLine / 2), transform: nil)
        ring.fillColor = nil
        ring.lineWidth = Theme.List.arcLine
        ring.strokeColor = Theme.Color.mute.cgColor
        layer?.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("StepPendingMark is made in code")
    }
}

/// The steps of a long command, one row each, stacked; the time of the step
/// that runs counts while the list is in a window.
@MainActor
final class StepListView: FlippedView {
    private(set) var rows: [StepRow] = []
    private var shown: [StepRow.Content] = []
    private var timer: Timer?
    /// The clock of the times that count. A test or a picture gives its own.
    var now: @MainActor () -> Date = { Date() } {
        didSet {
            for row in rows {
                row.now = now
                row.tick()
            }
        }
    }

    /// Shows these rows. The same rows again change nothing, so a time that counts keeps counting.
    func show(_ contents: [StepRow.Content]) {
        guard contents != shown else { return }
        shown = contents
        for row in rows { row.removeFromSuperview() }
        rows = contents.map { content in
            let row = StepRow(content: content) { _ in }
            row.now = now
            row.tick()
            addSubview(row)
            return row
        }
        restartTimer()
        needsLayout = true
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        rows.reduce(0) { $0 + $1.height(forWidth: width) }
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for row in rows {
            let height = row.height(forWidth: bounds.width)
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restartTimer()
    }

    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard window != nil, rows.contains(where: \.counts) else { return }
        let timer = Timer(timeInterval: StepMetric.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = StepMetric.tickTolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Each time that counts, again. The timer calls it; a test too.
    func tick() {
        for row in rows where row.counts { row.tick() }
    }
}
