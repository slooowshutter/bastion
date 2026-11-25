import PitwallKit
import SwiftUI

// Card A1602 (CONTRACTS-16.md 6.4). The Dashboard's page "Asks": every Build
// it, from a post of X or an idea, newest first: when, from what, the
// project, the agent, the note, the device, and what it became. The lead's
// stub: "This page is being built" until A1602 builds it.

extension DashboardPage {
    static let asks = DashboardPage(
        building: .asks, title: "Asks", glyph: "paperplane",
        words: "Every Build it, from a post of X or an idea, and what it became.")
}
