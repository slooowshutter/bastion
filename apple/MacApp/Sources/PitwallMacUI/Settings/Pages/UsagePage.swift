import SwiftUI

// Card A931. The Usage page, the web's `UsageSection` (its title is "Your usage") (v11-palette.tsx). Not built
// yet: card A928 builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let usage = SettingsPage(id: .usage, label: "Usage", glyph: .gauge, category: "Usage")
}
