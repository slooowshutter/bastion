import Foundation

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
    private var starts = 0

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
