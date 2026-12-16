import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4263_addProjectBelongsToTheCurrentVisitEvenOnTheSameMac() throws {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.hostID = "home"
    var actions: [WorkspaceListAction] = []
    sidebar.onAction = { actions.append($0) }
    let empty = sidebar.newWorkspaceMenu()
    empty.performActionForItem(at: 0)
    #expect(actions == [.addProject])
    actions.removeAll()

    sidebar.sections = [.init(id: "org", name: "One", projects: [])]
    let oldOrganization = sidebar.newWorkspaceMenu()
    sidebar.sections = [.init(id: "replacement", name: "One", projects: [])]
    oldOrganization.performActionForItem(at: 0)

    let oldSelection = sidebar.newWorkspaceMenu()
    sidebar.selectedWorkspaceID = "elsewhere"
    sidebar.selectedWorkspaceID = nil
    oldSelection.performActionForItem(at: 0)

    let oldConnection = sidebar.newWorkspaceMenu()
    let connection = NSObject()
    sidebar.workspaceConnection = ObjectIdentifier(connection)
    oldConnection.performActionForItem(at: 0)

    let invalid = sidebar.newWorkspaceMenu()
    let item = try #require(invalid.items.first)
    item.representedObject = "other"
    invalid.performActionForItem(at: 0)
    item.representedObject = "home"
    invalid.removeItem(item)
    let unrelated = NSMenu()
    unrelated.addItem(item)
    unrelated.performActionForItem(at: 0)
    #expect(actions.isEmpty)

    let fresh = sidebar.newWorkspaceMenu()
    fresh.performActionForItem(at: 0)
    #expect(actions == [.addProject])
}
