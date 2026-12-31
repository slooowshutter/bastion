import AppKit
import BastionKit

// Card A962. What the tour draws over the dock window, as the web's frame.tsx
// draws it (card A950): the caption card, the pointer that does each step's
// one thing, the keys of a shortcut, and the layer that holds them over the
// window. Every color is the theme's (`GS`); the pointer is the Mac's arrow,
// black and white. Each part draws its own state, so a picture of the window
// (`Snapshotter`) shows it as the screen does.

/// Card A962b. A timer at 60 Hz on the main run loop, for a glide, a travel or
/// a shade. It stops with `stop()`, or with its owner (its `deinit`): a timer
/// left behind would wake the app 60 times a second for nothing. `running`
/// counts those that run, so a test sees that none is left.
@MainActor
final class FrameTimer {
    nonisolated(unsafe) static private(set) var running = 0
    nonisolated(unsafe) private var timer: Timer?

    init(_ tick: @escaping @MainActor @Sendable () -> Void) {
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Self.running += 1
    }

    func stop() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        Self.running -= 1
    }

    deinit {
        guard let timer else { return }
        timer.invalidate()
        Self.running -= 1
    }
}

/// A frame-by-frame glide of a value from 0 to 1 with the dock's ease, on the
/// main run loop. With `moves` false it is at its end at once. A test drives
/// it through `now` and `tick()`.
@MainActor
final class TourGlide {
    private let duration: TimeInterval
    private let step: (Double) -> Void
    private var start: TimeInterval = 0
    private var frames: FrameTimer?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var done: (() -> Void)?

    init(duration: TimeInterval, _ step: @escaping (Double) -> Void) {
        self.duration = duration
        self.step = step
    }

    var isRunning: Bool { frames != nil }

    func run(moves: Bool, then done: (() -> Void)? = nil) {
        stop()
        guard moves, duration > 0 else {
            step(1)
            done?()
            return
        }
        self.done = done
        start = now()
        step(0)
        frames = FrameTimer { [weak self] in self?.tick() }
    }

    func tick() {
        guard frames != nil else { return }
        let t = min(1, (now() - start) / duration)
        step(DockEase.value(t))
        if t >= 1 {
            stop()
            let done = self.done
            self.done = nil
            done?()
        }
    }

    /// Stops where it is; a glide stopped early does not call its end.
    func stop() {
        frames?.stop()
        frames = nil
    }
}

/// Card A962d. The dark of the tour's shadows: the dialog scrim's own (`SettingsMetrics.black`), at each shadow's alpha.
enum TourShade {
    static func color(_ alpha: CGFloat) -> NSColor { SettingsMetrics.black.color(alpha) }
}

// MARK: - The caption card

/// One quiet card: the chapter as the landing names it, where the tour is
/// (a dot for each step, "2 of 6"), the step's title, one sentence, "Skip the
/// tour" and Next, or the step's own wait. The last step's card is wider:
/// "Start your first agent", "Play the tour again", and where it starts.
@MainActor
final class TourCardView: NSView {
    enum Status: Equatable { case run, wait, done }

    static let id = "tour.card"
    static let nextID = "tour.next"
    static let skipID = "tour.skip"
    static let startID = "tour.start"
    static let againID = "tour.again"
    /// The web's card: 344 wide, its padding, its corner.
    static let width: CGFloat = 344
    /// Room around the card for its shadow: the view is this much larger on each side.
    static let room: CGFloat = 32
    private static let padX: CGFloat = 18
    private static let padTop: CGFloat = 15
    private static let padBottom: CGFloat = 16
    private static let endPad: CGFloat = 20
    private static let buttonGap: CGFloat = 8

    var onSkip: (@MainActor () -> Void)?
    var onNext: (@MainActor () -> Void)?
    var onStart: (@MainActor () -> Void)?
    var onAgain: (@MainActor () -> Void)?

