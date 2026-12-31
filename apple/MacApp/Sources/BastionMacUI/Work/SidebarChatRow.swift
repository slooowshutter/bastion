import AppKit
import BastionKit

// The quiet design's list (the owner's ask, 20 Dec 2026): every project, its workspaces under it, and the chats of a
// workspace under the workspace. A chat's row opens that chat in its workspace.

/// A chat of a workspace, as the Sidebar's list shows it.
struct SidebarChat: Equatable {
    let id: String
    let title: String
    let dot: AgentDot
}

/// A chat under its workspace: the state of its agent, then its title, quieter and smaller than the workspace's.
@MainActor
final class SidebarChatRow: SidebarButton {
    static var height: CGFloat { Quiet.on ? 30 : 26 }
    /// How far a chat stands in from its workspace.
    private static let indent: CGFloat = 16

    let workspaceID: String
    let chatID: String
    var lit: Bool {
        didSet {
            guard lit != oldValue else { return }
            setAccessibilitySelected(lit)
            changed(animated: false)
        }
    }
    private let icon: ProjectIconView
    private let nameField: NSTextField

    /// `lit`: its workspace is in front and shows this chat.
    init(chat: SidebarChat, workspaceID: String, lit: Bool) {
        self.workspaceID = workspaceID
        chatID = chat.id
        self.lit = lit
        let title = chat.title.isEmpty ? "New chat" : chat.title
        icon = ProjectIconView(projectID: nil, state: chat.dot, dotOnly: true)
        nameField = shellLabel(title, font: SidebarColors.font(SidebarMetrics.headingSize + 0.5), color: SidebarColors.mute)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.chat(workspaceID, chat.id))
        toolTip = title
        setAccessibilityLabel(chat.dot == .idle ? title : "\(title), \(chat.dot.label.lowercased())")
        if lit { setAccessibilitySelected(true) }
        [icon, nameField].forEach(addSubview)
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarChatRow is made in code")
    }

    override func changed(animated: Bool) {
        layer?.backgroundColor = (isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : nil)?.cgColor
        layer?.cornerRadius = SidebarColors.corner(Self.height)
        nameField.textColor = lit || isHovered ? SidebarColors.text : SidebarColors.mute
    }

    override func layout() {
        super.layout()
        let box = SidebarMetrics.iconBox
        icon.frame = NSRect(x: SidebarMetrics.workspaceInset + Self.indent, y: ((bounds.height - box) / 2).rounded(), width: box, height: box)
        let left = icon.frame.maxX + SidebarMetrics.rowInnerGap / 2
        let size = fittedSize(nameField)
        nameField.frame = NSRect(
            x: left, y: ((bounds.height - size.height) / 2).rounded(),
            width: max(0, min(size.width, bounds.width - SidebarMetrics.rowPaddingX - left)), height: size.height)
    }
}
