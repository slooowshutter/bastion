import AppKit
import PitwallKit

// Card A1901 (to-do 24). The retry line of a chat: while the agent retries a
// model request, the row "Working" at the end of the list is this line, in
// the warning color: "Retrying (3/10) · Anthropic is overloaded · next try
// in 8 s", the seconds counting down. A click opens the tries under it: the
// time, the status and the error of each. It goes by itself with the next
// frame of the model (CONTRACTS-3.md 5.11).

/// The identifiers of the line, for tests.
public enum RetryLineID {
    /// The line: one control that opens and closes the tries.
    public static let line = "chat.retry"
    public static let text = "chat.retry.text"
    /// One row of the tries, from 0.
    public static func row(_ index: Int) -> String { "chat.retry.try.\(index)" }
    public static let note = "chat.retry.note"
}

/// The line, as wide as the column of the chat. Its height is
/// `height(_:open:)`: the line of "Working", and with the tries open, a
/// row for each and a note.
@MainActor
final class RetryLineView: NSView {
    /// The clock of the countdown. The fixture and a test give their own.
    static var now: @MainActor () -> Date = { Date() }

    private static let rowHeight: CGFloat = 20
    private static let openTop: CGFloat = 6
    private static let noteTop: CGFloat = 4
    private static let timeWidth: CGFloat = 80
    private static let titleWidth: CGFloat = 92
    private static let detailSize: CGFloat = 12.5

    /// The whole height of a row of `retry`.
    static func height(_ retry: RetryRow, open: Bool) -> CGFloat {
        guard open else { return Theme.Chat.workingLineHeight }
        return Theme.Chat.workingLineHeight + openTop + CGFloat(retry.tries.count) * rowHeight + noteTop + rowHeight
    }

    let retry: RetryRow
    let isOpen: Bool
    /// A click on the line: opens or closes the tries (`ChatListAction.toggle(retry.key)`).
    var onToggle: (@MainActor () -> Void)?

    private let label = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var timer: Timer?
    private var hovered = false {
        didSet { if hovered != oldValue { showText() } }
    }

