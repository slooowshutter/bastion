import AppKit
import BastionKit
import SwiftUI

// Card A931. The Shortcuts page, as the web's `ShortcutsSection`
// (v11-palette.tsx, with `shortcutList` and `Keys`): every key of the app,
// one row each, what it does and its keys in caps. The keys are read from the
// app's menus, so the page never lists a key the app does not have; the few
// that live outside the menus are named below with the code that handles them.
// Card A944: the keys of a message follow the Chat page's "Send with".

extension SettingsPage {
    static let shortcuts = SettingsPage(
        id: .shortcuts, label: "Keyboard shortcuts", glyph: .keyboard, category: "Preferences",
        rows: { model in model.shortcuts.map(\.row) },
        view: { model in AnyView(ShortcutsPageView(model: model)) },
        results: { model, found in
            let ids = Set(found.map(\.id))
            return AnyView(ShortcutList(model: model, shortcuts: model.shortcuts.filter { ids.contains($0.row.id) }))
        })
}

extension SettingsModel {
    /// The dock and editor also handle keys and gestures outside the main menu.
    var shortcuts: [Shortcut] {
        Shortcut.all(in: appMenu(), chat: chatSettings) + [
            Shortcut(title: "Open the command picker", keys: ["F1"]),
            Shortcut(title: "Show or hide the Sidebar group", keys: ["⌘", "B"]),
            Shortcut(title: "Show or hide the tools group", keys: ["⌥", "⌘", "B"]),
            Shortcut(title: "Open a definition", keys: ["⌘", "Click"]),
            Shortcut(title: "Close a panel tab", keys: ["Middle click"]),
        ]
    }

    /// Card A944. The values of this window's Chat page, whose "Send with" the keys of a message follow: the app's
    /// (`ChatSettings.shared`), or the store a test gives that page.
    var chatSettings: ChatSettings {
        groups.joined().first { $0.id == .chat }?.store(self) as? ChatSettings ?? .shared
    }
}

/// A key of the app: what it does, and its keys as caps (the web's `{ title, keys }`).
struct Shortcut: Hashable, Sendable {
    let title: String
    let keys: [String]
    /// The title of its item in the menus, which the search finds too.
    var menuTitle: String?

    var row: SettingsPage.Row {
        SettingsPage.Row(id: "shortcuts.\(title)", label: title, keywords: ([menuTitle ?? ""] + keys).joined(separator: " "), keys: keys)
    }

    /// What the page lists, in its order: an item of the menus by its title there, in the page's words (the
    /// web's where it has them), listed only when the menus have it and with their keys; or a key outside
    /// the menus.
    private enum Entry {
        case menu(String, as: String)
        case outside(String, [String])
    }

    private static func entries(sendsWithCommand: Bool) -> [Entry] {
        [
            .menu("Go to File…", as: "Go to file"),
            .menu("Command Bar…", as: "Show all commands"),
            .menu("Settings…", as: "Open settings"),
            .menu("Find in Files", as: "Find in files"),
            .menu("Go to Line…", as: "Go to line"),
            .menu("Go to Symbol in File…", as: "Go to symbol in file"),
            .menu("Workspaces", as: "Show or hide the workspaces"),
            .menu("Go Back", as: "Go Back"),
            .menu("Toggle Terminal", as: "Show the terminal or return to chat"),
            .menu("New Chat", as: "New chat"),
            .menu("Next Unread", as: "Next unread chat"),
            .menu("New Terminal", as: "New terminal"),
            .menu("Next Terminal", as: "Next terminal"),
            .menu("Previous Terminal", as: "Previous terminal"),
            .menu("Close Terminal", as: "Close the terminal"),
            .menu("Usage", as: "Show the usage"),
            // `DockGroupView.mouseDown`: a double click on a tab maximizes its group, or restores it.
            .outside("Give a panel the whole window", ["Double-click its tab"]),
            // `ComposerView.handleKey`: the key of "Send with" (Chat page) sends; the text view adds a line with the
            // other, Return when ⌘ Return sends, else ⇧ Return.
            .outside("Send a message", sendsWithCommand ? ["⌘", "Return"] : ["Return"]),
            // Card A318: ⌥ with the key of "Send with" steers or queues, the other way of "While the agent works".
            .outside("Steer or queue, the other way", sendsWithCommand ? ["⌥", "⌘", "Return"] : ["⌥", "Return"]),
            .outside("A new line in a message", sendsWithCommand ? ["Return"] : ["⇧", "Return"]),
            .menu("Undo", as: "Undo"),
            .menu("Redo", as: "Redo"),
            .menu("Cut", as: "Cut"),
            .menu("Copy", as: "Copy"),
            .menu("Paste", as: "Paste"),
            .menu("Select All", as: "Select all"),
            .menu("Minimize", as: "Minimize the window"),
            .menu("Hide Bastion", as: "Hide Bastion"),
            .menu("Quit Bastion", as: "Quit Bastion"),
            .menu("Next Theme", as: "Next theme"),
            .menu("Previous Theme", as: "Previous theme"),
        ]
    }

