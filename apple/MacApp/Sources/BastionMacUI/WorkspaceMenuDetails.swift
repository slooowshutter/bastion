import AppKit
import BastionKit

/// A workspace row does not select on right click. Never retarget a retained
/// item to the next selection, even on the same connection.
@MainActor
struct WorkspaceMenuDetails: Equatable {
    private let scope: ProjectPreferenceScope
    private let selected: WorkSelection
    private let panel: ObjectIdentifier
    private let layout: PageLayout
    private let sidebar: Int
    private let visit: UUID

    init?(_ app: AppModel, _ owner: DockWindowController) {
        guard app.canUseWorkspaceMenu(in: owner), let window = owner.window,
              !window.isMiniaturized, !window.isVisible || window.isKeyWindow, NSApp.modalWindow == nil,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil, !owner.root.isHome, owner.root.chiefHost == nil,
              let panel = owner.workShell?.view.list as? WorkPanelView, panel.layoutShown == AppearanceSettings.current.layout,
              panel.list.renamer.field == nil, panel.sidebar.renamer.field == nil, !panel.sidebar.ownerBusy,
              panel.sidebar.ownerForm == nil, panel.sidebar.groupLook == nil,
              let selected = app.work.selected, app.work.currentHostID == selected.hostID,
              let project = selected.project, project.kind == .git || project.kind == .folder else { return nil }
        let space = selected.workspace
        let host = selected.hostID
        let ref = ProjectSettingsRef(hostID: host, projectID: space.projectID)
        guard panel.sidebar.hostID == host, panel.sidebar.selectedWorkspaceID == space.workspaceID,
              panel.layoutShown != .notion || panel.sidebar.projectID == nil || panel.sidebar.projectID == space.projectID,
              let scope = ProjectPreferenceScope(ref, app: app), let work = app.hosts[host]?.work,
              project.projectID == ref.projectID, !work.isChiefWorkspace(space.workspaceID),
              BastionID.isValid(space.workspaceID), space.state == .ready, space.createdMs > 0,
              !space.hasError, space.archivedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0,
              work.workspaces.filter({ $0.workspaceID == space.workspaceID }) == [space],
              !app.hosts.contains(where: { $0.key != host && $0.value.work.workspaces.contains { $0.workspaceID == space.workspaceID } }),
              app.review.connection(host) === scope.machine.connection,
              let key = app.review.key, key.hostID == host, key.workspaceID == space.workspaceID, app.review.movedReason(key) == nil
        else { return nil }
        self.scope = scope
        self.selected = selected
        self.panel = ObjectIdentifier(panel)
        self.layout = panel.layoutShown
        sidebar = panel.sidebar.workspaceVisit
        visit = app.review.artifactVisit
    }

    func addActions(to menu: NSMenu, in app: AppModel, owner: DockWindowController, current: @escaping @MainActor () -> Bool) {
        let link = scope.machine.connection
        let generation = Task { await link.chatActionGeneration }
        var used = false
        func action(
            _ title: String, review: Shipping? = nil,
            _ run: @escaping @MainActor (AppModel, DockWindowController) -> Void
        ) -> NSMenuItem {
            DockMenuAction.item(title) { [weak app, weak owner] in
                guard !used else { return }
                used = true
                guard let app, let owner else { return }
                @MainActor func validAction() -> Bool {
                    current() && self.valid(app, owner) && (review == nil || self.shipping(in: app, owner: owner) == review)
                }
                guard validAction() else { return }
                Task {
                    guard let ready = await generation.value, await link.chatActionGeneration == ready, validAction() else { return }
                    run(app, owner)
                }
            }
        }

        if let terminal = terminal(in: app, owner: owner) {
            menu.addItem(action("Show terminal") { app, owner in
                guard self.terminal(in: app, owner: owner) == terminal else { return }
                let panel = DockAppHost.terminalPanelID(terminal.id)
                owner.dock.setGroup(holding: panel, visible: true)
                owner.dock.change { $0.activate(panel) }
                app.work.focusTerminal()
            })
        }
        if let review = shipping(in: app, owner: owner) {
            let item = action(review.title, review: review) { app, _ in app.review.openDrawer(.checks) }
            item.toolTip = "Open Checks to review this branch. Nothing is sent."
            item.setAccessibilityHelp(item.toolTip)
            menu.addItem(item)
        }
        if canArchive(app) {
            let archive = action(Quiet.on ? ArchiveController.title : "Archive…") { app, _ in
                guard self.canArchive(app) else { return }
                app.archive.open()
            }
            archive.attributedTitle = NSAttributedString(string: archive.title, attributes: [.foregroundColor: SidebarColors.red])
            menu.addItem(archive)
        }
    }

    private func valid(_ app: AppModel, _ owner: DockWindowController) -> Bool {
        guard let live = Self(app, owner), live == self, let project = selected.project, let current = live.selected.project else { return false }
        return live.selected.workspace.branch.utf8.elementsEqual(selected.workspace.branch.utf8)
            && current.originURL.utf8.elementsEqual(project.originURL.utf8)
    }

    private struct Shipping: Equatable {
        let window: ObjectIdentifier
        let row: PaletteShipping
        let report: BNGitState
        let revision: UUID
        let title: String
    }

