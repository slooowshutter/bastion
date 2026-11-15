import CoreGraphics
import Foundation
import Observation
import PitwallKit

// Card A717. One terminal on the phone (CONTRACTS-7.md 11.3): its output on
// its way to the view, its size as the host tells it, and the one size that
// the phone ever sends. The phone never changes the size of a terminal by
// itself: no `resize_terminal` at a reset, when the stream becomes current,
// when the owner types, when the view or the keyboard changes size.

/// The terminal object of one watched terminal: the SwiftTerm view of card
/// A717 (`PhoneTerminalModel.makeSurface`), or a recorder in a test. It lives
/// apart from the SwiftUI view, as the surface of the Mac app does
/// (`views.surface(for:)` of `AppModel`): `PhoneModel` holds it from
/// `watchTerminal` to `unwatchTerminal`, and every view that SwiftUI makes
/// for that terminal shows this same object, with its content.
@MainActor
protocol PhoneTerminalSink: AnyObject {
    /// An empty screen of this size, every mode off: only for a reset of the
    /// stream (the step before a snapshot, CONTRACTS.md 6.3).
    func reset(cols: Int, rows: Int)
    /// A new grid that keeps what is shown (11.3: "the view changes its
    /// grid; no command"): a size that the host told.
    func resize(cols: Int, rows: Int)
    /// Output bytes, in order, each one once.
    func feed(_ bytes: Data)
    /// The lines above the screen that it holds: at most
    /// `Limits.clientScrollbackLines` (CONTRACTS.md section 14), the one
    /// bound of what the phone keeps of a terminal.
    var scrollbackLines: Int { get }
}

/// The terminal on screen, fed by `PhoneModel` (card A707) with the events
/// of its connection.
///
/// Output goes as the Mac app does it (`AppModel` feeds each
/// `terminalOutput` to its surface at once): each chunk is fed to `surface`
/// at once and the model keeps no bytes, so the cost of one chunk does not
/// grow with the output so far, and what is kept is the scrollback of the
/// surface, bounded by `Limits.clientScrollbackLines`.
@MainActor
@Observable
final class PhoneTerminalModel {
    let terminalID: String
    /// The size of the terminal on the host: the `cols` and `rows` of the
    /// reset, then of each `terminal_upserted` of this terminal with another
    /// size. The view takes this grid (no command). Nil until the first reset.
    private(set) var size: TerminalSizeRule.Size?
    /// True while the stream is behind (`terminalCatchingUp`), for
    /// `TerminalValues.catchingUp`. True until the first event says current.
    private(set) var catchingUp = true
    /// The text of the last `notice` of this terminal (dropped keys), for
    /// `TerminalValues.notice`; nil after the next reset.
    private(set) var notice: String?
    /// True after `terminalClosed`: nothing more comes (`TerminalValues.closed`).
    private(set) var closed = false
    /// The size of the view in points, as it was last laid out; only the
    /// scale and "Fit to this phone" read it.
    private(set) var viewSize: CGSize = .zero

    /// The terminal object that every view of this terminal shows.
    @ObservationIgnored let surface: any PhoneTerminalSink
    /// Where the calls go: `PhoneModel` passes the `send` of the
    /// `ConnectionQueue` of the connection (card A707), so they keep their
    /// order; tests pass a recorder.
    @ObservationIgnored let send: @MainActor (ConnectionCall) -> Void

    /// Keeps what it is given; `PhoneModel.watchTerminal` subscribes.
    init(terminalID: String, surface: any PhoneTerminalSink, send: @escaping @MainActor (ConnectionCall) -> Void) {
        self.terminalID = terminalID
        self.surface = surface
        self.send = send
    }

    /// The SwiftTerm surface of a terminal (`PhoneTerminalSurface` of
    /// `PhoneTerminalView.swift`), in the colors and font of the theme, with
    /// a scrollback of `Limits.clientScrollbackLines` lines. The default of
    /// `PhoneModel`'s `makeTerminalSurface`.
    static func makeSurface() -> any PhoneTerminalSink {
        notBuilt("A717")
    }

    /// An event of the connection. For this terminal: `terminalReset` takes
    /// the size, clears `notice` and resets the surface; `terminalOutput`
    /// is fed to the surface; `terminalCatchingUp` sets
    /// `catchingUp`; `notice` sets `notice`; `terminalClosed` sets `closed`.
    /// Any other event, or another terminal, changes nothing. Never sends
    /// `resize_terminal`.
    func receive(_ event: ConnectionEvent) {
        notBuilt("A717")
    }

    /// A message of the `host` stream: a `terminal_upserted` of this terminal
    /// with another size, or another size of this terminal in a snapshot,
    /// becomes `size`, and the surface takes it with `resize` (its content
    /// stays). Never sends `resize_terminal`.
    func receive(_ message: PWHostMessage) {
        notBuilt("A717")
    }

    /// Typed bytes and the keys of the key bar: `.input` through `send`
    /// (keys typed while catching up wait in the input queue of the
    /// connection, CONTRACTS.md 12). Never sends `resize_terminal`.
    func input(_ bytes: Data) {
        notBuilt("A717")
    }

    /// The view was laid out at `size` points (a rotation, the keyboard that
    /// shows or hides). Keeps it in `viewSize` and sends nothing: the view
    /// calls it from every change of its frame, and from nowhere else.
    func viewSizeChanged(_ size: CGSize) {
        notBuilt("A717")
    }

    /// "Fit to this phone": exactly one `.resize` through `send`, with
    /// `cols` and `rows` kept within `Limits.minTerminalSize` and
    /// `Limits.maxTerminalSize`.
    func fit(cols: Int, rows: Int) {
        notBuilt("A717")
    }

    /// The size of "Fit to this phone" for a view of `width` points and
    /// `height` points above the keyboard (11.3): the width over the cell
    /// width of the monospaced font at `Limits.phoneTerminalFitFont` points,
    /// the height over its line height, both rounded down and kept within
    /// `Limits.minTerminalSize` to `Limits.maxTerminalSize`.
    static func fitSize(width: CGFloat, height: CGFloat) -> TerminalSizeRule.Size {
        notBuilt("A717")
    }

    /// The font size that draws `cols` columns across `width` points (11.3):
    /// `width / (cols × the advance of the monospaced font at 1 point)`.
    static func fontSize(width: CGFloat, cols: Int) -> CGFloat {
        notBuilt("A717")
    }

    /// The zoom of a pinch, kept between 1 (fit) and
    /// `Limits.terminalZoomMax` (11.3). A double tap goes back to 1.
    static func zoom(_ scale: CGFloat) -> CGFloat {
        notBuilt("A717")
    }
}