    init(retry: RetryRow, open: Bool, width: CGFloat) {
        self.retry = retry
        isOpen = open
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height(retry, open: open)))
        identifier = NSUserInterfaceItemIdentifier(RetryLineID.line)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityExpanded(open)
        toolTip = open ? "Hide the tries" : "Show each try"
        addArc()
        label.identifier = NSUserInterfaceItemIdentifier(RetryLineID.text)
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        addSubview(label)
        chevron.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        chevron.imageScaling = .scaleProportionallyDown
        addSubview(chevron)
        if open { addTries() }
        showText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("RetryLineView is made in code") }

    override var isFlipped: Bool { true }

    /// The line of now: "Retrying (3/10) · Anthropic is overloaded · next try in 8 s".
    var text: String { RetryLine.text(retry.newest, nowMs: Self.nowMs()) }

    private static func nowMs() -> UInt64 {
        let seconds = now().timeIntervalSince1970
        return seconds > 0 ? UInt64(seconds * 1000) : 0
    }

    // MARK: - The line

    /// The web's sign of "Working", in the warning color: the agent is still
    /// at work, and something is wrong.
    private func addArc() {
        let size = Theme.Chat.workingDot
        let arc = NSView(frame: NSRect(x: 0, y: ((Theme.Chat.workingLineHeight - size) / 2).rounded(), width: size, height: size))
        arc.wantsLayer = true
        let line: CGFloat = 1.5
        let path = CGPath(ellipseIn: arc.bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let ring = CAShapeLayer()
        ring.frame = arc.bounds
        ring.path = path
        ring.fillColor = nil
        ring.lineWidth = line
        ring.strokeColor = Theme.Color.amber.withAlphaComponent(0.28).cgColor
        let head = CAShapeLayer()
        head.frame = arc.bounds
        head.path = path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = Theme.Color.amber.cgColor
        head.strokeStart = 0
        head.strokeEnd = 0.25
        head.lineCap = .round
        if Motion.moves {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = 1.6
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        arc.layer?.addSublayer(ring)
        arc.layer?.addSublayer(head)
        addSubview(arc)
    }

    /// The count in the warning color, the rest a step quieter; brighter
    /// under the pointer, as a part that opens.
    private func showText() {
        let words = text
        let count = RetryLine.count(retry.newest.retry)
        let font = Theme.Font.ui(Theme.Chat.workingSize)
        let strong = Theme.Color.amber
        let quiet = hovered ? strong : Theme.mix(Theme.Color.amber, Theme.Color.soft, 0.6)
        let shown = NSMutableAttributedString(string: words, attributes: [.font: font, .foregroundColor: quiet])
        if words.hasPrefix(count) {
            shown.addAttributes(
                [.font: Theme.Font.ui(Theme.Chat.workingSize, .medium), .foregroundColor: strong],
                range: NSRange(location: 0, length: (count as NSString).length))
        }
        label.attributedStringValue = shown
        label.toolTip = words
        chevron.contentTintColor = quiet
        setAccessibilityLabel(words)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = Theme.Chat.workingLineHeight
        let left = Theme.Chat.workingDot + Theme.Chat.workingGap
        let chevronSide: CGFloat = 10
        let size = label.fittingSize
        let room = max(0, bounds.width - left - 6 - chevronSide)
        label.frame = NSRect(x: left, y: ((height - size.height) / 2).rounded(), width: min(ceil(size.width), room), height: size.height)
        chevron.frame = NSRect(x: label.frame.maxX + 6, y: ((height - chevronSide) / 2).rounded(), width: chevronSide, height: chevronSide)
    }

    // MARK: - The tries

    private func addTries() {
        let left = Theme.Chat.workingDot + Theme.Chat.workingGap
        var y = Theme.Chat.workingLineHeight + Self.openTop
        let small = Theme.Font.ui(Self.detailSize)
        let digits = NSFont.monospacedDigitSystemFont(ofSize: Self.detailSize, weight: .regular)
        for (index, row) in retry.tries.enumerated() {
            let line = NSView(frame: NSRect(x: left, y: y, width: max(0, bounds.width - left), height: Self.rowHeight))
            line.identifier = NSUserInterfaceItemIdentifier(RetryLineID.row(index))
            line.setAccessibilityElement(true)
            line.setAccessibilityRole(.staticText)
            line.setAccessibilityLabel([row.time, row.title, row.detail].filter { !$0.isEmpty }.joined(separator: ", "))
            let time = Self.field(row.time, font: digits, color: Theme.Color.mute)
            let title = Self.field(row.title, font: small, color: Theme.Color.text)
            let detail = Self.field(row.detail, font: small, color: Theme.Color.soft)
            detail.lineBreakMode = .byTruncatingTail
            detail.toolTip = row.detail
            var x: CGFloat = 0
            for (field, width) in [(time, Self.timeWidth), (title, Self.titleWidth), (detail, line.frame.width - Self.timeWidth - Self.titleWidth)] {
                let size = field.fittingSize
                field.frame = NSRect(x: x, y: ((Self.rowHeight - size.height) / 2).rounded(), width: max(0, min(ceil(size.width), width)), height: size.height)
                line.addSubview(field)
                x += width
            }
            addSubview(line)
            y += Self.rowHeight
        }
        let note = Self.field(RetryLine.note, font: small, color: Theme.Color.mute)
        note.identifier = NSUserInterfaceItemIdentifier(RetryLineID.note)
        note.lineBreakMode = .byTruncatingTail
        let size = note.fittingSize
        note.frame = NSRect(
            x: left, y: y + Self.noteTop + ((Self.rowHeight - size.height) / 2).rounded(), width: max(0, min(ceil(size.width), bounds.width - left)),
            height: size.height)
        addSubview(note)
    }

    private static func field(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.isSelectable = false
        return field
    }

    // MARK: - The countdown

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        if window != nil {
            showText()
            schedule()
        }
    }

    /// The next whole second of the countdown, while there is one.
    private func schedule() {
        guard let wait = RetryLine.nextTick(retry.newest, nowMs: Self.nowMs()) else { return }
        let timer = Timer(timeInterval: Double(wait) / 1000 + Limits.retryTickSlack, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                self.showText()
                self.schedule()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - The pointer

    /// The line opens and closes; the tries under it are only read.
    private var lineRect: NSRect {
        NSRect(x: 0, y: 0, width: min(bounds.width, chevron.frame.maxX + 4), height: Theme.Chat.workingLineHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: lineRect, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(lineRect, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    /// The labels never take the click: the line does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// The line keeps the mouse-down, as `NoticeButtonControl` does: the
    /// table's tracking loop would take the mouse-up.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard lineRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        onToggle?()
    }

    override func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }
}