    /// The host publishes progress separately from Git. Offer a review only
    /// while both streams describe the same next step on this branch.
    private func shipping(in app: AppModel, owner: DockWindowController) -> Shipping? {
        let id = selected.workspace.workspaceID
        let name = layout == .notion ? SidebarID.row(id) : WorkID.row(id)
        guard selected.project?.kind == .git, !app.stopping, let window = owner.window,
              (app.host as? DockAppHost)?.controller === owner, owner.review === app.review,
              app.review.feedApp === app, app.review.selection() == selected,
              let list = owner.workShell?.view.list, let view = AppModel.moveView(in: list, withID: name),
              view.window === window, !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty,
              !PageCover.isCovered(view, in: view.visibleRect),
              let git = app.review.currentGitReport(for: selected), let command = ComposerSlash.ReviewCommand(git),
              let row = PaletteShipping.current(for: selected, in: app),
              row.target.login.utf8.elementsEqual(scope.organization.gitLoginID.utf8) else { return nil }
        let progress = row.target.progress
        let title: String
        let revision: UUID
        switch command {
        case .draft:
            guard progress.stage == .readyForPr, let visit = app.review.checkRevision(selected) else { return nil }
            revision = visit
            title = "Create pull request…"
        case .checks(_, _, let merge):
            let request = git.pullRequest
            guard request.state == .open, let observation = app.review.mergeObservation(for: selected),
                  progress.left.first(where: { $0.id == "pr_open" })?.url.utf8.elementsEqual(request.url.utf8) == true
            else { return nil }
            revision = observation.revision
            if progress.stage == .readyToMerge {
                guard merge, WorkspaceAction.merge.offReason(git) == nil,
                      ["", "APPROVED"].contains(request.reviewDecision),
                      ["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(request.mergeState),
                      request.checks.allSatisfy({ $0.state == .passed || $0.state == .skipped }),
                      request.checks.count(where: { $0.state == .passed }) == request.checksPassed else { return nil }
                title = "Review merge…"
            } else {
                guard progress.stage == .inReview else { return nil }
                title = "Review pull request…"
            }
        }
        return Shipping(window: ObjectIdentifier(window), row: row, report: git, revision: revision, title: title)
    }

    private func canArchive(_ app: AppModel) -> Bool {
        selected.project?.kind == .git && app.archive.blocked == nil && app.archive.selection() == selected
            && app.archive.connection(selected.hostID) === scope.machine.connection
    }

    private struct Terminal: Equatable {
        let id: String
        let created: UInt64
        let epoch: UInt32
        let restarts: Int
        let panel: ObjectIdentifier
        let group: DockGroup
    }

    private func terminal(in app: AppModel, owner: DockWindowController) -> Terminal? {
        guard let id = app.selectedTerminalID, BastionID.isValid(id),
              let host = app.hosts[selected.hostID], let row = host.state.terminals.first(where: { $0.id == id }),
              row.workspaceID == selected.workspace.workspaceID, row.state == .running, row.createdMs > 0,
              app.hosts.values.flatMap(\.state.terminals).count(where: { $0.id == id }) == 1,
              let tab = app.host.model.tabs.first(where: { $0.id == id }), tab.hostID == selected.hostID,
              tab.status == .live || tab.status == .catchingUp,
              !app.projectRun.awaiting(tab, on: host), app.surface(of: id) != nil,
              let panel = owner.dock.panel(DockAppHost.terminalPanelID(id)),
              let group = owner.dock.model.group(holding: panel.id) else { return nil }
        return Terminal(id: id, created: row.createdMs, epoch: row.epoch, restarts: row.restarts,
                        panel: ObjectIdentifier(panel.view), group: group)
    }

    func addSummary(to menu: NSMenu, in app: AppModel) {
        guard let work = app.hosts[selected.hostID]?.work else { return }
        func heading(_ text: String, spoken: String) {
            guard !text.isEmpty else { return }
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.setAccessibilityLabel(spoken)
            item.toolTip = spoken
            menu.addItem(item)
        }
        let space = selected.workspace
        let names = [("Mac", scope.machine.record.name), ("Workspace", WorkspaceHeader.title(space)), ("Branch", space.branch)]
            .filter { _, name in
                !name.isEmpty && !ToolCallText.sensitive(name) && !name.unicodeScalars.contains {
                    $0.properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
                }
            }
        let title = names.map { $0.1 }.joined(separator: " · ")
        let short = title.count > Limits.workspaceTitleMax ? String(title.prefix(Limits.workspaceTitleMax)) + "…" : title
        heading(short, spoken: names.map { "\($0.0) \($0.1)" }.joined(separator: ", "))

        var facts: [String] = []
        var spoken: [String] = []
        let chats = work.chats(ofWorkspace: space.workspaceID)
        let ids = Set(chats.map(\.chatID))
        if ids.count == chats.count, ids.allSatisfy(BastionID.isValid),
           work.chats.count(where: { ids.contains($0.chatID) }) == ids.count {
            let text = "\(ids.count) \(ids.count == 1 ? "chat" : "chats")"
            facts.append(text)
            spoken.append(text)
        }
        if selected.project?.kind == .git, let git = app.review.currentGitReport(for: selected), git.fetchError.isEmpty {
            if git.hasLinesAdded {
                facts.append(DiffCount.addedText(UInt64(git.linesAdded)))
                spoken.append("\(git.linesAdded) \(git.linesAdded == 1 ? "line" : "lines") added")
            }
            if git.hasLinesRemoved {
                facts.append("−" + DiffCount.compact(UInt64(git.linesRemoved)))
                spoken.append("\(git.linesRemoved) \(git.linesRemoved == 1 ? "line" : "lines") removed")
            }
            if case let .checks(_, number, _)? = ComposerSlash.ReviewCommand(git) {
                facts.append("PR #\(number)")
                spoken.append("Pull request \(number)")
            }
        }
        heading(facts.joined(separator: " · "), spoken: spoken.joined(separator: ", "))
    }
}
