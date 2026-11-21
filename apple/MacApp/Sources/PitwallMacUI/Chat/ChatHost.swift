import AppKit

// Card A907. What a `ChatController` needs of its window: since card A920,
// the dock (`DockChatHost`), design 15's shell being gone. Card A924: a pane
// for each chat in front of a group, in place of one pane for all chats.

/// The window of a chat: where its panes, its tabs and its sheets go.
@MainActor
public protocol ChatHost: AnyObject {
    /// Card A924. Shows the pane of each chat of `panes` (by chat ID) in
    /// that chat's tab, and takes every pane given before and not now out
    /// of the window. The tab of the chat in front comes in front of its
    /// group when it is not; a tab that was closed opens beside the tab of
    /// the chat `near`.
    func setPanes(_ panes: [String: NSView], near: String?)
    /// Card A924. The chats whose tab is in front of a group on the screen,
    /// in the order of the window.
    var frontChats: [String] { get }
    /// Shows the chat tabs, `width` points wide when there is that much room. `nil` removes them.
    func setHeaderCenter(_ view: NSView?, width: CGFloat)
    /// Puts a sheet of the chat over the whole window. `nil` removes it.
    func setSheet(_ view: NSView?)
    /// The window, for the keys, the open panel and the alerts of the chat.
    var window: NSWindow? { get }
}
