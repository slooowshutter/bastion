import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A11: the rail and the full list of workspaces.

private func sections() -> [OrganizationSection] {
    [
        OrganizationSection(
            id: "o1", name: "Personal",
            projects: [
                ProjectSection(
                    id: "p1", name: "ide", isGit: true,
                    rows: [
                        WorkspaceRow(id: "w3", name: "lisbon", branch: "lisbon", status: .failed, detail: "Linking shared folders: git tracks data", portBase: 0),
                        WorkspaceRow(id: "w4", name: "New workspace", branch: "", status: .settingUp, detail: "Picking a name", portBase: 0),
                        WorkspaceRow(id: "w1", name: "caracas", branch: "caracas", status: .ready, detail: "", portBase: 41000),
                    ]),
                ProjectSection(id: "p2", name: "notes", isGit: false, rows: [WorkspaceRow(id: "w5", name: "notes", branch: "", status: .ready, detail: "", portBase: 0)]),
            ]),
        OrganizationSection(id: "o2", name: "Work", projects: [ProjectSection(id: "p3", name: "fitfight", isGit: true, rows: [])]),
    ]
}

@Test func a11_theRailHasOneDotForEachWorkspace() {
    let rail = RailBuilder.groups(sections(), selected: "w1")
    #expect(rail.count == 1, "an organization with no workspace has no group")
    let items = rail[0].items
    #expect(items.map(\.id) == ["w3", "w4", "w1", "w5"])
    #expect(items.map(\.label) == ["lisbon", "New workspace", "caracas", "notes"])
    #expect(items.map(\.selected) == [false, false, true, false])
    #expect(items.map(\.pulses) == [false, true, false, false])
    #expect(items[0].colorHex == RailBuilder.colorHex(.failed) && items[2].colorHex == RailBuilder.colorHex(.ready))
    let colors = Set(WorkspaceStatus.allCases.map(RailBuilder.colorHex))
    #expect(colors.count == 4)
    for hex in colors {
        #expect(hex.count == 7 && hex.hasPrefix("#") && NSColor(hexString: hex) != nil)
    }
    #expect(RailBuilder.groups([], selected: nil).isEmpty)
}

@MainActor @Test func a11_theListShowsEveryOrganizationProjectAndWorkspace() throws {
    let view = WorkspaceListView(sections: sections(), selectedWorkspaceID: "w1")
    _ = host(view, size: NSSize(width: 320, height: 700))
    let shown = labels(view)
    for expected in ["Personal", "Work", "ide", "notes", "fitfight", "lisbon", "caracas", "New workspace", "Picking a name", "Linking shared folders: git tracks data"] {
        #expect(shown.contains(expected), "\(expected) is not in the list: \(shown)")
    }
    #expect(findAll(view, prefix: "work.row.").filter { $0.identifier?.rawValue.hasPrefix("work.rowDetail") == false }.count == 4)
    // A plain folder gets no "new workspace" button. A git project does, also with no workspace yet.
    #expect(find(view, WorkID.newWorkspace("p1")) != nil && find(view, WorkID.newWorkspace("p3")) != nil)
    #expect(find(view, WorkID.newWorkspace("p2")) == nil)
    // Only a failed workspace can be tried again or discarded.
    #expect(find(view, WorkID.retry("w3")) != nil && find(view, WorkID.discard("w3")) != nil)
    #expect(find(view, WorkID.retry("w1")) == nil && find(view, WorkID.retry("w4")) == nil)

    let png = try Snapshotter.png(of: view, size: NSSize(width: 320, height: 700))
    try png.write(to: shotsDir.appendingPathComponent("a11-list.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
}

@MainActor @Test func a11_everyClickBecomesAnAction() {
    let view = WorkspaceListView(sections: sections(), selectedWorkspaceID: nil)
    _ = host(view, size: NSSize(width: 320, height: 700))
    var actions: [WorkspaceListAction] = []
    view.onAction = { actions.append($0) }
    for id in [WorkID.row("w1"), WorkID.newWorkspace("p1"), WorkID.addProject, WorkID.retry("w3"), WorkID.discard("w3"), WorkID.projectSettings("p1"), WorkID.organizationSettings("o2")] {
        #expect(press(view, id), "\(id) is not a control that can be clicked")
    }
    #expect(
        actions == [
            .select(workspaceID: "w1"), .newWorkspace(projectID: "p1"), .addProject, .retry(workspaceID: "w3"), .discard(workspaceID: "w3"), .projectSettings(projectID: "p1"),
            .organizationSettings(organizationID: "o2"),
        ])
}

@MainActor @Test func a11_newSectionsDrawTheListAgain() {
    let view = WorkspaceListView(sections: sections(), selectedWorkspaceID: nil)
    _ = host(view, size: NSSize(width: 320, height: 700))
    view.sections = [OrganizationSection(id: "o9", name: "Only", projects: [])]
    view.layoutSubtreeIfNeeded()
    let shown = labels(view)
    #expect(shown.contains("Only") && !shown.contains("Personal") && !shown.contains("caracas"))
    #expect(find(view, WorkID.addProject) != nil, "the button to add a project is always there")
}
