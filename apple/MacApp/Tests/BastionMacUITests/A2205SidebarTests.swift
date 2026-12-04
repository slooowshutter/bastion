import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Part 22, card A2205 (CONTRACTS-22.md 5): the web's Sidebar in the dock's tab while the layout is Notion. The
// window is the fixture's (`A905Scene`), never on the screen; a click is `performClick`, the pointer over a view its
// `mouseEntered`. Each test that draws the Notion layout puts the app's settings and folds in memory in front, and
// the app's back after, with no wait in between.

/// `body` with the layout `layout`, in settings and folds of its own; the app's back after.
@MainActor
private func withLayout<T>(_ layout: PageLayout, motion: Motion.Choice = .full, _ body: (AppearanceSettings) throws -> T) rethrows -> T {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    settings.layout = layout
    settings.motion = motion
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
    }
    return try body(settings)
}

/// The tab of the fixture's dock window.
@MainActor
private struct SidebarTab {
    let scene: A905Scene
    let work: WorkController
    let panel: WorkPanelView
    var sidebar: SidebarView { panel.sidebar }

    /// `sample`: the stages of card A1711's state "building" and the lines of `SidebarSample`.
    init(theme: String = "graphite", sample: Bool = true) throws {
        scene = try A905Scene(theme: theme)
        work = try #require(scene.controller.work)
        panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        if sample { scene.controller.showSidebarSample() }
        layout()
    }

