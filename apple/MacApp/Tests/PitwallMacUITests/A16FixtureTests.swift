import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A16: the fixture mode with the sample data of part 2, and
// where the panel, the bar and a sheet sit in the shell. The screenshots go
// to `.build/shots/a16-*.png` for the review.

@MainActor
private func shot(_ window: FixtureWindow, _ name: String) throws -> Data {
    let png = try Snapshotter.png(of: window.shell, size: Theme.Metric.referenceSize)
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
    let window = try Fixture.window()
    let model = window.shell.model
    #expect(model.rail.map(\.items.count) == [2, 3], "one group for each organization")
    #expect(model.rail.flatMap(\.items).filter(\.selected).map(\.id) == [Fixture.workspaceID])
    #expect(model.title == "caracas" && model.subtitle == "fitfight · marc/caracas · port 41010" && model.headerHostID == Fixture.workHostID)
    #expect(find(window.shell, WorkShellID.panel) == nil && find(window.shell, WorkShellID.sheet) == nil)
    let png = try shot(window, "rail")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.001)

    // A click on another dot selects that workspace. The one that failed has a bar.
    #expect(press(window.shell, ShellID.railItem("w-osaka")))
    window.shell.layoutSubtreeIfNeeded()
    #expect(window.shell.model.title == "osaka")
    #expect(text(window.shell, WorkspaceBarID.text) == "Failed at linking shared folders: git tracks data/cache")
    #expect(find(window.shell, WorkspaceBarID.retry) != nil && find(window.shell, WorkspaceBarID.discard) != nil)
    _ = try shot(window, "bar")

    // "Discard" asks inside the window.
    #expect(press(window.shell, WorkspaceBarID.discard))
    let question = try #require(find(window.shell, WorkShellID.discardText))
    let png2 = try shot(window, "discard")
    let frame = topFrame(try #require(question.superview), in: window.shell)
    #expect(abs(frame.midX - Theme.Metric.referenceSize.width / 2) <= 1 && abs(frame.midY - Theme.Metric.referenceSize.height / 2) <= 1, "the question is in the middle")
    #expect(close(Snapshotter.color(in: png2, at: NSPoint(x: frame.midX, y: frame.minY + 6)), Theme.Color.surface))
    #expect(press(window.shell, WorkShellID.discardCancel))
    #expect(find(window.shell, WorkShellID.sheet) == nil)

    // The setting up one says its step.
    #expect(press(window.shell, ShellID.railItem("w-lisbon")))
    #expect(text(window.shell, WorkspaceBarID.text) == "Setting up: Copying files")
    #expect(find(window.shell, WorkspaceBarID.retry) == nil)
}

@MainActor @Test func a16_eachPanelOfTheFixtureDraws() throws {
    let size = Theme.Metric.referenceSize
    for panel in Fixture.Panel.allCases {
        let window = try Fixture.window(panel: panel)
        let png = try shot(window, panel.rawValue)
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01, "\(panel): the window shows something")

        // The list: right of the rail, under the header, down to the bottom,
        // on the surface color, with the chips of the two hosts.
        let list = try #require(find(window.shell, WorkShellID.panel), "\(panel): the list is open")
        let frame = topFrame(list, in: window.shell)
        #expect(frame == NSRect(x: Theme.Metric.railWidth, y: Theme.Metric.headerHeight, width: WorkMetric.panelWidth, height: size.height - Theme.Metric.headerHeight))
        #expect(findAll(list, prefix: "work.host.").count == 2)
        #expect(findAll(list, prefix: "work.row.").count == 5)

        guard panel != .list else {
            #expect(find(window.shell, WorkShellID.sheet) == nil)
            #expect(close(Snapshotter.color(in: png, at: NSPoint(x: frame.maxX - 20, y: frame.maxY - 20)), Theme.Color.surface))
            continue
        }
        // A sheet: in the middle of the window, over a backdrop that covers all of it.
        let backdrop = try #require(find(window.shell, WorkShellID.sheet), "\(panel): a sheet is open")
        #expect(topFrame(backdrop, in: window.shell) == NSRect(origin: .zero, size: size))
        #expect(window.shell.subviews.last === backdrop, "\(panel): the sheet is over every other view")
        let card = try #require(backdrop.subviews.first)
        let cardFrame = topFrame(card, in: window.shell)
        #expect(abs(cardFrame.midX - size.width / 2) <= 1 && abs(cardFrame.midY - size.height / 2) <= 1, "\(panel): the sheet is in the middle")
        switch panel {
        case .add: #expect(card is AddProjectSheet && cardFrame.size == AddProjectSheet.size)
        case .project: #expect(card is ProjectSettingsSheet && cardFrame.size == ProjectSettingsSheet.size)
        case .organization: #expect(card is OrganizationSettingsSheet && cardFrame.size == OrganizationSettingsSheet.size)
        case .list: break
        }
        // The window under the backdrop is dimmed: the dot of a host is darker.
        #expect(!close(Snapshotter.color(in: png, at: NSPoint(x: frame.maxX - 20, y: frame.maxY - 20)), Theme.Color.surface))
    }
}

