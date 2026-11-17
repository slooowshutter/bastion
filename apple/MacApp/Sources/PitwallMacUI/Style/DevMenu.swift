import AppKit
import PitwallKit

/// The Dev menu of a Debug build: it switches the theme.
@MainActor
public enum DevMenu {
    /// The menu "Dev" as an item of the main menu. The item keeps the object that its entries call.
    public static func make(style: StyleModel) -> NSMenuItem {
        let controller = Controller(style: style)
        let holder = NSMenuItem(title: "Dev", action: nil, keyEquivalent: "")
        holder.submenu = controller.menu
        holder.representedObject = controller
        return holder
    }

    @MainActor
    private final class Controller: NSObject {
        let style: StyleModel
        let menu = NSMenu(title: "Dev")
        private let themes = NSMenu(title: "Theme")

        init(style: StyleModel) {
            self.style = style
            super.init()
            func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
                item.keyEquivalentModifierMask = [.command, .option]
                item.target = self
                return item
            }
            menu.addItem(item("Next Theme", #selector(next(_:)), "]"))
            menu.addItem(item("Previous Theme", #selector(previous(_:)), "["))
            menu.addItem(.separator())
            for theme in Themes.all {
                let entry = NSMenuItem(title: theme.name, action: #selector(choose(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = theme.id
                themes.addItem(entry)
            }
            let holder = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
            holder.submenu = themes
            menu.addItem(holder)
            refresh()
            NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: StyleModel.didChange, object: style)
        }

        @objc func next(_ sender: Any?) { style.step(by: 1) }
        @objc func previous(_ sender: Any?) { style.step(by: -1) }
        @objc func choose(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { style.select(id) }
        }
        @objc func changed(_ note: Notification) { refresh() }

        private func refresh() {
            for entry in themes.items {
                entry.state = (entry.representedObject as? String) == style.settings.themeID ? .on : .off
            }
        }
    }
}
