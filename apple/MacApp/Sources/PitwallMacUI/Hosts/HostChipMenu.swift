import AppKit
import PitwallKit

// Card A34. The menu of the host chip of the header, with its item
// "Screen Sharing". CONTRACTS-6.md section 12. The address is
// `ScreenSharing.url(for:)` (PitwallKit).

public enum HostChipMenuID {
    public static let screenSharing = "hostchip.screenSharing"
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
