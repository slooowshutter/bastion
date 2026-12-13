import AppKit

/// Card A922, A934. The menu items of the command bar: "Go to File…" (⌘P),
/// "Command Bar…" (⇧⌘P), "Go to Line…" (⌃G) and "Go to Symbol in File…" (⇧⌘O). Each opens the bar of the dock window in front.
@MainActor
public enum PaletteMenu {
    /// The menu "Go" as an item of the main menu, with the four items. The item keeps the object that they call.
    /// `window` names the dock window that the items act on; without it, the one in front.
    public static func make(window: (@MainActor () -> DockWindowController?)? = nil) -> NSMenuItem {
        let opener = Opener(window: window)
        let menu = NSMenu(title: "Go")
        let file = NSMenuItem(title: "Go to File…", action: #selector(Opener.goToFile(_:)), keyEquivalent: "p")
        file.keyEquivalentModifierMask = .command
        let bar = NSMenuItem(title: "Command Bar…", action: #selector(Opener.commandBar(_:)), keyEquivalent: "p")
        bar.keyEquivalentModifierMask = [.command, .shift]
        let line = NSMenuItem(title: "Go to Line…", action: #selector(Opener.goToLine(_:)), keyEquivalent: "g")
        line.keyEquivalentModifierMask = .control
        let symbol = NSMenuItem(title: "Go to Symbol in File…", action: #selector(Opener.goToSymbol(_:)), keyEquivalent: "o")
        symbol.keyEquivalentModifierMask = [.command, .shift]
        let back = NSMenuItem(title: "Go Back", action: #selector(Opener.goBack(_:)), keyEquivalent: "-")
        back.keyEquivalentModifierMask = .control
        for item in [file, bar, line, symbol, back] {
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
        private let named: (@MainActor () -> DockWindowController?)?

        init(window: (@MainActor () -> DockWindowController?)?) {
            named = window
            super.init()
        }

        /// The window that the items act on: the one given, else the dock window in front, else the first one open.
        private var dockWindow: DockWindowController? {
            if let named { return named() }
            // The tour's window while one plays (card A962c).
            return DockWindowController.inFront
        }

        @objc func goBack(_ sender: Any?) {
            guard let dockWindow, !dockWindow.root.hasSheet,
                  !PaletteController.terminalHasKeyboard(dockWindow.window) else { return }
            dockWindow.review?.goBack()
        }

        @objc func goToFile(_ sender: Any?) { open("") }
        @objc func commandBar(_ sender: Any?) { open(">") }
        @objc func goToLine(_ sender: Any?) { open(":") }
        @objc func goToSymbol(_ sender: Any?) { open("@") }

        private func open(_ text: String) {
            guard let dockWindow else { return }
            dockWindow.window?.makeKeyAndOrderFront(nil)
            dockWindow.openPalette(text)
        }

        /// Off while no dock window is open, or while a sheet covers it.
        /// "Go to Line…" (⌃G) is off while a terminal has the keyboard: there the key is the terminal's.
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            guard let dockWindow, !dockWindow.root.hasSheet else { return false }
            if item.action == #selector(goBack(_:)) {
                return dockWindow.review?.canGoBack == true && !PaletteController.terminalHasKeyboard(dockWindow.window)
            }
            if item.action == #selector(goToLine(_:)) { return !PaletteController.terminalHasKeyboard(dockWindow.window) }
            return true
        }
    }
}
