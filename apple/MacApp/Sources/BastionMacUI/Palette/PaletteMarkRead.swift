import AppKit
import BastionKit

extension PaletteController {
    var markReadCommand: PaletteCommand? {
        guard let owner, let work = owner.work, let chat = owner.chat, let card, let window = owner.window,
              let selected = work.selected, let source = PaletteWorkspaceSource(selected.hostID, in: owner),
              !owner.home.isOn, !owner.chief.isOn, work.currentHostID == selected.hostID,
              work.isConnected(selected.hostID) else { return nil }
        let positions = chat.unreadPositions(in: selected)
        guard !positions.isEmpty else { return nil }
        let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
        return PaletteCommand(id: "workspace.markRead", title: "Workspace: Mark as read", keepOpen: true) {
            [weak self, weak owner, weak work, weak chat, weak card, weak window, weak sidebar,
             visit = sidebar?.workspaceVisit, rowGeneration] in
            guard let self, let owner, let work, let chat, let card, let window,
                  self.activePicker(owner, window, card), self.rowGeneration == rowGeneration, self.step.isRoot,
                  !owner.home.isOn, !owner.chief.isOn,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar?.workspaceVisit == visit,
                  owner.chat === chat, owner.work === work, work.selected == selected,
                  work.currentHostID == selected.hostID, work.isConnected(selected.hostID),
                  PaletteWorkspaceSource(selected.hostID, in: owner) == source else { return }
            chat.markWorkspaceRead(selected, positions: positions)
            if self.card === card { self.close() }
        }
    }
}
