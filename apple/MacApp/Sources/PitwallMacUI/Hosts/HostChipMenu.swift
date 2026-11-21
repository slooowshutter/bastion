import AppKit
import PitwallKit

// Card A34. The menu of the host chip of the header, with its item
// "Screen Sharing". CONTRACTS-6.md section 12. The address is
// `ScreenSharing.url(for:)` (PitwallKit).

public enum HostChipMenuID {
    public static let screenSharing = "hostchip.screenSharing"
    /// Part 4 (card A408): the items of the device tool and of the MCP
    /// servers sheet.
    public static let deviceTool = "hostchip.deviceTool"
    public static let allowAlways = "hostchip.allowAlways"
    public static let mcpServers = "hostchip.mcpServers"
    /// Part 7 (card A706): "Add a phone…".
    public static let addPhone = "hostchip.addPhone"
    /// Part 8 (card A802): "Add a machine…".
    public static let addMachine = "hostchip.addMachine"
    /// Card A977: "Connect again".
    public static let connectAgain = "hostchip.connectAgain"
}

// Card A408. The items of the device tool in the menu of a host
// (CONTRACTS-4.md 14.2 rules 1, 2 and 7).
extension HostChipMenu {
    /// Adds the device items to `menu`, or makes a menu with them when it
    /// is `nil`, and returns it. After a separator when `menu` has items:
    /// - "Let agents on <hostName> run commands on this Mac"
    ///   (`HostChipMenuID.deviceTool`), on (`.on` state) when
    ///   `switches.enabled`;
    /// - "Allow 'Always' for <hostName>" (`HostChipMenuID.allowAlways`), on
    ///   when `switches.allowAlways`, and enabled only while
    ///   `switches.enabled`.
    ///
    /// Each item has a target and an action of its own, so
    /// `performActionForItem(at:)` picks it as a click does. A pick calls
    /// `change` with the switches with that one flipped, one time. Turning
    /// the first one off leaves `allowAlways` as it was.
    public static func addDeviceItems(
        to menu: NSMenu?, hostName: String, switches: DeviceToolSwitches, change: @escaping @MainActor (DeviceToolSwitches) -> Void
    ) -> NSMenu {
        _ = NSApplication.shared
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let device = MenuAction { change(DeviceToolSwitches(enabled: !switches.enabled, allowAlways: switches.allowAlways)) }
        menu.addItem(
            item(
                "Let agents on \(hostName) run commands on this Mac", id: HostChipMenuID.deviceTool, on: switches.enabled, enabled: true,
                action: device))
        let always = MenuAction { change(DeviceToolSwitches(enabled: switches.enabled, allowAlways: !switches.allowAlways)) }
        menu.addItem(
            item("Allow 'Always' for \(hostName)", id: HostChipMenuID.allowAlways, on: switches.allowAlways, enabled: switches.enabled, action: always))
        return menu
    }

