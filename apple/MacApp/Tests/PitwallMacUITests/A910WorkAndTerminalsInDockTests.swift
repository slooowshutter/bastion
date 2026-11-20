import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A910: the real list of workspaces and the real terminals as
// panels of the dock window. The window is the fixture's (`A905Scene`), never
// on the screen, driven as a person's mouse would drive it (`A905Pointer`); a
// click on a button of a view is its `performClick`.

/// The work and the terminals of a scene.
@MainActor
private struct DockWork {
    let scene: A905Scene
    let work: WorkController
    let shell: DockWorkShell

    init(_ scene: A905Scene) throws {
        self.scene = scene
        work = try #require(scene.controller.work)
        shell = try #require(scene.controller.workShell)
    }

    /// Design 15's panel of the list, in the tab Workspaces.
    func panel() throws -> WorkPanelView {
        try #require(shell.view.list as? WorkPanelView)
    }

    /// The view of the terminal's tab whose id is `id` ("t-tests", "t-zsh").
    func terminal(_ id: String) throws -> DockTerminalView {
        try #require(scene.dock.panel(terminalPanel(id))?.view as? DockTerminalView)
    }

    /// The color of the pixel at `point` of `view`, in a PNG of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }
}

private func terminalPanel(_ id: String) -> String { "term:\(id)" }
/// The tab of the chat "Tie-break rule" (`DockChatHost.panelID`).
private let tieRule = "chat:\(Fixture.chatIDs[0])"

/// The lines of a sample terminal as its screen shows them: no colors, no
/// spaces at their ends.
private func sampleLines(_ id: String) -> [String] {
    trimmed((Fixture.terminalLines[id] ?? "").replacing(/\u{1B}\[[0-9;]*m/, with: "").components(separatedBy: "\r\n"))
}

/// The ids of the rows of the list, from its top to its foot.
@MainActor
private func shownRows(_ panel: WorkPanelView) -> [String] {
    findAll(panel.list, prefix: "work.row.")
        .filter { !$0.isHiddenOrHasHiddenAncestor }
        .sorted { topFrame($0, in: panel.list).minY < topFrame($1, in: panel.list).minY }
        .compactMap { $0.identifier?.rawValue }
        .map { String($0.dropFirst("work.row.".count)) }
}

@MainActor @Test func a910_theWorkspacesTabHoldsTheRealListOfTheElevenWorkspacesGroupedAsDesign15s() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    #expect(scene.dock.panel(DockWorkShell.panelID)?.view === dock.shell.view)
    let panel = try dock.panel()
    #expect(panel.window === scene.window)
    #expect(dock.work.isListOpen)

    // Design 15's list of its sample: by organization and project, each
    // project's rows by their state, the archived ones left out.
    let sample = Fixture.chatWorkState()
    let design15 = WorkspaceList.sections(WorkController.active(sample))
    #expect(panel.list.sections == design15)
    #expect(design15.map(\.name) == ["Fitfight", "Personal", "Amman"])
    let ids = design15.flatMap { $0.projects.flatMap { $0.rows.map(\.id) } }
    #expect(ids.count == 11)
    #expect(Set(ids) == Set(sample.workspaces.filter { !WorkController.isArchived($0) }.map(\.workspaceID)))
    #expect(shownRows(panel) == ids)
    for name in ["Fitfight", "fitfight", "pitlane", "Personal", "ide", "Amman", "voice-agent", "Standings tie-break", "Blend replacement"] {
        #expect(labels(panel).contains(name), "\(name)")
    }
    #expect(isShown(panel, WorkID.addProject))
    // The host chips of design 15's panel, the one of the sample's host first.
    #expect(isShown(panel, WorkShellID.host(Fixture.workHostID)) && isShown(panel, WorkShellID.host("this")))
    // The selected workspace is the one the title bar names.
    #expect(panel.list.selectedWorkspaceID == Fixture.chatWorkspaceID)
    #expect(dock.work.selectedWorkspaceID == Fixture.chatWorkspaceID)
    // The list takes the whole tab; design 15's line on the panel's right edge is cut off.
    let tab = dock.shell.view
    #expect(panel.frame.height == tab.bounds.height)
    #expect(panel.list.frame.width == tab.bounds.width)
    #expect(panel.frame.width > tab.bounds.width && tab.clipsToBounds)
    // Design 15's sample has no workspace that is not ready: no bar.
    #expect(dock.shell.view.bar == nil)
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-workspaces-graphite.png"))
}

