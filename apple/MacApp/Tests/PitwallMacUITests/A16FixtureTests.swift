import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A16: the fixture mode with the sample data of part 2, and
// where the panel, the bar and a sheet sit in the window. Card A920: the
// window is the dock (`FixtureDock`), whose list is always open in its tab.
// The screenshots go to `.build/shots/a16-*.png` for the review.

@MainActor
private func shot(_ window: FixtureDock, _ name: String) throws -> Data {
    let png = try Snapshotter.png(of: window.root, size: Theme.Metric.referenceSize)
    try png.write(to: shotsDir.appendingPathComponent("a16-\(name).png"))
    return png
}

@Test func a16_theSampleDataHasTwoOrganizationsThreeProjectsAndFiveWorkspaces() {
    let sections = WorkspaceList.sections(Fixture.workState())
    #expect(sections.map(\.name) == ["Personal", "Fitfight"])
    #expect(sections.flatMap(\.projects).map(\.name).sorted() == ["fitfight", "ide", "notes"])
    let rows = sections.flatMap(\.projects).flatMap(\.rows)
    #expect(rows.count == 5)
    #expect(Set(rows.map(\.status)) == [.failed, .settingUp, .ready])
}

@MainActor @Test func a16_theFixtureShowsTheWorkspacesInTheRail() throws {
    let window = try FixtureDock.work()
    let model = window.shown
    // Card A921: the list in place of design 15's rail (`ShellModel.rail`).
    #expect(window.work.sections.map { $0.projects.flatMap(\.rows).count } == [2, 3], "the workspaces of each organization")
    #expect(window.work.selectedWorkspaceID == Fixture.workspaceID)
    #expect(model.title == "caracas" && model.subtitle == "fitfight · marc/caracas · port 41010" && model.headerHostID == Fixture.workHostID)
    #expect(find(window.root, WorkShellID.panel) != nil && find(window.root, WorkShellID.sheet) == nil, "the list in its tab, no sheet")
    let png = try shot(window, "rail")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.001)

    // A click on another workspace selects it. The one that failed has a bar.
    #expect(press(window.root, WorkID.row("w-osaka")))
    window.root.layoutSubtreeIfNeeded()
    #expect(window.shown.title == "osaka")
    #expect(text(window.root, WorkspaceBarID.text) == "Failed at linking shared folders: git tracks data/cache")
    #expect(find(window.root, WorkspaceBarID.retry) != nil && find(window.root, WorkspaceBarID.discard) != nil)
    _ = try shot(window, "bar")

    // "Discard" asks inside the window.
    #expect(press(window.root, WorkspaceBarID.discard))
    let question = try #require(find(window.root, WorkShellID.discardText))
    let png2 = try shot(window, "discard")
    let frame = topFrame(try #require(question.superview), in: window.root)
    #expect(abs(frame.midX - Theme.Metric.referenceSize.width / 2) <= 1 && abs(frame.midY - Theme.Metric.referenceSize.height / 2) <= 1, "the question is in the middle")
    #expect(close(Snapshotter.color(in: png2, at: NSPoint(x: frame.midX, y: frame.minY + 6)), Theme.Color.surface))
    #expect(press(window.root, WorkShellID.discardCancel))
    #expect(find(window.root, WorkShellID.sheet) == nil)

    // The setting up one says its step.
    #expect(press(window.root, WorkID.row("w-lisbon")))
    #expect(text(window.root, WorkspaceBarID.text) == "Setting up: Copying files")
    #expect(find(window.root, WorkspaceBarID.retry) == nil)
}

