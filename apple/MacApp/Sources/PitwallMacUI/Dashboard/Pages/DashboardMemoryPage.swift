import SwiftUI

// Card A955. The Dashboard's page "Memory" (pages/memory.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let memory = DashboardPage(
        building: .memory, title: "Memory", glyph: "brain",
        words: "What your agents remember about you and your projects, and where each memory came from.")
}
