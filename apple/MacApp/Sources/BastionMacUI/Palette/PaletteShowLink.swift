import AppKit
import BastionKit

extension PaletteController {
    /// A show link is just a shortcut to existing navigation. Never turn
    /// part of a pasted URL into a command or a file query.
    func showLink() -> (items: [PaletteItem], note: String?)? {
        let input = text.trimmingCharacters(in: .whitespaces)
        var local = input[...]
        if local.first == ">" { local = local.dropFirst().drop(while: { $0 == " " }) }
        if local.first == "/" { local = local.dropFirst() }
        let unsupported = (items: [PaletteItem](), note: Optional("This destination isn’t available in the Mac app."))
        guard local.hasPrefix("?show=") else {
            return local.contains("://") && local.contains("?show=") ? unsupported : nil
        }

        let parts = local.dropFirst("?show=".count).split(separator: "&", omittingEmptySubsequences: false)
        guard let owner, let target = parts.first, !target.isEmpty, parts.count <= 2 else { return unsupported }
        // Only these built-in blocks have slash aliases. Never look up a key by its owner's label.
        let vaultRow: String? = switch target {
        case "settings:vault/elevenlabs": VaultPageRows.key(VaultX.elevenLabsID)
        case "settings:vault/x": VaultPageRows.key(VaultX.keyID)
        default: nil
        }
        guard vaultRow != nil || target.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ":.-_".contains($0)) })
        else { return unsupported }
        let layout = owner.dashboard?.model.layout() ?? AppearanceSettings.current.layout
        let servers = local == "?show=dashboard:tools&part=mcp"
        if !servers, let hint = parts.dropFirst().first {
            guard hint.hasPrefix("layout="), let choice = PageLayout(rawValue: String(hint.dropFirst("layout=".count)))
            else { return unsupported }
            guard choice == layout else {
                let name = choice == .notion ? "Notion" : "Classic"
                return ([], "Choose the \(name) layout in Appearance to open this link.")
            }
        }
        let selection = owner.work?.selected
        let generation = rowGeneration
        func row(_ label: String, run: @escaping @MainActor (PaletteController, DockWindowController) -> Void)
            -> (items: [PaletteItem], note: String?) {
            let current: @MainActor () -> Bool = { [weak self, weak owner, text] in
                guard let self, let owner, self.owner === owner, owner.palette === self, self.rowGeneration == generation,
                      self.text.utf8.elementsEqual(text.utf8),
                      let card = self.card, let window = owner.window, window === card.window,
                      !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
                      owner.work?.selected == selection,
                      (owner.dashboard?.model.layout() ?? AppearanceSettings.current.layout) == layout
                else { return false }
                return true
            }
            let item = PaletteItem(key: "show.local", label: label, run: { [weak self, weak owner] in
                guard let self, let owner, current() else { return }
                run(self, owner)
            }, contentAvailable: current)
            return ([item], nil)
        }
        if target == "chat:command-center" {
            let button = owner.root.commandCenter
            guard button.canShowLink(in: owner) else { return ([], "The command center isn’t visible in this window.") }
            let visit = button.linkVisit
            return row("Show command center · " + button.title) { bar, owner in
                let button = owner.root.commandCenter
                guard visit == button.linkVisit, button.canShowLink(in: owner) else { return }
                bar.close()
                guard !bar.isOpen, visit == button.linkVisit, button.canShowLink(in: owner) else { return }
                button.lightLink()
            }
        }
        if target == "chat:title-project" {
            guard let project = owner.root.projectButton.linkProject(in: owner),
                  let source = PaletteWorkspaceSource(project.id.hostID, in: owner)
            else { return ([], "The project name isn’t visible in this window.") }
            let visit = owner.root.commandCenter.linkVisit
            let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
            let workspaceVisit = sidebar?.workspaceVisit
            return row("Show project · " + project.name) { [weak sidebar] bar, owner in
                let button = owner.root.projectButton
                @MainActor func current() -> Bool {
                    owner.root.commandCenter.linkVisit == visit && owner.work?.selected == selection
                        && (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar
                        && sidebar?.workspaceVisit == workspaceVisit && owner.dashboard?.model.layout() == layout
                        && PaletteWorkspaceSource(project.id.hostID, in: owner) == source
                        && button.linkProject(in: owner) == project
                }
                guard current() else { return }
                bar.close()
                guard !bar.isOpen, current() else { return }
                owner.root.commandCenter.lightLink(on: button)
            }
        }
        if target.hasPrefix("data:") {
            let name = String(target.dropFirst("data:".count))
            guard ["home", "settings", "sql-rows", "sql-structure", "sql-console"].contains(name)
            else { return unsupported }
            guard let data = owner.data, let destination = data.localDestination(name) else {
                let note = switch name {
                case "sql-rows", "sql-structure": "Open the table in Data first. This link can only show a page already loaded."
                case "settings", "sql-console": "Select an available connection in Data first."
                default: "Select a connected workspace and finish any running query first."
                }
                return ([], note)
            }
            return row(destination.title) { [weak data] bar, window in
                guard let data, window.data === data else { return }
                bar.close()
                destination.run()
            }
        }
        if target.hasPrefix("project:") {
            let name = target.dropFirst("project:".count)
            guard let link = DockProjectLink(name) else { return unsupported }
            guard let tab = owner.projectTab, let project = tab.linkTarget(for: link) else {
                if link.row != nil { return ([], "This setting isn’t available in the current project.") }
                return ([], "Select a connected project workspace to open project settings.")
            }
            return row("Open Project settings · " + (link.row?.label ?? link.section.rawValue)) { [weak tab] bar, window in
                guard let tab, window.projectTab === tab, tab.linkTarget(for: link) == project else { return }
                bar.close()
                tab.follow(link, for: project)
            }
        }
        if target.hasPrefix("settings:") {
            let name = vaultRow ?? String(target.dropFirst("settings:".count))
            let section = settingsGroups.joined().filter { $0.isBuilt && $0.id.rawValue == name }
            if section.count == 1, let page = section.first {
                return row("Open Settings · " + page.label) { bar, _ in bar.openInSettings(page.id) }
            }
            guard !name.isEmpty, name.contains(".") else { return unsupported }
            let matches = pageRows.filter { $0.row.id.utf8.elementsEqual(name.utf8) }
            guard matches.count == 1, let match = matches.first, vaultRow == nil || match.page.id == .vault
            else { return unsupported }
            return row("Open Settings · " + match.page.label + " · " + match.row.label) { bar, _ in
                guard let model = bar.pageModel,
                      model.pageRows.filter({ $0.row.id == name }).map(\.page.id) == [match.page.id] else { return }
                bar.openInSettings(match.page.id, row: name, linked: true)
            }
        }
        if target.hasPrefix("dashboard:"), let dashboard = owner.dashboard {
            let name = target.dropFirst("dashboard:".count)
            let id: String
            if name == "bookmarks" || name == "projects" || name == "artifacts" {
                id = name + ".open"
            } else if let page = DashboardPage.shown.first(where: { $0.isBuilt && $0.id.rawValue == name }) {
                id = "dashboard." + page.id.rawValue
            } else {
                return unsupported
            }
            guard let command = commands().first(where: { $0.id == id }) else { return unsupported }
            let placement = dashboard.placement
            if servers {
                guard let source = DashboardToolsSource.of(dashboard.model), source.currentApp(dashboard.model),
                      let window = owner.window, let card else { return unsupported }
                let host = source.chosenHost, part = source.part
                let registration = dashboard.model.appGeneration, visit = dashboard.model.forward
                let focus = DashboardPageFocus.selected(in: dashboard.model)
                let tab = owner.dock.model.group(holding: DashboardController.panelID)
                let home = dashboard.isInHome
                return row(command.title + " · MCP servers") { [weak source, weak dashboard, weak window, weak card] bar, owner in
                    guard let dashboard, let source, let window, let card, bar.card === card, bar.step.isRoot,
                          card.field.stringValue.utf8.elementsEqual(bar.text.utf8) else { return }
                    let model = dashboard.model
                    @MainActor func current() -> Bool {
                        dashboard.belongs(to: owner) && owner.window === window && window.windowController === owner
                            && bar.owner === owner && owner.palette === bar && bar.rowGeneration == generation
                            && owner.work?.selected == selection && model.layout() == layout && model.appGeneration == registration
                            && source.currentApp(model) && DashboardToolsSource.of(model) === source
                            && source.chosenHost == host && source.part == part
                    }
                    @MainActor func originalTab() -> Bool {
                        current() && dashboard.placement == placement && dashboard.isInHome == home
                            && model.forward == visit && DashboardPageFocus.selected(in: model) == focus
                            && owner.dock.model.group(holding: DashboardController.panelID) == tab
                    }
                    guard originalTab() else { return }
                    bar.close()
                    guard !bar.isOpen, originalTab(), dashboard.canOpenWindow else { return }
                    command.run()
                    // The ordinary Tools command can decline navigation to preserve an open draft.
                    guard !bar.isOpen, current(), model.forward != visit, model.page == .tools,
                          dashboard.isInFront, dashboard.canOpenWindow, source.part != .servers else { return }
                    source.part = .servers
                }
            }
            return row(command.title) { [weak dashboard] bar, window in
                guard let dashboard, window.dashboard === dashboard, dashboard.placement == placement else { return }
                bar.close()
                command.run()
            }
        }
        let day = FeedDayLink(rawValue: String(target))
        if target == "feed:" || target == "feed:feed-header" || day != nil {
            let header = target == "feed:feed-header"
            guard let selection, let open = owner.dock.model.groups.lazy.compactMap({ group in
                owner.dock.groupView(group.id).flatMap { owner.feed.menuAction(in: $0, highlightHeader: header, day: day) }
            }).first else {
                if let day { return ([], "No \(day.title) heading is available in this Feed view.") }
                return ([], "Select a connected workspace to open its activity feed.")
            }
            let title = "Show activity feed · " + selection.workspace.label
            return row(day.map { title + " · " + $0.title } ?? title) { bar, _ in
                bar.close()
                open()
            }
        }
        return unsupported
    }
}
