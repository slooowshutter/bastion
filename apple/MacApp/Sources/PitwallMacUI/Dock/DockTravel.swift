import AppKit
import PitwallKit

// Card A962. What the tour needs of the dock: a panel added where the default
// layout puts it, with a travel (the groups already there slide and resize to
// their new places, the one that arrives slides in from its side), and the
// rest of the window stepping back a little around the panel of the step.
// The web's draft does both with the dock's own ease, 0.2 0 0 1, in 520 ms
// (testing-ui/app/onboarding/tour/stage.tsx, `travel`). With Reduce motion
// (`Motion`, card A941) nothing travels: the layout is there at once.

/// The dock's ease, `cubic-bezier(0.2, 0, 0, 1)`: quick off the mark, soft on arrival.
enum DockEase {
    static func value(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        // The curve's x for a parameter s, and its slope, from the control points (0.2, 0) and (0, 1).
        func x(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * s * 0.2 + s * s * s }
        func dx(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * 0.2 - 6 * (1 - s) * s * 0.2 + 3 * s * s }
        var s = t
        for _ in 0..<8 {
            let slope = dx(s)
            guard abs(slope) > 1e-6 else { break }
            s = min(1, max(0, s - (x(s) - t) / slope))
        }
        return 3 * (1 - s) * s * s + s * s * s
    }

    static func mix(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
        let t = CGFloat(t)
        return CGRect(
            x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t, width: a.width + (b.width - a.width) * t,
            height: a.height + (b.height - a.height) * t)
    }
}

/// Plays a change of the dock's layout as a travel.
@MainActor
final class DockTravel {
    static let duration: TimeInterval = 0.52

    private weak var dock: DockView?
    /// The clock of the travel. A test gives its own and calls `tick()`.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// True while groups travel; with Reduce motion it never is.
    private(set) var isMoving = false
    /// Where each group (by its id in the new layout) comes from and goes to.
    private(set) var moves: [String: (from: CGRect, to: CGRect)] = [:]
    private var start: TimeInterval = 0
    private var timer: Timer?
    private var wasClipping = false

    init(dock: DockView) {
        self.dock = dock
        dock.onPlace.append { [weak self] in self?.apply() }
    }

    /// The dock takes `layout`. With `moves`, each group already there comes
    /// from its old place (found by the tabs it shares with a group before),
    /// and a group that is new slides in from `side`, from just outside the
    /// dock. Without, the layout is there at once.
    func change(to layout: DockLayout, arrivingFrom side: DockEdge?, moves: Bool) {
        guard let dock else { return }
        finish()
        let before = dock.placement.groups.map { placed in (rect: placed.rect, tabs: Set(dock.model.group(placed.id)?.tabs ?? [])) }
        dock.change { $0 = layout }
        guard moves else { return }
        var plan: [String: (from: CGRect, to: CGRect)] = [:]
        for placed in dock.placement.groups {
            guard let group = dock.model.group(placed.id) else { continue }
            let tabs = Set(group.tabs)
            let old = before.first { $0.tabs.contains(group.active) } ?? before.first { !$0.tabs.isDisjoint(with: tabs) }
            if let old {
                if old.rect != placed.rect { plan[placed.id] = (old.rect, placed.rect) }
            } else if let side {
                plan[placed.id] = (outside(placed.rect, side, in: dock.bounds), placed.rect)
            }
        }
        guard !plan.isEmpty else { return }
        self.moves = plan
        isMoving = true
        start = now()
        wasClipping = dock.clipsToBounds
        // A group that comes from outside is not drawn over the title bar or the status bar.
        dock.clipsToBounds = true
        apply()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The place of a group that arrives from `side`: its own size, just past that edge of the dock.
    private func outside(_ rect: CGRect, _ side: DockEdge, in bounds: CGRect) -> CGRect {
        let room: CGFloat = 8
        switch side {
        case .right: return rect.offsetBy(dx: bounds.maxX + room - rect.minX, dy: 0)
        case .left: return rect.offsetBy(dx: bounds.minX - room - rect.maxX, dy: 0)
        case .bottom: return rect.offsetBy(dx: 0, dy: bounds.maxY + room - rect.minY)
        case .top: return rect.offsetBy(dx: 0, dy: bounds.minY - room - rect.maxY)
        }
    }

    /// The share of the way done now, eased.
    var progress: Double {
        guard isMoving else { return 1 }
        return DockEase.value((now() - start) / Self.duration)
    }

    /// One frame: each group where it is now on its way; the end of the way ends the travel.
    func tick() {
        guard isMoving else { return }
        if now() - start >= Self.duration {
            finish()
        } else {
            apply()
        }
    }

    /// The groups at their place on the way. The dock places them at their
    /// end each time it lays out; this runs after it, while they travel.
    private func apply() {
        guard isMoving, let dock else { return }
        let share = progress
        for (id, move) in moves {
            guard let view = dock.groupView(id) else { continue }
            let rect = DockEase.mix(move.from, move.to, share)
            let next = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
            if view.frame != next { view.frame = next }
        }
    }

    /// Ends a travel at once: every group at its place.
    func finish() {
        timer?.invalidate()
        timer = nil
        guard isMoving else { return }
        isMoving = false
        moves = [:]
        guard let dock else { return }
        dock.clipsToBounds = wasClipping
        dock.needsLayout = true
        dock.layoutSubtreeIfNeeded()
    }
}

/// The rest of the window steps back around one part of it: the window's
/// color at 46 percent over everything but a rounded hole, as the web's
/// spotlight (frame.tsx). It takes no click. The hole and the shade glide
/// to a new place in 360 ms, or are there at once with Reduce motion.
@MainActor
final class DockDimView: NSView, DockRootOverlay {
    static let id = "dock.dim"
    static let shade: CGFloat = 0.46
    static let duration: TimeInterval = 0.36

    /// Where the hole is now, and how much of the shade shows (0 to 1).
    private(set) var hole: CGRect?
    private(set) var level: CGFloat = 0
    /// Where they go.
    private(set) var target: CGRect?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var from: (hole: CGRect?, level: CGFloat) = (nil, 0)
    private var start: TimeInterval = 0
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in bounds: CGRect) {
        frame = bounds
    }

    /// The hole goes to `rect` (in this view), the rest shaded; `nil` lifts the shade.
    func show(_ rect: CGRect?, animated: Bool) {
        guard rect != target || (rect == nil && level > 0 && timer == nil) else { return }
        target = rect
        guard animated else {
            timer?.invalidate()
            timer = nil
            hole = rect ?? hole
            level = rect == nil ? 0 : 1
            needsDisplay = true
            return
        }
        from = (hole ?? rect, level)
        start = now()
        if timer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        tick()
    }

    func tick() {
        let t = min(1, (now() - start) / Self.duration)
        let eased = CGFloat(DockEase.value(t))
        if let goal = target {
            hole = from.hole.map { DockEase.mix($0, goal, Double(eased)) } ?? goal
            level = from.level + (1 - from.level) * eased
        } else {
            level = from.level * (1 - eased)
        }
        needsDisplay = true
        if t >= 1 {
            timer?.invalidate()
            timer = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard level > 0.004 else { return }
        let path = NSBezierPath(rect: bounds)
        if let hole {
            let radius = max(10, CGFloat(Theme.style.panelRadius))
            path.append(NSBezierPath(roundedRect: hole, xRadius: radius, yRadius: radius))
            path.windingRule = .evenOdd
        }
        // The theme in front, which the window keeps in `Theme.style`.
        Theme.style.window.color(Self.shade * level).setFill()
        path.fill()
    }
}
