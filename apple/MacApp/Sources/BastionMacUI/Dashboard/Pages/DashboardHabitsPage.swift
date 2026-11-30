import SwiftUI

// Card A955. The Dashboard's page "Habits" (pages/habits.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let habits = DashboardPage(
        building: .habits, title: "Habits", glyph: "repeat",
        words: "What your agents learned about the way you work, and the rules you gave them.")
}
