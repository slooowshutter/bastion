import AppKit
import BastionKit

extension PaletteController {
    /// These are local choices. Neither opening the bar nor filtering the second step requests a catalog.
    func projectChatCommands(_ link: ProjectSettingsLink, matching query: String) -> [(PaletteItem, Double)] {
        let model = "Project: New chat model"
        let effort = "Project: New chat effort"
        let modelMatch = Self.settingMatch(query, title: model, more: "default agent new chats")
        let effortMatch = Self.settingMatch(query, title: effort, more: "default new chats")
        guard modelMatch != nil || effortMatch != nil, let app = pageModel?.app,
              let shown = ProjectChatDefaults(link.ref, app: app) else { return [] }
        let store = app.chat.chatSettings
        let source = ProjectsSource.of(app)
        let statuses = app.chat.part5.statuses[link.ref.hostID]
        let current: @MainActor () -> Bool = { [weak app] in
            guard let app, app.chat.chatSettings === store, link.pickerCurrent(), !source.hasPendingEdits,
                  app.chat.part5.statuses[link.ref.hostID] == statuses else { return false }
            guard let fresh = ProjectChatDefaults(link.ref, app: app), fresh == shown else { return false }
            // Model and effort IDs are opaque, even when their text renders identically.
            return fresh.models.elementsEqual(shown.models) { $0.id.utf8.elementsEqual($1.id.utf8) }
                && fresh.efforts.elementsEqual(shown.efforts) { $0.id.utf8.elementsEqual($1.id.utf8) }
        }
        let blocked = Set<String>(statuses?.compactMap { id, status in
            !status.found || status.login == .loggedOut || status.agentID != id ? id : nil
        } ?? [])
        let models = shown.modelChoices.filter { $0.value.isEmpty || !blocked.contains(NewChatModel.selection($0.value).agent) }
        var result: [(PaletteItem, Double)] = []
        if let modelMatch, models.count > 1 || shown.unavailable,
           let item = defaultChoice("project.model", title: model, label: "model", detail: link.detail, match: modelMatch,
                                    choices: models, saved: shown.unavailable ? nil : shown.selected?.id ?? "",
                                    current: current, open: { link.open("project.model") }, apply: { id in
                                       shown.save(model: id, in: store)
                                       return true
                                    }) {
            result.append((item, modelMatch.score))
        }
        if let effortMatch, let selected = shown.selected, !blocked.contains(selected.agent), shown.efforts.count > 1,
           let item = defaultChoice("project.effort", title: effort, label: "effort", detail: link.detail, match: effortMatch,
                                    choices: shown.effortChoices, saved: shown.choice?.effort,
                                    current: current, open: { link.open("project.effort") }, apply: { id in
                                       shown.save(effort: id, in: store)
                                       return true
                                    }) {
            result.append((item, effortMatch.score))
        }
        return result
    }

    func machineDefaultCommand(matching query: String) -> (PaletteItem, Double)? {
        let title = "Machines: Run new workspaces on"
        guard let match = Self.settingMatch(query, title: title, more: "preferred Mac automatic default Home"),
              let model = pageModel, let app = model.app, app.chat.defaults != nil,
              let owner, let window = owner.window, let board = owner.dashboard, let card,
              board.model.registeredApp() === app, (app.host as? DockAppHost)?.controller === owner else { return nil }
        let shown = WorkspaceMachineDefault(app)
        guard shown.choices.count > 1 || shown.saved != nil else { return nil }
        let recorded = openSettingsPage != nil
        let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
        let current: @MainActor () -> Bool = { [weak self, weak app, weak owner, weak board, weak card, weak window, weak sidebar,
                                               registration = board.model.appGeneration, visit = sidebar?.workspaceVisit,
                                               visible = window.isVisible] in
            guard let self, let app, let owner, let board, let card, let window,
                  self.pageModel === model, model.app === app, !app.stopping, !app.anySheetOpen(),
                  !card.scroll.visibleRect.isEmpty, self.activePicker(owner, window, card),
                  window.isVisible == visible, (self.openSettingsPage != nil) == recorded,
                  recorded || (visible && window.isKeyWindow && SettingsWindowController.app === app),
                  owner.dashboard === board, board.model.registeredApp() === app, board.model.appGeneration == registration,
                  (app.host as? DockAppHost)?.controller === owner, owner.chat === app.chat, app.work === owner.work,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar?.workspaceVisit == visit
            else { return false }
            return WorkspaceMachineDefault(app) == shown
        }
        guard let item = defaultChoice("machines.newOn", title: title, label: "a Mac", detail: nil, match: match,
                                       choices: shown.choices, saved: shown.saved ?? "", current: current,
                                       open: { [weak self] in self?.openInSettings(.machines, row: "machines.newOn") },
                                       apply: { [weak app] value in
                                           guard let app else { return false }
                                           return shown.choose(value, in: app)
                                       }) else { return nil }
        return (item, match.score)
    }

    private func defaultChoice(_ id: String, title: String, label: String, detail: String?, match: PaletteMatch.Match,
                               choices: [ProjectsMenuChoice], saved: String?, current: @escaping @MainActor () -> Bool,
                               open: @escaping @MainActor () -> Void, apply: @escaping @MainActor (String) -> Bool) -> PaletteItem? {
        // A menu can distinguish two agents by name. Never resolve an ambiguous displayed option by position.
        let labels = choices.map { $0.label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        let counts = labels.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        guard Set(choices.map(\.value)).count == choices.count else { return nil }
        let options = zip(choices, labels).compactMap { choice, name -> ThemeChoice? in
            let text = choice.label
            guard !name.isEmpty, counts[name] == 1, !ToolCallText.sensitive(text), PairSheetModel.shown(text) == text,
                  !text.contains("@"), !text.contains("~"), !text.contains("\\"), !name.hasPrefix("/"), !name.contains(" /") else { return nil }
            return ThemeChoice(value: choice.value, label: text)
        }
        guard options.contains(where: { $0.value != saved }) else { return nil }
        let available: @MainActor () -> Bool = { [weak self, rowGeneration] in
            self?.rowGeneration == rowGeneration && current()
        }
        let key = "set:\(id)"
        let value = options.first { $0.value == saved }?.label ?? "Unavailable"
        return PaletteItem(
            key: key, label: title, hits: match.hits, detail: detail, aside: .text(value),
            gear: { if available() { open() } },
            run: { [weak self] in
                guard let self, available() else { return }
                self.pickVerifiedSetting(key, title: title, label: label, options: options, saved: saved,
                                         current: current, apply: apply)
            }, contentAvailable: available)
    }
}
