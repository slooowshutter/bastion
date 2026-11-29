import AppKit
import BastionKit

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
        "localhost:\(localPort ?? port)"
    }

    /// The address that the browser opens once the forward is open:
    /// "http://localhost:<localPort>". `nil` with no forward.
    public var url: URL? {
        guard let localPort else { return nil }
        return URL(string: "http://localhost:\(localPort)")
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
        var sentences: [String] = []
        if command.isEmpty {
            sentences.append("Port \(port) of the host.")
        } else {
            sentences.append("\(command) on port \(port) of the host.")
        }
        if let localPort, localPort != port {
            sentences.append(
                "Port \(port) is taken on this Mac: the forward is on \(localPort). A dev server that names its own port can need the same number.")
        }
        if !error.isEmpty {
            sentences.append("The forward did not open: \(error)")
        }
        return sentences.joined(separator: " ")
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

/// One chip of the header: the title of a link, its dot while a forward is
/// open, and its menu. `ShellButton` reports the click; the chip changes
/// nothing on its own.
@MainActor
private final class PortChip: ShellButton {
    private let titleField = shellLabel("", font: Theme.Font.mono(Theme.Review.chipSize), color: Theme.Color.soft)
    private let dotView = NSView()
    private var showsDot = false
    private var pointerInside = false
    private var tracking: NSTrackingArea?

    var onClose: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = Theme.Review.chipRadius
        addSubview(dotView)
        addSubview(titleField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PortChip is made in code")
    }

    /// One link, with its dot when a forward is open, its menu and its
    /// click.
    func configure(_ link: PortLink) {
        identifier = NSUserInterfaceItemIdentifier(PortLinksID.link(link.port))
        toolTip = link.help
        titleField.stringValue = link.title
        titleField.textColor = color(for: link)

        showsDot = link.localPort != nil
        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = Theme.Color.add.cgColor
        dotView.layer?.cornerRadius = Theme.Metric.tabDot / 2
        dotView.isHidden = !showsDot

        isEnabled = !link.isOpening
        applyBackground()

        let item = NSMenuItem(title: "Stop forwarding", action: #selector(stopForwarding), keyEquivalent: "")
        item.target = self
        item.isEnabled = link.localPort != nil
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item)
        self.menu = menu

        needsLayout = true
    }

    /// The chip "+<n>" of the ports that do not fit.
    func configureMore(count: Int, titles: [String]) {
        identifier = NSUserInterfaceItemIdentifier(PortLinksID.more)
        toolTip = titles.joined(separator: ", ")
        titleField.stringValue = "+\(count)"
        titleField.textColor = Theme.Color.mute
        showsDot = false
        dotView.isHidden = true
        isEnabled = false
        menu = nil
        applyBackground()
        needsLayout = true
    }

    /// The width of the title, as the test measures it.
    private var titleWidth: CGFloat {
        guard let font = titleField.font else { return fittedSize(titleField).width }
        return shellTextSize(titleField.stringValue, font: font).width
    }

    /// The width of the chip: its padding and its parts.
    func measuredWidth() -> CGFloat {
        let content = (showsDot ? Theme.Metric.tabDot + Theme.Chat.chipInnerGap : 0) + titleWidth
        return content + 2 * Theme.Review.chipPaddingX
    }

    private func color(for link: PortLink) -> NSColor {
        if link.localPort != nil { return Theme.Color.text }
        if link.isOpening { return Theme.Color.mute }
        if !link.error.isEmpty { return Theme.Color.del }
        return Theme.Color.soft
    }

    private func applyBackground() {
        layer?.backgroundColor = (pointerInside ? Theme.Color.hover : Theme.Color.raised).cgColor
    }

    @objc private func stopForwarding() {
        onClose?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        applyBackground()
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        applyBackground()
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        var x = Theme.Review.chipPaddingX
        if showsDot {
            dotView.frame = NSRect(x: x, y: (height - Theme.Metric.tabDot) / 2, width: Theme.Metric.tabDot, height: Theme.Metric.tabDot)
            x += Theme.Metric.tabDot + Theme.Chat.chipInnerGap
        }
        let size = fittedSize(titleField)
        titleField.frame = NSRect(x: x, y: (height - size.height) / 2, width: size.width, height: size.height)
    }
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

    private var storedLinks: [PortLink] = []
    private var chips: [PortChip] = []

    /// A new value never sends an action. The view calls
    /// `invalidateIntrinsicContentSize()` when its width changes.
    public var links: [PortLink] {
        get { storedLinks }
        set {
            let before = intrinsicContentSize.width
            build(newValue)
            if intrinsicContentSize.width != before {
                invalidateIntrinsicContentSize()
            }
        }
    }

    public var onAction: (@MainActor (PortLinksAction) -> Void)?

    public init(links: [PortLink]) {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: Theme.Review.chipHeight))
        build(links)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PortLinksView is made in code")
    }

    /// The width of the chips with their gaps, and `chipHeight`.
    public override var intrinsicContentSize: NSSize {
        let width = chips.reduce(0) { $0 + $1.measuredWidth() }
            + CGFloat(max(0, chips.count - 1)) * Theme.Review.chipGap
        return NSSize(width: width, height: Theme.Review.chipHeight)
    }

    public override func layout() {
        super.layout()
        var x: CGFloat = 0
        let height = bounds.height
        for chip in chips {
            let width = chip.measuredWidth()
            chip.frame = NSRect(x: x, y: (height - Theme.Review.chipHeight) / 2, width: width, height: Theme.Review.chipHeight)
            x += width + Theme.Review.chipGap
        }
    }

    private func build(_ newLinks: [PortLink]) {
        storedLinks = newLinks
        for chip in chips { chip.removeFromSuperview() }
        chips = []

        for link in newLinks.prefix(PortLinksView.shown) {
            let chip = PortChip(frame: .zero)
            chip.configure(link)
            chip.onClick = { [weak self] in self?.onAction?(.open(port: link.port)) }
            chip.onClose = { [weak self] in self?.onAction?(.close(port: link.port)) }
            addSubview(chip)
            chips.append(chip)
        }

        let rest = newLinks.dropFirst(PortLinksView.shown)
        if !rest.isEmpty {
            let more = PortChip(frame: .zero)
            more.configureMore(count: rest.count, titles: rest.map(\.title))
            addSubview(more)
            chips.append(more)
        }

        needsLayout = true
    }
}
