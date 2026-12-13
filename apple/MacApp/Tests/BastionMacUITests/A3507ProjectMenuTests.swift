import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3507_projectIDAndFaceArePublicButASelectionBelongsToOneMac() throws {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.hostID = "home"
    sidebar.sections = [OrganizationSection(id: "org", name: "One", projects: [
        ProjectSection(id: "shared", name: "App", isGit: true, rows: []),
    ])]
    var actions: [WorkspaceListAction] = []
    sidebar.onAction = { actions.append($0) }
    let menu = sidebar.newWorkspaceMenu()
    let item = try #require(menu.items.first)
    #expect(item.representedObject as? String == "shared")
    #expect(item.image?.size.width == SidebarMetrics.glyph)
    sidebar.hostID = "office"
    menu.performActionForItem(at: 0)
    #expect(actions.isEmpty)
    let fresh = sidebar.newWorkspaceMenu()
    fresh.performActionForItem(at: 0)
    #expect(actions == [.newWorkspace(projectID: "shared")])
    sidebar.sections = []
    fresh.performActionForItem(at: 0)
    #expect(actions == [.newWorkspace(projectID: "shared")])
}
