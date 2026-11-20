import SwiftUI

// Card A931. The Agents page, the web's `AgentsSection` (v11-palette.tsx). Not built
// yet: card A927 builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let agents = SettingsPage(id: .agents, label: "Agents", glyph: .bot, category: "Agents")
}