    func layout() {
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The workspaces of the list that show, from the top down.
    var shownRows: [String] {
        findAll(sidebar, prefix: "sidebar.row.")
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .sorted { topFrame($0, in: sidebar).minY < topFrame($1, in: sidebar).minY }
            .compactMap { $0.identifier?.rawValue }
            .map { String($0.dropFirst("sidebar.row.".count)) }
    }

    func row(_ id: String) throws -> SidebarWorkspaceRow {
        try #require(find(sidebar, SidebarID.row(id)) as? SidebarWorkspaceRow)
    }

    func count(_ group: SidebarGroup) -> String? {
        text(sidebar, SidebarID.groupCount(group.rawValue))
    }

    /// The title of the tab in the dock.
    var title: String? {
        scene.dock.panels.first { $0.id == DockWorkShell.panelID }?.title
    }

    /// The pointer comes over `view`.
    func hover(_ view: NSView) throws {
        let event = try #require(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: view.convert(CGPoint(x: 4, y: 4), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        view.mouseEntered(with: event)
        layout()
    }

    /// The color of the pixel at `point` of `view`, in a picture of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }

    /// The theme's text at `alpha` over the panel's color.
    func wash(_ alpha: Double) -> NSColor {
        let tokens = Theme.style
        return RGB.mix(tokens.text, tokens.frame, alpha).color()
    }

    /// Workspace `id` of Home Mac failed at its setup.
    func fail(_ id: String) {
        let hosts = work.hosts
        work.hosts = {
            hosts().map { host in
                guard host.chip.id == Fixture.workHostID else { return host }
                var state = host.work
                if let index = state.workspaces.firstIndex(where: { $0.workspaceID == id }) {
                    state.workspaces[index].state = .failed
                    state.workspaces[index].step = .setup
                    state.workspaces[index].error.message = "npm install exited with 1"
                }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        scene.controller.workShell?.render()
        layout()
    }

    func shot(_ name: String) throws {
        try scene.png().write(to: shotsDir.appendingPathComponent(name))
    }
}

/// A responder in the window's chain that answers Home's actions, as the window will (card A2206).
@MainActor
private final class HomeCatcher: NSResponder, HomeActions {
    var asked: [String] = []
    var onLeave: (() -> Void)?

    func showHome(_ sender: Any?) { asked.append("home") }
    func showNeedsYou(_ sender: Any?) { asked.append("needsYou") }
    func leaveHome(_ sender: Any?) {
        asked.append("leave")
        onLeave?()
    }

    /// Puts itself after `window` in the responder chain.
    func join(_ window: NSWindow) {
        nextResponder = window.nextResponder
        window.nextResponder = self
    }
}

/// An RGB of "#rrggbb".
private func rgb(_ hex: UInt32) -> RGB {
    RGB(red: UInt8((hex >> 16) & 0xff), green: UInt8((hex >> 8) & 0xff), blue: UInt8(hex & 0xff))
}

/// Notion's six colors (theme-explorer.tsx 67) on Fjord's flush panels and line under the tab, 40 high: the Notion
/// theme stands in this way until card A2202 brings it.
@MainActor
private func notionColors(_ scene: A905Scene) {
    scene.style.select("fjord")
    scene.style.setCustom(
        ThemeCustom(
            split: .line, tabBar: 40,
            colors: [
                .window: rgb(0x252525), .sheet: rgb(0x191919), .raised: rgb(0x262626), .text: rgb(0xd4d4d4), .soft: rgb(0x9b9b9b),
                .accent: rgb(0x2383e2),
            ]), for: "fjord")
}

// MARK: - The groups and the rows

@Test func a2205_eachStageHasItsGroup() {
    #expect(SidebarGroup.of(nil) == .inProgress)
    let groups: [(BNWorkspaceStage, SidebarGroup)] = [
        (.unspecified, .inProgress), (.idea, .inProgress), (.building, .inProgress), (.readyForPr, .inProgress), (.inReview, .inReview),
        (.readyToMerge, .inReview), (.merged, .done), (.closed, .done), (.UNRECOGNIZED(9), .inProgress),
    ]
    for (stage, group) in groups {
        #expect(SidebarGroup.of(stage) == group, "\(stage)")
    }
    #expect(SidebarGroup.allCases.map(\.title) == ["In progress", "In review", "Done", "Archived"])
    #expect(SidebarGroup.allCases.filter(\.foldedAtFirst) == [.done, .archived])
}

@MainActor @Test func a2205_theGroupsShowTheirCountsAndTheirRows() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        #expect(!tab.sidebar.isHidden)
        #expect(tab.panel.list.isHidden)
        #expect(tab.count(.inProgress) == "6")
        #expect(tab.count(.inReview) == "3")
        #expect(tab.count(.done) == "2")
        #expect(tab.count(.archived) == "2")
        // Done and Archived are folded: their rows do not show. The others in the order of the old list.
        #expect(
            tab.shownRows == [
                Fixture.chatWorkspaceID, "ws-ide-rebuild", "ws-voice-calls", "ws-strava", "ws-f1", "ws-scaleway", "ws-admin", "ws-glossary", "ws-cap",
            ])
        for id in tab.shownRows {
            #expect(try tab.row(id).frame.height == 30, "\(id)")
        }
        // The headings from the top: In progress, In review, then the folded Done and Archived.
        let headings = findAll(tab.sidebar, prefix: "sidebar.group.").sorted { topFrame($0, in: tab.sidebar).minY < topFrame($1, in: tab.sidebar).minY }
        #expect(headings.compactMap { $0.identifier?.rawValue } == SidebarGroup.allCases.map { SidebarID.group($0.rawValue) })

        // With no stage yet, every workspace is in progress.
        let hosts = tab.work.hosts
        tab.work.hosts = {
            hosts().map { host in
                var work = host.work
                work.progress = [:]
                return WorkHost(chip: host.chip, work: work)
            }
        }
        tab.scene.controller.workShell?.render()
        tab.layout()
        #expect(tab.count(.inProgress) == "11")
        #expect(find(tab.sidebar, SidebarID.group(SidebarGroup.inReview.rawValue)) == nil)
        #expect(find(tab.sidebar, SidebarID.group(SidebarGroup.done.rawValue)) == nil)
    }
}

