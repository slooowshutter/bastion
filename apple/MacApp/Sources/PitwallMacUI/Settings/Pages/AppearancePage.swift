import SwiftUI

// Card A931. The Appearance page, the web's `Rows` of the section `appearance` (v11-palette.tsx). Not built
// yet: the card of this page builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let appearance = SettingsPage(id: .appearance, label: "Appearance", glyph: .palette, category: "Appearance")
}
