import SwiftUI

// Card A931. The Editor page, the web's `Rows` of the section `editor` (v11-palette.tsx). Not built
// yet: the card of this page builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let editor = SettingsPage(id: .editor, label: "Editor", glyph: .code, category: "Editor")
}
