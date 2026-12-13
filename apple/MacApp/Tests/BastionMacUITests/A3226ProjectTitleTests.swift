import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3226_projectFromTitleKeepsSidebarSelectionAndReturnsToTheSameWorkspace() throws {
    let appearance = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = appearance }
    for layout in [PageLayout.classic, .notion] {
        AppearanceSettings.current.layout = layout
        let scene = try A905Scene(theme: layout == .classic ? "graphite" : "notion")
        defer { scene.finish() }
        let owner = scene.controller
        let defaults = MemoryDefaults()
        owner.attach(DashboardController(style: scene.style, defaults: defaults))
        owner.attachDashboardSample()
        let model = try #require(owner.dashboard?.model)
        let work = try #require(owner.work)
        let root = owner.root
        let button = root.projectButton
        let sidebar = try #require((owner.workShell?.view.list as? WorkPanelView)?.sidebar)
        let selected = try #require(work.selected)
        let project = try #require(selected.project)
        let other = sidebar.sections.flatMap(\.projects).first { $0.id != project.projectID }
        if layout == .notion {
            let id = try #require(other?.id)
            sidebar.filterProject(id, on: sidebar.hostID)
            #expect(sidebar.projectID == id)
        }
        let filter = sidebar.projectID
        let expected = AgentsProject.ID(hostID: selected.hostID, projectID: project.projectID)
        model.page = .needsYou
        root.layoutSubtreeIfNeeded()
        try #require(!button.isHidden && button.project?.id == expected)
        #expect(button.accessibilityLabel()?.contains(project.name) == true)
        #expect(button.project?.port == ":41010" && root.accessibilityHelp()?.contains(root.detail) == true)
        let point = root.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: root.superview)
        #expect(root.hitTest(point) === button)
        #expect(button.frame.maxX < root.titleTextEnd && button.frame.minX == root.detailRect?.minX)
        Attachment.record(try scene.png(), named: "a3226-\(layout.rawValue)-title.png")
        if layout == .classic { button.performClick(nil) } else { #expect(button.accessibilityPerformPress()) }
        root.layoutSubtreeIfNeeded()
        #expect(owner.home.isOn && root.isHome && button.isHidden)
        #expect(model.page == .overview && model.titleProject == expected)
        #expect(defaults.string(forKey: DashboardModel.pageKey) == DashboardPageID.needsYou.rawValue)
        #expect(model.layout() == layout && sidebar.projectID == filter && work.selected == selected)
        #expect(!button.accessibilityPerformPress())
        Attachment.record(try scene.png(), named: "a3226-\(layout.rawValue)-project.png")
        owner.home.leave()
        #expect(model.titleProject == nil && !button.isHidden)
        #expect(work.selected == selected && sidebar.projectID == filter)
        owner.showHome(nil)
        #expect(model.titleProject == nil && model.page == .overview && model.layout() == layout)
        Attachment.record(try scene.png(), named: "a3226-\(layout.rawValue)-overview.png")
        owner.home.leave()
    }
}

@MainActor @Test func a3226_equalNamesAndIDsUseTheCurrentHostAndRejectStaleOrMissingProjects() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    let model = try #require(owner.dashboard?.model)
    let work = try #require(owner.work)
    let previous = try #require(work.selected)
    let original = try #require(work.hosts().first { $0.chip.id == previous.hostID })
    let id = previous.workspace.projectID
    var other = original
    other.chip.id = "another-host"
    other.work.chats = []
    let button = owner.root.projectButton
    owner.root.layoutSubtreeIfNeeded()
    try #require(!button.isHidden)
    work.hosts = { [other] in [other] }
    #expect(!button.accessibilityPerformPress() && !owner.home.isOn)
    work.hosts = { [other] in [original, other] }
    work.show(workspaceID: previous.workspace.workspaceID, onHost: other.chip.id)
    owner.root.layoutSubtreeIfNeeded()
    #expect(button.accessibilityPerformPress())
    #expect(model.titleProject == AgentsProject.ID(hostID: other.chip.id, projectID: id))
    let homeWork = try #require(NeedsYouWork.of(model))
    let rows = HomeOverviewData.workspaces(hosts: homeWork.source.hosts(), agents: [], ports: { _, _ in [] })
    let row = try #require(rows.first { $0.hostID == other.chip.id && $0.workspaceID == previous.workspace.workspaceID })
    row.open(on: model, with: homeWork, fromProject: true)
    #expect(!owner.home.isOn && model.titleProject == nil && work.selected?.hostID == other.chip.id)
    other.work.projects.removeAll { $0.projectID == id }
    work.hosts = { [other] in [original, other] }
    #expect(!button.accessibilityPerformPress() && !owner.home.isOn)
    owner.workShell?.render()
    owner.root.layoutSubtreeIfNeeded()
    #expect(button.project == nil && button.isHidden && owner.root.detail == ":41010")
}

@MainActor @Test func a3226_narrowTitlesChiefEditorsAndOverlaysCannotOpenAProject() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    let root = owner.root
    let button = root.projectButton
    root.layoutSubtreeIfNeeded()
    try #require(!button.isHidden)
    let sheet = NSView(frame: root.bounds)
    root.addSubview(sheet)
    #expect(!button.accessibilityPerformPress())
    sheet.removeFromSuperview()
    owner.openPalette(animated: false)
    #expect(!button.accessibilityPerformPress() && owner.palette.isOpen)
    owner.palette.close()
    let panel = try #require(owner.dock.model.panels.first { $0.hasPrefix("chat:") })
    owner.dock.beginRename(panel)
    try #require(owner.dock.renaming == panel)
    #expect(!button.accessibilityPerformPress())
    owner.dock.endRename(commit: false)
    let field = NSTextField()
    root.addSubview(field)
    try #require(scene.window.makeFirstResponder(field))
    #expect(!button.accessibilityPerformPress())
    scene.window.makeFirstResponder(nil)
    field.removeFromSuperview()
    root.chiefHost = "Mac"
    root.layoutSubtreeIfNeeded()
    #expect(button.isHidden && !button.accessibilityPerformPress())
    root.chiefHost = nil
    scene.window.setContentSize(NSSize(width: 720, height: 720))
    root.layoutSubtreeIfNeeded()
    #expect(button.isHidden && button.frame == .zero && root.detailRect == nil)
    #expect(root.accessibilityHelp()?.contains(root.detail) == true)
    #expect(!owner.home.isOn)
}
