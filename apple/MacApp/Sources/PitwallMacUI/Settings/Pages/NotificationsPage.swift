import SwiftUI

// Card A931. The Notifications page, the web's `Rows` of the section `notifications` (v11-palette.tsx). Not built
// yet: the card of this page builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let notifications = SettingsPage(id: .notifications, label: "Notifications", glyph: .bell, category: "Notifications")
}