@MainActor @Test func a16_eachPanelOfTheFixtureDraws() throws {
    let size = Theme.Metric.referenceSize
    // The color of a point of the list with no sheet over it.
    var bare: NSColor?
    for panel in FixtureDock.Panel.allCases {
        let window = try FixtureDock.work(panel: panel)
        let png = try shot(window, panel.rawValue)
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01, "\(panel): the window shows something")

        // The list, in its tab, with the chips of the two hosts.
        let list = try #require(find(window.root, WorkShellID.panel), "\(panel): the list is open")
        let frame = topFrame(list, in: window.root)
        #expect(findAll(list, prefix: "work.host.").count == 2)
        #expect(findAll(list, prefix: "work.row.").count == 5)

        guard panel != .list else {
            #expect(find(window.root, WorkShellID.sheet) == nil)
            bare = Snapshotter.color(in: png, at: NSPoint(x: frame.maxX - 20, y: frame.maxY - 20))
            continue
        }
        // Card A927: a project's settings are the Settings window's Projects page, with no sheet over the window.
        guard panel != .project else {
            #expect(find(window.root, WorkShellID.sheet) == nil)
            #expect(window.work.settingsProject == ProjectSettingsRef(hostID: Fixture.workHostID, projectID: "p-fitfight"))
            continue
        }
        // Card A949: an organization's settings are the Settings window's Account page, with no sheet over the window.
        guard panel != .organization else {
            #expect(find(window.root, WorkShellID.sheet) == nil)
            #expect(window.work.settingsOrganization == OrganizationRef(hostID: Fixture.workHostID, organizationID: "o2"))
            continue
        }
        // A sheet: in the middle of the window, over a backdrop that covers all of it.
        let backdrop = try #require(find(window.root, WorkShellID.sheet), "\(panel): a sheet is open")
        #expect(topFrame(backdrop, in: window.root) == NSRect(origin: .zero, size: size))
        #expect(window.root.subviews.last === backdrop, "\(panel): the sheet is over every other view")
        let card = try #require(backdrop.subviews.first)
        let cardFrame = topFrame(card, in: window.root)
        #expect(abs(cardFrame.midX - size.width / 2) <= 1 && abs(cardFrame.midY - size.height / 2) <= 1, "\(panel): the sheet is in the middle")
        switch panel {
        case .add: #expect(card is AddProjectSheet && cardFrame.size == AddProjectSheet.size)
        case .list, .project, .organization: break
        }
        // The window under the backdrop is dimmed: the list is darker than with no sheet.
        let under = try #require(bare)
        #expect(!close(Snapshotter.color(in: png, at: NSPoint(x: frame.maxX - 20, y: frame.maxY - 20)), under))
    }
}

@MainActor @Test func a16_thePanelAndTheSheetStayOverAModelChange() throws {
    // Card A949: "Add a project", since a project's and an organization's settings have no sheet.
    let window = try FixtureDock.work(panel: .add)
    let root = window.root
    let panel = try #require(find(root, WorkShellID.panel))
    let sheet = try #require(find(root, WorkShellID.sheet))
    // A drawer asked for: its tab comes forward. The list and the sheet stay, the sheet over all.
    window.show(.files)
    #expect(find(root, WorkShellID.panel) === panel && find(root, WorkShellID.sheet) === sheet)
    #expect(root.subviews.last === sheet)
    #expect(window.view.model.group(holding: "files")?.active == "files")

    // Cancel closes the sheet; the list stays.
    #expect(press(root, AddProjectID.cancel))
    #expect(find(root, WorkShellID.sheet) == nil && find(root, WorkShellID.panel) != nil)

    // The chip of the other host: its list is empty.
    #expect(press(root, WorkShellID.host("this")))
    #expect(window.work.currentHostID == "this" && window.work.sections.isEmpty)
    #expect(findAll(root, prefix: "work.row.").isEmpty)
    #expect(press(root, WorkShellID.host("home")))
    #expect(findAll(root, prefix: "work.row.").count == 5)
}

/// Card A949: the sheet is the Account page, where the host's error shows on the row that sent the command.
@MainActor @Test func a16_anErrorOfTheHostShowsOnTheOrganizationsRow() async throws {
    // The fixture has no host: every command answers with an error.
    let window = try FixtureDock.work(panel: .organization)
    let ref = try #require(window.work.settingsOrganization)
    let page = try A949Window(source: AccountSource(work: window.work, isConnected: { _ in true }))
    defer { page.finish() }
    try a949Enter(page, OrganizationSettingsID.name, "Fitfight Ltd")
    // The answer comes in a task of its own.
    try await waitUntil("the answer comes", seconds: 30) { window.work.organizationNotes(of: ref)[OrganizationSettingsID.name] != nil }
    let error = try #require(window.work.organizationNotes(of: ref)[OrganizationSettingsID.name])
    #expect(error.hasSuffix("did not save it: no connection to this host."), "\(error)")
    try page.shot("a16-organization-error-graphite.png", at: OrganizationSettingsID.name)

    // The row's next change takes the error's place: here a name that the form refuses.
    page.layout()
    try a949Enter(page, OrganizationSettingsID.name, "Fitfight/Ltd")
    #expect(window.work.organizationNotes(of: ref)[OrganizationSettingsID.name] == OrganizationForm.Problem.name.message)
    // The next visit of the page starts from the host's values, with no note.
    page.finish()
    let again = try A949Window(source: AccountSource(work: window.work, isConnected: { _ in true }))
    defer { again.finish() }
    let againRoot = try again.root
    #expect(window.work.organizationNotes(of: ref).isEmpty && text(againRoot, OrganizationSettingsID.name) == "Fitfight")
}