@MainActor @Test func a2205_aRowHasItsIconItsMarkAndItsLines() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let standings = try tab.row(Fixture.chatWorkspaceID)
        #expect(standings.icon.icon == ProjectIcon.of(projectID: "p-fitfight"))
        // The marks of the old list, on the icon's corner.
        #expect(standings.icon.mark?.accessibilityLabel() == "Needs you")
        #expect(try tab.row("ws-ide-rebuild").icon.mark?.accessibilityLabel() == "Working")
        #expect(try tab.row("ws-voice-calls").icon.mark?.accessibilityLabel() == "Unread")
        #expect(try tab.row("ws-scaleway").icon.mark?.accessibilityLabel() == "Error")
        #expect(try tab.row("ws-f1").icon.mark == nil)
        // The lines in the web's short form, in the colors of the diff, at the right of the row.
        #expect(text(tab.sidebar, SidebarID.rowAdded(Fixture.chatWorkspaceID)) == "+26")
        #expect(text(tab.sidebar, SidebarID.rowRemoved(Fixture.chatWorkspaceID)) == "\u{2212}2")
        #expect(text(tab.sidebar, SidebarID.rowAdded("ws-f1")) == "+5.6k")
        #expect(text(tab.sidebar, SidebarID.rowRemoved("ws-f1")) == "\u{2212}0")
        let added = try #require(find(tab.sidebar, SidebarID.rowAdded(Fixture.chatWorkspaceID)) as? NSTextField)
        let removed = try #require(find(tab.sidebar, SidebarID.rowRemoved(Fixture.chatWorkspaceID)) as? NSTextField)
        #expect(close(added.textColor, Theme.Color.add))
        #expect(close(removed.textColor, Theme.Color.del))
        #expect(abs(removed.frame.maxX - (standings.bounds.width - SidebarMetrics.rowPaddingX)) < 1)
        // The name in the text color when selected, in the soft text else; 13.5 medium.
        #expect(close(standings.nameField.textColor, Theme.Color.text))
        #expect(close(try tab.row("ws-f1").nameField.textColor, Theme.Color.soft))
        #expect(standings.nameField.font == Theme.style.font(13.5, .medium))
        #expect(standings.toolTip == "Standings tie-break, bern/standings-tie-break")
    }
}

@Test func a2205_theLinesAreInTheWebsShortForm() {
    let cases: [(UInt32, String)] = [
        (0, "0"), (26, "26"), (999, "999"), (1000, "1k"), (4028, "4k"), (4087, "4.1k"), (4209, "4.2k"), (5630, "5.6k"), (9999, "10k"),
        (32938, "33k"), (8268, "8.3k"),
    ]
    for (count, short) in cases {
        #expect(SidebarLines.short(count) == short, "\(count)")
    }
}

@MainActor @Test func a2205_aRowShowsNoLinesWhileTheyAreUnset() throws {
    try withLayout(.notion) { _ in
        // The stages without the lines: the engine has not counted them.
        let tab = try SidebarTab(sample: false)
        defer { tab.scene.finish() }
        tab.scene.controller.showStageSample("building")
        tab.layout()
        #expect(tab.count(.inReview) == "3")
        #expect(findAll(tab.sidebar, prefix: "sidebar.rowAdded.").isEmpty)
        #expect(findAll(tab.sidebar, prefix: "sidebar.rowRemoved.").isEmpty)
        // One counted at 0 and 0 says so.
        var progress = BNWorkspaceProgress()
        progress.linesAdded = 0
        progress.linesRemoved = 0
        let zero = try #require(SidebarRow(row: try tab.row("ws-f1").item.row, projectID: "p", progress: progress).lines)
        #expect(zero.added == "+0")
        #expect(zero.removed == "\u{2212}0")
        progress.clearLinesRemoved()
        #expect(SidebarRow(row: try tab.row("ws-f1").item.row, projectID: "p", progress: progress).lines == nil)
    }
}

@MainActor @Test func a2205_theFoldOfAGroupIsKept() throws {
    try withLayout(.notion) { _ in
        let defaults = MemoryDefaults()
        SidebarFolds.current = SidebarFolds(defaults: defaults)
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        #expect(!tab.shownRows.contains("ws-blend"))
        // Done opens, In progress folds: in the defaults, and in a window made after.
        #expect(press(tab.sidebar, SidebarID.group(SidebarGroup.done.rawValue)))
        tab.layout()
        #expect(press(tab.sidebar, SidebarID.group(SidebarGroup.inProgress.rawValue)))
        tab.layout()
        #expect(tab.shownRows == ["ws-admin", "ws-glossary", "ws-cap", "ws-images", "ws-blend"])
        let kept = SidebarFolds(defaults: defaults)
        #expect(!kept.isFolded(.done))
        #expect(kept.isFolded(.inProgress))
        #expect(kept.isFolded(.archived))
        #expect(defaults.object(forKey: SidebarFolds.key) as? [String: Bool] == ["done": false, "inProgress": true])
        let again = try SidebarTab()
        defer { again.scene.finish() }
        #expect(again.shownRows == ["ws-admin", "ws-glossary", "ws-cap", "ws-images", "ws-blend"])
        // The open group's chevron shows only under the pointer; a folded one always.
        let heading = try #require(find(again.sidebar, SidebarID.group(SidebarGroup.inProgress.rawValue)) as? SidebarHeading)
        #expect(!heading.open)
    }
}

