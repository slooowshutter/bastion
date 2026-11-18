import AppKit

/// Card A922. The menu items of the command bar: "Go to File…" (⌘P) and
/// "Command Bar…" (⇧⌘P). Each opens the bar of the dock window in front.
@MainActor
public enum PaletteMenu {
    /// The menu "Go" as an item of the main menu, with the two items. The item keeps the object that they call.
    public static func make() -> NSMenuItem {
        let opener = Opener()
        let menu = NSMenu(title: "Go")
        let file = NSMenuItem(title: "Go to File…", action: #selector(Opener.goToFile(_:)), keyEquivalent: "p")
        file.keyEquivalentModifierMask = .command
        let bar = NSMenuItem(title: "Command Bar…", action: #selector(Opener.commandBar(_:)), keyEquivalent: "p")
        bar.keyEquivalentModifierMask = [.command, .shift]
        for item in [file, bar] {
            item.target = opener
            menu.addItem(item)
        }
        let holder = NSMenuItem(title: "Go", action: nil, keyEquivalent: "")
        holder.submenu = menu
        holder.representedObject = opener
        return holder
    }

    @MainActor
    private final class Opener: NSObject, NSMenuItemValidation {
        /// The dock window in front, else the first one open.
        private var dockWindow: DockWindowController? {
            NSApp.keyWindow?.windowController as? DockWindowController
                ?? NSApp.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first
        }

        @objc func goToFile(_ sender: Any?) { open("") }
        @objc func commandBar(_ sender: Any?) { open(">") }

        private func open(_ text: String) {
            guard let dockWindow else { return }
            dockWindow.window?.makeKeyAndOrderFront(nil)
            dockWindow.openPalette(text)
        }

        /// Off while no dock window is open, or while a sheet covers it.
        func validateMenuItem(_ item: NSMenuItem) -> Bool { dockWindow.map { !$0.root.hasSheet } ?? false }
    }
}
