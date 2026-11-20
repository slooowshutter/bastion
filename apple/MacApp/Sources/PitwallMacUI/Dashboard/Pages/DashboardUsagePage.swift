import SwiftUI

// Card A955. The Dashboard's page "Usage" (pages/usage.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let usage = DashboardPage(
        building: .usage, title: "Usage", glyph: "chart.bar",
        words: "What each Claude account has left in its windows, and where the tokens of the day went.")
}
