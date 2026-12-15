import AppKit
import BastionKit

extension PaletteController {
    /// Only this static command can enter the history. The pick rebuilds
    /// its labels from the connected Macs when the owner filters the list.
    var suggestedCommand: PaletteCommand? {
        guard let owner, owner.palette === self, let card, let board = owner.dashboard,
              !board.model.isFixture, let app = board.model.registeredApp(),
              (app.host as? DockAppHost)?.controller === owner else { return nil }
        let title = "Suggested and recent"
        let selection = app.work.selected
        let host = app.work.currentHostID
        let source = host.flatMap { PaletteWorkspaceSource($0, in: owner) }
        let selectionSource = selection.flatMap { PaletteWorkspaceSource($0.hostID, in: owner) }
        let shown = app.chat.shown
        let home = owner.home.isOn
        let chief = owner.chief.isOn
        let placement = board.placement
        let registration = board.model.appGeneration
        let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
        let current: @MainActor () -> Bool = { [weak owner, weak app, weak board, weak sidebar, visit = sidebar?.workspaceVisit] in
            guard let owner, let app, let board, board.belongs(to: owner), board.placement == placement,
                  board.model.registeredApp() === app, board.model.appGeneration == registration,
                  (app.host as? DockAppHost)?.controller === owner, !app.stopping,
                  owner.work === app.work, owner.chat === app.chat, owner.review === app.review,
                  app.work.selected == selection, app.work.currentHostID == host, app.chat.shown == shown,
                  owner.home.isOn == home, owner.chief.isOn == chief, !app.anySheetOpen(),
                  !owner.root.hasSheet, owner.window?.attachedSheet == nil, NSApp.modalWindow == nil,
                  owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar?.workspaceVisit == visit
            else { return false }
            return host.flatMap { PaletteWorkspaceSource($0, in: owner) } == source
                && selection.flatMap { PaletteWorkspaceSource($0.hostID, in: owner) } == selectionSource
        }
        return PaletteCommand(id: "palette.suggested", title: title, keepOpen: true) {
            [weak self, weak card, weak owner, rowGeneration] in
            guard let self, let card, let owner, self.owner === owner, self.card === card,
                  let window = card.window, owner.window === window, self.rowGeneration == rowGeneration,
                  self.step.isRoot, current() else { return }
            let pick = PalettePick(title: title, placeholder: "Find a review, chat or workspace", items: { [weak self] query in
                guard let self, case .pick(let pick) = self.step, pick.title == title, current() else { return [] }
                return self.recentItems(after: self.shippingItems(suggested: current), query: query, current: current)
            })
            self.enter(.pick(pick), text: "")
        }
    }
}
