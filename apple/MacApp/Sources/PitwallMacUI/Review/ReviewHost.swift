import AppKit

// Card A908. What a `ReviewController` needs of its window, so the review
// can live in design 15's shell (`FocusShellView`, one drawer at a time) or
// in the dock (`DockReviewHost`, a tab for each kind, several in front at
// once).

/// The window of the review: the state of the workspace in its header, the
/// bodies of its drawers, the peek, the editor and the sheets.
@MainActor
public protocol ReviewHost: AnyObject {
    /// Shows the state of the workspace (the counts, the pull request,
    /// "Behind", the port links), `width` points wide. `nil` removes it.
    func setHeaderRight(_ view: NSView?, width: CGFloat)
    /// The number of changed files, beside Changes. 0: none.
    var changesCount: Int { get set }
    /// The drawers that show now, each with a body of its own. Design 15:
    /// its one open drawer, if any.
    var shownDrawers: [DrawerKind] { get }
    /// Puts `view` into the body of the drawer `kind`. `nil`: that drawer
    /// went (or shows a body of its own, as the terminal does).
    func setDrawerBody(_ view: NSView?, of kind: DrawerKind)
    /// Shows the peek of a file. `nil` removes it.
    func setPeek(_ view: NSView?)
    /// Shows the editor of the file at `path` in the place of the chat.
    /// `nil` removes it.
    func setCover(_ view: NSView?, path: String?)
    /// Puts a sheet of the review over the whole window. `nil` removes it.
    func setSheet(_ view: NSView?)
    /// The window, for the keys of the peek and for the sheets.
    var window: NSWindow? { get }
}