// MARK: - Home, Needs you, the search and New workspace

@MainActor @Test func a2205_homeAndNeedsYouAskTheWindowThroughTheResponderChain() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let catcher = HomeCatcher()
        catcher.join(tab.scene.window)
        #expect(press(tab.sidebar, SidebarID.home))
        #expect(catcher.asked == ["home"])
        #expect(press(tab.sidebar, SidebarID.needsYou))
        #expect(catcher.asked == ["home", "needsYou"])
        // Nothing else changed: the workspace stays.
        #expect(tab.work.selectedWorkspaceID == Fixture.chatWorkspaceID)

        // The window says Home is on: its row is lit, the selected workspace drawn lighter.
        var png = try tab.scene.png()
        let standings = try tab.row(Fixture.chatWorkspaceID)
        #expect(close(try tab.color(in: png, of: standings, at: CGPoint(x: 4, y: 15)), tab.wash(Theme.style.pressAlpha)))
        NotificationCenter.default.post(name: HomeEvents.didChange, object: tab.scene.window, userInfo: [HomeEvents.onKey: true])
        tab.layout()
        #expect(tab.sidebar.isHomeOn)
        #expect(tab.sidebar.homeRow.isActive)
        png = try tab.scene.png()
        try png.write(to: shotsDir.appendingPathComponent("a2205-home-on.png"))
        let lighter = try tab.row(Fixture.chatWorkspaceID)
        #expect(close(try tab.color(in: png, of: lighter, at: CGPoint(x: 4, y: 15)), tab.wash(Theme.style.tintAlpha)))
        let home = try #require(find(tab.sidebar, SidebarID.home))
        #expect(close(try tab.color(in: png, of: home, at: CGPoint(x: 4, y: 15)), tab.wash(Theme.style.pressAlpha)))
        // Another window's Home changes nothing here; off again.
        NotificationCenter.default.post(name: HomeEvents.didChange, object: NSWindow(), userInfo: [HomeEvents.onKey: false])
        #expect(tab.sidebar.isHomeOn)
        NotificationCenter.default.post(name: HomeEvents.didChange, object: tab.scene.window, userInfo: [HomeEvents.onKey: false])
        #expect(!tab.sidebar.homeRow.isActive)
    }
}

@MainActor @Test func a2205_aPickLeavesHomeThenShowsTheWorkspace() throws {
    for layout in PageLayout.allCases {
        try withLayout(layout) { _ in
            let tab = try SidebarTab()
            defer { tab.scene.finish() }
            let catcher = HomeCatcher()
            catcher.join(tab.scene.window)
            var selectedAtLeave: String?
            catcher.onLeave = { selectedAtLeave = tab.work.selectedWorkspaceID }
            // The Sidebar in Notion, the old list in Classic: the same order.
            let root: NSView = layout == .notion ? tab.sidebar : tab.panel.list
            #expect(press(root, layout == .notion ? SidebarID.row("ws-admin") : WorkID.row("ws-admin")))
            #expect(catcher.asked == ["leave"], "\(layout)")
            #expect(selectedAtLeave == Fixture.chatWorkspaceID, "\(layout)")
            #expect(tab.work.selectedWorkspaceID == "ws-admin", "\(layout)")
        }
    }
}

@MainActor @Test func a2205_theSearchRowLeavesHomeAndOpensSearch() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let catcher = HomeCatcher()
        catcher.join(tab.scene.window)
        let search = SearchController.panelID
        let group = try #require(tab.scene.dock.model.group(holding: search))
        #expect(group.active != search)
        #expect(press(tab.sidebar, SidebarID.search))
        #expect(catcher.asked == ["leave"])
        #expect(tab.scene.dock.model.group(holding: search)?.active == search)
    }
}

