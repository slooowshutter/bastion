import Foundation

// Card A711 (builder). The Mac takes its size back when the owner uses it
// (CONTRACTS-7.md 11.4). Pure, no clock: the Mac app asks it and sends what
// it returns (card A713).

/// The size rule of one terminal view of the Mac. It holds `fitted` (the
/// size that the frame of the view fits, kept within `Limits`), `host` (the
/// last size that the host told), `sent` (the sizes that this Mac sent whose
/// `terminal_upserted` has not come back, oldest first), and `yielded`.
///
/// "Send" adds the size to `sent` and returns it. A size equal to the size
/// that the host will have once the sizes on their way are applied is never
/// sent: the host would publish nothing, and the entry would never leave.
public struct TerminalSizeRule: Equatable, Sendable {
    public struct Size: Equatable, Sendable {
        public var cols: Int
        public var rows: Int

        public init(cols: Int, rows: Int) {
            self.cols = cols
            self.rows = rows
        }
    }

    private var fitted: Size
    /// `nil` until the host told a size.
    private var host: Size?
    var sent: [Size]
    /// True while the view keeps the size of another device and shows
    /// "Sized by another device. Click to fit."
    public private(set) var yielded: Bool

    /// A view whose frame fits `fitted`, before any size of the host: not
    /// yielded, nothing sent. A frame outside `Limits` counts as the nearest
    /// size inside.
    public init(fitted: Size) {
        self.fitted = Self.limits(fitted)
        self.host = nil
        self.sent = []
        self.yielded = false
    }

    /// The size the host will have once the sizes on their way are applied:
    /// the last entry of `sent`, or `host` when `sent` is empty.
    private var ahead: Size? { sent.last ?? host }

    /// The owner changed the frame of the view. The size to send, or nil.
    /// `fitted` = `f`, kept within `Limits`. When `yielded`, or `f` is not
    /// the size the host will have: send `f`, and `yielded` becomes false.
    public mutating func frameChanged(fitted: Size) -> Size? {
        self.fitted = Self.limits(fitted)
        guard yielded || self.fitted != ahead else { return nil }
        yielded = false
        return send(self.fitted)
    }

    /// The owner typed a key into the view or clicked into it. The size to
    /// send, or nil. When `yielded`, or `fitted` is not the size the host
    /// will have: send `fitted`, and `yielded` becomes false.
    public mutating func ownerUsed() -> Size? {
        guard yielded || fitted != ahead else { return nil }
        yielded = false
        return send(fitted)
    }

    /// The stream became current (CONTRACTS.md 12). The size to send, or
    /// nil. `sent` is emptied (a new connection). Send `fitted` only when not
    /// `yielded` and `fitted` is not the size the host will have.
    public mutating func becameCurrent() -> Size? {
        sent.removeAll()
        guard !yielded, fitted != ahead else { return nil }
        return send(fitted)
    }

    /// A `terminal_upserted`, or the size of a reset. True: the view must
    /// take `size`.
    /// - `size` is in `sent`: it and every older entry leave `sent`; `host`
    ///   = `size`; when `size` is `fitted`, `yielded` becomes false (the
    ///   Mac's own size is the one in effect again). The answer is `yielded`:
    ///   true when the view stays yielded, so it takes `size`.
    /// - Else `size` is `fitted`: `host` = `size`; `yielded` becomes false. False.
    /// - Else: `host` = `size`; `yielded` becomes true. True.
    public mutating func hostSize(_ size: Size) -> Bool {
        if let index = sent.firstIndex(of: size) {
            sent.removeSubrange(0...index)
            host = size
            if size == fitted { yielded = false }
            return yielded
        }
        if size == fitted {
            host = size
            yielded = false
            return false
        }
        host = size
        yielded = true
        return true
    }

    /// Adds `size` to `sent` and returns it, unless the host will already
    /// have it: such a send would publish nothing and the entry would never
    /// leave.
    private mutating func send(_ size: Size) -> Size? {
        guard size != ahead else { return nil }
        sent.append(size)
        return size
    }

    /// `size` with each side between `Limits.minTerminalSize` and
    /// `Limits.maxTerminalSize`.
    private static func limits(_ size: Size) -> Size {
        Size(
            cols: min(max(size.cols, Limits.minTerminalSize), Limits.maxTerminalSize),
            rows: min(max(size.rows, Limits.minTerminalSize), Limits.maxTerminalSize)
        )
    }
}
