import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3714_fullWidthProjectIsFirstAndOnlyTheNameAndIconAreClickable() throws {
    let saved = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = saved }
    for layout in [PageLayout.classic, .notion] {
        AppearanceSettings.current.layout = layout
        let scene = try A905Scene(theme: layout == .classic ? "graphite" : "notion")
        defer { scene.finish() }
        let owner = scene.controller
        owner.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
        owner.attachDashboardSample()
        let root = owner.root
        let button = root.projectButton
        let work = try #require(owner.work)
        let current = try #require(work.selected)
        let project = try #require(current.project)
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        root.layoutSubtreeIfNeeded()
        try #require(!button.isHidden && button.leadingWidth > 0)
        #expect(button.frame.minX == DockMetrics.titleLead)
        #expect(root.detailRect == button.frame)
        #expect(button.frame.maxX < DockMetrics.titleLead + button.leadingWidth)
        #expect(button.toolTip == "\(project.name): its repositories and tools")
        #expect(button.accessibilityLabel()?.contains(project.name) == true)
        let slash = CGPoint(x: button.frame.maxX + DockMetrics.branchSpacing, y: button.frame.midY)
        #expect(root.hitTest(root.convert(slash, to: root.superview)) !== button)
        #expect(root.titleTextEnd <= root.commandCenter.frame.minX)
        Attachment.record(try scene.png(), named: "a3714-\(layout.rawValue)-wide.png")
        try #require(button.accessibilityPerformPress())
        #expect(owner.dashboard?.model.titleProject == AgentsProject.ID(hostID: current.hostID, projectID: project.projectID))
        owner.home.leave()
        scene.window.setContentSize(NSSize(width: 720, height: 720))
        root.layoutSubtreeIfNeeded()
        #expect(button.isHidden && button.leadingWidth == 0)
        #expect(!button.accessibilityPerformPress() && work.selected == current)
        Attachment.record(try scene.png(), named: "a3714-\(layout.rawValue)-narrow.png")
    }
}

@MainActor @Test func a3714_projectWithoutPortStillLinksAndCannotLeaveAStaleHitTarget() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    let root = owner.root
    let work = try #require(owner.work)
    let selected = try #require(work.selected)
    var host = try #require(work.hosts().first { $0.chip.id == selected.hostID })
    host.chip.id = "host-no-port"
    host.work.chats = []
    let index = try #require(host.work.workspaces.firstIndex { $0.workspaceID == selected.workspace.workspaceID })
    host.work.workspaces[index].portBase = 0
    work.hosts = { [host] in [host] }
    work.show(workspaceID: selected.workspace.workspaceID, onHost: host.chip.id)
    scene.window.setContentSize(NSSize(width: 1800, height: 720))
    root.layoutSubtreeIfNeeded()
    #expect(root.projectButton.project?.port == "")
    #expect(root.projectButton.leadingWidth > 0)
    root.show(title: "Detached", branch: "main", detail: "No active project")
    root.layoutSubtreeIfNeeded()
    #expect(root.projectButton.isHidden && root.projectButton.leadingWidth == 0)
    #expect(!root.projectButton.accessibilityPerformPress())
}