    private(set) var step = TourText.steps[0]
    private(set) var index = 0
    private(set) var count = TourText.steps.count
    private(set) var status = Status.run
    /// Said while the step waits, in place of the step's own words (`TourText.denied` after a Deny).
    private(set) var waitText: String?
    private(set) var isEnd = false
    private(set) var destination: String?
    /// 0 to 1: the time gone of the wait before the tour goes on by itself, as a shade that fills Next.
    var countdown: CGFloat = 0 {
        didSet { shade.share = status == .done && playing ? countdown : 0 }
    }
    var playing = true {
        didSet { shade.share = status == .done && playing ? countdown : 0 }
    }

    private let mark = NSImageView()
    private var chapter = gsLabel("", 12.5, color: GS.soft)
    private let dots = TourDotsView()
    private var ofLabel = gsLabel("", 12.5, color: GS.mute)
    private var titleField = gsParagraph("", 15.5, color: GS.text, line: 21, weight: .medium)
    private var bodyField = gsParagraph("", 13, color: GS.soft, line: 19)
    private var buttons: [GSButton] = []
    private var waitSpinner: GSSpinner?
    private var waitLabel: NSTextField?
    private var whereLabel: NSTextField?
    private let shade = TourShadeView()

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        mark.image = bastionMark
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.setAccessibilityElement(true)
        mark.setAccessibilityLabel("Bastion")
        [mark, chapter, dots, ofLabel, titleField, bodyField].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The card's own rectangle, inside the room of its shadow.
    var cardRect: CGRect { bounds.insetBy(dx: Self.room, dy: Self.room) }

    /// Shows a step: its words, where it stands, and the way on.
    func show(_ step: TourStep, index: Int, count: Int, status: Status, isEnd: Bool, destination: String?) {
        self.step = step
        self.index = index
        self.count = count
        self.status = status
        waitText = nil
        self.isEnd = isEnd
        self.destination = destination
        setAccessibilityLabel("Tour, step \(index + 1) of \(count): \(step.title)")
        rebuild()
    }

    func setStatus(_ status: Status, saying: String? = nil) {
        guard status != self.status || saying != waitText else { return }
        self.status = status
        waitText = saying
        rebuild()
    }

    private func rebuild() {
        for view in [chapter, ofLabel, titleField, bodyField] as [NSView] { view.removeFromSuperview() }
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        waitSpinner?.removeFromSuperview()
        waitLabel?.removeFromSuperview()
        whereLabel?.removeFromSuperview()
        shade.removeFromSuperview()
        waitSpinner = nil
        waitLabel = nil
        whereLabel = nil

        chapter = gsLabel(step.chapter, 12.5, color: GS.soft)
        ofLabel = gsLabel(TourText.of(index + 1, count), 12.5, color: GS.mute)
        titleField = gsParagraph(step.title, isEnd ? 18 : 15.5, color: GS.text, line: isEnd ? 24 : 21, weight: .medium)
        bodyField = gsParagraph(step.body, isEnd ? 13.5 : 13, color: GS.soft, line: isEnd ? 20 : 19)
        [chapter, ofLabel, titleField, bodyField].forEach(addSubview)
        dots.index = index
        dots.count = count

        func button(_ title: String, _ kind: GSButton.Kind, _ size: GSButton.Size, id: String, _ action: @escaping @MainActor () -> Void) -> GSButton {
            let button = GSButton(title, kind: kind, size: size, id: id)
            button.onPress = action
            addSubview(button)
            buttons.append(button)
            return button
        }
        if isEnd {
            _ = button(TourText.start, .primary, .medium, id: Self.startID) { [weak self] in self?.onStart?() }
            _ = button(TourText.again, .quiet, .medium, id: Self.againID) { [weak self] in self?.onAgain?() }
            if let destination {
                let label = gsLabel(destination, 12.5, color: GS.mute)
                label.lineBreakMode = .byTruncatingMiddle
                label.setAccessibilityLabel(destination)
                label.toolTip = destination
                addSubview(label)
                whereLabel = label
            }
        } else {
            _ = button(TourText.skip, .quiet, .small, id: Self.skipID) { [weak self] in self?.onSkip?() }
            if status == .wait, let wait = waitText ?? step.wait {
                let spinner = GSSpinner(size: 12)
                let label = gsLabel(wait, 12.5, color: GS.soft)
                label.setAccessibilityRole(.staticText)
                addSubview(spinner)
                addSubview(label)
                waitSpinner = spinner
                waitLabel = label
            } else {
                let next = button(TourText.next, status == .done ? .primary : .secondary, .small, id: Self.nextID) { [weak self] in self?.onNext?() }
                addSubview(shade, positioned: .above, relativeTo: next)
                shade.share = status == .done && playing ? countdown : 0
            }
        }
        needsLayout = true
        needsDisplay = true
    }

