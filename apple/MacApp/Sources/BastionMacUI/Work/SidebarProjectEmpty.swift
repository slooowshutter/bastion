import AppKit
import BastionKit

@MainActor
final class SidebarProjectEmpty: SidebarButton {
    private typealias M = SidebarMetrics
    private let titleField: NSTextField
    private let link = shellLabel("Add a repository", font: SidebarColors.font(M.headingSize, .medium), color: Theme.style.accent.color())

    init(project: String) {
        let words = "No workspace in \(project) yet."
        titleField = shellLabel(words, font: SidebarColors.font(M.headingSize), color: SidebarColors.soft)
        super.init()
        identifier = NSUserInterfaceItemIdentifier("sidebar.project.empty")
        setAccessibilityLabel(words + " Add a repository")
        setAccessibilityHelp("Open Projects in Home")
        toolTip = words + " Open Projects in Home."
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.identifier = NSUserInterfaceItemIdentifier("sidebar.project.empty.title")
        addSubview(titleField)
        addSubview(link)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func changed(animated: Bool) {
        layer?.backgroundColor = (isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : .clear).cgColor
        layer?.cornerRadius = SidebarColors.corner(M.rowHeight)
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 2 * M.rowPaddingX)
        for (index, label) in [titleField, link].enumerated() {
            let height = fittedSize(label).height
            label.frame = NSRect(x: M.rowPaddingX, y: CGFloat(index) * M.headingHeight + (M.headingHeight - height) / 2,
                                 width: width, height: height)
        }
    }
}

extension SidebarView {
    func emptyProjectLink(_ project: ProjectSection) -> SidebarProjectEmpty? {
        guard let hostID, !hostID.isEmpty, !project.id.isEmpty, project.rows.isEmpty,
              let owner = window?.windowController as? DockWindowController, let dashboard = owner.dashboard,
              let work = NeedsYouWork.of(dashboard.model), let current = emptyProject(hostID, project.id, in: work),
              !current.name.isEmpty, project.name == current.name else { return nil }

        let button = SidebarProjectEmpty(project: current.name)
        button.onClick = { [weak self, weak button, weak owner, weak dashboard] in
            guard let self, let owner, let dashboard, owner.dashboard === dashboard,
                  let button, button.superview != nil, !button.isHiddenOrHasHiddenAncestor,
                  self.window?.windowController === owner, self.hostID == hostID, self.projectID == current.projectID,
                  self.ownerForm == nil, !self.ownerBusy, self.workspacePress == nil, self.renamer.field == nil,
                  owner.root.chiefHost == nil, !owner.chief.isOn, !owner.palette.isOpen, !owner.root.hasSheet,
                  self.window?.attachedSheet == nil, owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
                  (self.window?.firstResponder as? NSTextView)?.isFieldEditor != true,
                  let work = NeedsYouWork.of(dashboard.model), self.emptyProject(hostID, current.projectID, in: work) == current else { return }
            owner.showProjectInHome(.init(hostID: hostID, projectID: current.projectID))
        }
        return button
    }

    private func emptyProject(_ host: String, _ id: String, in work: NeedsYouWork) -> BNProject? {
        let matches = work.source.hosts().filter { $0.chip.id == host }
        guard matches.count == 1, let state = matches.first?.work, !state.workspaces.contains(where: { $0.projectID == id }),
              !HomeProjectSummary.unavailable(host: host, machines: work.source.machines()) else { return nil }
        let projects = state.projects.filter { $0.projectID == id }
        guard projects.count == 1, let project = projects.first, !project.chief else { return nil }
        return project
    }
}
