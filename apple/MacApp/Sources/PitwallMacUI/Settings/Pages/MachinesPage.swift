import SwiftUI

// Card A931. The Machines page, the web's `MachinesSection` (v11-palette.tsx). Not built
// yet: card A928 builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let machines = SettingsPage(id: .machines, label: "Machines", glyph: .laptop, category: "Machines")
}
