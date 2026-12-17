import AppKit
import BastionKit

extension DockWindowController {
    /// Both entry points commit only the positions offered when the menu opened.
    func workspaceReadAction() -> (@MainActor () -> Bool)? {
        guard let work, let chat, let selected = work.selected, let source = PaletteWorkspaceSource(selected.hostID, in: self),
              !home.isOn, !chief.isOn, work.currentHostID == selected.hostID,
              work.isConnected(selected.hostID) else { return nil }
        let positions = chat.unreadPositions(in: selected)
        guard !positions.isEmpty else { return nil }
        let sidebar = (workShell?.view.list as? WorkPanelView)?.sidebar
        return { [weak self, weak work, weak chat, weak sidebar, visit = sidebar?.workspaceVisit] in
            guard let self, let work, let chat, !self.home.isOn, !self.chief.isOn,
                  (self.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar?.workspaceVisit == visit,
                  self.chat === chat, self.work === work, work.selected == selected,
                  work.currentHostID == selected.hostID, work.isConnected(selected.hostID),
                  PaletteWorkspaceSource(selected.hostID, in: self) == source else { return false }
            chat.markWorkspaceRead(selected, positions: positions)
            return true
        }
    }
}

extension PaletteController {
    var markReadCommand: PaletteCommand? {
        guard let owner, let card, let window = owner.window, let read = owner.workspaceReadAction() else { return nil }
        return PaletteCommand(id: "workspace.markRead", title: "Workspace: Mark as read", keepOpen: true) {
            [weak self, weak owner, weak card, weak window, rowGeneration] in
            guard let self, let owner, let card, let window,
                  self.activePicker(owner, window, card), self.rowGeneration == rowGeneration, self.step.isRoot,
                  read() else { return }
            if self.card === card { self.close() }
        }
    }
}
