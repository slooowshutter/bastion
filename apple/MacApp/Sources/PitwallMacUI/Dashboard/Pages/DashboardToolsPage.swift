import SwiftUI

// Card A955. The Dashboard's page "Tools" (pages/tools.tsx in the web), not built yet: the web's
// "This page is being built" with its words (pages/building.tsx). The card that
// builds it owns this file and puts its page here.

extension DashboardPage {
    static let tools = DashboardPage(
        building: .tools, title: "Tools", glyph: "wrench",
        words: "The tools your agents may use, the commands you always allow, and what each tool was used for.")
}
