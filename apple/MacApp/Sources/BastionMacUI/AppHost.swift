import AppKit

// Card A911. What an `AppModel` needs of its window: since card A920 the
// dock (`DockAppHost`), design 15's shell being gone. The window of the app
// is also the window of its work, its chat and its review: the three seams
// of cards A907, A908 and A910.

/// The window of the app: what it shows from a `ShellModel` (the title,
/// the terminals, the drawer asked for), the person's actions on it, and
/// one sheet over all of it.
@MainActor
public protocol AppHost: ChatHost, ReviewHost, WorkShell {
    /// What the window shows. A new value draws it again.
    var model: ShellModel { get set }
    /// Puts the view of the selected terminal on the screen. `nil`: none.
    func setTerminalView(_ view: NSView?)
    /// Called for each thing the person does in the window.
    var onAction: (@MainActor (ShellAction) -> Void)? { get set }
    /// A click on the host chip, with the chip.
    var onHostChip: (@MainActor (NSView) -> Void)? { get set }
    /// The chats that wait for the owner (CONTRACTS-6.md section 8). 0: none.
    var unreadCount: Int { get set }
    /// The sheet over the window now (`setSheet`). `nil`: none.
    var shownSheet: NSView? { get }
}