    /// Every key of the app: the items of `menu` that have one (not hidden), in the page's order, then
    /// those it has no words for, by their own title in the menus' order; and the keys outside the menus, those
    /// of a message as `chat` sends.
    @MainActor
    static func all(in menu: NSMenu?, chat: ChatSettings = .shared) -> [Shortcut] {
        var items: [NSMenuItem] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items where !item.isHidden {
                if let submenu = item.submenu {
                    walk(submenu)
                } else if !item.isSeparatorItem, !item.keyEquivalent.isEmpty {
                    items.append(item)
                }
            }
        }
        if let menu { walk(menu) }
        var list: [Shortcut] = []
        for entry in entries(sendsWithCommand: chat.sendsWithCommand) {
            switch entry {
            case .menu(let name, let title):
                guard let index = items.firstIndex(where: { $0.title == name }) else { continue }
                list.append(Shortcut(title: title, keys: caps(of: items.remove(at: index)), menuTitle: name))
            case .outside(let title, let keys):
                list.append(Shortcut(title: title, keys: keys))
            }
        }
        for item in items {
            let title = item.title.hasSuffix("…") ? String(item.title.dropLast()) : item.title
            list.append(Shortcut(title: title, keys: caps(of: item), menuTitle: item.title))
        }
        // One row for each title: an item twice in the menus shows once.
        var seen = Set<String>()
        return list.filter { seen.insert($0.title).inserted }
    }

    /// The caps of a menu item's key: its modifiers in the Mac's order (⌃ ⌥ ⇧ ⌘), then the key. A key in
    /// upper case holds Shift, as AppKit reads it.
    @MainActor
    static func caps(of item: NSMenuItem) -> [String] {
        var flags = item.keyEquivalentModifierMask
        let key = item.keyEquivalent
        if key != key.lowercased() { flags.insert(.shift) }
        let modifiers: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return modifiers.filter { flags.contains($0.0) }.map(\.1) + [name(of: key)]
    }

    /// A key as its cap reads.
    static func name(of key: String) -> String {
        switch key {
        case "\r": return "Return"
        case "\t": return "Tab"
        case " ": return "Space"
        case "\u{1b}": return "Esc"
        case "\u{8}", "\u{7f}": return "⌫"
        case "\u{F700}": return "↑"
        case "\u{F701}": return "↓"
        case "\u{F702}": return "←"
        case "\u{F703}": return "→"
        default: return key.uppercased()
        }
    }
}

/// The page: its title, then a row for each key.
private struct ShortcutsPageView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsPane(model: model, title: SettingsPage.shortcuts.label) {
            ShortcutList(model: model, shortcuts: model.shortcuts)
        }
    }
}

/// Rows of keys (`flex h-10 items-center gap-4`, a line under each): what the key does, its caps at the right.
private struct ShortcutList: View {
    @ObservedObject var model: SettingsModel
    let shortcuts: [Shortcut]

    var body: some View {
        let tokens = model.tokens
        VStack(spacing: 0) {
            ForEach(shortcuts, id: \.title) { shortcut in
                HStack(spacing: SettingsMetrics.shortcutSpacing) {
                    Text(shortcut.title)
                        .font(tokens.ui(SettingsMetrics.labelFont))
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    KeyCaps(keys: shortcut.keys, tokens: tokens)
                }
                .frame(height: SettingsMetrics.shortcutHeight)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
                }
                .settingsRow(shortcut.row.id, model: model)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The web's `Keys`: each key in a cap, as the command bar draws them (`Theme.Bar`).
struct KeyCaps: View {
    let keys: [String]
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: Theme.Bar.keyGap) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: Theme.Bar.keySize))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .padding(.horizontal, Theme.Bar.keyPaddingX)
                    .frame(minWidth: Theme.Bar.keyMinWidth, minHeight: Theme.Bar.keyHeight, maxHeight: Theme.Bar.keyHeight)
                    .background(RoundedRectangle(cornerRadius: Theme.Bar.keyRadius).fill(Color(tokens.text, alpha: Theme.Bar.keyAlpha)))
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}