@MainActor @Test func a910_aClickOnAnotherWorkspaceNamesItAndItsBranchInTheTitleBar() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    let panel = try dock.panel()
    let root = scene.controller.root
    #expect(root.title == "Standings tie-break")
    #expect(root.branch == "bern/standings-tie-break")

    #expect(press(panel, WorkID.row("ws-admin")))
    scene.root.layoutSubtreeIfNeeded()
    #expect(dock.work.selectedWorkspaceID == "ws-admin")
    #expect(root.title == "Admin charts")
    #expect(root.branch == "bern/admin-charts")
    #expect(scene.window.title == "Admin charts")
    // The list is a tab: it stays, the same view, with the new row selected.
    #expect(dock.work.isListOpen)
    #expect(try dock.panel() === panel)
    #expect(panel.window === scene.window)
    #expect(panel.list.selectedWorkspaceID == "ws-admin")
    #expect(scene.dock.model.group(holding: DockWorkShell.panelID)?.active == DockWorkShell.panelID)
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-admin-charts-graphite.png"))

    // Another one, in another organization.
    #expect(press(panel, WorkID.row("ws-glossary")))
    #expect(root.title == "Police Nationale glossary")
    #expect(root.branch == "amman-v2/glossary")
    #expect(panel.list.selectedWorkspaceID == "ws-glossary")
}

@MainActor @Test func a910_aSheetOfTheListCoversTheDockWindowAndEscapeClosesIt() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    let panel = try dock.panel()
    // Card A927: the organization's sheet, since a project's settings are the Settings window's Projects page.
    #expect(press(panel, WorkID.organizationSettings("o2")))
    scene.root.layoutSubtreeIfNeeded()
    let sheet = try #require(find(scene.root, WorkShellID.sheet))
    #expect(sheet.superview === scene.window.contentView)
    #expect(sheet.frame == scene.root.bounds)
    #expect(scene.root.subviews.last === sheet, "over the title bar and the dock")
    #expect(scene.window.firstResponder === sheet)
    #expect(isShown(sheet, OrganizationSettingsID.save))
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-organization-sheet-graphite.png"))
    try A905Pointer(window: scene.window).escape()
    #expect(find(scene.root, WorkShellID.sheet) == nil)
    #expect(dock.work.sheet == nil)
    #expect(try dock.panel() === panel)
}

@MainActor @Test func a910_theBarOfAWorkspaceThatIsNotReadySitsUnderTheListAndItsDiscardAsksOverTheWindow() throws {
    // Design 15's sample of part 2: "osaka" failed, "lisbon" is setting up.
    let shell = DockWorkShell()
    let layout = DockLayout.standard(left: [DockWorkShell.panelID], middle: ["chat"], right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: [shell.panel, DockPanel(id: "chat", title: "Chat", isWork: true, view: NSView())], layout: layout)
    defer { scene.finish() }
    let chips = try Fixture.shellModel().hosts
    let hosts = chips.map { WorkHost(chip: $0, work: $0.id == Fixture.workHostID ? Fixture.workState() : WorkState()) }
    let work = WorkController(shell: shell)
    work.hosts = { hosts }
    scene.controller.work = work
    scene.controller.workShell = shell
    shell.join(scene.dock, root: scene.controller.root, work: work)
    work.show(workspaceID: "w-osaka", onHost: Fixture.workHostID)
    scene.root.layoutSubtreeIfNeeded()

    #expect(scene.controller.root.title == "osaka")
    #expect(scene.controller.root.branch == "marc/osaka")
    let tab = shell.view
    let bar = try #require(tab.bar as? WorkspaceBarView)
    let panel = try #require(tab.list as? WorkPanelView)
    #expect(bar.window === scene.window && panel.window === scene.window)
    #expect(bar.frame == CGRect(x: 0, y: tab.bounds.height - WorkspaceBarView.height, width: tab.bounds.width, height: WorkspaceBarView.height))
    #expect(panel.frame.maxY == bar.frame.minY - DockMetrics.line, "the list ends above the bar and its line")
    #expect(text(bar, WorkspaceBarID.text) == "Failed at linking shared folders: git tracks data/cache")
    #expect(isShown(bar, WorkspaceBarID.retry) && isShown(bar, WorkspaceBarID.discard))
    #expect(panel.list.selectedWorkspaceID == "w-osaka")
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-bar-graphite.png"))

    // "Discard" asks first, over the whole window.
    #expect(press(bar, WorkspaceBarID.discard))
    scene.root.layoutSubtreeIfNeeded()
    let sheet = try #require(find(scene.root, WorkShellID.sheet))
    #expect(sheet.superview === scene.window.contentView)
    #expect(sheet.frame == scene.root.bounds)
    #expect(text(sheet, WorkShellID.discardText) == "Discard this workspace? Files that were made in it are removed.")
    #expect(press(sheet, WorkShellID.discardCancel))
    #expect(find(scene.root, WorkShellID.sheet) == nil)

    // A ready workspace has no bar: the list takes the whole tab again.
    #expect(press(panel, WorkID.row("w-caracas")))
    scene.root.layoutSubtreeIfNeeded()
    #expect(tab.bar == nil)
    #expect(bar.superview == nil)
    #expect(panel.frame.height == tab.bounds.height)
    #expect(scene.controller.root.title == "caracas")
}

