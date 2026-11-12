import AppKit
import PitwallKit

// Card A33b. The links of the ports of a workspace in the header:
// "localhost:3000". A click opens the forward (card A33a) and then the
// browser; the owner of the view (card A35) does both. Every size, font
// and color is in `Theme.Review` and `Theme.Color`. CONTRACTS-6.md 11.1
// and 11.2.

/// One port that listens in a workspace (`ListeningPort` of the schema),
/// with its forward when it is open.
public struct PortLink: Equatable, Sendable, Identifiable {
    /// The port on the host.
    public var port: UInt16
    /// What listens there ("node", "next-server"), at most 80 characters.
    public var command: String
    /// The port of the open forward on this Mac. `nil`: no forward is open.
    public var localPort: UInt16?
    /// The forward is being opened.
    public var isOpening: Bool
    /// Why the forward did not open. Empty: it did, or nobody asked.
    public var error: String

    public var id: UInt16 { port }

    public init(port: UInt16, command: String = "", localPort: UInt16? = nil, isOpening: Bool = false, error: String = "") {
        self.port = port
        self.command = command
        self.localPort = localPort
        self.isOpening = isOpening
        self.error = error
    }

    /// The text of the link: "localhost:<port>", with the port of the
    /// forward when one is open, else the port of the host.
    public var title: String {
        notBuilt("A33b")
    }

    /// The address that the browser opens once the forward is open:
    /// "http://localhost:<localPort>". `nil` with no forward.
    public var url: URL? {
        notBuilt("A33b")
    }

    /// The tooltip, these sentences joined with one space, each only when
    /// it applies:
    /// - with a command: "<command> on port <port> of the host.";
    ///   else "Port <port> of the host.";
    /// - a forward on another number: "Port <port> is taken on this Mac:
    ///   the forward is on <localPort>. A dev server that names its own
    ///   port can need the same number." (CONTRACTS-6.md 11.2 rule 1);
    /// - an error: "The forward did not open: <error>".
    public var help: String {
        notBuilt("A33b")
    }
}

public enum PortLinksAction: Equatable, Sendable {
    /// A click on a link: the port on the host. The owner of the view
    /// opens the forward and then the URL of the link in the browser.
    case open(port: UInt16)
    /// "Stop forwarding" of the menu of a link.
    case close(port: UInt16)
}

public enum PortLinksID {
    /// The chip of a port.
    public static func link(_ port: UInt16) -> String { "ports.link.\(port)" }
    /// The chip "+<n>" for the ports that do not fit.
    public static let more = "ports.more"
}

/// The links of the ports in the header: one chip of the header for each
/// port (`chipHeight` high, corners of `chipRadius`, `chipPaddingX` at
/// each side, `raised` behind and `hover` under the pointer), `chipGap`
/// apart, in the order of the model (the host gives the lowest first).
/// The view is "dumb": a click sends an action and changes nothing.
///
/// A chip (`PortLinksID.link(port)`) is an `NSControl` with the title of
/// its link in `Theme.Font.mono(chipSize)` and `help` as its tooltip:
/// - a forward is open: `text`, with a round dot of 6 in `add` and 6 of
///   space before the title;
/// - `isOpening`: `mute`, and the chip is not enabled;
/// - an error: `del`;
/// - else `soft`.
///
/// A click sends `.open(port:)`. The `menu` of a chip (the right click)
/// has one item, "Stop forwarding", with its own `target` and `action`,
/// enabled only while a forward is open; it sends `.close(port:)`.
///
/// At most `PortLinksView.shown` chips show. With more ports, one more
/// chip (`PortLinksID.more`) reads "+<n>" for the rest, in `mute`; it is
/// not enabled, and its tooltip lists the titles of the rest, joined
/// with ", ". With no port the view is empty and its width is 0.
@MainActor
public final class PortLinksView: NSView {
    /// How many links show before "+<n>".
    public static let shown = 3

    /// A new value never sends an action. The view calls
    /// `invalidateIntrinsicContentSize()` when its width changes.
    public var links: [PortLink] {
        get { notBuilt("A33b") }
        set { notBuilt("A33b") }
    }

    public var onAction: (@MainActor (PortLinksAction) -> Void)?

    public init(links: [PortLink]) {
        notBuilt("A33b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PortLinksView is made in code")
    }

    /// The width of the chips with their gaps, and `chipHeight`.
    public override var intrinsicContentSize: NSSize { notBuilt("A33b") }
}
