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
            self.statusBarConfirmed(key, title, enabled ? "On" : "Off")
        }
    }

    private func pickStatusBarStyle(in store: StatusBarSettings, key: String, title: String, label: String) {
        let options = StatusBarLooks.all.map(\.style)
        let saved = store.style
        let preview = store.beginStylePreview()
        let pick = PalettePick(
            title: title, placeholder: "\(label): the arrow keys show each one",
            items: { [weak self] query in
                guard let self, store.stylePreview?.id == preview else { return [] }
                let available: @MainActor () -> Bool = { [weak self, generation = self.rowGeneration] in
                    self?.rowGeneration == generation && store.stylePreview?.id == preview
                }
                var found: [PaletteItem] = []
                for option in options {
                    guard let match = PaletteMatch.fuzzy(query, option.name) else { continue }
                    found.append(PaletteItem(
                        key: option.id, label: option.name, hits: match.hits, detail: option.note, checked: option.id == saved,
                        run: { [weak self] in
                            guard let self, available() else { return }
                            store.style = option.id
                            self.statusBarConfirmed(key, title, option.name)
                        },
                        focus: {
                            if available() { store.previewStyle(option.id, id: preview) }
                        }, contentAvailable: available))
                }
                if found.isEmpty { store.previewStyle(nil, id: preview) }
                return found
            },
            onLeave: { store.endStylePreview(preview) })
        enter(.pick(pick), text: "", index: options.firstIndex { $0.id == saved } ?? 0)
    }

    private func statusBarConfirmed(_ key: String, _ title: String, _ value: String) {
        remember(key)
        close()
        confirm("\(title), \(value)")
    }
}
