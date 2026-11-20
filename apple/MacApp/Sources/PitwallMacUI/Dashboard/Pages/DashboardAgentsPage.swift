import SwiftUI

// Card A955. The Dashboard's page "Agents" (pages/agents.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.
// The web's page has no line of its own here (it is built there): these words say what its head says (agents.tsx).

extension DashboardPage {
    static let agents = DashboardPage(
        building: .agents, title: "Agents", glyph: "point.3.connected.trianglepath.dotted",
        words: "Every agent, who started whom, what each one does step by step, and the tools it may use.")
}
