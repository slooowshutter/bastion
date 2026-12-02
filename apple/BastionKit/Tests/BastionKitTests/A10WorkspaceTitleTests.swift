import Foundation
import Testing

@testable import BastionKit

// CONTRACTS-2.md 6.7 (2 Dec 2026): what a person reads as the name of a
// workspace is its title, from the first message of its first chat or the
// owner's; its city name stays the branch.

@Test func a10_aWorkspaceReadsAsItsTitleElseItsCity() {
    var workspace = BNWorkspace()
    workspace.workspaceID = "w1"
    workspace.projectID = "p1"
    #expect(workspace.label == "New workspace")
    workspace.name = "seoul-2"
    workspace.branch = "marc/seoul-2"
    #expect(workspace.label == "seoul-2")
    workspace.title = "Fix Safari Blank Login Page"
    #expect(workspace.label == "Fix Safari Blank Login Page")

    var project = BNProject()
    project.projectID = "p1"
    project.name = "fitfight"
    var state = WorkState()
    state.projects = [project]
    state.workspaces = [workspace]
    let row = WorkspaceList.sections(state).flatMap(\.projects).flatMap(\.rows).first
    #expect(row?.name == "Fix Safari Blank Login Page")
    #expect(row?.branch == "marc/seoul-2", "the city stays the branch")
}
