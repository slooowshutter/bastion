import AppKit

// Card A964d. When a block of buttons that answer (Allow, Deny) may take a click: only once it has been wholly in
// the visible part of its scroll view, at the same place, with its page on the screen, for `delay`. A block drawn
// under the fold, one that a scroll or a fold of the tree shifts, one that comes back on the screen, starts again;
// so a click meant for something else (the second click of a double click that brought it into view) never lands
// on it. Card A964e: the scroll view's visible part changing counts as a move, and so does the page moving on the
// screen (`restart()`, from its window: a move, a resize, a group laid out again). Needs you can use it as it is:
// report the block's frame (`saw`), the page's showing (`appeared`, `disappeared`), its moves (`restart`), and ask
// `isArmed`.

/// Armed while still and in view.
@MainActor
final class ArmedWhileStill {
    /// A clock that only goes forward (the system's uptime: a change of the clock's time moves nothing); a test
    /// gives its own.
    var clock: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Runs its work after a delay in seconds; a test gives its own.
    var after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            work()
        }
    }
    /// How long the block stays in view and still before it is armed.
    var delay: TimeInterval = 0.8
    /// Told when it arms, and when it stops being armed: the block draws again.
    var changed: @MainActor () -> Void = {}

    /// The page is on the screen.
    private(set) var onScreen = false
    /// The block is wholly in the visible part of its scroll view.
    private(set) var inView = false
    /// The block is taller than the visible part of its scroll view: it can never be wholly in view.
    private(set) var tooTall = false
    /// Where the block was last seen, in its scroll view's space, and that space's visible part then.
    private var place: CGRect?
    private var visible: CGRect?
    /// Since when it has been in view, still, on the screen; nil: it is not.
    private var since: TimeInterval?
    /// Each start; a wait that an older start began arms nothing.
    private(set) var starts = 0

    /// True once the block has been in view and still for `delay`.
    var isArmed: Bool {
        guard let since else { return false }
        return clock() - since >= delay
    }

    /// The block's frame and the visible part of its scroll view, in the scroll view's space. A move starts again;
    /// out of view, it is not armed.
    func saw(_ frame: CGRect, in visible: CGRect) {
        let was = isArmed
        defer { tellIfDisarmed(was) }
        // The scroll view's visible part changing (its size, the page's place) moves the block on the screen too.
        let moved = frame != place || visible != self.visible
        place = frame
        self.visible = visible
        // Half a point of room: a frame laid out on the edge is in view.
        inView = !frame.isEmpty && visible.insetBy(dx: -0.5, dy: -0.5).contains(frame)
        tooTall = frame.height > visible.height + 0.5
        if moved || !inView { since = nil }
        startIfReady()
    }

    /// The page came on the screen.
    func appeared() {
        onScreen = true
        startIfReady()
    }

    /// The page left the screen: not armed until it comes back and its delay passes.
    func disappeared() {
        let was = isArmed
        defer { tellIfDisarmed(was) }
        onScreen = false
        since = nil
        starts += 1
    }

    /// Starts the delay again from now (a click that puts something in front, a scroll of the page, a new request),
    /// while the block is in view; else when it comes into view.
    func restart() {
        let was = isArmed
        defer { tellIfDisarmed(was) }
        since = nil
        starts += 1
        startIfReady()
    }

    private func startIfReady() {
        guard since == nil, onScreen, inView else { return }
        since = clock()
        starts += 1
        let start = starts
        after(delay) { [weak self] in
            guard let self, self.starts == start else { return }
            self.changed()
        }
    }

    /// It was armed and is no more: the block draws again, after this pass of the views.
    private func tellIfDisarmed(_ was: Bool) {
        guard was, !isArmed else { return }
        after(0) { [weak self] in self?.changed() }
    }
}

// Card A964g. What lies over a page in its own window: the command bar (an overlay that the palette adds to the
// dock's root view), or any view laid over it. Its buttons must not take a click meant for that overlay: the first
// click of a double click can run a row of the bar and close it, and the second would land on what was under it.
// So the delay starts again when something comes over the page or goes, when a click lands on something over it,
// and when the window becomes key. Needs you can use it as it is: `watch` a view that fills the page, and restart its
// own delay in `restart`.

/// Watches what lies over a page in its window.
@MainActor
final class PageCover {
    /// Something came over the page or went, a click landed on something over it, or its window became key.
    var restart: @MainActor () -> Void = {}
    /// A view that fills the page.
    private weak var page: NSView?
    /// Something lay over the page when last looked at.
    private(set) var covered = false
    private var monitor: Any?
    private var tokens: [NSObjectProtocol] = []
    /// A look is on its way, after this pass of the views.
    private var looking = false

    isolated deinit {
        stop()
    }

    /// Starts watching `page`'s window (again: what it watched before is let go).
    func watch(_ page: NSView) {
        stop()
        guard let window = page.window else { return }
        self.page = page
        covered = Self.isCovered(page)
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        })
        // A view laid out anywhere (the bar's card when it opens): a look, once this pass of the views is over.
        tokens.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookSoon() }
        })
        // The bar goes on a key or a click, with no view laid out: each event of the window is followed by a look.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .keyDown, .keyUp]) {
            [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    /// Lets the window go.
    func stop() {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        page = nil
    }

    /// An event of the app: a click on something over the page starts the delay again at once; after any event of
    /// the page's window, a look at what lies over it.
    func handle(_ event: NSEvent) {
        guard let page, let window = page.window, event.window === window else { return }
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), Self.hitsPage(page, at: event.locationInWindow) == false {
            restart()
        }
        lookSoon()
    }

    private func lookSoon() {
        guard !looking else { return }
        looking = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.looking = false
            self.look()
        }
    }

    /// Something came over the page or went: the delay starts again.
    func look() {
        guard let page, page.window != nil else { return }
        let now = Self.isCovered(page)
        guard now != covered else { return }
        covered = now
        restart()
    }

    /// True when a view lies over a part of `page`: at its middle or near one of its corners, the window's view
    /// under the point is not the page's.
    static func isCovered(_ page: NSView) -> Bool {
        isCovered(page, in: page.bounds)
    }

    /// The neighboring pane can receive hits outside a clipped Dashboard during layout.
    static func isCovered(_ page: NSView, in area: CGRect) -> Bool {
        // A sheet in the dock window cannot be found by hit testing its detached Dashboard.
        if page.window?.delegate is DashboardWindow,
           DashboardWindow.owner(of: page.window)?.dashboard?.allowsPresentationAction != true { return true }
        let inner = area.insetBy(dx: min(8, area.width / 4), dy: min(8, area.height / 4))
        guard !inner.isEmpty else { return false }
        let points = [
            CGPoint(x: inner.midX, y: inner.midY), CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.minY),
            CGPoint(x: inner.minX, y: inner.maxY), CGPoint(x: inner.maxX, y: inner.maxY),
        ]
        return points.contains { hitsPage(page, at: page.convert($0, to: nil)) == false }
    }

    /// Whether the window's view under `point` (in the window) is the page's: nil when the point is not on the page.
    static func hitsPage(_ page: NSView, at point: CGPoint) -> Bool? {
        guard let window = page.window, let content = window.contentView, page.bounds.contains(page.convert(point, from: nil)) else { return nil }
        guard let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point) else { return nil }
        // The page is the SwiftUI view that holds it (its hosting view), with all it holds.
        let root = sequence(first: page, next: \.superview).first { NSStringFromClass(type(of: $0)).contains("NSHostingView") } ?? page
        return hit.isDescendant(of: root)
    }
}
