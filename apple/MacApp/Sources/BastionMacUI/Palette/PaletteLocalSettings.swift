import AppKit
import BastionKit
import Combine

/// One picker may preview a given store at a time, across all windows.
/// Views read this override. The saved choices never pass through it.
@MainActor
final class LocalSettingPreview {
    private(set) var id: UUID?
    private(set) var value: String?
    private var changed: (() -> Void)?

    func begin(changed: @escaping () -> Void) -> UUID {
        end()
        let next = UUID()
        id = next
        self.changed = changed
        return next
    }

    func show(_ next: String?, id: UUID) {
        guard self.id == id, value != next else { return }
        value = next
        changed?()
    }

    func end() {
        let notify = value == nil ? nil : changed
        changed = nil
        id = nil
        value = nil
        notify?()
    }
}

extension PaletteController {
    /// All project rows in this result list belong to the workspace in front,
    /// independent of the last project picked in the Settings window.
    struct ProjectSettingsLink {
        let scope: ProjectPreferenceScope
        @MainActor var ref: ProjectSettingsRef { scope.ref }
        let detail: String?
        let available: @MainActor () -> Bool
        let pickerCurrent: @MainActor () -> Bool
        let open: @MainActor (String) -> Void
    }

    func projectSettingsLink() -> ProjectSettingsLink? {
        guard let model = pageModel, let app = model.app, let owner, let window = owner.window, let card,
              let board = owner.dashboard, let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar,
              let target = owner.projectTab?.target, let selection = app.work.selected, let project = selection.project,
              let scope = ProjectPreferenceScope(target.project, app: app) else { return nil }
        let source = ProjectsSource.of(app)
        let space = selection.workspace
        let key = ReviewController.Key(hostID: selection.hostID, workspaceID: space.workspaceID)
        let recorded = openSettingsPage != nil
        let current: @MainActor () -> Bool = { [weak self, weak owner, weak app, weak board, weak sidebar, weak window,
                                               visit = sidebar.workspaceVisit, registration = board.model.appGeneration,
                                               visible = window.isVisible, editor = app.review.artifactVisit] in
            guard let self, let owner, let window, let board, let app, let sidebar,
                  self.owner === owner, owner.palette === self,
                  self.pageModel === model, model.app === app, owner.window === window, window.contentView === owner.root,
                  window.isVisible == visible, !window.isMiniaturized, (self.openSettingsPage != nil) == recorded,
                  recorded || (visible && window.isKeyWindow && SettingsWindowController.app === app),
                  owner.dashboard === board, board.model.registeredApp() === app, board.model.appGeneration == registration,
                  (app.host as? DockAppHost)?.controller === owner, owner.work === app.work, owner.chat === app.chat,
                  owner.review === app.review, app.review.key == key, app.review.artifactVisit == editor,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar.workspaceVisit == visit,
                  !owner.home.isOn, !owner.chief.isOn, owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
                  !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil, !app.anySheetOpen(),
                  owner.projectTab?.target == target, app.work.selected == selection,
                  app.work.selectedWorkspaceID == space.workspaceID, BastionID.isValid(space.workspaceID), space.createdMs > 0,
                  space.archivedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0,
                  app.review.movedReason(key) == nil, app.hosts[key.hostID]?.work.chief.home?.workspaceID != space.workspaceID,
                  app.hosts.values.count(where: { $0.welcomeHostID == scope.machine.welcome }) == 1,
                  app.hosts[key.hostID]?.work.workspaces.filter({ $0.workspaceID == key.workspaceID }) == [space],
                  !app.hosts.contains(where: { $0.key != key.hostID && $0.value.work.workspaces.contains { $0.workspaceID == key.workspaceID } }),
                  ProjectPreferenceScope(target.project, app: app) == scope else { return false }
            return true
        }
        guard current() else { return nil }
        // Entering a submenu replaces the result rows, but keeps the same project visit.
        let pickerCurrent: @MainActor () -> Bool = { [weak self, weak owner, weak window, weak card] in
            guard let self, let owner, let window, let card, !card.scroll.visibleRect.isEmpty,
                  self.activePicker(owner, window, card) else { return false }
            return current()
        }
        let available: @MainActor () -> Bool = { [weak self, rowGeneration] in
            self?.rowGeneration == rowGeneration && pickerCurrent()
        }
        let names = [project.name, scope.machine.record.name]
        let safe = names.allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !ToolCallText.sensitive($0)
                && PairSheetModel.shown($0) == $0 && !$0.contains("/") && !$0.contains("@") && !$0.hasPrefix("~")
        }
        return ProjectSettingsLink(scope: scope, detail: safe ? names.joined(separator: " · ") : nil,
                                   available: available, pickerCurrent: pickerCurrent) { [weak self, rowGeneration] row in
            guard let self, available() else { return }
            guard !source.hasPendingEdits else {
                self.confirm("Finish editing in Projects before opening this setting.")
                return
            }
            self.close()
            // Restoring keyboard focus can change the selection or reopen the bar.
            guard !self.isOpen, self.rowGeneration == rowGeneration, current(), !source.hasPendingEdits else { return }
            source.choose(target.project)
            guard !self.isOpen, self.rowGeneration == rowGeneration, current(),
                  !source.hasPendingEdits, source.work.settingsProject == target.project else { return }
            self.openInSettings(.projects, row: row)
        }
    }

    func projectPreviewCommand(_ link: ProjectSettingsLink, matching query: String) -> (PaletteItem, Double)? {
        let title = "Project: Change preview path…"
        guard let match = Self.settingMatch(query, title: title, more: "local server root"),
              let app = pageModel?.app, let defaults = app.chat.defaults, !ProjectsSource.of(app).hasPendingEdits,
              let original = link.scope.previewPath(in: defaults) else { return nil }
        let available: @MainActor () -> Bool = { [weak self] in
            link.available() && self?.canEditPreview(link, in: defaults, original: original) == true
        }
        let id = ProjectPageField.preview.rawValue
        let item = PaletteItem(
            key: "set:\(id)", label: title, hits: match.hits, detail: link.detail,
            gear: { if available() { link.open(id) } },
            run: { [weak self] in
                guard available() else { return }
                self?.enter(.previewPath(link, defaults, original: original), text: original)
            }, contentAvailable: available)
        return (item, match.score)
    }

    private func canEditPreview(_ link: ProjectSettingsLink, in defaults: UserDefaults, original: String) -> Bool {
        guard let app = pageModel?.app, app.chat.defaults === defaults, !ProjectsSource.of(app).hasPendingEdits,
              let path = link.scope.previewPath(in: defaults) else { return false }
        return path.utf8.elementsEqual(original.utf8)
    }

    func commitPreviewPath() {
        guard case .previewPath(let link, let defaults, let original) = step else { return }
        let value = text.isEmpty ? "/" : text
        guard ProjectPreview.valid(value) else {
            confirm("Use a path like /fights without private information, query or fragment.")
            return
        }
        let generation = rowGeneration
        guard link.pickerCurrent(), rowGeneration == generation, canEditPreview(link, in: defaults, original: original) else {
            confirm("Reopen the preview path after checking the project and any unsaved edits.")
            return
        }
        guard !value.utf8.elementsEqual(original.utf8) else { close(); return }
        link.scope.savePreview(value, in: defaults)
        guard link.scope.previewPath(in: defaults)?.utf8.elementsEqual(value.utf8) == true else {
            say("Could not verify the saved preview path.", isProblem: true)
            return
        }
        for window in NSApp.windows {
            guard let settings = (window.windowController as? SettingsWindowController)?.model,
                  settings.app === pageModel?.app, settings.page == .projects else { continue }
            settings.objectWillChange.send()
        }
        settingConfirmed("set:\(ProjectPageField.preview.rawValue)", "Project: Preview path", value == "/" ? "Reset" : "Saved")
    }

    func activePicker(_ owner: DockWindowController, _ window: NSWindow, _ card: PaletteCardView) -> Bool {
        guard self.owner === owner, owner.palette === self,
              self.card === card, owner.window === window, card.window === window, window.contentView === owner.root,
              !window.isMiniaturized, !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
              card.field.isEnabled, !card.field.isHiddenOrHasHiddenAncestor, !card.list.isHiddenOrHasHiddenAncestor,
              card.field.stringValue.utf8.elementsEqual(text.utf8), !PageCover.isCovered(card.scroll),
              let responder = window.firstResponder else { return false }
        return (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true
    }

    // The Settings rows remain navigation links. These actions change their values here.
    func chatSettingCommands(in rows: [(page: SettingsPage, row: SettingsPage.Row)], matching query: String) -> [(PaletteItem, Double)] {
        guard let model = pageModel else { return [] }
        let actions = [(ChatSetting.send, "Chat: Change send key…"), (ChatSetting.whileWorking, "Chat: Change steering or queueing…"),
                       (ChatSetting.model, "Chat: Change new chat model…"), (ChatSetting.effort, "Chat: Change new chat effort…")]
        return actions.compactMap { field, title in
            guard let match = PaletteMatch.fuzzy(query, title) else { return nil }
            let registered = rows.filter { $0.page.id == .chat && $0.row.id == field.id }
            guard registered.count == 1, let (page, row) = registered.first,
                  let store = page.store(model) as? ChatSettings, row == store.row(of: field) else { return nil }
            let current: @MainActor () -> Bool
            if field.isHostList {
                guard store.modelCatalog != nil, let owner, let window = owner.window, let card else { return nil }
                let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
                current = { [weak self, weak owner, weak window, weak card, weak sidebar,
                             visit = sidebar?.workspaceVisit, revision = store.modelRevision, wasVisible = window.isVisible] in
                    guard let self, let owner, let window, let card, !wasVisible || window.isVisible,
                          self.activePicker(owner, window, card),
                          self.pageModel === model, page.store(model) === store, store.modelRevision == revision,
                          (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar else { return false }
                    return sidebar?.workspaceVisit == visit
                }
            } else {
                current = { [weak self, revision = store.sendRevision] in
                    self?.isOpen == true && self?.pageModel === model && page.store(model) === store && store.sendRevision == revision
                }
            }
            let choices = store.choices(of: field)
            let saved = store.value(of: field)
            if field.isHostList, !choices.contains(where: { $0.value != saved }) { return nil }
            guard let shown = choices.first(where: { $0.value == saved }) else { return nil }
            let available: @MainActor () -> Bool = { [weak self, rowGeneration] in
                self?.rowGeneration == rowGeneration && current()
            }
            let key = "change:\(field.id)"
            let item = PaletteItem(
                key: key, label: title, hits: match.hits, aside: .text(shown.label),
                gear: { [weak self] in
                    if available() { self?.openInSettings(.chat, row: row.id) }
                },
                run: { [weak self] in
                    guard let self, available() else { return }
                    self.pickSetting(key, title: title, label: row.label, options: choices, saved: saved,
                                     current: current, focus: nil, leave: {}, set: { store.set(field, to: $0) })
                }, contentAvailable: available)
            return (item, match.score)
        }
    }

    /// Keep the Notifications row as the link to Settings, alongside this picker.
    func notificationSoundCommand(in rows: [(page: SettingsPage, row: SettingsPage.Row)], matching query: String)
        -> (PaletteItem, Double)? {
        let title = "Notifications: Change sound…"
        guard let match = PaletteMatch.fuzzy(query, title), let model = pageModel, let owner, let window = owner.window,
              let card, let field = NotificationRow.all.first(where: { $0.key == .sound }) else { return nil }
        let registered = rows.filter { $0.page.id == .notifications && $0.row.id == field.id }
        guard registered.count == 1, let (page, row) = registered.first, row == field.row,
              let store = page.store(model) as? NotificationSettings else { return nil }
        let options = NotificationRow.sounds
        let saved = store.sound
        guard let shown = options.first(where: { $0.value == saved.rawValue }) else { return nil }

        // A change followed by Restore must also retire the original choice.
        var changed = false
        let watch = NotificationCenter.default.publisher(for: NotificationSettings.didChange, object: store).sink { _ in
            if store.sound != saved { changed = true }
        }
        let current: @MainActor () -> Bool = { [weak self, weak owner, weak window, weak card] in
            _ = watch // This visit owns the subscription, including its second step.
            guard let self, let owner, let window, let card, self.activePicker(owner, window, card) else { return false }
            return self.pageModel === model && page.store(model) === store && !changed && store.sound == saved
        }
        let available: @MainActor () -> Bool = { [weak self, rowGeneration] in
            self?.rowGeneration == rowGeneration && current()
        }
        let key = "change:\(row.id)"
        let item = PaletteItem(
            key: key, label: title, hits: match.hits, aside: .text(shown.label),
            gear: { [weak self] in
                if available() { self?.openInSettings(.notifications, row: row.id) }
            },
            run: { [weak self] in
                guard let self, available() else { return }
                self.pickSetting(key, title: title, label: row.label, options: options, saved: saved.rawValue,
                                 current: current, focus: nil, leave: {}, set: { value in
                                     if let sound = NotificationSound(rawValue: value), sound != saved { store.sound = sound }
                                 })
            }, contentAvailable: available)
        return (item, match.score)
    }

    func configureLocalSetting(_ item: inout PaletteItem, page: SettingsPage, row: SettingsPage.Row) {
        guard let model = pageModel else { return }
        let key = item.key, title = item.label
        let current: @MainActor () -> Bool = { [weak self, rowGeneration] in
            guard let self else { return false }
            return self.isOpen && self.rowGeneration == rowGeneration && self.pageModel === model
        }
        @MainActor func toggle(_ get: @escaping @MainActor () -> Bool, _ set: @escaping @MainActor (Bool) -> Void) {
            let shown = get()
            item.aside = .toggle(shown)
            item.run = { [weak self] in
                guard let self, current() else { return }
                // Another window may already have made the change the owner requested.
                guard get() == shown else { self.update(); return }
                let next = !shown
                set(next)
                self.settingConfirmed(key, title, next ? "On" : "Off")
            }
        }
        @MainActor func choices(_ values: [ThemeChoice], saved: @escaping @MainActor () -> String,
                     preview: LocalSettingPreview, notify: (@MainActor () -> Void)? = nil,
                     set: @escaping @MainActor (String) -> Void) {
            let source = page.store(model)
            let sameStore: @MainActor () -> Bool = { [weak self] in
                self?.pageModel === model && page.store(model) === source
            }
            let selected = saved()
            item.aside = .text(values.first { $0.value == selected }?.label ?? selected)
            item.run = { [weak self] in
                guard let self, current(), sameStore() else { return }
                let original = saved()
                let id = preview.begin { notify?() }
                let show: @MainActor (String?) -> Void = { preview.show($0 == original ? nil : $0, id: id) }
                self.pickSetting(key, title: title, label: row.label, options: values, saved: original,
                    current: { sameStore() && preview.id == id && saved() == original },
                    focus: notify == nil ? nil : show,
                    leave: { if preview.id == id { preview.end() } }, set: set)
            }
        }
        switch page.id {
        case .chat:
            guard let store = page.store(model) as? ChatSettings,
                  let field = ChatSetting.all.first(where: { $0.id == row.id && $0.control == .toggle }) else { return }
            toggle({ store.value(of: field) == "true" }) { store.set(field, to: String($0)) }
        case .notifications:
            guard let store = page.store(model) as? NotificationSettings,
                  let field = NotificationRow.all.first(where: { $0.id == row.id && $0.control == .toggle }) else { return }
            toggle({ store.isOn(field.key) }) { store.set(field.key, to: $0) }
        case .appearance:
            guard let store = page.store(model) as? AppearanceSettings,
                  let field = AppearanceRow.all.first(where: { $0.id == row.id })?.key else { return }
            switch field {
            case .layout:
                choices(AppearanceRow.layouts, saved: { store.layout.rawValue }, preview: store.palettePreview) {
                    store.pickLayout($0)
                }
            case .chatSize:
                choices(AppearanceRow.chatSizes, saved: { AppearanceSettings.text(of: store.savedChatSize) },
                        preview: store.palettePreview, notify: { [weak store] in
                            if let store { NotificationCenter.default.post(name: AppearanceSettings.chatSizeDidChange, object: store) }
                        }) { choice in
                    if let size = Double(choice) { store.chatSize = CGFloat(size) }
                }
            case .tabCounts: toggle({ store.tabCounts }) { store.tabCounts = $0 }
            case .motion:
                choices(AppearanceRow.motions, saved: { store.motion.rawValue }, preview: store.palettePreview) {
                    if let choice = Motion.Choice(rawValue: $0) { store.motion = choice }
                }
            }
        case .editor:
            guard let store = page.store(model) as? EditorSettings,
                  let field = EditorSetting.allCases.first(where: { $0.id == row.id }) else { return }
            let saved: @MainActor () -> String = { store.value(of: field) }
            switch field {
            case .wrap, .guides, .hint: toggle({ saved() == "true" }) { store.set(field, to: String($0)) }
            case .size, .tabSize:
                let update: @MainActor () -> Void = { [weak store] in
                    if let store { NotificationCenter.default.post(name: EditorSettings.didChange, object: store) }
                }
                choices(field.choices, saved: saved, preview: store.palettePreview, notify: field == .size ? update : nil) {
                    store.set(field, to: $0)
                }
            }
        case .terminal:
            guard let store = page.store(model) as? TerminalSettings,
                  let field = TerminalSettings.rows.first(where: { $0.page.id == row.id }) else { return }
            let saved: @MainActor () -> String = { store.value(field) }
            if field.control == .toggle {
                toggle({ saved() == "true" }) { store.set(field, to: String($0)) }
            } else {
                // A font size change resizes the remote PTY. Wait for Return for that row.
                let update: @MainActor () -> Void = { [weak store] in
                    if let store { NotificationCenter.default.post(name: TerminalSettings.didChange, object: store) }
                }
                choices(field.choices, saved: saved, preview: store.palettePreview,
                        notify: field.id == TerminalSettings.cursor.id ? update : nil) { store.set(field, to: $0) }
            }
        default: break
        }
    }
}
