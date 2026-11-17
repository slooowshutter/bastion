import AppKit

// Card A907. What a `ChatController` needs of its window, so the chat can
// live in design 15's shell (`FocusShellView`) or in the dock
// (`DockChatHost`).

/// The window of a chat: where its pane, its tabs and its sheets go.
@MainActor
public protocol ChatHost: AnyObject {
    /// Shows the pane of the chat (its list and its composer). `nil`: no chat.
    func setChat(_ view: NSView?)
    /// Shows the chat tabs, `width` points wide when there is that much room. `nil` removes them.
    func setHeaderCenter(_ view: NSView?, width: CGFloat)
    /// Puts a sheet of the chat over the whole window. `nil` removes it.
    func setSheet(_ view: NSView?)
    /// The window, for the keys, the open panel and the alerts of the chat.
    var window: NSWindow? { get }
}
