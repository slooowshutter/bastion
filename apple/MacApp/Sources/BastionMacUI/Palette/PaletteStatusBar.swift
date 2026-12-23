import Foundation

extension PaletteController {
    /// Keep the page's row, search terms and gear. Its store is also the
    /// source for the live bar, even when the owner has hidden that bar.
    func configureStatusBar(_ item: inout PaletteItem, page: SettingsPage, row: SettingsPage.Row) {
        guard let model = pageModel, let store = page.store(model) as? StatusBarSettings,
              let field = StatusBarPageRows.all.first(where: { $0.row.id == row.id })?.field else { return }
        switch field {
        case .show: item.aside = .toggle(store.show)
        case .item(let id): item.aside = .toggle(store.isOn(id))
        case .style: item.aside = .text(StatusBarLooks.look(store.style).style.name)
        }

        let key = item.key, title = item.label
        item.run = { [weak self, rowGeneration] in
            guard let self, self.isOpen, self.rowGeneration == rowGeneration, self.pageModel === model else { return }
            let enabled: Bool
            switch field {
            case .show:
                enabled = !store.show
                store.show = enabled
            case .item(let id):
                enabled = !store.isOn(id)
                store.set(id, on: enabled)
            case .style:
                self.pickStatusBarStyle(in: store, key: key, title: title, label: row.label)
                return
            }
            self.settingConfirmed(key, title, enabled ? "On" : "Off")
        }
    }

    private func pickStatusBarStyle(in store: StatusBarSettings, key: String, title: String, label: String) {
        let options = StatusBarLooks.all.map(\.style)
        let saved = store.style
        let preview = store.beginStylePreview()
        pickSetting(key, title: title, label: label,
                    options: options.map { ThemeChoice(value: $0.id, label: $0.name, note: $0.note) },
                    saved: saved, previewVisible: store.show, current: { store.stylePreview?.id == preview },
                    focus: { store.previewStyle($0, id: preview) },
                    leave: { store.endStylePreview(preview) }, set: { store.style = $0 })
    }

    func pickSetting(_ key: String, title: String, label: String, options: [ThemeChoice], saved: String,
                     previewVisible: Bool = true, current: @escaping @MainActor () -> Bool, focus: (@MainActor (String?) -> Void)?,
                     leave: @escaping @MainActor () -> Void, set: @escaping @MainActor (String) -> Void) {
        pickVerifiedSetting(key, title: title, label: label, options: options, saved: saved, previewVisible: previewVisible,
                            current: current, focus: focus, leave: leave) { value in
            set(value)
            return true
        }
    }

    func pickVerifiedSetting(_ key: String, title: String, label: String, options: [ThemeChoice], saved: String?,
                             previewVisible: Bool = true, current: @escaping @MainActor () -> Bool,
                             focus: (@MainActor (String?) -> Void)? = nil, leave: @escaping @MainActor () -> Void = {},
                             apply: @escaping @MainActor (String) -> Bool) {
        let previews = focus != nil && previewVisible
        let pick = PalettePick(
            title: title, placeholder: previews ? "\(label) · Use the arrow keys to preview. Return saves." : "Choose \(label.lowercased())",
            items: { [weak self] query in
                guard let self, current() else { return [] }
                let available: @MainActor () -> Bool = { [weak self, generation = self.rowGeneration] in
                    self?.rowGeneration == generation && self?.isOpen == true && current()
                }
                var found: [PaletteItem] = []
                for option in options {
                    guard let match = PaletteMatch.fuzzy(query, option.label) else { continue }
                    found.append(PaletteItem(
                        key: option.value, label: option.label, hits: match.hits, detail: option.note, checked: option.value == saved,
                        run: { [weak self] in
                            guard let self, available(), apply(option.value) else { return }
                            self.settingConfirmed(key, title, option.label)
                        },
                        focus: {
                            if available() { focus?(option.value) }
                        }, contentAvailable: available))
                }
                if found.isEmpty { focus?(nil) }
                return found
            },
            onLeave: leave, previews: previews)
        enter(.pick(pick), text: "", index: options.firstIndex { $0.value == saved } ?? 0)
    }

    func settingConfirmed(_ key: String, _ title: String, _ value: String) {
        remember(key)
        close()
        confirm("\(title), \(value)")
    }
}
