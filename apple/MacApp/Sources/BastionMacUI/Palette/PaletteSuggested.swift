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
                var rows = self.shippingItems(suggested: current)
                if rows.count < Self.fileLimit, let (talk, _) = self.talkItem(query, suggested: current) {
                    rows.append(talk)
                }
                return self.recentItems(after: rows, query: query, current: current)
            })
            self.enter(.pick(pick), text: "")
        }
    }
}

extension PaletteController {
    /// This is the Overview shortcut. The ordinary Talks command still opens the page alone.
    func talkItem(_ query: String, suggested: (@MainActor () -> Bool)? = nil) -> (PaletteItem, Double)? {
        let title = "Talk…"
        guard let match = PaletteMatch.fuzzy(query, title), let owner, owner.palette === self, let card,
              let board = owner.dashboard, !board.isDetached, board.isInHome || board.isInFront,
              board.model.page == .overview, let app = board.model.registeredApp(),
              let destination = board.model.talkDestination else { return nil }
        let key = "overview.talk"
        let visit = board.model.overviewVisit
        let registration = board.model.appGeneration
        let selection = app.work.selected
        let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
        let workspaceVisit = sidebar?.workspaceVisit
        let organization = sidebar?.organization?.id
        // Restoring focus can open and close a second palette before close() returns.
        let current: @MainActor () -> Bool = { [weak self, weak app, weak owner, weak board, weak sidebar, rowGeneration] in
            guard let self, let app, let owner, self.owner === owner, owner.palette === self, self.rowGeneration == rowGeneration,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar,
                  sidebar?.workspaceVisit == workspaceVisit, sidebar?.organization?.id == organization,
                  let board, board.belongs(to: owner), owner.dashboard === board,
                  (app.host as? DockAppHost)?.controller === owner, board.model.registeredApp() === app,
                  board.model.appGeneration == registration, board.model.overviewVisit == visit,
                  board.model.talkDestination == destination, board.model.page == .overview,
                  !board.isDetached, board.isInHome || board.isInFront, !board.view.isHiddenOrHasHiddenAncestor,
                  !board.model.needsYou.windowHidden, !owner.chief.isOn, app.work.selected == selection,
                  !owner.root.hasSheet, owner.window?.attachedSheet == nil, !app.anySheetOpen(), NSApp.modalWindow == nil,
                  owner.dock.draggedPanel == nil, owner.dock.renaming == nil else { return false }
            return suggested?() != false
        }
        guard current() else { return nil }
        let available: @MainActor () -> Bool = { [weak self, weak owner, weak card] in
            guard let self, let owner, let card, self.card === card,
                  let window = card.window, window === owner.window, window.contentView === owner.root, !window.isMiniaturized,
                  card.field.isEnabled, card.field.stringValue.utf8.elementsEqual(self.text.utf8),
                  !card.field.isHiddenOrHasHiddenAncestor, !card.list.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(card.scroll),
                  let responder = window.firstResponder,
                  (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true
            else { return false }
            return current()
        }
        let row = PaletteItem(key: key, label: title, hits: match.hits, detail: "Choose a Mac", group: suggested == nil ? nil : "Suggested",
                              run: { [weak self, weak owner, weak card, weak board] in
            guard let self, let owner, let board, let card, let window = card.window else { return }
            owner.root.layoutSubtreeIfNeeded()
            guard self.items.indices.contains(self.selected), self.items[self.selected].key == key,
                  let rect = card.list.rect(ofRow: self.selected), card.list.visibleRect.intersects(rect), available() else { return }
            self.close()
            guard !self.isOpen, owner.window === window, current() else { return }
            board.model.openOverviewTalk(destination, visit: visit)
        }, contentAvailable: available)
        return (row, match.score)
    }
}