    private func destinationBelowButtons(_ width: CGFloat) -> Bool {
        guard let whereLabel else { return false }
        let buttonsWidth = buttons.reduce(CGFloat.zero) { $0 + ceil($1.width) + Self.buttonGap }
        return width < 600 || fittedSize(whereLabel).width > width - 2 * Self.endPad - buttonsWidth - 16
    }

    /// The height of the whole view (with the room of its shadow) at this card width.
    func height(forCardWidth width: CGFloat) -> CGFloat {
        let pad = isEnd ? Self.endPad : Self.padX
        let inner = max(120, width - 2 * pad)
        var height = Self.padTop + 18
        height += (isEnd ? 10 : 8) + titleField.height(forWidth: inner)
        height += 6 + bodyField.height(forWidth: inner)
        if isEnd {
            height += 18 + 36
            if destinationBelowButtons(width) { height += 10 + 18 }
            height += 18
        } else {
            height += 16 + 30 + Self.padBottom
        }
        return ceil(height) + 2 * Self.room
    }

    override func layout() {
        super.layout()
        // Before the tour places it the card has no room yet: nothing to lay out.
        guard bounds.width > 2 * Self.room + 120 else { return }
        let card = cardRect
        let pad = isEnd ? Self.endPad : Self.padX
        let left = card.minX + pad
        let inner = card.width - 2 * pad
        var y = card.minY + Self.padTop
        mark.frame = CGRect(x: left, y: y + 2, width: 14, height: 14)
        let chapterSize = fittedSize(chapter)
        chapter.frame = CGRect(x: left + 22, y: y + (18 - chapterSize.height) / 2, width: min(chapterSize.width, inner / 2), height: chapterSize.height)
        let ofSize = fittedSize(ofLabel)
        ofLabel.frame = CGRect(x: card.maxX - pad - ofSize.width, y: y + (18 - ofSize.height) / 2, width: ofSize.width, height: ofSize.height)
        let dotsWidth = dots.intrinsicContentSize.width
        dots.frame = CGRect(x: ofLabel.frame.minX - 10 - dotsWidth, y: y + 6.5, width: dotsWidth, height: 5)
        y += 18 + (isEnd ? 10 : 8)
        let titleHeight = titleField.height(forWidth: inner)
        titleField.frame = CGRect(x: left, y: y, width: inner, height: titleHeight)
        y += titleHeight + 6
        let bodyHeight = bodyField.height(forWidth: inner)
        bodyField.frame = CGRect(x: left, y: y, width: inner, height: bodyHeight)
        y += bodyHeight
        if isEnd {
            y += 18
            var x = left
            for button in buttons {
                button.frame = CGRect(x: x, y: y, width: ceil(button.width), height: 36)
                x = button.frame.maxX + Self.buttonGap
            }
            if let whereLabel {
                let size = fittedSize(whereLabel)
                if destinationBelowButtons(card.width) {
                    whereLabel.frame = CGRect(x: left, y: y + 36 + 10, width: min(size.width, inner), height: size.height)
                } else {
                    whereLabel.frame = CGRect(x: card.maxX - pad - size.width, y: y + (36 - size.height) / 2, width: size.width, height: size.height)
                }
            }
        } else {
            y += 16
            guard let skip = buttons.first else { return }
            // A quiet button's words line up with the text above it.
            skip.frame = CGRect(x: left - 8, y: y, width: ceil(skip.width) - 4, height: 30)
            if let next = buttons.dropFirst().first {
                let width = ceil(next.width) + 2
                next.frame = CGRect(x: card.maxX - pad - width, y: y, width: width, height: 30)
                shade.frame = next.frame
            } else if let waitSpinner, let waitLabel {
                let size = fittedSize(waitLabel)
                waitLabel.frame = CGRect(x: card.maxX - pad - size.width, y: y + (30 - size.height) / 2, width: size.width, height: size.height)
                waitSpinner.frame = CGRect(x: waitLabel.frame.minX - 8 - 12, y: y + 9, width: 12, height: 12)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = cardRect
        let radius = max(12, CGFloat(GS.tokens.panelRadius))
        let shape = NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius)
        // The web's `0 30px 60px -18px rgba(0,0,0,0.72), 0 8px 18px -8px rgba(0,0,0,0.5)`; offsets ignore the flip.
        for (blur, y, alpha) in [(CGFloat(40), CGFloat(-20), 0.55), (14, -6, 0.4)] {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = TourShade.color(alpha)
            shadow.shadowBlurRadius = blur
            shadow.shadowOffset = NSSize(width: 0, height: y)
            shadow.set()
            GS.tokens.raised.color().setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        GS.tokens.raised.color().setFill()
        shape.fill()
        Depth.band(of: card, radius: radius, inset: 1, color: GS.tokens.text.color(0.1))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard cardRect.contains(local) else { return nil }
        return super.hitTest(point) ?? self
    }

    /// The theme changed: the same step in the new colors.
    func applyColors() {
        rebuild()
    }
}

/// A dot for each step: the one in front drawn long in `text`, the ones done at 45 percent, the rest at 16.
@MainActor
final class TourDotsView: NSView {
    var index = 0 {
        didSet { needsDisplay = true }
    }
    var count = 6 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(count - 1) * 5 + 16 + CGFloat(count - 1) * 4, height: 5)
    }

    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        for at in 0..<count {
            let width: CGFloat = at == index ? 16 : 5
            let alpha = at == index ? 1 : at < index ? 0.45 : 0.16
            GS.tokens.text.color(alpha).setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: 0, width: width, height: 5), xRadius: 2.5, yRadius: 2.5).fill()
            x += width + 4
        }
    }
}

