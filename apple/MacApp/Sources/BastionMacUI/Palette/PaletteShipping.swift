import AppKit
import BastionKit

/// A command leads only to Review. The workspace's live Git bar decides
/// which actions are available after navigation.
struct PaletteShipping: Equatable {
    let target: ShippingReviewTarget
    let login: BNGitLogin
    let machine: String
    let title: String
    let detail: String

    private static func action(_ progress: BNWorkspaceProgress, review: ReviewTransition?) -> String? {
        let steps = Dictionary(grouping: progress.left, by: \.id)
        guard steps.values.allSatisfy({ $0.count == 1 }) else { return nil }
        switch progress.stage {
        case .readyToMerge where review?.ready == true: return "Review merge for"
        case .inReview where review != nil: return "Review PR for"
        case .readyForPr:
            guard ["agent_done", "committed", "questions"].allSatisfy({ steps[$0]?.first?.state == .done }),
                  ["pr_open", "merge"].allSatisfy({
                      steps[$0]?.first?.state == .notDone && steps[$0]?.first?.url.isEmpty == true
                  }) else { return nil }
            return "Review Create PR for"
        default: return nil
        }
    }

    @MainActor static func rows(in app: AppModel) -> [Self] {
        let hosts = app.work.hosts()
        let names = PaletteController.machineLabels(hosts.map { ($0.chip.id, $0.chip.name) }, local: [])
        var rows = [Self]()
        for host in hosts {
            let id = host.chip.id
            guard let machine = names[id], !machine.isEmpty, app.work.isConnected(id),
                  app.hosts[id]?.record.name == host.chip.name, app.hosts[id]?.work == host.work else { continue }
            let targets = ShippingReviewTarget.targets(on: id, in: app)
            guard !targets.isEmpty else { continue }
            let logins = Dictionary(grouping: host.work.gitLogins, by: \.gitLoginID)
            let reviews = ReviewTransition.read(host.work)
            for space in host.work.workspaces {
                guard let target = targets[space.workspaceID], let live = target.machine.target,
                      live.connection === app.review.connection(id), app.review.canReview(target.selection),
                      let matches = logins[target.login], matches.count == 1, let login = matches.first,
                      !target.login.isEmpty, login.gitLoginID.utf8.elementsEqual(target.login.utf8), login.state == .loggedIn,
                      let action = action(target.progress, review: reviews[space.workspaceID]),
                      space.level != .chiefSteers, !space.name.isEmpty || !space.title.isEmpty,
                      var project = target.selection.project, !project.name.isEmpty else { continue }
                // Validate both refs with the same default as the review bar (CONTRACTS-6 §5.6).
                if project.settings.baseBranch.isEmpty { project.settings.baseBranch = "main" }
                guard BranchHistory.Request(workspace: space, project: project) != nil else { continue }
                let name = WorkspaceHeader.title(space)
                let words = [name, machine, project.name, space.branch]
                guard words.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && PairSheetModel.shown($0) == $0 })
                else { continue }
                rows.append(Self(target: target, login: login, machine: machine, title: "\(action) \(name)",
                                 detail: "\(project.name) · \(space.branch)"))
            }
        }
        let labels = Dictionary(grouping: rows) { [$0.title, $0.detail, $0.machine] }
        return rows.filter { labels[[$0.title, $0.detail, $0.machine]]?.count == 1 }
    }

    @MainActor static func current(for selection: WorkSelection, in app: AppModel) -> Self? {
        let key = ReviewController.Key(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
        guard let owner = ReviewFileHistory.Owner(key, review: app.review), owner.matches(selection),
              let row = rows(in: app).first(where: { $0.target.selection == selection }),
              row.target.selection.workspace.branch.utf8.elementsEqual(selection.workspace.branch.utf8) else { return nil }
        return row
    }

    @MainActor func current(in app: AppModel) -> Bool {
        guard let row = Self.current(for: target.selection, in: app) else { return false }
        return row == self && row.target.login.utf8.elementsEqual(target.login.utf8)
    }
}

