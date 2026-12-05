import SwiftUI

// The main places of the phone: Workspaces (a chat, or the Dashboard), Needs you and Ideas. The tab bar of card
// A1001 that showed them is gone since the Drawer design (1 Dec 2026): the drawer opens each place
// (`PhoneDrawer`).

/// The main screens of the phone.
enum PhoneTab: String, CaseIterable, Sendable {
    case workspaces
    case needsYou
    case ideas

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .needsYou: "Needs you"
        case .ideas: "Ideas"
        }
    }

    func symbol(selected: Bool) -> String {
        switch self {
        case .workspaces: selected ? "rectangle.stack.fill" : "rectangle.stack"
        case .needsYou: selected ? "hand.raised.fill" : "hand.raised"
        case .ideas: selected ? "lightbulb.fill" : "lightbulb"
        }
    }
}

extension View {
    /// Kept for the screens and the tests that still name a place: the drawer replaced the tab bar, so this adds
    /// nothing.
    func phoneTabBar(
        _ tab: PhoneTab, talking: Bool = false, needsYou: Int = 0, select: @escaping @MainActor @Sendable (PhoneTab) -> Void = { _ in }
    ) -> some View {
        self
    }
}
