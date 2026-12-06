import AppKit

// Part 28 (CONTRACTS-28.md 4.2). The level of the mic in the dictation bar
// of the composer: the owner sees at a glance that the Mac hears him.

/// The level of the mic as bars that move. Each `dictationStep` the loudest
/// level since the step before becomes a bar at the right end, and the bars
/// before it slide to the left, fading out at the left end. Silence is a
/// row of dots. On the screen the bars slide at each frame of the display;
/// with less motion (`Motion.moves` false) they move a whole step at a time.
/// It takes no click and says nothing to VoiceOver: the time beside it does.
@MainActor
final class DictationMeter: NSView {
    private typealias Look = Theme.Chat

    /// The level of the mic now, from 0 to 1 (`Dictation.level`).
    var level: Float = 0 {
        didSet { loudest = max(loudest, level) }
    }

    /// The bars, from 0 (a dot) to 1 (a whole bar), the newest last.
    private(set) var bars: [CGFloat] = []
    /// The loudest level since the last step: a short loud piece between two steps still makes its bar.
    private var loudest: Float = 0
    /// How far the newest bar came in, from 0 to 1. Whole while nothing slides.
    private var slide: CGFloat = 1
    private var lastStep: CFTimeInterval?
    private var link: CADisplayLink?
    private var timer: Timer?

    /// More bars than the widest composer shows.
    private static let kept = 400

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DictationMeter is made in code")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Bars at once, the newest last: what a picture of the bar shows.
    func record(_ levels: [Float]) {
        for level in levels { push(level) }
        needsDisplay = true
    }

    /// The height of the bar of a level, from 0 (a dot) to 1: under
    /// `dictationQuiet` is silence, from `dictationLoud` the bar is whole.
    static func height(of level: Float) -> CGFloat {
        let share = (level - Look.dictationQuiet) / (Look.dictationLoud - Look.dictationQuiet)
        return CGFloat(min(max(share, 0), 1))
    }

    private func push(_ level: Float) {
        bars.append(Self.height(of: level))
        if bars.count > Self.kept { bars.removeFirst(bars.count - Self.kept) }
    }

    // MARK: - The clock

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopClock()
        guard window != nil else { return }
        if Motion.moves {
            // Fires only on the screen, once a frame of the display. The link
            // holds its target: the tick holds the meter weakly, so a meter
            // that goes with its window stops its clock.
            let link = displayLink(target: MeterTick(self), selector: #selector(MeterTick.frame(_:)))
            // The bars move 40 points a second: 60 frames are smooth, 120 would only cost.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let timer = Timer(timeInterval: Look.dictationStep, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.advance(to: CACurrentMediaTime(), slides: false) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    /// Out of its window (the bar made again, the composer gone) nothing holds the view.
    private func stopClock() {
        link?.invalidate()
        link = nil
        timer?.invalidate()
        timer = nil
        lastStep = nil
    }

    /// The bars of the steps since the last one, and where the newest is.
    fileprivate func advance(to time: CFTimeInterval, slides: Bool) {
        let step = Look.dictationStep
        var last = lastStep ?? time
        // A display that paused (the window behind another) comes back with one bar, not a burst.
        if time - last > 1 { last = time - step }
        while time - last >= step {
            push(loudest)
            loudest = level
            last += step
        }
        lastStep = last
        slide = slides ? CGFloat(min(1, (time - last) / step)) : 1
        needsDisplay = true
    }

    // MARK: - The drawing

    override func draw(_ dirtyRect: NSRect) {
        let width = Look.dictationBarWidth
        let pitch = width + Look.dictationBarSpace
        let middle = bounds.midY
        let color = Theme.Color.text
        // The newest bar slides in from just past the right end; the dots of
        // silence fill the place of the bars not heard yet.
        var x = bounds.maxX - width + (1 - slide) * pitch
        var index = bars.count - 1
        while x > bounds.minX - width {
            let value = index >= 0 ? bars[index] : 0
            let height = max(width, (value * Look.dictationBarMax).rounded())
            let fade = min(1, max(0, (x - bounds.minX) / Look.dictationFade))
            // Silence reads quieter than a word.
            let alpha = fade * (0.35 + 0.65 * value)
            if alpha > 0.01 {
                color.withAlphaComponent(color.alphaComponent * alpha).setFill()
                let rect = NSRect(x: x, y: middle - height / 2, width: width, height: height)
                NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
            }
            x -= pitch
            index -= 1
        }
    }
}

/// The target of the display link of a meter.
@MainActor
private final class MeterTick: NSObject {
    private weak var meter: DictationMeter?

    init(_ meter: DictationMeter) {
        self.meter = meter
    }

    @objc func frame(_ link: CADisplayLink) {
        guard let meter else { return link.invalidate() }
        meter.advance(to: CACurrentMediaTime(), slides: true)
    }
}