@MainActor @Test func a2205_newWorkspaceListsTheProjectsOfTheOrganization() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        // Standings tie-break is in Fitfight: its two projects, each with its icon, then "Add a project…".
        let menu = tab.sidebar.newWorkspaceMenu()
        #expect(menu.items.map(\.title) == ["fitfight", "pitlane", "", "Add a project…"])
        #expect(menu.items[0].image != nil)
        #expect(menu.items[2].isSeparatorItem)
        // A pick sends what the old list's "+" sends, through the same controller.
        var sent: [WorkspaceListAction] = []
        let path = tab.sidebar.onAction
        tab.sidebar.onAction = { action in
            sent.append(action)
            path?(action)
        }
        menu.performActionForItem(at: 1)
        #expect(sent == [.newWorkspace(projectID: "p-pitlane")])
        menu.performActionForItem(at: 3)
        #expect(sent.last == .addProject)
        if case .addProject = tab.work.sheet {} else { Issue.record("Add a project did not open: \(String(describing: tab.work.sheet))") }
        // In another organization, its projects.
        #expect(press(tab.sidebar, SidebarID.row("ws-cap")))
        tab.layout()
        #expect(tab.sidebar.newWorkspaceMenu().items.map(\.title) == ["voice-agent", "", "Add a project…"])
    }
}

@MainActor @Test func a2205_theCountOfNeedsYouIsThePagesCount() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        // The fixture's one chat that waits for the owner: Tie-break rule's approval.
        #expect(tab.sidebar.needsYouCount == 1)
        #expect(text(tab.sidebar, SidebarID.needsYouCount) == "1")
        #expect(isShown(tab.sidebar, SidebarID.needsYouCount))
        // With the Dashboard's sample, its test items and to-dos too: the count of the page.
        tab.scene.controller.attachDashboardSample()
        let model = try #require(tab.scene.controller.dashboard?.model)
        model.refresh()
        tab.scene.controller.workShell?.render()
        tab.layout()
        #expect(tab.sidebar.needsYouCount == model.needsYouPageCount)
        #expect(text(tab.sidebar, SidebarID.needsYouCount) == "\(model.needsYouPageCount)")
        // At 0 the pill hides.
        tab.sidebar.needsYouCount = 0
        tab.layout()
        #expect(!isShown(tab.sidebar, SidebarID.needsYouCount))
    }
}

// MARK: - The footer

@MainActor @Test func a2205_theFooterShowsTheOrganizationAndThe5HourWindow() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        #expect(text(tab.sidebar, SidebarID.footerName) == "Fitfight")
        // The number of the status bar's item.
        #expect(text(tab.sidebar, SidebarID.footerUsage) == "21% used")
        #expect(tab.sidebar.footer.toolTip == "Claude account b: 21% of the 5-hour window, 38% of the week. Resets at 4:10 AM")
        // Unknown: hidden.
        tab.scene.controller.statusBar = StatusBarSample(items: [])
        tab.scene.controller.workShell?.render()
        tab.layout()
        #expect(!isShown(tab.sidebar, SidebarID.footerUsage))
        #expect(text(tab.sidebar, SidebarID.footerName) == "Fitfight")
    }
}

// MARK: - The rows of part 2 and their menu

@MainActor @Test func a2205_aFailedSetupKeepsTryAgainAndDiscard() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        tab.fail("ws-strava")
        let row = try tab.row("ws-strava")
        #expect(row.frame.height == SidebarMetrics.detailHeight)
        #expect(row.icon.mark?.accessibilityLabel() == "Error")
        #expect(text(tab.sidebar, SidebarID.rowDetail("ws-strava")) == "Starting setup: npm install exited with 1")
        let discard = try #require(find(row, SidebarID.discard("ws-strava")))
        #expect(discard.alphaValue == 0)
        try tab.hover(row)
        #expect(discard.alphaValue == 1)
        #expect(isShown(row, SidebarID.retry("ws-strava")))
        try tab.shot("a2205-failed.png")
        // A click on Discard takes the button's place, not the row's, and asks as the old list asks.
        let middle = discard.convert(CGPoint(x: discard.bounds.midX, y: discard.bounds.midY), to: row.superview)
        #expect(row.hitTest(middle) === discard)
        #expect(press(tab.sidebar, SidebarID.discard("ws-strava")))
        #expect(tab.work.sheet == .discard(workspaceID: "ws-strava"))
    }
}

