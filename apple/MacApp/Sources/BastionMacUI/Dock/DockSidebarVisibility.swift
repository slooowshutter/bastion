import AppKit
import BastionKit

extension DockWindowController {
    /// A3181. Only a dock with a workspace list owns this key. Workspaces
    /// (⇧⌘L) still opens the tab, including when a group has been hidden.
    func sidebarKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.charactersIgnoringModifiers?.lowercased() == "b",
            event.modifierFlags.intersection([.command, .shift, .option, .control, .function]) == .command,
            let window, event.window === window, !window.isVisible || window.isKeyWindow,
            window.attachedSheet == nil, !root.hasSheet, !palette.isOpen,
            !PaletteController.terminalHasKeyboard(window), let workShell,
            (workShell.view.list as? WorkPanelView)?.sidebar.workspacePress == nil,
            let group = dock.model.group(holding: DockWorkShell.panelID)
        else { return false }
        if let text = window.firstResponder as? NSTextView, text.isFieldEditor || (text.isEditable && text.isRichText) {
            return false
        }
        return dock.setSidebarVisible(dock.placement.rect(of: group.id) == nil)
    }
}