extension PaletteController {
    func shippingItems(suggested: (@MainActor () -> Bool)? = nil) -> [PaletteItem] {
        guard (suggested == nil ? step.isRoot && text.hasPrefix(">") : !step.isRoot),
              let card, let owner, owner.palette === self,
              let board = owner.dashboard, !board.model.isFixture, let app = board.model.registeredApp(),
              let dock = app.host as? DockAppHost, dock.controller === owner,
              owner.work === app.work, owner.review === app.review, owner.chat === app.chat else { return [] }
        let words = Self.words(suggested == nil ? String(text.dropFirst()) : text)
        guard suggested != nil || !words.isEmpty else { return [] }
        let matches = PaletteShipping.rows(in: app).enumerated().compactMap { offset, row in
            PaletteMatch.fuzzy(words, PaletteMatch.letters("\(row.title) \(row.detail) \(row.machine)")).map { (row, $0, offset) }
        }.sorted { a, b in a.1.score != b.1.score ? a.1.score > b.1.score : a.2 < b.2 }

        let generation = rowGeneration
        let registration = board.model.appGeneration
        let placement = board.placement
        let visit = board.model.overviewVisit
        let selected = app.work.selected
        let host = app.work.currentHostID
        let key = app.review.key
        let editor = app.review.artifactVisit
        let home = owner.home.isOn
        let chief = owner.chief.isOn
        let sidebar = (dock.workShell.view.list as? WorkPanelView)?.sidebar.workspaceVisit
        return matches.prefix(Self.fileLimit).enumerated().map { index, match in
            let (result, hit, _) = match
            let id = "shipping:\(generation):\(index)"
            let end = result.title.count
            let current: @MainActor () -> Bool = { [weak self, weak owner, weak app, weak board] in
                guard let self, let owner, let app, let board, self.owner === owner, owner.palette === self,
                      owner.work === app.work, owner.review === app.review, owner.chat === app.chat,
                      let dock = app.host as? DockAppHost, dock.controller === owner, !app.stopping,
                      owner.dashboard === board, board.model.registeredApp() === app, board.model.appGeneration == registration,
                      board.placement == placement, board.model.overviewVisit == visit, owner.home.isOn == home,
                      owner.chief.isOn == chief, app.work.currentHostID == host, app.work.selected == selected,
                      app.review.key == key, app.review.artifactVisit == editor, self.rowGeneration == generation,
                      (dock.workShell.view.list as? WorkPanelView)?.sidebar.workspaceVisit == sidebar,
                      !owner.root.hasSheet, !app.anySheetOpen(), owner.window?.attachedSheet == nil, NSApp.modalWindow == nil,
                      owner.dock.draggedPanel == nil, owner.dock.renaming == nil else { return false }
                return suggested?() != false && result.current(in: app)
            }
            let available: @MainActor () -> Bool = { [weak self, weak owner, weak card] in
                guard let self, let card, let window = card.window, owner?.window === window, self.card === card,
                      self.step.isRoot == (suggested == nil), self.text.utf8.elementsEqual(card.field.stringValue.utf8), card.field.isEnabled,
                      !card.field.isHiddenOrHasHiddenAncestor, !card.list.isHiddenOrHasHiddenAncestor,
                      !card.scroll.visibleRect.isEmpty, !PageCover.isCovered(card.scroll), let responder = window.firstResponder,
                      (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true
                else { return false }
                return current()
            }
            return PaletteItem(
                key: id, label: result.title, hits: hit.hits.filter { $0 < end },
                detail: result.detail, detailHits: hit.hits.filter { $0 > end && $0 <= end + result.detail.count }.map { $0 - end - 1 },
                group: suggested == nil ? "Review" : "Suggested", glyph: .content(.workspace), aside: .text(result.machine),
                run: { [weak self, weak owner, weak card] in
                    guard let self, let owner, let card, let window = card.window, self.card === card else { return }
                    owner.root.layoutSubtreeIfNeeded()
                    guard self.items.indices.contains(self.selected), self.items[self.selected].key == id,
                          let rect = card.list.rect(ofRow: self.selected), card.list.visibleRect.intersects(rect), available() else { return }
                    self.close()
                    // Focus restoration can replace a workspace or reopen the bar.
                    guard !self.isOpen, owner.window === window, current() else { return }
                    let selection = result.target.selection
                    owner.home.leave()
                    owner.work?.show(workspaceID: selection.workspace.workspaceID, onHost: selection.hostID)
                }, contentAvailable: available)
        }
    }
}
