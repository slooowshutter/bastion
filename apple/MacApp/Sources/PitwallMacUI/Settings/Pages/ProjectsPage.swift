import SwiftUI

// Card A931. The Projects page, the web's `ProjectsSection` (v11-palette.tsx). Not built
// yet: card A927 builds it in this file, with the built `SettingsPage` init (as
// `ThemePage.swift` and `ShortcutsPage.swift` do), and the sidebar shows it.

extension SettingsPage {
    static let projects = SettingsPage(id: .projects, label: "Projects", glyph: .folderGit, category: "Project")
}
