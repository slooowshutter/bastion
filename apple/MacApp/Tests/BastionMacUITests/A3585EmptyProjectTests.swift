import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3585_onlyAnEmptyFilteredProjectShowsItsOwnRepositoryLink() throws {
    let appearance = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    defer { AppearanceSettings.current = appearance }
    AppearanceSettings.current.layout = .notion
    let scene = try A905Scene(theme: "notion")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
    owner.attachDashboardSample()
    let model = try #require(owner.dashboard?.model)
    let work = try #require(owner.work)
    let sidebar = try #require((owner.workShell?.view.list as? WorkPanelView)?.sidebar)
    let selected = try #require(work.selected)
    var host = try #require(work.hosts().first { $0.chip.id == selected.hostID })
    let originalProject = try #require(selected.project)
    var project = originalProject
    project.projectID = BastionID.make()
    project.name = "Quiet"
    project.createdMs = 14
    host.work.projects.append(project)
    let updated = host
    work.hosts = { [updated] in [updated] }
    work.render()
    owner.root.layoutSubtreeIfNeeded()
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("emptyProject") == nil)
    sidebar.filterProject(originalProject.projectID, on: host.chip.id)
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("emptyProject") == nil)
    sidebar.filterProject(project.projectID, on: host.chip.id)
    sidebar.layoutSubtreeIfNeeded()
    let link = try #require(sidebar.block("emptyProject"))
    #expect(text(link, "sidebar.project.empty.title") == "No workspace in Quiet yet.")
    #expect(link.accessibilityLabel()?.contains("Add a repository") == true)
    #expect(link.frame.width <= sidebar.bounds.width)
    Attachment.record(try scene.png(), named: "a3585-empty.png")
    model.page = .needsYou
    link.performClick(nil)
    #expect(owner.home.isOn && model.page == .overview)
    #expect(model.titleProject == AgentsProject.ID(hostID: host.chip.id, projectID: project.projectID))
    #expect(sidebar.projectID == project.projectID && work.selected == selected)
    owner.home.leave()
    sidebar.byOwner = true
    sidebar.layoutSubtreeIfNeeded()
    let newLink = try #require(sidebar.block("emptyProject"))
    #expect(newLink !== link)
    link.performClick(nil)
    #expect(!owner.home.isOn)
    host.work.projects[host.work.projects.count - 1].createdMs += 1
    work.hosts = { [host] in [host] }
    newLink.performClick(nil)
    #expect(!owner.home.isOn && model.titleProject == nil)
    var archived = selected.workspace
    archived.workspaceID = BastionID.make()
    archived.projectID = project.projectID
    archived.state = .archived
    host.work.workspaces.append(archived)
    work.hosts = { [host] in [host] }
    work.render()
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.projectID == project.projectID && sidebar.block("emptyProject") == nil)
    sidebar.filterProject(nil, on: host.chip.id)
    newLink.performClick(nil)
    #expect(!owner.home.isOn && work.selected == selected)
}
