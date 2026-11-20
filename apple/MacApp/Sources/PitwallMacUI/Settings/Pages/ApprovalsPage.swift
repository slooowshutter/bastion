import SwiftUI

// Card A931. The Approvals page, the web's `ApprovalsSection` (v11-palette.tsx). Not built
// yet: the card of this page builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let approvals = SettingsPage(id: .approvals, label: "Approvals", glyph: .shieldCheck, category: "Approvals")
}
