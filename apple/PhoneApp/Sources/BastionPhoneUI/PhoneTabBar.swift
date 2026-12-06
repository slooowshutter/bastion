import SwiftUI

// The main places of the phone: Workspaces (a chat, or the Dashboard), Chief, Needs you and Ideas. The tab bar of
// card A1001 that showed them is gone since the Drawer design (1 Dec 2026): the drawer opens each place
// (`PhoneDrawer`).

/// The main screens of the phone.
enum PhoneTab: String, CaseIterable, Sendable {
    case workspaces
    case needsYou
    case ideas
    /// Card A3000 (CONTRACTS-30.md 11.1): Chief's threads, the row of the drawer under the Dashboard. Card A3011
    /// builds its screen.
    case chief

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .needsYou: "Needs you"
        case .ideas: "Ideas"
        case .chief: "Chief"
        }
    }

    /// The SF Symbol of the place. Chief has its own mark (`ChiefMark`): the
    /// drawer draws that, and this symbol only where a mark cannot go.
    func symbol(selected: Bool) -> String {
        switch self {
        case .workspaces: selected ? "rectangle.stack.fill" : "rectangle.stack"
        case .needsYou: selected ? "hand.raised.fill" : "hand.raised"
        case .ideas: selected ? "lightbulb.fill" : "lightbulb"
        case .chief: selected ? "square.grid.3x3.fill" : "square.grid.3x3"
        }
    }
}

extension View {
    /// Kept for the screens and the tests that still name a place: the drawer replaced the tab bar, so this adds
    /// nothing.
    func phoneTabBar(
        _ tab: PhoneTab, talking: Bool = false, needsYou: Int = 0, chiefWorking: Bool = false,
        select: @escaping @MainActor @Sendable (PhoneTab) -> Void = { _ in }
    ) -> some View {
        self
    }
}
