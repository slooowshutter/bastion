import AppKit

// Part 21 (CONTRACTS-21.md 6.1), written by the lead. Home is a place, not a
// tab (testing-ui/app/variants/v11-home-mode.ts): while it is on, everything
// right of the Sidebar is Home. The Sidebar (card A2105) asks for it and the
// window (card A2106) shows it, through the responder chain, so neither file
// knows the other: a view calls `tryToPerform(_:with:)` with one of these
// selectors, which walks up to the window's controller.

/// What a view asks of its window about Home. `DockWindowController` answers (card A2106).
@MainActor
@objc protocol HomeActions {
    /// Shows Home on Overview, or brings it forward on Overview.
    func showHome(_ sender: Any?)
    /// Shows Home on the page "Needs you".
    func showNeedsYou(_ sender: Any?)
    /// Leaves Home, if it is on: the owner picked a workspace or the search. Nothing else changes.
    func leaveHome(_ sender: Any?)
}

/// What the window tells its views about Home.
enum HomeEvents {
    /// Posted by the window after Home turns on or off, with the `NSWindow` as its object and `userInfo[onKey]` a
    /// `Bool`. The Sidebar lights its Home row and draws the selected workspace lighter while it is on.
    static let didChange = Notification.Name("pitwall.home.didChange")
    static let onKey = "on"
}
