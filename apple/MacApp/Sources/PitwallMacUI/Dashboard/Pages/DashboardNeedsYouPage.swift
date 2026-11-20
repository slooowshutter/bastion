import SwiftUI

// Card A955. The Dashboard's page "Needs you" (pages/needs-you.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let needsYou = DashboardPage(
        building: .needsYou, title: "Needs you", glyph: "tray",
        words: "Every question, approval and failure that waits for you, in one list you can answer from.")
}