@MainActor @Test func a910_theTerminalTestsShowsTheSamplesLastLineAndKeepsItsSurfaceThroughAMove() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    let pointer = A905Pointer(window: scene.window)
    let tests = try dock.terminal("t-tests")
    let surface = tests.surface
    #expect(surface.window === scene.window)
    #expect(scene.dock.panel(terminalPanel("t-tests"))?.title == "tests")
    #expect(scene.dock.panel(terminalPanel("t-tests"))?.aside == "Home Mac")
    // Sized to its tab, inside the web's room around a terminal (card A921).
    let room = CGRect(
        x: Theme.Metric.terminalPaddingX, y: Theme.Metric.terminalPaddingTop, width: tests.bounds.width - 2 * Theme.Metric.terminalPaddingX,
        height: tests.bounds.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom)
    #expect(surface.frame == room)
    let screen = trimmed(surface.screenLines())
    let last = try #require(sampleLines("t-tests").last)
    #expect(last == "standings-tie-break git:(bern/standings-tie-break)")
    #expect(screen.last == last)
    #expect(screen.contains("  ✔ synced today uses the member time zone (1.92ms)"))
    let cols = surface.cols
    let bottom = try scene.groupID(holding: terminalPanel("t-tests"))

    // Into the chats' group: the same view and surface, wider, with its screen.
    let chats = try scene.group(holding: tieRule)
    try pointer.drag(from: scene.tab(terminalPanel("t-tests")), to: CGPoint(x: chats.midX, y: chats.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.groupID(holding: terminalPanel("t-tests")) == scene.groupID(holding: tieRule))
    #expect(scene.dock.model.group(holding: tieRule)?.active == terminalPanel("t-tests"))
    #expect(scene.dock.panel(terminalPanel("t-tests"))?.view === tests)
    #expect(tests.surface === surface)
    #expect(surface.window === scene.window)
    #expect(surface.cols > cols)
    #expect(trimmed(surface.screenLines()).last == last)
    // zsh came in front of the terminals' group: fed once, at its size.
    let zsh = try dock.terminal("t-zsh").surface
    #expect(zsh.window === scene.window)
    let zshScreen = trimmed(zsh.screenLines())
    #expect(zshScreen.last == sampleLines("t-zsh").last)
    // Card A921: on the web's rows of 20 the first line can be above the
    // screen: the screen and what is above it hold the command once.
    zsh.selectAll()
    #expect((zsh.selectedText() ?? "").components(separatedBy: "git status --short").count == 2, "fed once")

    // And back: the same surface with the same screen.
    try pointer.drag(from: scene.tab(terminalPanel("t-tests")), to: scene.tab(terminalPanel("t-zsh")), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.groupID(holding: terminalPanel("t-tests")) == bottom)
    #expect(scene.dock.model.group(bottom)?.active == terminalPanel("t-tests"))
    #expect(tests.surface === surface)
    #expect(surface.window === scene.window)
    #expect(zsh.window == nil, "behind its tab, alive")
    #expect(surface.cols == cols)
    #expect(trimmed(surface.screenLines()) == screen)
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-terminal-back-graphite.png"))
}

