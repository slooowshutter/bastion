import AppKit
import BastionKit

/// One panel of the dock: what its tab shows, and the view that it holds.
/// The dock receives each panel once and never makes its view again: a tab
/// not in front keeps its view out of the window but alive, and a drop moves
/// the same view into its new group.
public struct DockPanel {
    public let id: String
    public var title: String
    /// A count or a host name, after the title.
    public var aside: String?
    /// A terminal: its title is monospaced.
    public var monospaced: Bool
    /// The work (chats, files) sits on the lit `work` color; the tools
    /// around it sit back on `frame`.
    public var isWork: Bool
    public let view: NSView
    /// Card A908. A line icon before the title: the file glyph of a file's tab.
    var glyph: DockGlyph?
    /// The editor's workspace-relative path. Only its last component fits on the tab.
    var filePath: String?
    var isProjectTab: Bool { id == DockProjectTab.id }
    /// Card A925. The state of a chat's agent, after the title (the web's
    /// `StateMark` on its `DockTab`). `nil` and `.idle`: no mark.
    var mark: AgentDot?

    public init(id: String, title: String, aside: String? = nil, monospaced: Bool = false, isWork: Bool = false, view: NSView) {
        self.id = id
        self.title = title
        self.aside = aside
        self.monospaced = monospaced
        self.isWork = isWork
        self.view = view
    }
}
