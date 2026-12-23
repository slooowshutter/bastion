import AppKit

// Part 22 (CONTRACTS-22.md 6.1), written by the lead. Home is a place, not a
// tab (testing-ui/app/variants/v11-home-mode.ts): while it is on, everything
// right of the Sidebar is Home. The Sidebar (card A2205) asks for it and the
// window (card A2206) shows it, through the responder chain, so neither file
// knows the other: a view calls `tryToPerform(_:with:)` with one of these
// selectors, which walks up to the window's controller.

/// What a view asks of its window about Home. `DockWindowController` answers (card A2206).
@MainActor
@objc protocol HomeActions {
    /// Shows Home on Overview, or brings it forward on Overview.
    func showHome(_ sender: Any?)
    /// Shows Home on the page "Needs you".
    func showNeedsYou(_ sender: Any?)
    /// Leaves Home, if it is on: the owner picked a workspace or the search. Nothing else changes.
    func leaveHome(_ sender: Any?)
}

/// The quiet design's own ask, apart from `HomeActions` so that what answers those three need not answer this one.
@MainActor
@objc protocol HomePageActions {
    /// Home's other pages as a menu beside `sender`, the Sidebar's row "More".
    func showHomePages(_ sender: Any?)
}

/// What the window tells its views about Home.
enum HomeEvents {
    /// Posted by the window after Home turns on or off, with the `NSWindow` as its object and `userInfo[onKey]` a
    /// `Bool`. The Sidebar lights its Home row and draws the selected workspace lighter while it is on.
    static let didChange = Notification.Name("bastion.home.didChange")
    static let onKey = "on"
    /// Posted by Home's page when the page in front changes, with the `NSWindow` as its object and `userInfo[pageKey]`
    /// a `DashboardPageFocus`. The quiet design's Sidebar lights Home, Needs you or More by it.
    static let pageDidChange = Notification.Name("bastion.home.pageDidChange")
    static let pageKey = "page"
}
