import AppKit

// Card A908. What a `ReviewController` needs of its window. Design 15's
// shell showed one drawer at a time; since card A920 the one window is the
// dock (`DockReviewHost`, a tab for each kind, several in front at once).

/// The window of the review: the state of the workspace in its header, the
/// bodies of its drawers, the editor and the sheets.
@MainActor
public protocol ReviewHost: AnyObject {
    /// Shows the state of the workspace (the counts, the pull request,
    /// "Behind", the port links), `width` points wide. `nil` removes it.
    func setHeaderRight(_ view: NSView?, width: CGFloat)
    /// The number of changed files, beside Changes. 0: none.
    var changesCount: Int { get set }
    /// The drawers that show now, each with a body of its own.
    var shownDrawers: [DrawerKind] { get }
    /// Puts `view` into the body of the drawer `kind`. `nil`: that drawer
    /// went (or shows a body of its own, as the terminal does).
    func setDrawerBody(_ view: NSView?, of kind: DrawerKind)
    /// Brings the editor that `setCover` shows forward: its file was
    /// opened again. Card A920: in place of design 15's peek of a file.
    func showCover()
    /// Shows the editor of the file at `path` in the place of the chat.
    /// `nil` removes it.
    func setCover(_ view: NSView?, path: String?)
    /// Puts a sheet of the review over the whole window. `nil` removes it.
    func setSheet(_ view: NSView?)
    /// The window, for the sheets.
    var window: NSWindow? { get }
}
