import CoreGraphics
import CoreText
import Foundation
import Observation
import BastionKit

#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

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
    /// `TerminalValues.notice`. A notice that comes with a reset stays after
    /// it (the host sends the notice of keys dropped at a new process just
    /// before the reset, CONTRACTS.md 12): it goes when the owner types again
    /// (`input`) or taps it (`dismissNotice`).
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

    /// The SwiftTerm surface of a terminal (`PhoneLiveTerminal` of
    /// `PhoneTerminalView.swift`), in the colors and font of the theme, with
    /// a scrollback of `Limits.clientScrollbackLines` lines. The default of
    /// `PhoneModel`'s `makeTerminalSurface`.
    static func makeSurface() -> any PhoneTerminalSink {
        PhoneLiveTerminal()
    }

    /// An event of the connection. For this terminal: `terminalReset` takes
    /// the size and resets the surface; `terminalOutput`
    /// is fed to the surface; `terminalCatchingUp` sets
    /// `catchingUp`; `notice` sets `notice`; `terminalClosed` sets `closed`.
    /// (`terminalReset` takes the size and resets the surface; it keeps `notice`.)
    /// Any other event, or another terminal, changes nothing. Never sends
    /// `resize_terminal`.
    func receive(_ event: ConnectionEvent) {
        switch event {
        case .terminalReset(let id, let cols, let rows) where id == terminalID:
            size = TerminalSizeRule.Size(cols: cols, rows: rows)
            surface.reset(cols: cols, rows: rows)
        case .terminalOutput(let id, let bytes) where id == terminalID:
            surface.feed(bytes)
        case .terminalCatchingUp(let id, let value) where id == terminalID:
            catchingUp = value
        case .notice(let id, let text) where id == nil || id == terminalID:
            notice = text
        case .terminalClosed(let id) where id == terminalID:
            closed = true
        default:
            break
        }
    }

    /// A message of the `host` stream: a `terminal_upserted` of this terminal
    /// with another size, or another size of this terminal in a snapshot,
    /// becomes `size`, and the surface takes it with `resize` (its content
    /// stays). Never sends `resize_terminal`.
    func receive(_ message: BNHostMessage) {
        let info: BNTerminalInfo?
        switch message.body {
        case .hostEvent(let event)?:
            if case .terminalUpserted(let terminal)? = event.event { info = terminal } else { info = nil }
        case .resumeReset(let reset)?:
            if case .host(let host)? = reset.state {
                info = host.snapshot.terminals.first { $0.terminalID == terminalID }
            } else {
                info = nil
            }
        default:
            info = nil
        }
        guard let info, info.terminalID == terminalID, info.cols > 0, info.rows > 0 else { return }
        let next = TerminalSizeRule.Size(cols: Int(info.cols), rows: Int(info.rows))
        // Before the first reset the reset gives the size and clears the screen.
        guard let current = size, current != next else { return }
        size = next
        surface.resize(cols: next.cols, rows: next.rows)
    }

    /// Typed bytes and the keys of the key bar: `.input` through `send`
    /// (keys typed while catching up wait in the input queue of the
    /// connection, CONTRACTS.md 12). Never sends `resize_terminal`.
    func input(_ bytes: Data) {
        guard !closed, !bytes.isEmpty else { return }
        notice = nil
        send(.input(bytes, terminalID: terminalID))
    }

    /// The owner tapped the notice: it goes.
    func dismissNotice() {
        notice = nil
    }

    /// The view was laid out at `size` points (a rotation, the keyboard that
    /// shows or hides). Keeps it in `viewSize` and sends nothing: the view
    /// calls it from every change of its frame, and from nowhere else.
    func viewSizeChanged(_ size: CGSize) {
        viewSize = size
    }

    /// "Fit to this phone": exactly one `.resize` through `send`, with
    /// `cols` and `rows` kept within `Limits.minTerminalSize` and
    /// `Limits.maxTerminalSize`.
    func fit(cols: Int, rows: Int) {
        let size = Self.kept(cols: cols, rows: rows)
        send(.resize(terminalID: terminalID, cols: size.cols, rows: size.rows))
    }

    /// The size of "Fit to this phone" for a view of `width` points and
    /// `height` points above the keyboard (11.3): the width over the cell
    /// width of the monospaced font at `Limits.phoneTerminalFitFont` points,
    /// the height over its line height, both rounded down and kept within
    /// `Limits.minTerminalSize` to `Limits.maxTerminalSize`.
    static func fitSize(width: CGFloat, height: CGFloat) -> TerminalSizeRule.Size {
        let font = CGFloat(Limits.phoneTerminalFitFont)
        let cols = (width / (advance * font)).rounded(.down)
        let rows = (height / lineHeight(at: font)).rounded(.down)
        return kept(cols: cols.isFinite ? Int(max(0, min(cols, 1e6))) : 0, rows: rows.isFinite ? Int(max(0, min(rows, 1e6))) : 0)
    }

    /// The font size that draws `cols` columns across `width` points (11.3):
    /// `width / (cols × the advance of the monospaced font at 1 point)`.
    static func fontSize(width: CGFloat, cols: Int) -> CGFloat {
        width / (CGFloat(max(1, cols)) * advance)
    }

    /// The zoom of a pinch, kept between 1 (fit) and
    /// `Limits.terminalZoomMax` (11.3). A double tap goes back to 1.
    static func zoom(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1 }
        return min(max(scale, 1), CGFloat(Limits.terminalZoomMax))
    }

    /// A size kept within the limits of a terminal.
    static func kept(cols: Int, rows: Int) -> TerminalSizeRule.Size {
        let low = Limits.minTerminalSize
        let high = Limits.maxTerminalSize
        return TerminalSizeRule.Size(cols: min(max(cols, low), high), rows: min(max(rows, low), high))
    }

    /// The advance of one cell of the monospaced font at 1 point.
    static let advance: CGFloat = {
        let font = CTFontCreateCopyWithAttributes(PhoneTheme.terminalFont() as CTFont, 100, nil, nil)
        var glyph = CGGlyph()
        var letter: UniChar = 0x4d
        guard CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1) else { return 0.6 }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        return advance.width > 0 ? advance.width / 100 : 0.6
    }()

    /// The height of one line of the monospaced font at `size` points.
    static func lineHeight(at size: CGFloat) -> CGFloat {
        let font = CTFontCreateCopyWithAttributes(PhoneTheme.terminalFont() as CTFont, size, nil, nil)
        let height = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        return max(1, height.rounded(.up))
    }

    // MARK: Keys

    /// What the key bar sends for `key`. `cursorKeys` is true while the
    /// program asked for the application cursor keys (`ESC O A`), else
    /// `ESC [ A`. Control is no byte: it changes the next key (`typed`).
    static func bytes(for key: PhoneKey, cursorKeys: Bool) -> Data {
        let lead = cursorKeys ? "\u{1b}O" : "\u{1b}["
        switch key {
        case .esc: return Data([0x1b])
        case .tab: return Data([0x09])
        case .ctrl: return Data()
        case .up: return Data((lead + "A").utf8)
        case .down: return Data((lead + "B").utf8)
        case .right: return Data((lead + "C").utf8)
        case .left: return Data((lead + "D").utf8)
        }
    }

    /// The bytes of text that the owner typed. A line break is Return
    /// (`\r`). With `ctrl`, a letter or one of `@[\\]^_?` becomes its
    /// control character; any other character stays as typed.
    static func typed(_ text: String, ctrl: Bool) -> Data {
        var out = Data()
        var first = true
        for character in text {
            defer { first = false }
            if character == "\n" || character == "\r\n" || character == "\r" {
                out.append(0x0d)
            } else if ctrl, first, let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
                let code = control(scalar)
            {
                out.append(code)
            } else {
                out.append(contentsOf: String(character).utf8)
            }
        }
        return out
    }

    /// The byte that Control and `scalar` give, or nil.
    static func control(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x61...0x7a: return UInt8(scalar.value - 0x60)
        case 0x41...0x5a: return UInt8(scalar.value - 0x40)
        case 0x40, 0x20: return 0
        case 0x5b...0x5f: return UInt8(scalar.value - 0x40)
        case 0x3f: return 0x7f
        default: return nil
        }
    }

    /// The byte of the delete key.
    static let backspace = Data([0x7f])

    /// The bytes of a paste: inside the bracketed paste marks when the
    /// program asked for them (an escape inside the text is dropped, so that
    /// the text cannot end the paste itself), else with each line break as
    /// Return, as a terminal sends it.
    static func pasted(_ text: String, bracketed: Bool) -> Data {
        guard bracketed else {
            return typed(text.replacingOccurrences(of: "\r\n", with: "\n"), ctrl: false)
        }
        var out = Data("\u{1b}[200~".utf8)
        out.append(contentsOf: text.unicodeScalars.filter { $0 != "\u{1b}" }.map { String($0) }.joined().utf8)
        out.append(contentsOf: "\u{1b}[201~".utf8)
        return out
    }

    /// True while the program wants `ESC O A` for the arrows (read from the
    /// terminal; no key is sent).
    var applicationCursorKeys: Bool { (surface as? PhoneLiveTerminal)?.applicationCursorKeys ?? false }

    /// True while the program asked for bracketed paste.
    var bracketedPaste: Bool { (surface as? PhoneLiveTerminal)?.bracketedPaste ?? false }
}
