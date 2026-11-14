import Foundation

// Card A711 (builder). The Mac takes its size back when the owner uses it
// (CONTRACTS-7.md 11.4). Pure, no clock: the Mac app asks it and sends what
// it returns (card A713).

/// The size rule of one terminal view of the Mac. It holds `fitted` (the
/// size that the frame of the view fits), `host` (the last size that the
/// host told), `sent` (the sizes that this Mac sent whose
/// `terminal_upserted` has not come back, oldest first), and `yielded`.
///
/// "Send" adds the size to `sent` and returns it. A size equal to `host` is
/// never sent: the host would publish nothing, and the entry would never
/// leave `sent`.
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
    private var sent: [Size]
    /// True while the view keeps the size of another device and shows
    /// "Sized by another device. Click to fit."
    public private(set) var yielded: Bool

    /// A view whose frame fits `fitted`, before any size of the host: not
    /// yielded, nothing sent.
    public init(fitted: Size) {
        notBuilt("A711")
    }

    /// The owner changed the frame of the view. The size to send, or nil.
    /// `fitted` = `f`. When `yielded`, or `f` is not `host`: send `f`, and
    /// `yielded` becomes false.
    public mutating func frameChanged(fitted: Size) -> Size? {
        notBuilt("A711")
    }

    /// The owner typed a key into the view or clicked into it. The size to
    /// send, or nil. When `yielded`, or `fitted` is not `host`: send
    /// `fitted`, and `yielded` becomes false.
    public mutating func ownerUsed() -> Size? {
        notBuilt("A711")
    }

    /// The stream became current (CONTRACTS.md 12). The size to send, or
    /// nil. `sent` is emptied (a new connection). Send `fitted` only when not
    /// `yielded` and `fitted` is not `host`.
    public mutating func becameCurrent() -> Size? {
        notBuilt("A711")
    }

    /// A `terminal_upserted`, or the size of a reset. True: the view must
    /// take `size`.
    /// - `size` is in `sent`: it and every older entry leave `sent`; `host`
    ///   = `size`; when `size` is `fitted`, `yielded` becomes false (the
    ///   Mac's own size is the one in effect again). False.
    /// - Else `size` is `fitted`: `host` = `size`; `yielded` becomes false. False.
    /// - Else: `host` = `size`; `yielded` becomes true. True.
    public mutating func hostSize(_ size: Size) -> Bool {
        notBuilt("A711")
    }
}