@MainActor @Test func a910_aNarrowerGroupFitsItsTerminalAgain() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    let tests = try dock.terminal("t-tests")
    let surface = tests.surface
    let cols = surface.cols
    let rows = surface.rows
    let group = try scene.group(holding: terminalPanel("t-tests"))
    // The sash between the chats and the column of the tools and the terminals.
    let sash = CGPoint(x: group.minX - scene.dock.tokens.groupGap / 2, y: group.midY)
    try A905Pointer(window: scene.window).drag(from: sash, to: CGPoint(x: sash.x + 120, y: sash.y), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    let narrower = try scene.group(holding: terminalPanel("t-tests"))
    #expect(abs(narrower.width - (group.width - 120)) <= 1)
    #expect(tests.surface === surface)
    #expect(surface.frame.width == tests.bounds.width - 2 * Theme.Metric.terminalPaddingX)
    #expect(surface.cols < cols)
    #expect(surface.rows == rows)
    // Card A942: the columns are the surface's own cells, as wide as the
    // pixels of the window's screen make them: 41 here on a Retina screen,
    // 38 on a 1x one.
    #expect(surface.cols == A942Cells.columns(in: surface.frame.width, scale: A942Cells.scale(of: surface)))
    // The lines wrap at the new width. The line of the cursor is the
    // program's to draw again (a shell does after a resize; the sample has
    // no program): SwiftTerm cuts it at the new width.
    // Card A921: where it wraps follows the columns (the web's sides of 20,
    // design 15's 16 left one more).
    let screen = trimmed(surface.screenLines())
    let synced = "  ✔ synced today uses the member time zone (1.92ms)"
    // Card A942: the screen keeps no space at a line's end, so neither does
    // the part of the line that the grid holds (at 38 columns it ends on one).
    #expect(screen.contains(trimmed([String(synced.prefix(surface.cols))]).first ?? ""))
    #expect(screen.contains(String(synced.dropFirst(surface.cols))))
    let last = try #require(sampleLines("t-tests").last)
    #expect(last.count > surface.cols)
    #expect(screen.last == String(last.prefix(surface.cols)))
    try scene.png().write(to: shotsDir.appendingPathComponent("a910-terminal-narrow-graphite.png"))
}

@MainActor @Test func a910_afterClayTheListAndTheTerminalAreOnClaysColors() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockWork(scene)
    let panel = try dock.panel()
    let surface = try dock.terminal("t-tests").surface
    // Under the last button of the list, and right of the terminal's lines:
    // card A942, in the middle of the first column after the longest line on
    // the screen and its cursor (52 columns), its cells as wide as the
    // window's screen makes them (57 columns here on a Retina screen, 53 on a
    // 1x one).
    let longest = try #require(trimmed(surface.screenLines()).map(\.count).max()) + 1
    let cell = A942Cells.width(scale: A942Cells.scale(of: surface))
    func grounds(_ png: Data) throws -> (list: NSColor, terminal: NSColor) {
        #expect(surface.cols == A942Cells.columns(in: surface.frame.width, scale: A942Cells.scale(of: surface)))
        #expect(surface.cols > longest, "a column is free right of the longest line")
        let list = panel.list
        return (
            try dock.color(in: png, of: list, at: CGPoint(x: list.bounds.midX, y: list.bounds.maxY - 6)),
            try dock.color(in: png, of: surface, at: CGPoint(x: (CGFloat(longest) + 0.5) * cell, y: surface.bounds.midY))
        )
    }
    let graphite = StyleTokens.of("graphite")
    var (list, terminal) = try grounds(try scene.png())
    #expect(close(list, graphite.frame.color()))
    #expect(close(terminal, graphite.frame.color()))

    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    #expect(!close(clay.frame.color(), graphite.frame.color()) && !close(clay.work.color(), graphite.work.color()))
    let png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a910-after-clay.png"))
    (list, terminal) = try grounds(png)
    #expect(close(list, clay.frame.color()))
    #expect(close(terminal, clay.frame.color()))
    // Nothing made again: the same list, the same surface, the same screen.
    #expect(try dock.panel() === panel)
    #expect(try dock.terminal("t-tests").surface === surface)
    #expect(trimmed(surface.screenLines()).last == sampleLines("t-tests").last)
    #expect(shownRows(panel).count == 11)
    // The selected row takes Clay's color for it too.
    let row = try #require(find(panel.list, WorkID.row(Fixture.chatWorkspaceID)))
    #expect(close(try dock.color(in: png, of: row, at: CGPoint(x: 8, y: row.bounds.midY)), RGB.mix(clay.text, clay.frame, clay.pressAlpha).color()))
}
