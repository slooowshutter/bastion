import AppKit
import BastionKit

/// A3175. Only the row where AppKit delivered mouseDown can finish a move.
/// The gesture stays in this Sidebar and never reads or writes a pasteboard.
@MainActor
final class SidebarWorkspacePress {
    let row: SidebarWorkspaceRow
    let owner: SidebarOwnerGroups
    let projectID: String?
    let start: CGPoint
    var dragging = false
    var escape: Any?

    init(row: SidebarWorkspaceRow, sidebar: SidebarView, start: CGPoint) {
        self.row = row
        owner = sidebar.owner
        projectID = sidebar.projectID
        self.start = start
    }
}

@MainActor
extension SidebarView {
    func canContinue(_ press: SidebarWorkspacePress) -> Bool {
        let item = press.row.item
        let id = item.row.id
        guard byOwner, !ownerBusy, ownerForm == nil, renamer.field == nil,
            let hostID, owner.hostID == hostID, owner == press.owner, projectID == press.projectID,
            let member = owner.members[id], member.projectID == item.projectID, !member.archived,
            !archived.contains(where: { $0.id == id }), moveStates[id] == nil,
            SidebarGroup.of(progress[id]?.stage) != .done,
            let window, press.row.window === window, !press.row.isHiddenOrHasHiddenAncestor,
            window.attachedSheet == nil, (window.contentView as? DockRootView)?.hasSheet != true
        else { return false }
        return sections.contains { section in
            section.projects.contains { project in
                project.id == member.projectID && project.rows.contains { $0.id == id && $0.status == .ready }
            }
        }
    }

    func beginWorkspacePress(_ row: SidebarWorkspaceRow, event: NSEvent) -> Bool {
        guard event.type == .leftMouseDown, event.window === window, row.isEnabled,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            !owner.groups.isEmpty, window?.contentView?.superview?.hitTest(event.locationInWindow) === row
        else { return false }
        let press = SidebarWorkspacePress(row: row, sidebar: self, start: event.locationInWindow)
        guard canContinue(press) else { return false }
        cancelWorkspacePress()
        workspacePress = press
        row.isPressed = true
        return true
    }

    func trackWorkspacePress(_ row: SidebarWorkspaceRow, event: NSEvent) {
        guard let press = workspacePress, press.row === row else { return }
        guard canContinue(press), event.window === window else { return cancelWorkspacePress() }
        if !press.dragging {
            let point = event.locationInWindow
            guard hypot(point.x - press.start.x, point.y - press.start.y) >= DockMetrics.dragThreshold else { return }
            press.dragging = true
            row.isPressed = false
            row.alphaValue = SidebarMetrics.draggedAlpha
            press.escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
                let cancelled = MainActor.assumeIsolated {
                    guard let self, key.window === self.window, key.keyCode == 53 else { return false }
                    self.cancelWorkspacePress()
                    return true
                }
                return cancelled ? nil : key
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        _ = showWorkspaceDrop(for: event, from: press.owner.members[row.item.row.id]?.groupID ?? "")
    }

    func endWorkspacePress(_ row: SidebarWorkspaceRow, event: NSEvent) {
        guard let press = workspacePress, press.row === row else { return }
        guard canContinue(press), event.window === window else { return cancelWorkspacePress() }
        let id = row.item.row.id
        if press.dragging {
            let target = showWorkspaceDrop(for: event, from: press.owner.members[id]?.groupID ?? "")
            cancelWorkspacePress()
            if let target { moveWorkspace(id, to: target, in: press.owner) }
        } else {
            cancelWorkspacePress()
            if window?.contentView?.superview?.hitTest(event.locationInWindow) === row { row.performClick(nil) }
        }
    }

    @objc func cancelWorkspacePress(_ note: Notification? = nil) {
        guard let press = workspacePress else { return }
        workspacePress = nil
        if let escape = press.escape { NSEvent.removeMonitor(escape) }
        press.row.isPressed = false
        press.row.alphaValue = 1
    }
}
