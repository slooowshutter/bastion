import AppKit
import BastionKit

/// The project gear is work in this window. The Settings window has its own project picker.
@MainActor final class DockProjectTab {
    nonisolated static let id = "project-settings"
    nonisolated static let help = "Settings of this project"

    struct Target: Equatable {
        let project: ProjectSettingsRef
        let workspaceID: String
        let created: UInt64
        let projectCreated: UInt64
        let connection: ObjectIdentifier
    }

    private weak var owner: DockWindowController?
    private let style: StyleModel
    private(set) lazy var content = DockProjectSettings()

    init(owner: DockWindowController, style: StyleModel) {
        self.owner = owner
        self.style = style
    }

    private var regularProject: WorkSelection? {
        guard let owner, owner.root.chiefHost == nil, let work = owner.work,
              let selected = work.selected, !selected.hostID.isEmpty,
              let project = selected.project, !project.projectID.isEmpty, !project.chief,
              selected.workspace.projectID == project.projectID, !selected.workspace.workspaceID.isEmpty,
              NeedsYouWorkState.counts(selected.workspace) else { return nil }
        return selected
    }

    var target: Target? {
        guard let selected = regularProject, let project = selected.project,
              let owner, let work = owner.work, let chat = owner.chat,
              work.currentHostID == selected.hostID, selected.workspace.state == .ready,
              work.isConnected(selected.hostID), chat.isReady(selected.hostID),
              let connection = work.connection(selected.hostID), chat.connection(selected.hostID) === connection,
              chat.selection() == selected else { return nil }
        return Target(project: ProjectSettingsRef(hostID: selected.hostID, projectID: project.projectID),
                      workspaceID: selected.workspace.workspaceID, created: selected.workspace.createdMs,
                      projectCreated: project.createdMs, connection: ObjectIdentifier(connection))
    }

    /// A pasted destination must already have an unambiguous live project when the row appears.
    func linkTarget(for link: DockProjectLink) -> Target? {
        guard let owner, owner.projectTab === self, !owner.home.isOn, !owner.chief.isOn,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
              let target, DockProjectSettings.available(link, work: owner.work, chat: owner.chat) else { return nil }
        return target
    }

    func follow(_ link: DockProjectLink, for expected: Target) {
        guard let owner, linkTarget(for: link) == expected, !owner.palette.isOpen, !owner.root.hasSheet,
              owner.window?.attachedSheet == nil else { return }
        let dock = owner.dock
        let panels = [Self.id] + DockReviewHost.kinds.map(DockReviewHost.panelID) + [DockAppHost.searchID]
        let destinations = panels.compactMap { dock.model.group(holding: $0) } + dock.model.groups
        if dock.model.group(holding: Self.id) != nil { dock.setGroup(holding: Self.id, visible: true) }
        guard let group = destinations.lazy.compactMap({ dock.groupView($0.id) }).first(where: {
            $0.window != nil && !$0.isHiddenOrHasHiddenAncestor
        }) else { return }
        show(expected, in: group)
        guard linkTarget(for: link) == expected, dock.model.group(holding: Self.id)?.active == Self.id,
              content.view.window === owner.window else { return }
        content.reveal(link)
    }

    private var panel: DockPanel {
        DockPanel(id: Self.id, title: "Project settings", view: content.view)
    }

    private var wasVisible = false

    func refresh(placementOnly: Bool = false) {
        guard let owner else { return }
        let visible = owner.dock.panel(Self.id)?.view.window != nil
        defer { wasVisible = visible }
        guard visible else {
            if wasVisible { content.endLink() }
            return
        }
        guard !placementOnly || !wasVisible else { return }
        content.refresh(work: owner.work, chat: owner.chat, style: style)
    }

    /// Register before the dock drops unknown tabs from a saved workspace.
    func enter(saved: DockLayout?) {
        guard let owner else { return }
        if wasVisible { content.endLink() }
        let included = saved?.panels.contains(Self.id) == true || AppearanceSettings.current.layout == .notion
        guard regularProject != nil, included else {
            owner.dock.forget(Self.id)
            return
        }
        owner.dock.register(panel)
    }

    func show(_ expected: Target, in group: DockGroupView) {
        guard target == expected, let owner, owner.projectTab === self,
              let window = owner.window, window === group.window, window.attachedSheet == nil,
              group.dock === owner.dock, owner.dock.groupView(group.group.id) === group,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.home.isOn, !owner.chief.isOn,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil else { return }
        let dock = owner.dock
        dock.register(panel)
        dock.setGroup(holding: Self.id, visible: true)
        dock.change(using: Self.id) { $0.add(Self.id, to: group.group.id) }
        refresh()
    }
}
