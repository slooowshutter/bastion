import AppKit
import PitwallKit

// Card A8. Terminal tabs: from the stores to the tab bar, and the "+" menu
// with the targets. ARCHITECTURE.md section 6, item 1, and section 20.

/// What the tabs need to know about one host.
public struct HostTabsInput: Equatable, Sendable {
    public var chip: HostChip
    /// True for the Local engine.
    public var isLocal: Bool
    public var connection: ConnectionState
    public var state: HostState
    /// The terminals whose stream is behind.
    public var catchingUp: Set<String>
    /// Why the last try to connect failed (`Connection.lastFailure`). The
    /// "+" menu shows it under a host that is not ready.
    public var failure: String?

    public init(chip: HostChip, isLocal: Bool, connection: ConnectionState, state: HostState, catchingUp: Set<String>, failure: String? = nil) {
        self.chip = chip
        self.isLocal = isLocal
        self.connection = connection
        self.state = state
        self.catchingUp = catchingUp
        self.failure = failure
    }
}

public enum TerminalTabs {
    /// Why a host is not ready, in one line for the "+" menu.
    public static func reason(for host: HostTabsInput) -> String {
        switch host.connection {
        case .ready: return ""
        // The text of CONTRACTS-7.md 2.2, which the app found in the reject.
        case .rejected(.updateRequired): return host.failure ?? "Update Bastion on \(host.chip.name)."
        case .rejected(let code): return "Refused by \(host.chip.name): \(code)"
        // Part 7: only a keyed connection reaches these, and the Mac is a
        // token device (CONTRACTS-7.md 15.2).
        case .unverified: return "Can't verify \(host.chip.name)"
        case .keyMissing: return "Refused by \(host.chip.name): this Mac lost what it needs to connect"
        case .connecting, .handshaking, .disconnected:
            guard let failure = host.failure else { return "Connecting…" }
            return "Not connected: \(failure)"
        }
    }

    /// The tabs of every host, in the order of `hosts`, and inside a host in
    /// the order of its `HostState`.
    ///
    /// - The ID of a tab is the terminal ID.
    /// - The title is the title of the terminal. An empty title shows the
    ///   last part of its folder, and "shell" when the folder is empty too.
    /// - The status, first match wins: `ended` when the process ended.
    ///   `paused` when the host is Local and its connection is not `ready`.
    ///   `offline` when another host is not `ready`. `catchingUp` when the
    ///   terminal is in `catchingUp`. Else `live`.
    public static func tabs(for hosts: [HostTabsInput]) -> [TerminalTab] {
        hosts.flatMap { host in
            host.state.terminals.map { terminal in
                TerminalTab(
                    id: terminal.id,
                    title: title(of: terminal),
                    hostID: host.chip.id,
                    status: status(of: terminal.id, terminal: terminal, host: host))
            }
        }
    }

    /// The title of the terminal, with the two fallbacks of the card.
    private static func title(of terminal: TerminalRecord) -> String {
        if !terminal.title.isEmpty { return terminal.title }
        guard !terminal.folder.isEmpty else { return "shell" }
        // "~/code/ide" and "~/code/ide/" both give "ide"; "~" and "/" stay.
        var path = terminal.folder
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let last = (path as NSString).lastPathComponent
        return last.isEmpty ? "shell" : last
    }

    /// The status of one tab. The order of the matches is the contract, so
    /// the first branch is the one that holds.
    private static func status(of id: String, terminal: TerminalRecord, host: HostTabsInput) -> TerminalTab.Status {
        if case .exited = terminal.state { return .ended }
        if host.connection != .ready { return host.isLocal ? .paused : .offline }
        if host.catchingUp.contains(id) { return .catchingUp }
        return .live
    }

    /// The "+" menu: one item for each host, with the title "New terminal on
    /// <name>", a dot in the color of the host as its image, and the host ID
    /// as `representedObject`. An item is disabled when the connection of
    /// its host is not `ready`. A click calls `onPick` with the host ID.
    @MainActor
    public static func newTerminalMenu(hosts: [HostTabsInput], onPick: @escaping @MainActor (String) -> Void) -> NSMenu {
        let menu = TerminalMenu()
        menu.autoenablesItems = false
        menu.onPick = onPick

        guard !hosts.isEmpty else {
            // AppKit shows no menu at all for an empty list, so the person
            // gets one line that says why there is nothing to pick.
            let item = NSMenuItem(title: "No machine is connected", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        }

        for host in hosts {
            let item = NSMenuItem(title: "New terminal on \(host.chip.name)", action: #selector(TerminalMenu.pick(_:)), keyEquivalent: "")
            item.target = menu
            item.representedObject = host.chip.id
            item.image = dot(for: host.chip)
            item.isEnabled = host.connection == .ready
            // A host that is not ready says why (12 Nov: the owner saw only a
            // grey item); the line above the composer says it too.
            if host.connection != .ready { item.toolTip = TerminalTabs.reason(for: host) }
            menu.addItem(item)
        }
        return menu
    }
}

/// The menu of the "+". It holds the closure and receives the clicks, so the
/// items do not have to keep it alive. An item's target is not retained.
@MainActor
private final class TerminalMenu: NSMenu {
    var onPick: (@MainActor (String) -> Void)?

    @objc func pick(_ sender: NSMenuItem) {
        guard let hostID = sender.representedObject as? String else { return }
        onPick?(hostID)
    }
}

/// The dot of a menu item: a filled circle of eight points in the color of
/// the host. A host with no color gets the mute grey of the theme.
@MainActor
private func dot(for chip: HostChip) -> NSImage {
    let color = NSColor(hexString: chip.colorHex) ?? Theme.Color.mute
    let side = 8
    let size = NSSize(width: CGFloat(side), height: CGFloat(side))
    // A calibrated-RGB bitmap: the menu reads the image through a profile, and
    // this space keeps the exact color of the host. The drawing-handler path
    // tags its pixels with another profile and the color comes out shifted.
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else {
        NSLog("Pitwall: the dot of host %@ could not be drawn", chip.id)
        return NSImage(size: size)
    }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSBezierPath(ovalIn: NSRect(origin: .zero, size: size)).fill()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: size)
    image.addRepresentation(rep)
    // A template image is drawn in black by the menu, whatever its color.
    image.isTemplate = false
    return image
}

/// Keeps one terminal view for each tab and shows the selected one.
@MainActor
public final class TerminalViews {
    /// The view of a terminal, made at the first call for its ID. The first
    /// frame is a placeholder: the shell lays the view out for real.
    private var views: [String: SwiftTermSurface] = [:]

    /// The frame of a view before the shell lays it out.
    private static let initialFrame = NSRect(origin: .zero, size: Theme.Metric.referenceSize)

    public init() {}

    /// The view of a terminal. The first call for an ID makes it. Later
    /// calls return the same view, so a tab keeps its screen and its
    /// scrollback when the person switches tabs.
    public func surface(for terminalID: String) -> SwiftTermSurface {
        if let existing = views[terminalID] { return existing }
        let view = SwiftTermSurface(frame: Self.initialFrame)
        views[terminalID] = view
        return view
    }

    /// Drops the views of terminals that are not in `ids`.
    public func keep(only ids: Set<String>) {
        views = views.filter { ids.contains($0.key) }
    }

    /// The IDs of the views that exist.
    public var terminalIDs: Set<String> {
        Set(views.keys)
    }
}
