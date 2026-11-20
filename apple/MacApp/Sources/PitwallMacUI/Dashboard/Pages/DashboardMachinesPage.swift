import SwiftUI

// Card A955. The Dashboard's page "Machines" (pages/machines.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let machines = DashboardPage(
        building: .machines, title: "Machines", glyph: "desktopcomputer",
        words: "Your Macs: what runs on each one, how fast it answers and how much room it has left.")
}
