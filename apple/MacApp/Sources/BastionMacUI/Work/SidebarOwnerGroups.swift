import AppKit
import BastionKit

/// Keep the host order, including empty groups. A menu retains the targets it was opened for.
struct SidebarOwnerGroups: Equatable {
    struct Member: Equatable {
        let projectID: String
        let groupID: String
        let archived: Bool
        let createdMs: UInt64
        let assignedGroupID: String
        let active: Bool
    }

    struct Creation: Equatable {
        let projectID: String?
        let workspaceID: String?
    }

    struct Look: Equatable {
        let projectID: String?
        let groupID: String
    }

    let hostID: String?
    let groups: [BNWorkspaceGroup]
    let members: [String: Member]
    private let projects: [String: UInt64]
    var creation: Creation?
    var look: Look?

    @MainActor init(hostID: String? = nil, work: WorkState = WorkState()) {
        self.hostID = hostID
        groups = work.workspaceGroups
        let visible = WorkController.withoutChief(work)
        projects = Dictionary(visible.projects.map { ($0.projectID, $0.createdMs) }, uniquingKeysWith: { first, _ in first })
        members = Dictionary(visible.workspaces.map { workspace in
            (workspace.workspaceID, Member(
                projectID: workspace.projectID, groupID: work.group(of: workspace)?.groupID ?? "",
                archived: WorkController.isArchived(workspace), createdMs: workspace.createdMs,
                assignedGroupID: workspace.groupID, active: workspace.state == .ready
                    && SidebarGroup.of(work.progress[workspace.workspaceID]?.stage) != .done))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The new group may arrive on the stream before the command answers.
    func permitsCreation(now: Self, projectID: String?, created: BNWorkspaceGroup? = nil) -> Bool {
        guard let creation, creation.projectID == projectID, hostID != nil, hostID == now.hostID,
              groups == now.groups || created.map({ groups + [$0] == now.groups }) == true else { return false }
        if let workspaceID = creation.workspaceID {
            guard let member = members[workspaceID], member.active, member == now.members[workspaceID],
                  projectID == nil || projectID == member.projectID else { return false }
            return projects[member.projectID] != nil && projects[member.projectID] == now.projects[member.projectID]
        }
        guard let projectID else { return true }
        return projects[projectID] != nil && projects[projectID] == now.projects[projectID]
    }

    func groupForLook(now: Self, projectID: String?) -> BNWorkspaceGroup? {
        guard let look, creation == nil, look.projectID == projectID, hostID != nil, hostID == now.hostID,
              !look.groupID.isEmpty else { return nil }
        if let projectID, projects[projectID] == nil || projects[projectID] != now.projects[projectID] { return nil }
        let matches = now.groups.filter { $0.groupID == look.groupID }
        return matches.count == 1 ? matches.first : nil
    }

    /// An upsert of a vanished group would recreate it. A reorder must still describe the entire host.
    func permits(_ command: BNCommand.OneOf_Body, now: Self, projectID: String? = nil) -> Bool {
        guard hostID != nil, hostID == now.hostID, groups == now.groups else { return false }
        if look != nil {
            guard case .upsertWorkspaceGroup(let request) = command,
                  var expected = groupForLook(now: now, projectID: projectID) else { return false }
            let changesIcon = expected.glyph != request.group.glyph
            let changesColor = expected.color != request.group.color
            guard changesIcon != changesColor else { return false }
            expected.glyph = request.group.glyph
            expected.color = request.group.color
            return expected == request.group
        }
        if creation != nil {
            guard case .upsertWorkspaceGroup(let request) = command,
                  !groups.contains(where: { $0.groupID == request.group.groupID }) else { return false }
            return permitsCreation(now: now, projectID: projectID)
        }
        if case .createWorkspace(let create) = command {
            return !create.groupID.isEmpty && groups.contains { $0.groupID == create.groupID }
        }
        if case .setWorkspaceGroup(let move) = command {
            guard let before = members[move.workspaceID], before == now.members[move.workspaceID] else { return false }
            return move.groupID.isEmpty || groups.contains { $0.groupID == move.groupID }
        }
        return true
    }

    static func matches(_ command: BNCommand.OneOf_Body, _ result: BNCommandResult.OneOf_Result) -> Bool {
        switch (command, result) {
        case (.setWorkspaceGroup(let move), .workspace(let workspace)):
            workspace.workspaceID == move.workspaceID && workspace.groupID == move.groupID
        case (.upsertWorkspaceGroup(let edit), .workspaceGroup(let group)):
            edit.group.groupID == group.groupID
        case (.removeWorkspaceGroup, .done), (.reorderWorkspaceGroups, .done):
            true
        default:
            false
        }
    }
}

let groupSymbols = [
    "trophy", "building.columns", "waveform", "gauge.with.needle", "camera.filters", "paperplane",
    "chevron.left.forwardslash.chevron.right", "terminal", "globe", "iphone", "cylinder.split.1x2", "cloud", "cpu",
    "brain.head.profile", "brain", "square.3.layers.3d", "shippingbox", "bolt", "flame", "leaf", "star", "heart",
    "music.note", "camera", "paintpalette", "gamecontroller", "dumbbell", "cart", "book", "map",
]

@MainActor
private extension BNWorkspaceGroup {
    var sidebarImage: NSImage? {
        let color = RGB(hex: color)?.color() ?? SidebarColors.soft
        let configuration = NSImage.SymbolConfiguration(pointSize: ProjectIconView.point, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = glyph.isEmpty ? nil : NSImage(systemSymbolName: glyph, accessibilityDescription: nil)
        return (image ?? NSImage(systemSymbolName: "folder", accessibilityDescription: nil))?.withSymbolConfiguration(configuration)
    }
}

@MainActor
extension SidebarView {
    func groupingMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, useOwner) in [(Quiet.on ? "Projects" : "Status", false), ("My groups", true)] {
            let item = DockMenuAction.item(title) { [weak self] in self?.byOwner = useOwner }
            item.state = byOwner == useOwner ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let create = DockMenuAction.item("New group…") { [weak self, owner, projectID] in
            self?.newOwnerGroup(in: owner, projectID: projectID)
        }
        create.isEnabled = !ownerBusy && owner.hostID != nil
        menu.addItem(create)
        return menu
    }

    func ownerHeading(_ group: BNWorkspaceGroup?, count: Int, open: Bool) -> SidebarOwnerHeading {
        let key = group?.groupID ?? ""
        let heading = SidebarOwnerHeading(
            name: group?.name ?? "No group", count: count, icon: group?.sidebarImage, id: key, open: open)
        heading.onClick = { [weak self, hostID] in
            guard let self, self.hostID == hostID, self.block("owner:" + key)?.isHidden == false else { return }
            self.foldOwner(key)
        }
        let action = open ? "Click to fold" : "Click to expand"
        heading.toolTip = "No group · " + action
        if let group {
            heading.dragSidebar = self
            heading.toolTip = group.name + " · " + action + ", drag to reorder, right-click for options"
            heading.contextMenu = { [weak self, owner] in self?.ownerMenu(group, in: owner) }
            heading.newWorkspaceMenu = { [weak self, owner] in
                guard let self, byOwner, !ownerBusy, owner.hostID == hostID, owner.groups == self.owner.groups else { return nil }
                return self.newWorkspaceMenu(in: group)
            }
        }
        return heading
    }

    func addGroupMenu(to menu: NSMenu, workspaceID: String, projectID: String?) {
        guard let member = owner.members[workspaceID], member.projectID == projectID else { return }
        let choices = NSMenu()
        choices.autoenablesItems = false
        func add(_ group: BNWorkspaceGroup?) {
            let target = group?.groupID ?? ""
            let item = DockMenuAction.item(group?.name ?? "No group") { [weak self, owner] in
                self?.moveWorkspace(workspaceID, to: target, in: owner)
            }
            item.image = group?.sidebarImage
            item.state = member.groupID == target ? .on : .off
            item.isEnabled = !ownerBusy && member.groupID != target
            choices.addItem(item)
        }
        if !owner.groups.isEmpty {
            for group in owner.groups { add(group) }
            add(nil)
            menu.addItem(withTitle: "Move to group", action: nil, keyEquivalent: "").submenu = choices
        }
        if member.active && (byOwner || !owner.groups.isEmpty) {
            let create = DockMenuAction.item("New group with it") { [weak self, owner, focus = self.projectID] in
                self?.newOwnerGroup(in: owner, projectID: focus, workspaceID: workspaceID)
            }
            create.isEnabled = !ownerBusy && owner.hostID != nil
            create.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            menu.addItem(create)
        }
    }

    func newOwnerGroup(in source: SidebarOwnerGroups, projectID: String?, workspaceID: String? = nil) {
        guard source.hostID == hostID, !ownerBusy, ownerForm == nil else { return }
        var source = source
        source.creation = .init(projectID: projectID, workspaceID: workspaceID)
        guard source.permitsCreation(now: owner, projectID: self.projectID) else {
            ownerError = "Groups or workspace changed. Open the menu again."
            return
        }
        edit(nil, in: source)
    }

    func moveWorkspace(_ id: String, to target: String, in source: SidebarOwnerGroups) {
        guard source.members[id]?.groupID != target else { return }
        sendGroup(.setWorkspaceGroup(.with {
            $0.workspaceID = id
            $0.groupID = target
        }), in: source)
    }

    private func ownerMenu(_ group: BNWorkspaceGroup, in source: SidebarOwnerGroups) -> NSMenu? {
        guard let index = source.groups.firstIndex(of: group), owner.hostID == source.hostID else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let create = menu.addItem(withTitle: "New workspace here", action: nil, keyEquivalent: "")
        create.submenu = newWorkspaceMenu(in: group)
        create.isEnabled = !ownerBusy && byOwner && owner.groups == source.groups
        menu.addItem(DockMenuAction.item("Rename…") { [weak self] in self?.edit(group, in: source) })
        let look = DockMenuAction.item("Icon and color…") { [weak self, projectID] in
            self?.showGroupLook(group, source: source, projectID: projectID)
        }
        look.image = group.sidebarImage
        look.isEnabled = byOwner && ownerForm == nil && owner.groups == source.groups
        menu.addItem(look)

        func choices(_ title: String, key: WritableKeyPath<BNWorkspaceGroup, String>, values: [(String, String)]) {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for (name, value) in [("Default", "")] + values {
                var changed = group
                changed[keyPath: key] = value
                let item = DockMenuAction.item(name) { [weak self] in
                    self?.saveGroup(changed, in: source)
                }
                item.image = changed.sidebarImage
                item.state = group[keyPath: key] == value ? .on : .off
                item.isEnabled = item.state != .on && !ownerBusy
                submenu.addItem(item)
            }
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
        }
        choices("Icon", key: \.glyph, values: SidebarGroupLook.icons)
        choices("Color", key: \.color, values: SidebarGroupLook.colors)
        if source.groups.count > 1 { menu.addItem(.separator()) }
        for (title, other) in [("Move up", index - 1), ("Move down", index + 1)] where source.groups.indices.contains(other) {
            menu.addItem(DockMenuAction.item(title) { [weak self] in
                var ids = source.groups.map(\.groupID)
                ids.swapAt(index, other)
                self?.sendGroup(.reorderWorkspaceGroups(.with { $0.groupIds = ids }), in: source)
            })
        }
        menu.addItem(.separator())
        let remove = DockMenuAction.item("Remove…") { [weak self] in self?.edit(group, in: source, removing: true) }
        menu.addItem(remove)
        if ownerBusy {
            for item in menu.items { item.isEnabled = false }
        } else {
            remove.attributedTitle = NSAttributedString(string: remove.title, attributes: [.foregroundColor: SidebarColors.red])
        }
        return menu
    }

    private func edit(_ group: BNWorkspaceGroup?, in source: SidebarOwnerGroups, removing: Bool = false) {
        guard source.hostID == hostID, !ownerBusy else { return }
        if group != nil, !removing, source.groups != owner.groups {
            ownerError = "Groups changed. Open the menu again."
            return
        }
        let previousGrouping = byOwner
        byOwner = true
        ownerError = nil
        let form = SidebarOwnerForm(group: group, removing: removing)
        if group == nil { form.creationSource = source }
        ownerForm = form
        form.cancel.onClick = { [weak self, weak form] in
            guard let self, let form, self.ownerForm === form else { return }
            self.ownerForm = nil
            self.ownerError = nil
            if group == nil { self.byOwner = previousGrouping }
        }
        form.accept.onClick = { [weak self, weak form] in
            guard let self, let form, self.ownerForm === form else { return }
            if removing, let group {
                self.sendGroup(.removeWorkspaceGroup(.with { $0.groupID = group.groupID }), in: source)
                return
            }
            let name = form.name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name == group?.name {
                form.cancel.onClick?()
                return
            }
            guard name.unicodeScalars.count <= Limits.workspaceGroupNameMax,
                  !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                self.ownerError = "Use 1–\(Limits.workspaceGroupNameMax) characters without control characters."
                return
            }
            var value = group ?? BNWorkspaceGroup.with { $0.groupID = BastionID.make() }
            value.name = name
            self.saveGroup(value, in: source)
        }
        if form.rename != nil {
            layoutSubtreeIfNeeded()
            form.scrollToVisible(form.bounds)
        }
        if !removing, let window, window.makeFirstResponder(form.name) { form.name.currentEditor()?.selectAll(nil) }
    }

    private func saveGroup(_ group: BNWorkspaceGroup, in source: SidebarOwnerGroups) {
        sendGroup(.upsertWorkspaceGroup(.with { $0.group = group }), in: source)
    }

    func sendGroup(_ command: BNCommand.OneOf_Body, in source: SidebarOwnerGroups) {
        guard source.hostID == hostID, !ownerBusy else { return }
        ownerForm = nil
        guard source.permits(command, now: owner, projectID: projectID) else {
            ownerError = "Groups changed. Open the menu again."
            return
        }
        if case .setWorkspaceGroup(let move) = command, let projectID,
           owner.members[move.workspaceID]?.projectID != projectID { return }
        ownerError = nil
        onOwnerChange?(source, command)
    }
}
