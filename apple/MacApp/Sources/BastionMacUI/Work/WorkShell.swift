import AppKit

// Card A910. What a `WorkController` needs of its window: where the work
// (the list of workspaces, the bar of a workspace that is not ready, and
// the sheets of the projects) goes. Since card A920 that is the dock
// (`DockWorkShell`), design 15's shell being gone. `WorkHost` is taken: it
// is what the controller knows about one host.

/// The window of the work: where its bar, its list and its sheets go.
@MainActor
public protocol WorkShell: AnyObject {
    /// Shows the bar of the selected workspace, `height` points high. `nil` removes it.
    func setBar(_ view: NSView?, height: CGFloat)
    /// Shows the full list of workspaces, `width` points wide where the
    /// window gives it its own room. `nil` removes it.
    func setPanel(_ view: NSView?, width: CGFloat)
    /// Puts a sheet of the work over the whole window. `nil` removes it.
    func setSheet(_ view: NSView?)
    /// The window, for the keys of the sheets.
    var window: NSWindow? { get }
}
