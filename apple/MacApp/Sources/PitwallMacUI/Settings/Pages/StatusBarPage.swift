import SwiftUI

// Card A931. The Status bar page, the web's `StatusBarSection` (v11-palette.tsx). Not built
// yet: the card of this page builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let statusBar = SettingsPage(id: .statusBar, label: "Status bar", glyph: .panelBottom, category: "Status bar")
}