/// The time before the tour goes on by itself, as a shade that fills Next from its left.
@MainActor
final class TourShadeView: NSView {
    var share: CGFloat = 0 {
        didSet { if share != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard share > 0 else { return }
        let radius = GS.buttonRadius(height: bounds.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        GS.tokens.window.color(0.13).setFill()
        CGRect(x: 0, y: 0, width: bounds.width * min(1, share), height: bounds.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - The pointer

/// The tour's pointer: the Mac's arrow, which travels to a thing of the
/// window on a slight arc, dips as it presses, opens a ripple in the accent,
/// and rings the button the step is about while it rests on it. With Reduce
/// motion it jumps. It takes no click: the person's own mouse is never moved.
@MainActor
final class TourPointerView: NSView {
    static let id = "tour.pointer"
    /// Where the tip of the arrow is, in this view; `nil` while it is hidden.
    private(set) var tip: CGPoint?
    /// The button it rings, in this view.
    private(set) var ring: CGRect?
    private var ripple: (at: CGPoint, share: Double)?
    private var pressed = false
    private var glide: TourGlide?
    private var rippleGlide: TourGlide?
    /// Card A962b. The end of the travel under way: called once, on arrival, or when the travel is dropped (a new
    /// move, `hide()`), so a step that waits on it never waits forever.
    private var arrival: (() -> Void)?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var isShown: Bool { tip != nil }
    /// True while it travels.
    var isTraveling: Bool { glide?.isRunning == true }

    /// Hides the pointer, its ring and its ripple at once. A travel under way ends here: its end is called.
    func hide() {
        glide?.stop()
        rippleGlide?.stop()
        glide = nil
        rippleGlide = nil
        tip = nil
        ring = nil
        ripple = nil
        needsDisplay = true
        arrive()
    }

    /// Calls the end of the travel under way, once.
    private func arrive() {
        let arrival = self.arrival
        self.arrival = nil
        arrival?()
    }

    /// Travels to `point`, ringing `ring` once there. It comes in from a
    /// little below and to the right of its first place, never from a corner.
    /// Calls `done` on arrival, or when the travel is dropped for another or for `hide()`.
    func move(to point: CGPoint, ring: CGRect?, moves: Bool, done: @escaping () -> Void) {
        glide?.stop()
        arrive()
        self.ring = nil
        let from = tip ?? CGPoint(x: point.x + 150, y: point.y + 110)
        let distance = hypot(point.x - from.x, point.y - from.y)
        guard moves, distance > 2 else {
            tip = point
            self.ring = ring
            needsDisplay = true
            done()
            return
        }
        let arc = min(42, distance * 0.12)
        let glide = TourGlide(duration: min(0.9, max(0.42, distance * 0.0009))) { [weak self] share in
            guard let self else { return }
            let lift = sin(share * .pi) * arc
            self.tip = CGPoint(x: from.x + (point.x - from.x) * share, y: from.y + (point.y - from.y) * share - lift)
            self.needsDisplay = true
        }
        glide.now = now
        self.glide = glide
        arrival = done
        glide.run(moves: true) { [weak self] in
            self?.ring = ring
            self?.needsDisplay = true
            self?.arrive()
        }
    }

    /// A press: the arrow dips for a moment and a ripple opens where it is.
    func press(moves: Bool) {
        guard let tip else { return }
        pressed = true
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in
            MainActor.assumeIsolated {
                self?.pressed = false
                self?.needsDisplay = true
            }
        }
        guard moves else { return }
        rippleGlide?.stop()
        let glide = TourGlide(duration: 0.62) { [weak self] share in
            self?.ripple = share >= 1 ? nil : (tip, share)
            self?.needsDisplay = true
        }
        rippleGlide = glide
        glide.run(moves: true)
    }

    /// The Mac's arrow, its tip at (3, 2.2) of a 22 by 26 box (the web's svg).
    private static func arrow() -> NSBezierPath {
        let path = NSBezierPath()
        let points: [CGPoint] = [(3, 2.2), (3, 21.3), (8.1, 16.7), (11.3, 24), (14.6, 22.6), (11.4, 15.4), (18.3, 14.9)].map { CGPoint(x: $0.0, y: $0.1) }
        path.move(to: points[0])
        for point in points.dropFirst() { path.line(to: point) }
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = GS.tokens.accent
        if let ring, tip != nil {
            let grown = ring.insetBy(dx: -3, dy: -3)
            let radius: CGFloat = 9
            accent.color(0.16).setStroke()
            let halo = NSBezierPath(roundedRect: grown.insetBy(dx: -2, dy: -2), xRadius: radius + 2, yRadius: radius + 2)
            halo.lineWidth = 5
            halo.stroke()
            accent.color(0.85).setStroke()
            let edge = NSBezierPath(roundedRect: grown, xRadius: radius, yRadius: radius)
            edge.lineWidth = 1.5
            edge.stroke()
        }
        if let ripple {
            let size = 44 * CGFloat(0.25 + 1.25 * ripple.share)
            let alpha = 0.9 * (1 - ripple.share)
            let circle = NSBezierPath(ovalIn: CGRect(x: ripple.at.x - size / 2, y: ripple.at.y - size / 2, width: size, height: size))
            accent.color(0.3 * alpha).setFill()
            circle.fill()
            accent.color(0.7 * alpha).setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
        }
        guard let tip else { return }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: tip.x, yBy: tip.y)
        if pressed { transform.scale(by: 0.86) }
        transform.translateX(by: -3, yBy: -2.2)
        transform.concat()
        let shadow = NSShadow()
        shadow.shadowColor = TourShade.color(0.45)
        shadow.shadowBlurRadius = 5
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        // The Mac's arrow, in the theme: its darkest color inside, its text's around (every theme is dark).
        let arrow = Self.arrow()
        GS.tokens.window.color().setFill()
        arrow.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        transform.concat()
        GS.tokens.text.color().setStroke()
        arrow.lineWidth = 1.4
        arrow.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - The keys of a shortcut

/// The keys the tour presses, shown large for a moment where the eye already
/// is, as a screen recording shows them: ⌘ and P before the command bar opens.
@MainActor
final class TourKeysView: NSView {
    static let id = "tour.keys"
    private(set) var keys: [String] = []
    /// Where the middle of the row of keys is.
    private(set) var center = CGPoint.zero

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ keys: [String], at center: CGPoint) {
        self.keys = keys
        self.center = center
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !keys.isEmpty else { return }
        let size: CGFloat = 52
        let gap: CGFloat = 8
        let font = GS.font(22, .medium)
        let widths = keys.map { max(size, shellTextSize($0, font: font).width + 28) }
        var x = center.x - (widths.reduce(0, +) + gap * CGFloat(keys.count - 1)) / 2
        for (key, width) in zip(keys, widths) {
            let cap = CGRect(x: x, y: center.y - size / 2, width: width, height: size)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = TourShade.color(0.6)
            shadow.shadowBlurRadius = 26
            shadow.shadowOffset = NSSize(width: 0, height: -16)
            shadow.set()
            GS.tokens.raised.color().setFill()
            NSBezierPath(roundedRect: cap, xRadius: 12, yRadius: 12).fill()
            NSGraphicsContext.restoreGraphicsState()
            // The key's lip, and its edge.
            Depth.band(of: cap, radius: 12, offset: CGSize(width: 0, height: -2), inset: 0, color: GS.tokens.window.color(0.55))
            Depth.band(of: cap, radius: 12, inset: 1, color: GS.tokens.text.color(0.1))
            let text = NSAttributedString(string: key, attributes: [.font: font, .foregroundColor: GS.text])
            let textSize = text.size()
            text.draw(at: CGPoint(x: cap.midX - textSize.width / 2, y: cap.midY - textSize.height / 2))
            x += width + gap
        }
    }
}

// MARK: - The layer

/// The tour over the window's content: a picture of the window before a jump
/// fading out, the card, the keys and the pointer, in that order. It fills
/// the window (a `DockRootOverlay`, so the command bar still opens) and takes
/// no click but the card's. While nothing in the window took the keyboard, it
/// has it: → and ← move between steps, Esc skips to the end (`onKey`). A field
/// or a window of the dock that the person opens takes the keys from it.
@MainActor
final class TourLayerView: NSView, DockRootOverlay {
    static let id = "tour.layer"

    let card = TourCardView()
    let keys = TourKeysView()
    let pointer = TourPointerView()
    /// A key of the tour: true when it took it.
    var onKey: ((NSEvent) -> Bool)?
    private var fade: (image: NSImage, share: CGFloat)?
    private var fadeGlide: TourGlide?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        card.isHidden = true
        addSubview(card)
        addSubview(keys)
        addSubview(pointer)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func place(in bounds: CGRect) {
        frame = bounds
        keys.frame = bounds
        pointer.frame = bounds
    }

    /// Only the card takes a click; the rest of the window is the person's.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !card.isHidden else { return nil }
        return card.hitTest(convert(point, from: superview))
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    /// Keeps a picture of `view` as it is now, then lets it fade away over what comes after it.
    func fadeFrom(_ view: NSView, moves: Bool) {
        guard moves, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        fade = (image, 1)
        needsDisplay = true
        fadeGlide?.stop()
        let glide = TourGlide(duration: 0.26) { [weak self] share in
            self?.fade?.share = CGFloat(1 - share)
            self?.needsDisplay = true
        }
        fadeGlide = glide
        glide.run(moves: true) { [weak self] in
            self?.fade = nil
            self?.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let fade, fade.share > 0 else { return }
        fade.image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: fade.share, respectFlipped: true, hints: nil)
    }
}