@MainActor @Test func a2205_theRowMenuIsTheOldListsWithProjectSettings() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        var opened: [SettingsPageID] = []
        tab.work.openSettings = { opened.append($0) }
        let old = NSMenuItem(title: "Move to This Mac…", action: nil, keyEquivalent: "")
        tab.work.rowMenu = { id, _ in
            let menu = NSMenu()
            if id == "ws-f1" { menu.addItem(old.copy() as! NSMenuItem) }
            return menu
        }
        let row = try tab.row("ws-f1")
        let menu = try #require(row.contextMenu?())
        // CONTRACTS-2.md 6.7 (2 Dec 2026): "Rename…" comes first.
        #expect(menu.items.map(\.title) == ["Rename…", "", "Move to This Mac…", "", "Project settings…"])
        menu.performActionForItem(at: 4)
        #expect(opened == [.projects])
        #expect(tab.work.settingsProject == ProjectSettingsRef(hostID: Fixture.workHostID, projectID: "p-pitlane"))
        // A row with no item of part 8 has the settings alone.
        #expect(try tab.row("ws-admin").contextMenu?()?.items.map(\.title) == ["Rename…", "", "Project settings…"])
    }
}

@MainActor @Test func a2205_theArchivedGroupRestoresAndDeletes() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        #expect(find(tab.sidebar, SidebarID.archived("ws-onboarding")) == nil)
        #expect(press(tab.sidebar, SidebarID.group(SidebarGroup.archived.rawValue)))
        tab.layout()
        let row = try #require(find(tab.sidebar, SidebarID.archived("ws-onboarding")) as? SidebarArchivedRow)
        #expect(row.icon.icon == ProjectIcon.of(projectID: "p-fitfight"))
        #expect(text(tab.sidebar, SidebarID.archivedName("ws-onboarding")) == "Onboarding copy")
        // Restore with no host: the failure under the name, in red, and both buttons again.
        #expect(press(tab.sidebar, SidebarID.restore("ws-onboarding")))
        tab.layout()
        let failed = try #require(find(tab.sidebar, SidebarID.archived("ws-onboarding")))
        #expect(failed.frame.height == SidebarMetrics.detailHeight)
        #expect(text(tab.sidebar, SidebarID.archivedMeta("ws-onboarding")) == "No connection to this host")
        // Delete asks first, as the old list's.
        #expect(press(tab.sidebar, SidebarID.delete("ws-push-tokens")))
        #expect(tab.scene.controller.workShell?.archive?.hasSheet == true)
    }
}

@MainActor @Test func a2205_theLinesOfAMachineThatDoesNotAnswerStayAboveTheSidebar() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let top = tab.sidebar.frame.minY
        // As the app gives them: after the work drew, then the work draws again.
        tab.panel.list.unanswered = [UnansweredNotice(hostID: "this", text: "This Mac does not answer (no route). Check that Tailscale is connected on both Macs.")]
        tab.scene.controller.workShell?.render()
        tab.layout()
        #expect(!tab.panel.list.isHidden)
        #expect(isShown(tab.panel, WorkID.connectAgain("this")))
        #expect(tab.panel.list.frame.height > 40)
        #expect(tab.sidebar.frame.minY == tab.panel.list.frame.maxY)
        #expect(tab.sidebar.frame.minY > top)
        tab.panel.list.unanswered = []
        tab.scene.controller.workShell?.render()
        tab.layout()
        #expect(tab.panel.list.isHidden)
        #expect(tab.sidebar.frame.minY == top)
    }
}

// MARK: - The layout

@MainActor @Test func a2205_theClassicLayoutKeepsTheOldList() throws {
    try withLayout(.classic) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        #expect(tab.title == "Workspaces")
        #expect(tab.sidebar.isHidden)
        #expect(!tab.panel.list.isHidden)
        #expect(isShown(tab.panel.list, WorkID.row(Fixture.chatWorkspaceID)))
        // The Sidebar makes no view while it is hidden.
        #expect(findAll(tab.sidebar, prefix: "sidebar.row.").isEmpty)
        try tab.shot("a2205-classic.png")
    }
}

@MainActor @Test func a2205_aChangeOfTheLayoutRedrawsTheTabAtOnce() throws {
    try withLayout(.classic) { settings in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        settings.layout = .notion
        #expect(tab.title == "Sidebar")
        tab.layout()
        #expect(!tab.sidebar.isHidden)
        #expect(tab.panel.list.isHidden)
        #expect(tab.shownRows.first == Fixture.chatWorkspaceID)
        #expect(text(tab.sidebar, SidebarID.footerUsage) == "21% used")
        settings.layout = .classic
        #expect(tab.title == "Workspaces")
        tab.layout()
        #expect(tab.sidebar.isHidden)
        #expect(!tab.panel.list.isHidden)
        #expect(isShown(tab.panel.list, WorkID.row("ws-admin")))
    }
}

