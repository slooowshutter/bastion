import AppKit
import BastionKit

extension DockLayout {
    /// Widen only a standard left sidebar, including layouts saved with its old default width.
    @MainActor func sizingSidebar() -> Self {
        guard Quiet.on, case .split(let split) = root, split.axis == .row,
              case .group(let side) = split.children.first, side.tabs.contains(DockWorkShell.panelID),
              split.extents.first == .points(Self.leftWidth) else { return self }
        var layout = self
        layout.resize(at: [], sash: 0, by: 312 - Self.leftWidth, minimum: Self.minimumGroup)
        return layout
    }
}

extension DockWindowController {
    var toolsPanel: String? {
        let ids = DockAppHost.kinds.map(DockReviewHost.panelID) + [DockAppHost.searchID]
        return ids.first { dock.model.group(holding: $0) != nil }
    }

    var terminalPanel: String? {
        let groups = dock.model.groups
        return groups.first { $0.active.hasPrefix("term:") }?.active
            ?? dock.model.panels.first { $0.hasPrefix("term:") }
    }

    func sidebarKey(_ event: NSEvent) -> Bool {
        guard groupKey(event, flags: .command), workShell != nil else { return false }
        return dock.toggleGroup(holding: DockWorkShell.panelID)
    }

    func toolsKey(_ event: NSEvent) -> Bool {
        guard groupKey(event, flags: [.command, .option]), let toolsPanel else { return false }
        return dock.toggleGroup(holding: toolsPanel)
    }

    private func groupKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.charactersIgnoringModifiers?.lowercased() == "b",
            event.modifierFlags.intersection([.command, .shift, .option, .control, .function]) == flags,
            let window, event.window === window, !window.isVisible || window.isKeyWindow,
            window.attachedSheet == nil, !root.hasSheet, !palette.isOpen,
            !PaletteController.terminalHasKeyboard(window),
            (workShell?.view.list as? WorkPanelView)?.sidebar.workspacePress == nil
        else { return false }
        if let text = window.firstResponder as? NSTextView, text.isFieldEditor || (text.isEditable && text.isRichText) {
            return false
        }
        return true
    }
}
