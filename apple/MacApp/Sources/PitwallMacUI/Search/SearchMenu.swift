import AppKit

/// Card A923. The menu item "Find in Files" (⇧⌘F): the tab Search of the
/// dock window in front comes forward with its field's text selected.
@MainActor
public enum SearchMenu {
    /// The item, for the Edit menu. The item keeps the object that it calls.
    public static func makeItem() -> NSMenuItem {
        let opener = Opener()
        let item = NSMenuItem(title: "Find in Files", action: #selector(Opener.findInFiles(_:)), keyEquivalent: "f")
        item.keyEquivalentModifierMask = [.command, .shift]
        item.target = opener
        item.representedObject = opener
        return item
    }

    @MainActor
    private final class Opener: NSObject, NSMenuItemValidation {
        /// The dock window in front, else the first one open; the tour's while one plays (card A962c).
        private var dockWindow: DockWindowController? { DockWindowController.inFront }

        @objc func findInFiles(_ sender: Any?) {
            guard let dockWindow else { return }
            dockWindow.window?.makeKeyAndOrderFront(nil)
            dockWindow.showSearch()
        }

        /// Off while no dock window with a tab Search is open, or while a sheet covers it.
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            dockWindow.map { $0.search != nil && !$0.root.hasSheet } ?? false
        }
    }
}
