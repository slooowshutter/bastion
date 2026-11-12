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
        notBuilt("A34")
    }

    /// Opens Screen Sharing: `NSWorkspace.shared.open(url)`, only for a
    /// URL with the scheme "vnc". The answer is false for any other URL
    /// (nothing opens) and when macOS refused. The app passes this as `open`.
    @discardableResult
    public static func openScreenSharing(_ url: URL) -> Bool {
        notBuilt("A34")
    }
}
