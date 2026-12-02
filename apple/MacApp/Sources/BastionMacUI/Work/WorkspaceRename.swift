import AppKit
import BastionKit

// CONTRACTS-2.md 6.7. A workspace renamed from its row in the list or the
// Sidebar ("Rename…" of its right click), as a chat is from its tab
// (`DockRenameField`): a field over the row's name, Return keeps the new
// title, Escape the old one, a click somewhere else keeps the new one. An
// empty title gives the workspace back the title that its host made.

/// The identifier of "Rename…" in a workspace row's menu, for tests.
enum WorkspaceRenameID {
    static let item = NSUserInterfaceItemIdentifier("work.rename")
}

/// The field over the name of one workspace's row while its title is renamed. The list that holds it calls `place`
/// after each layout: the rows are made again when the host sends a change, and the field follows its row.
@MainActor
final class WorkspaceRenamer {
    /// The field's box starts this far before the row's name.
    static let lead: CGFloat = 4
    /// The field's height, about the row's name.
    static let height: CGFloat = 24
    /// Keeps a new title: the workspace and the text, trimmed. Empty: the host's title again.
    var onRename: ((String, String) -> Void)?
    private(set) var workspaceID: String?
    private(set) var field: DockRenameField?
    /// The identifier of the row's name label.
    private var nameID = ""

    /// Shows the field over the name of `workspaceID`'s row in `list`, in the name's font, with `title` selected.
    /// `nameID` is the identifier of the row's name label.
    func begin(_ workspaceID: String, title: String, nameID: String, in list: NSView) {
        end(commit: false)
        guard let name = Self.find(nameID, in: list) as? NSTextField else { return }
        let field = DockRenameField(
            text: title, tokens: Theme.style, font: name.font, inset: Self.lead - DockMetrics.renameTextInset, placeholder: "Workspace title")
        field.identifier = NSUserInterfaceItemIdentifier("work.rename.field")
        field.onEnd = { [weak self] commit in self?.end(commit: commit) }
        self.workspaceID = workspaceID
        self.field = field
        self.nameID = nameID
        place(in: list)
        guard self.field === field else { return }
        list.window?.makeFirstResponder(field.field)
        field.field.currentEditor()?.selectAll(nil)
    }

    /// The field over its row's name now. A row that went takes its field away, with the old title.
    func place(in list: NSView) {
        guard let field else { return }
        guard let name = Self.find(nameID, in: list), let row = name.superview, !row.isHiddenOrHasHiddenAncestor else {
            end(commit: false)
            return
        }
        let at = list.convert(name.frame, from: row)
        let right = list.convert(row.bounds, from: row).maxX - Self.lead
        if field.superview !== list { list.addSubview(field) }
        field.frame = NSRect(x: at.minX - Self.lead, y: (at.midY - Self.height / 2).rounded(), width: max(0, right - at.minX + Self.lead), height: Self.height)
        field.tokens = Theme.style
    }

    /// Takes the field away. `commit`: its text is the new title when it changed, an empty one too.
    func end(commit: Bool) {
        guard let workspaceID, let field else { return }
        self.workspaceID = nil
        self.field = nil
        let title = field.text
        field.detach()
        field.removeFromSuperview()
        if commit, title != field.start {
            onRename?(workspaceID, title)
        }
    }

    private static func find(_ id: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == id { return view }
        for child in view.subviews {
            if let hit = find(id, in: child) { return hit }
        }
        return nil
    }
}

/// The target of "Rename…": a menu keeps its targets weakly, so its item holds this one as `representedObject`.
@MainActor
final class WorkspaceRenamePick: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func pick(_ sender: NSMenuItem) {
        run()
    }

    /// "Rename…" at the top of `menu`, over the items that were there.
    static func add(to menu: NSMenu, run: @escaping @MainActor () -> Void) {
        let target = WorkspaceRenamePick(run)
        let item = NSMenuItem(title: "Rename…", action: #selector(WorkspaceRenamePick.pick(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.identifier = WorkspaceRenameID.item
        item.isEnabled = true
        menu.insertItem(item, at: 0)
        if menu.items.count > 1 { menu.insertItem(.separator(), at: 1) }
    }
}

extension DockWindowController {
    /// The fixture's window with "Rename…" picked on the selected workspace's row (`--rename-workspace`): its field
    /// open over the row's name, the title selected, in the list or the Sidebar of the layout in front.
    public func showRenameSample() {
        guard let selected = work?.selected, let panel = workShell?.view.list as? WorkPanelView else { return }
        root.layoutSubtreeIfNeeded()
        panel.beginRename(selected.workspace.workspaceID, title: selected.workspace.label)
    }
}