    /// The item "MCP servers…" that opens the servers sheet of the host.
    static func addServersItem(to menu: NSMenu?, open: @escaping @MainActor () -> Void) -> NSMenu {
        _ = NSApplication.shared
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item("MCP servers…", id: HostChipMenuID.mcpServers, on: false, enabled: true, action: MenuAction(open)))
        return menu
    }

    /// Card A706 (CONTRACTS-7.md 5.1). The item "Add a phone…"
    /// (`HostChipMenuID.addPhone`), after a separator when `menu` has items.
    /// It is on for a host that is connected as an approver (`isApprover`:
    /// a token device on a connection of version 2), and for the Local
    /// engine, whose sheet only explains. When it is off, its tooltip is
    /// "Connect to <host> to add a phone.". A pick calls `open` with `host`,
    /// one time; the wiring (card A713) sends `begin_pairing` or opens the
    /// text of the Local engine.
    public static func addPhoneItem(
        to menu: NSMenu?, host: HostRecord, isApprover: Bool, open: @escaping @MainActor (HostRecord) -> Void
    ) -> NSMenu {
        _ = NSApplication.shared
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        var isLocal = false
        if case .local = host.endpoint { isLocal = true }
        let enabled = isLocal || isApprover
        let added = item("Add a phone…", id: HostChipMenuID.addPhone, on: false, enabled: enabled, action: MenuAction { open(host) })
        // One text for both causes of an off item: no connection, or no approver (5.1).
        if !enabled { added.toolTip = "Connect to \(PairSheetModel.shown(host.name)) to add a phone." }
        menu.addItem(added)
        return menu
    }

    /// Card A802 (CONTRACTS-8.md 5.5). The item "Add a machine…"
    /// (`HostChipMenuID.addMachine`), after a separator when `menu` has
    /// items, always on: the sheet works with no host connected (it runs
    /// the tool of this Mac). It has a target and an action of its own, so
    /// `performActionForItem(at:)` picks it as a click does. A pick calls
    /// `open` one time; the wiring (card A806) opens the sheet.
    public static func addMachineItem(to menu: NSMenu?, open: @escaping @MainActor () -> Void) -> NSMenu {
        _ = NSApplication.shared
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item("Add a machine…", id: HostChipMenuID.addMachine, on: false, enabled: true, action: MenuAction(open)))
        return menu
    }

    /// Card A977. The item "Connect again" (`HostChipMenuID.connectAgain`),
    /// first in `menu`, with a separator after it when `menu` has items. On
    /// while the host is not connected and no connection to it runs
    /// (`enabled`). It has a target and an action of its own, so
    /// `performActionForItem(at:)` picks it as a click does. A pick calls
    /// `connect` one time.
    public static func addConnectAgainItem(to menu: NSMenu?, enabled: Bool, connect: @escaping @MainActor () -> Void) -> NSMenu {
        _ = NSApplication.shared
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        menu.insertItem(item("Connect again", id: HostChipMenuID.connectAgain, on: false, enabled: enabled, action: MenuAction(connect)), at: 0)
        return menu
    }

    private static func item(_ title: String, id: String, on: Bool, enabled: Bool, action: MenuAction) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.pick(_:)), keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(id)
        item.state = on ? .on : .off
        item.isEnabled = enabled
        item.target = action
        // The target of an item is weak: the item keeps it alive.
        item.representedObject = action
        return item
    }
}

/// The receiver of one menu item of part 4.
@MainActor
private final class MenuAction: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func pick(_ sender: NSMenuItem) {
        run()
    }
}

@MainActor
public enum HostChipMenu {
    /// The menu that a click on the host chip opens (card A35 attaches
    /// it), or `nil` when it would have no item.
    ///
    /// For a host with a `ScreenSharing.url(for:)`: a menu with one item,
    /// the title `ScreenSharing.title`, the identifier
    /// `HostChipMenuID.screenSharing`, the SF Symbol
    /// `rectangle.on.rectangle` as its image, and a target and an action
    /// of its own, so `menu.performActionForItem(at:)` picks it as a
    /// click does. A pick calls `open` with that URL, one time. The menu
    /// keeps what it needs alive: its owner holds only the menu.
    ///
    /// For the Local engine, and for a host with no address: `nil`.
    public static func make(endpoint: HostRecord.Endpoint, open: @escaping @MainActor (URL) -> Void) -> NSMenu? {
        guard let url = ScreenSharing.url(for: endpoint) else { return nil }
        // A menu item is nothing without an application to send the action
        // (the test has no window). This is cheap and a no-op in the app.
        _ = NSApplication.shared
        // An item holds its target weakly; the item keeps this object alive
        // through its `representedObject`, so the menu needs nothing else.
        let target = ScreenSharingAction(url: url, open: open)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let item = NSMenuItem(
            title: ScreenSharing.title,
            action: #selector(ScreenSharingAction.pick(_:)),
            keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(HostChipMenuID.screenSharing)
        item.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)
        item.target = target
        item.representedObject = target
        item.isEnabled = true
        menu.addItem(item)
        return menu
    }

    /// Opens Screen Sharing: `NSWorkspace.shared.open(url)`, only for a
    /// URL with the scheme "vnc". The answer is false for any other URL
    /// (nothing opens) and when macOS refused. The app passes this as `open`.
    @discardableResult
    public static func openScreenSharing(_ url: URL) -> Bool {
        guard url.scheme == "vnc" else { return false }
        return NSWorkspace.shared.open(url)
    }
}

/// The receiver of the "Screen Sharing" click. It holds the URL and the
/// closure, and the item that points at it keeps it alive: an item's target
/// is weak, but its `representedObject` is not.
@MainActor
private final class ScreenSharingAction: NSObject {
    private let url: URL
    private let open: @MainActor (URL) -> Void

    init(url: URL, open: @escaping @MainActor (URL) -> Void) {
        self.url = url
        self.open = open
    }

    @objc func pick(_ sender: NSMenuItem) {
        open(url)
    }
}