@MainActor @Test func a16_thePanelAndTheSheetStayOverAModelChange() throws {
    let window = try Fixture.window(panel: .project)
    let shell = window.shell
    let panel = try #require(find(shell, WorkShellID.panel))
    let sheet = try #require(find(shell, WorkShellID.sheet))
    // The shell builds its own views again. The two stay, in their order.
    var model = shell.model
    model.drawer = .files
    shell.model = model
    shell.layoutSubtreeIfNeeded()
    #expect(find(shell, WorkShellID.panel) === panel && find(shell, WorkShellID.sheet) === sheet)
    let order = shell.subviews
    #expect(order.last === sheet && order.dropLast().last === panel)
    #expect(find(shell, ShellID.drawer) != nil)

    // Cancel closes the sheet. The rail button closes the list.
    #expect(press(shell, ProjectSettingsID.cancel))
    #expect(find(shell, WorkShellID.sheet) == nil && find(shell, WorkShellID.panel) != nil)
    #expect(press(shell, ShellID.railButton))
    #expect(find(shell, WorkShellID.panel) == nil)

    // The chip of the other host: its list is empty, and the rail keeps the dots of the fixture file.
    #expect(press(shell, ShellID.railButton))
    #expect(press(shell, WorkShellID.host("this")))
    #expect(window.work.currentHostID == "this" && window.work.sections.isEmpty)
    #expect(findAll(shell, prefix: "work.row.").isEmpty)
    #expect(press(shell, WorkShellID.host("home")))
    #expect(findAll(shell, prefix: "work.row.").count == 5)
}

@MainActor @Test func a16_anErrorOfTheHostShowsInTheOrganizationSheet() async throws {
    // The fixture has no host: every command answers with an error.
    let window = try Fixture.window(panel: .organization)
    let shell = window.shell
    #expect(press(shell, OrganizationSettingsID.save))
    // The answer comes in a task of its own. Ten seconds are far more than it needs.
    let deadline = ContinuousClock.now + .seconds(10)
    while window.work.sheet == .organizationSettings(OrganizationForm(organization: Fixture.workState().organizations[1]), error: nil),
        ContinuousClock.now < deadline
    {
        try await Task.sleep(for: .milliseconds(10))
    }
    guard case .organizationSettings(_, let error?) = window.work.sheet else {
        Issue.record("no error in the sheet: \(String(describing: window.work.sheet))")
        return
    }
    let png = try shot(window, "organization-error")
    #expect(text(shell, WorkShellID.sheetError) == error)
    // The error is inside the sheet, on the row of its buttons and left of them.
    let label = topFrame(try #require(find(shell, WorkShellID.sheetError)), in: shell)
    let cancel = topFrame(try #require(find(shell, OrganizationSettingsID.cancel)), in: shell)
    let card = topFrame(try #require(find(shell, WorkShellID.sheet)?.subviews.first), in: shell)
    #expect(card.contains(label) && label.maxX < cancel.minX && abs(label.midY - cancel.midY) <= 1)
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)

    // A change of the form takes the error away.
    #expect(type(shell, OrganizationSettingsID.name, "Fitfight Ltd"))
    #expect(find(shell, WorkShellID.sheetError)?.isHidden == true)
}