// MARK: - The icon and the hover

@Test func a2205_aProjectsIconComesFromItsIDAndNeverChanges() {
    // FNV-1a, not Swift's hash, which changes at each run: these are the same on every Mac and every day.
    #expect(ProjectIcon.of(projectID: "p-fitfight") == ProjectIcon(symbol: "building.columns", color: NSColor(srgbHex: 0x5E9BDD)))
    #expect(ProjectIcon.of(projectID: "p-pitlane") == ProjectIcon(symbol: "cart", color: NSColor(srgbHex: 0x9B9B9B)))
    #expect(ProjectIcon.of(projectID: "p-ide") == ProjectIcon(symbol: "star", color: NSColor(srgbHex: 0xA57BD9)))
    #expect(ProjectIcon.of(projectID: "p-voice") == ProjectIcon(symbol: "trophy", color: NSColor(srgbHex: 0x5E9BDD)))
    #expect(ProjectIcon.symbols.count == 30)
    #expect(ProjectIcon.colors.count == 9)
    for symbol in ProjectIcon.symbols {
        #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
    }
}

@MainActor @Test func a2205_oneBackgroundSlidesFromRowToRow() throws {
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let slab = tab.sidebar.slab
        #expect(findAll(tab.sidebar, prefix: SidebarID.hover).count == 1)
        #expect(!slab.isOn)
        // The first row: it stands there at once and fades in.
        let first = try tab.row("ws-ide-rebuild")
        try tab.hover(first)
        #expect(slab.isOn)
        #expect(slab.target == first.frame)
        #expect(slab.running == ["opacity"])
        // The name shrinks toward its end, the icon grows.
        #expect(abs((first.nameField.layer?.transform.m11 ?? 1) - SidebarMetrics.shrink) < 0.001)
        #expect(abs((first.icon.layer?.transform.m11 ?? 1) - SidebarMetrics.grow) < 0.001)
        let end = first.nameField.layer.map { $0.frame.maxX } ?? 0
        #expect(abs(end - first.nameField.frame.maxX) < 0.5, "the name keeps its end in place")
        try tab.shot("a2205-hover.png")
        // The next row: it slides there.
        let second = try tab.row("ws-voice-calls")
        try tab.hover(second)
        #expect(slab.target == second.frame)
        #expect(Set(slab.running).isSuperset(of: ["position", "bounds"]))
        // A heading takes it away.
        let heading = try #require(find(tab.sidebar, SidebarID.group(SidebarGroup.inReview.rawValue)))
        try tab.hover(heading)
        #expect(!slab.isOn)
    }
}

@MainActor @Test func a2205_withLessMotionTheBackgroundJumpsAndNothingGrows() throws {
    try withLayout(.notion, motion: .less) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        let slab = tab.sidebar.slab
        let first = try tab.row("ws-ide-rebuild")
        try tab.hover(first)
        let second = try tab.row("ws-voice-calls")
        try tab.hover(second)
        #expect(slab.target == second.frame)
        #expect(slab.running.isEmpty)
        #expect(second.nameField.layer?.transform.m11 ?? 0 == 1)
        #expect(second.icon.layer?.transform.m11 ?? 0 == 1)
        // The name still lights up.
        #expect(close(second.nameField.textColor, Theme.Color.text))
    }
}

// MARK: - The pictures

@MainActor @Test func a2205_pictures() throws {
    // Notion's colors and the Notion layout, as the web's picture (`web-workspace.png`).
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        notionColors(tab.scene)
        tab.scene.controller.attachDashboardSample()
        tab.scene.controller.workShell?.render()
        tab.layout()
        try tab.shot("a2205-notion.png")
        // Done open.
        #expect(press(tab.sidebar, SidebarID.group(SidebarGroup.done.rawValue)))
        tab.layout()
        #expect(tab.shownRows.contains("ws-blend"))
        try tab.shot("a2205-notion-done-open.png")
    }
    // Graphite with the Notion layout.
    try withLayout(.notion) { _ in
        let tab = try SidebarTab()
        defer { tab.scene.finish() }
        tab.scene.controller.attachDashboardSample()
        tab.scene.controller.workShell?.render()
        tab.layout()
        try tab.shot("a2205-graphite.png")
        tab.fail("ws-strava")
        try tab.hover(try tab.row("ws-strava"))
        try tab.shot("a2205-graphite-failed.png")
    }
}
