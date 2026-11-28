import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Part 22, card A2206 (CONTRACTS-22.md 6): Home, the place right of the Sidebar, in the fixture's dock window
// (`A905Scene`, never on the screen) with its Dashboard; and the command bar's preview of a theme (follow-up 2 of card
// A2202; follow-up 1 is in A2206GroupInFrontTests.swift). A click is `performClick` or the view's
// accessibility press; a key is the event AppKit gives the window. Each test puts the app's appearance settings and
// folds in memory in front, and the app's back after, with no wait in between.

/// `body` with the layout `layout`, in settings and folds of their own; the app's back after.
@MainActor
func a2206Layout<T>(_ layout: PageLayout, _ body: @MainActor () async throws -> T) async rethrows -> T {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    settings.layout = layout
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
    }
    return try await body()
}

/// The fixture's dock window with its Dashboard (the fixture's sample, at its moment) and the Sidebar's sample.
@MainActor
private struct HomeScene {
    let scene: A905Scene
    let dashboard: DashboardController
    var controller: DockWindowController { scene.controller }
    var root: DockRootView { scene.controller.root }
    var dock: DockView { scene.dock }
    var home: HomePlace { scene.controller.home }
    var window: NSWindow { scene.window }

    init(theme: String = "graphite", size: NSSize? = nil) throws {
        scene = try A905Scene(theme: theme)
        if let size { scene.window.setContentSize(size) }
        scene.controller.attachDashboardSample()
        scene.controller.showSidebarSample()
        dashboard = try #require(scene.controller.dashboard)
        layout()
    }

    func layout() {
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The Sidebar of the workspaces' tab (the Notion layout's).
    func sidebar() throws -> SidebarView {
        try #require((scene.controller.workShell?.view.list as? WorkPanelView)?.sidebar)
    }

    /// Home's frame in the dock.
    var homeRect: CGRect {
        home.stage.superview.map { dock.convert(home.stage.frame, from: $0) } ?? .zero
    }

    /// The room of the Sidebar's group in the dock.
    func sidebarRect() throws -> CGRect {
        try scene.group(holding: DockWorkShell.panelID)
    }

    /// ⇧⌘H, as AppKit gives a key equivalent to the window's content first.
    func shiftCommandH() throws -> Bool {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "H", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4))
        return root.performKeyEquivalent(with: event)
    }

    /// The command of the bar with this title.
    func command(_ title: String) throws -> PaletteCommand {
        try #require(controller.palette.commands().first { $0.title == title }, "\(title)")
    }

    /// The window drawn into `/tmp/a2206-shots/<name>` and the tests' shots folder; the PNG.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        layout()
        let png = try scene.png()
        let folder = URL(fileURLWithPath: "/tmp/a2206-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent(name))
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

/// The size of the web's pictures (`design/reference/part22/web-home.png`).
private let webSize = NSSize(width: 1800, height: 1125)

// MARK: - On and off

@MainActor @Test func a2206_theSidebarsRowsTheHouseTheCommandsAndTheKeyTurnHomeOnAndOff() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        let sidebar = try s.sidebar()
        #expect(!s.home.isOn && s.home.stage.superview == nil, "the app opens on the workspace")

        // The Sidebar's Home row: Home on Overview, through the responder chain; its row lit.
        s.dashboard.model.page = .usage
        #expect(press(sidebar, SidebarID.home))
        #expect(s.home.isOn && s.dashboard.model.page == .overview)
        #expect(s.home.stage.superview === s.root && s.dashboard.view.superview === s.home.stage)
        #expect(sidebar.isHomeOn && sidebar.homeRow.isActive)
        // A workspace picked: off, and the workspace shows.
        #expect(press(sidebar, SidebarID.row("ws-admin")))
        #expect(!s.home.isOn && s.home.stage.superview == nil && !sidebar.isHomeOn)
        #expect(s.controller.work?.selectedWorkspaceID == "ws-admin")

        // Needs you: Home on its page. The search row: off, and the tab Search in front.
        #expect(press(sidebar, SidebarID.needsYou))
        #expect(s.home.isOn && s.dashboard.model.page == .needsYou)
        #expect(press(sidebar, SidebarID.search))
        #expect(!s.home.isOn)
        #expect(s.dock.model.group(holding: SearchController.panelID)?.active == SearchController.panelID)

        // The house: on, on the page the Dashboard keeps, and off again.
        let house = s.root.homeButton
        #expect(!house.isHidden)
        #expect(house.accessibilityPerformPress())
        #expect(s.home.isOn && s.dashboard.model.page == .needsYou)
        #expect(house.accessibilityPerformPress())
        #expect(!s.home.isOn)

        // The command bar's "Home" (with ⇧⌘H at its right) and "Home: Needs you".
        let toggle = try s.command("Home")
        #expect(toggle.keys == ["⇧", "⌘", "H"])
        s.dashboard.model.page = .agents
        toggle.run()
        #expect(s.home.isOn && s.dashboard.model.page == .agents)
        try s.command("Home").run()
        #expect(!s.home.isOn)
        try s.command("Home: Needs you").run()
        #expect(s.home.isOn && s.dashboard.model.page == .needsYou)
        // Through the bar itself: the row picked closes the bar, then Home goes.
        s.controller.openPalette(">Home", animated: false)
        let row = try #require(s.controller.palette.items.firstIndex { $0.label == "Home" })
        s.controller.palette.run(row)
        #expect(!s.controller.palette.isOpen && !s.home.isOn)

        // ⇧⌘H, taken by the window before the menus.
        #expect(try s.shiftCommandH())
        #expect(s.home.isOn)
        #expect(try s.shiftCommandH())
        #expect(!s.home.isOn)
    }
}

@MainActor @Test func a2206_aWindowWithNoDashboardHasNoHome() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let controller = scene.controller
    #expect(controller.root.homeButton.isHidden)
    controller.showHome(nil)
    #expect(!controller.home.isOn)
    #expect(!controller.palette.commands().contains { $0.title == "Home" || $0.title == "Home: Needs you" })
}

@MainActor @Test func a2206_theDashboardsTabAChatOpenedFromHomeAndTheKeyboardGoingBehindItLeaveHome() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        // The Dashboard's tab asked for (the menu, the "+", "Dashboard: Open"): Home goes, the tab shows its page.
        s.controller.showNeedsYou(nil)
        try s.command("Dashboard: Open").run()
        #expect(!s.home.isOn)
        let tab = try #require(s.dock.model.group(holding: DashboardController.panelID))
        #expect(tab.active == DashboardController.panelID && s.dashboard.model.page == .needsYou)
        #expect(s.dashboard.view.superview === s.dock.groupView(tab.id))

        // The keyboard given to a view that Home covers (a chat's composer): the owner asked to see it.
        s.controller.showHome(nil)
        #expect(s.window.firstResponder === s.home.stage, "the keyboard is in Home, never behind it")
        let chats = try s.scene.groupID(holding: "chat:\(Fixture.chatIDs[0])")
        let behind = try #require(s.dock.groupView(chats))
        s.window.makeFirstResponder(behind)
        #expect(!s.home.isOn && s.window.firstResponder === behind, "Home went and left the keyboard there")

        // The keyboard in the Sidebar's group, beside Home, keeps Home.
        s.controller.showHome(nil)
        let side = try #require(s.dock.groupView(try s.scene.groupID(holding: DockWorkShell.panelID)))
        s.window.makeFirstResponder(side)
        #expect(s.home.isOn)
        // Home leaves the keyboard where the owner put it since; still in Home, where it was before Home came.
        s.controller.leaveHome(nil)
        #expect(s.window.firstResponder === side)
        s.window.makeFirstResponder(behind)
        s.controller.showHome(nil)
        s.controller.leaveHome(nil)
        #expect(s.window.firstResponder === behind)

        // A chat opened from a page of Home: Home goes first.
        s.controller.showHome(nil)
        let agent = try #require(s.dashboard.model.state.leads.first)
        s.dashboard.model.openChat(agent)
        #expect(!s.home.isOn)
    }
}

// MARK: - The place

@MainActor @Test func a2206_homeSitsBesideTheSidebarOnTheLeftOnTheRightAndFillsTheRoomWithNoSidebar() async throws {
    for theme in ["graphite", "notion"] {
        try await a2206Layout(.notion) {
            let s = try HomeScene(theme: theme)
            defer { s.scene.finish() }
            let gap = s.dock.tokens.groupGap
            let room = s.dock.rootRect
            s.controller.showHome(nil)
            #expect(s.root.hasSheet == false, "Home is no sheet: the command bar still opens")

            // The Sidebar on the left: Home from the next group's edge to the room's right, over the whole height.
            var side = try s.sidebarRect()
            var rect = s.homeRect
            #expect(abs(rect.minX - (side.maxX + gap)) < 0.5, "\(theme): \(rect) beside \(side)")
            #expect(abs(rect.maxX - room.maxX) < 0.5 && rect.minY == room.minY && rect.height == room.height, "\(theme): \(rect) in \(room)")

            // The window grows: Home follows.
            s.window.setContentSize(NSSize(width: s.window.frame.width + 120, height: s.window.frame.height))
            s.layout()
            #expect(abs(s.homeRect.maxX - s.dock.rootRect.maxX) < 0.5)

            // The Sidebar moved to the right edge: Home from the room's left to the Sidebar's group.
            s.dock.change { $0.move(DockWorkShell.panelID, toDockEdge: .right) }
            s.layout()
            side = try s.sidebarRect()
            rect = s.homeRect
            #expect(side.maxX > s.dock.rootRect.midX)
            #expect(abs(rect.minX - s.dock.rootRect.minX) < 0.5 && abs(rect.maxX - (side.minX - gap)) < 0.5, "\(theme): \(rect) beside \(side)")
            try s.shot("a2206-\(theme)-sidebar-right.png")

            // The Sidebar behind another tab of its group (a terminal, which takes no keyboard as it comes), then
            // closed: Home fills the room.
            let group = try s.scene.groupID(holding: DockWorkShell.panelID)
            let terminal = try #require(s.dock.model.panels.first { $0.hasPrefix("term:") })
            s.dock.change { layout in
                layout.move(terminal, to: group, at: Int.max)
                layout.activate(terminal)
            }
            s.layout()
            #expect(s.homeRect == s.dock.rootRect)
            s.dock.change { $0.close(DockWorkShell.panelID) }
            s.layout()
            #expect(s.homeRect == s.dock.rootRect)
            #expect(s.home.isOn, "the dock's changes leave Home on")
        }
    }
}

// MARK: - The title bar

@MainActor @Test func a2206_theTitleBarSaysHomeHidesTheWorkspacesPartsAndLightsTheHouse() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        let root = s.root
        root.setHost(HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#34d399"))
        s.layout()
        let house = root.homeButton
        let header = try #require(root.headerRight)
        #expect(!header.isHidden && !root.hostChip.isHidden)
        // The house first among the buttons at the right: left of the host chip, the buttons' gap apart.
        #expect(abs(house.frame.maxX + DockMetrics.hostGap - root.hostChip.frame.minX) < 0.5)
        #expect(house.frame.size == NSSize(width: DockMetrics.headerButton, height: DockMetrics.headerButton))
        #expect(house.accessibilityLabel() == "Home" && !house.isOn)
        #expect(root.detailRect.map { $0.maxX <= house.frame.minX } ?? true, "the project and the port stop before the house")

        s.controller.showHome(nil)
        #expect(root.isHome && house.isOn)
        #expect(header.isHidden && root.hostChip.isHidden)
        #expect(s.window.title == "Home" && root.detailRect == nil)
        #expect(house.accessibilityLabel() == "Back to Standings tie-break")
        #expect(abs(house.frame.maxX - (root.bounds.width - DockMetrics.titleTrail)) < 0.5, "alone at the right")
        // Drawn: the house lit with the pressed wash, "Home" in the text color where the name was.
        let png = try s.shot("a2206-title-bar-home.png")
        let tokens = Theme.style
        let lit = try #require(Snapshotter.color(in: png, at: CGPoint(x: house.frame.minX + 3, y: house.frame.midY)))
        #expect(close(lit, RGB.mix(tokens.text, tokens.window, tokens.pressAlpha).color()), "\(lit)")
        let nameX = DockMetrics.titleLead + HomeMetrics.glyph + HomeMetrics.titleGap
        #expect(close(a2206Brightest(in: png, CGRect(x: nameX, y: 12, width: 40, height: 20)), tokens.text.color(), tolerance: 12))
        let glyph = CGRect(x: DockMetrics.titleLead, y: 14, width: HomeMetrics.glyph, height: HomeMetrics.glyph)
        #expect(close(a2206Brightest(in: png, glyph), tokens.soft.color(), tolerance: 12))

        // A state of the review that comes while Home is on waits for Home to go; the host stays hidden too.
        let other = NSView()
        root.setHeaderRight(other, width: 120)
        root.setHost(HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#60a5fa"))
        s.layout()
        #expect(other.isHidden && root.hostChip.isHidden)

        s.controller.leaveHome(nil)
        #expect(!root.isHome && !house.isOn && !other.isHidden && !root.hostChip.isHidden)
        #expect(s.window.title == "Standings tie-break" && house.accessibilityLabel() == "Home")
        s.layout()
        #expect(abs(house.frame.maxX + DockMetrics.hostGap - root.hostChip.frame.minX) < 0.5)
    }
}

// MARK: - The Dashboard's model

@MainActor @Test func a2206_homeIsTheDashboardItsPageIsTheTabsAndItAsksTheHostsWhenItComesForward() async throws {
    try await a2206Layout(.classic) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        let model = s.dashboard.model
        s.controller.openDashboard(page: .machines)
        let tab = try #require(s.dock.model.group(holding: DashboardController.panelID)?.id)

        // One view: Home takes it from the tab, which shows nothing behind Home; the page picked in Home is the tab's.
        let forward = model.forward
        s.controller.showNeedsYou(nil)
        #expect(s.dashboard.view.superview === s.home.stage)
        #expect(model.page == .needsYou && model.forward == forward + 1)
        s.dock.change { $0.activate(DockWorkShell.panelID) }
        s.dock.change { $0.activate(DashboardController.panelID) }
        s.layout()
        #expect(s.dashboard.view.superview === s.home.stage, "the dock's placing leaves the view in Home")
        // Brought forward again (the Sidebar's row): it asks again.
        s.controller.showHome(nil)
        #expect(model.page == .overview && model.forward == forward + 2)
        model.page = .tools

        // Off: the tab takes its view back, on the page picked in Home.
        s.controller.leaveHome(nil)
        #expect(s.dashboard.view.superview === s.dock.groupView(tab))
        #expect(model.page == .tools)

        // With the tab closed, Home still reads the app, and stops once it goes.
        s.dock.change { $0.close(DashboardController.panelID) }
        s.layout()
        #expect(!s.dashboard.isOpen)
        var reads = 0
        let read = model.read
        model.read = {
            reads += 1
            return read()
        }
        s.controller.showHome(nil)
        #expect(s.dashboard.isInHome && reads == 1)
        s.dashboard.refresh()
        #expect(reads == 2)
        s.controller.leaveHome(nil)
        s.dashboard.refresh()
        #expect(reads == 2 && s.dashboard.view.superview == nil)
    }
}

@MainActor @Test func a2206_onlyOneCopyOfTheDashboardIsInTheWindowWhileHomeIsOn() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        func copies(_ view: NSView) -> [NSView] {
            (view is NSHostingView<DashboardView> ? [view] : []) + view.subviews.flatMap(copies)
        }
        // The tab open and in front: its one view.
        s.controller.openDashboard(page: .needsYou)
        let tab = try #require(s.dock.model.group(holding: DashboardController.panelID)?.id)
        #expect(copies(s.root).count == 1)
        // Home on: the same view, in Home; nothing of the Dashboard left in the tab's group behind it.
        s.controller.showHome(nil)
        #expect(copies(s.root).count == 1 && copies(s.home.stage).first === s.dashboard.view)
        let behind = try #require(s.dock.groupView(tab))
        #expect(copies(behind).isEmpty)
        // The dock placed again (another tab brought forward and back, the window resized): still one, in Home.
        s.dock.change { $0.activate(DockWorkShell.panelID) }
        s.dock.change { $0.activate(DashboardController.panelID) }
        s.window.setContentSize(NSSize(width: s.window.frame.width - 60, height: s.window.frame.height))
        s.layout()
        #expect(copies(s.root).count == 1 && copies(s.home.stage).count == 1)
        // Off: one, back in its tab.
        s.controller.leaveHome(nil)
        let group = try #require(s.dock.groupView(tab))
        #expect(copies(s.root).count == 1 && copies(group).count == 1)
    }
}

@MainActor @Test func a2206_homeIsNeverSaved() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        var saved = 0
        s.dock.onChange = { _ in saved += 1 }
        let defaults = SettingsDefaults.app()
        let before = Set(defaults.dictionaryRepresentation().keys)
        s.controller.showHome(nil)
        s.controller.leaveHome(nil)
        s.controller.showNeedsYou(nil)
        #expect(saved == 0, "the layout is not changed")
        let added = Set(defaults.dictionaryRepresentation().keys).subtracting(before)
        #expect(!added.contains { $0.lowercased().contains("home") }, "\(added)")
        // Another window of the same app opens on the workspace.
        let again = try HomeScene()
        defer { again.scene.finish() }
        #expect(!again.home.isOn && !again.root.isHome)
    }
}

@MainActor @Test func a2206_theWindowsSheetsAndTheCommandBarOpenOverHome() async throws {
    try await a2206Layout(.notion) {
        let s = try HomeScene()
        defer { s.scene.finish() }
        s.controller.showHome(nil)
        let stage = s.home.stage
        @MainActor func index(_ view: NSView) -> Int { s.root.subviews.firstIndex { $0 === view } ?? -1 }
        // The command bar: over Home.
        s.controller.openPalette(">", animated: false)
        let card = try #require(s.controller.palette.card)
        #expect(index(card) > index(stage))
        s.controller.palette.close()
        // A sheet: over Home, and it takes the clicks there.
        let sheet = NSView()
        try #require(s.controller.workShell).setSheet(sheet)
        #expect(s.root.hasSheet && index(sheet) > index(stage))
        let middle = s.root.convert(CGPoint(x: stage.frame.midX, y: stage.frame.midY), to: nil)
        #expect(s.window.contentView?.hitTest(s.root.superview?.convert(middle, from: nil) ?? middle) === sheet)
        // Under a sheet, neither the key nor a row turns Home off or on.
        #expect(try s.shiftCommandH() == false)
        try #require(s.controller.workShell).setSheet(nil)
        s.controller.leaveHome(nil)
        try #require(s.controller.workShell).setSheet(sheet)
        s.controller.showHome(nil)
        #expect(!s.home.isOn)
        try #require(s.controller.workShell).setSheet(nil)
    }
}

// MARK: - Needs you in Home keeps every rule of card A959

@MainActor @Test func a2206_needsYouInHomeKeepsTheRulesOfA959() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let controller = window.dock.controller
    let nsWindow = try #require(controller.window)
    // The tab is open on Needs you, in a group of its own beside the list of workspaces; Home shows the same page,
    // once, beside that list: its cover watches Home's page.
    let terminals = try #require(controller.dock.model.group(holding: "term:t1")?.id)
    controller.dock.change { layout in
        layout.move(DashboardController.panelID, to: terminals, at: Int.max)
        layout.activate(DashboardController.panelID)
    }
    #expect(controller.dock.model.group(holding: DockWorkShell.panelID)?.active == DockWorkShell.panelID)
    window.root.layoutSubtreeIfNeeded()
    controller.showNeedsYou(nil)
    window.root.layoutSubtreeIfNeeded()
    func pages(_ view: NSView) -> [NeedsYouCoverView] { (view as? NeedsYouCoverView).map { [$0] } ?? view.subviews.flatMap(pages) }
    try await waitUntil("the page drawn in Home: \(pages(window.root).count) pages, \(pages(controller.home.stage).count) in Home", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return pages(window.root).count == 1 && pages(controller.home.stage).count == 1
    }
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    let cover = model.needsYou.cover
    #expect(model.needsYouArmed(key) && !cover.covered)

    // Home comes forward again: the card waits its delay anew.
    controller.showNeedsYou(nil)
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))

    // Home moves (the list of workspaces closed: Home takes its room): anew.
    let place = controller.home.stage.frame
    controller.dock.change { $0.close(DockWorkShell.panelID) }
    window.root.layoutSubtreeIfNeeded()
    #expect(controller.home.stage.frame != place)
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))

    // The command bar over Home: no click until it goes and the delay passed.
    controller.openPalette(">", animated: false)
    try await waitUntil("covered", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        cover.look()
        return cover.covered
    }
    #expect(!model.needsYouArmed(key))
    controller.palette.close()
    try await waitUntil("uncovered", seconds: 30) {
        cover.look()
        return !cover.covered
    }
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))

    // The window not visible counts as before.
    NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: nsWindow)
    #expect(!model.needsYouArmed(key))
    NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: nsWindow)
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))

    // Off: the tab takes the page back, and its cover watches the tab's page.
    controller.leaveHome(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(pages(window.root).count == 1 && pages(controller.home.stage).isEmpty)
}

// MARK: - Follow-up 2 of A2202: the command bar's preview of a theme

@MainActor @Test func a2206_aThemeShownInTheCommandBarRunsNoPresetOnlyThePickDoes() async throws {
    try await a2206Layout(.classic) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        let palette = scene.controller.palette
        let row = try #require(ThemeRow.all.first { $0.field == .preset })
        @MainActor func themeID() -> String { palette.settings.value(of: .preset) }

        /// The list of themes, the arrows moved onto Notion.
        @MainActor func arrowOntoNotion() throws {
            palette.open(">", animated: false)
            palette.choose(row)
            let from = palette.selected
            let to = try #require(palette.items.firstIndex { $0.key == "notion" })
            palette.move(to - from)
            #expect(palette.selected == to)
        }

        try arrowOntoNotion()
        #expect(themeID() == "notion", "shown live")
        #expect(AppearanceSettings.current.layout == .classic, "the preview runs no preset")
        // Escape: Graphite again, and the layout as it was.
        let editor = try #require(scene.window.firstResponder as? NSTextView)
        let field = try #require(palette.card?.field)
        #expect(palette.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!palette.isOpen && themeID() == "graphite" && AppearanceSettings.current.layout == .classic)

        // The pick (Return): the preset runs.
        try arrowOntoNotion()
        palette.runSelected()
        #expect(themeID() == "notion" && AppearanceSettings.current.layout == .notion)

        // The Notion theme with the Classic layout, by the owner's choice: the list opens on it (shown live), and
        // Escape keeps Classic.
        AppearanceSettings.current.layout = .classic
        palette.open(">", animated: false)
        palette.choose(row)
        #expect(AppearanceSettings.current.layout == .classic)
        palette.move(1)
        #expect(AppearanceSettings.current.layout == .classic)
        palette.close()
        #expect(themeID() == "notion" && AppearanceSettings.current.layout == .classic)
    }
}

// MARK: - The page row in the Notion layout

@MainActor @Test func a2206_thePageRowIsTheWebsInTheNotionLayoutAndTodaysInClassic() async throws {
    for layout in PageLayout.allCases {
        try await a2206Layout(layout) {
            let s = try HomeScene(theme: "notion", size: webSize)
            defer { s.scene.finish() }
            AppearanceSettings.current.layout = layout
            s.controller.showHome(nil)
            s.layout()
            let png = try s.shot("a2206-page-row-\(layout.rawValue).png")
            // The first word's text: 24 from Home's left edge in the Notion layout, in the pages' column in Classic.
            let stage = s.home.stage.frame
            let row = CGRect(x: stage.minX, y: stage.minY + 8, width: 200, height: DashboardMetrics.header - 16)
            let first = firstInk(in: png, row, background: Theme.style.work.color())
            let lead = try #require(first) - stage.minX
            if layout == .notion {
                #expect(lead >= HomeMetrics.pageRowLead - 1 && lead <= HomeMetrics.pageRowLead + 2, "\(lead)")
            } else {
                #expect(lead > HomeMetrics.pageRowLead + 2 || first == nil, "\(lead)")
            }
        }
    }
}

// MARK: - Pictures

@MainActor @Test func a2206_pictures() async throws {
    // The Notion theme (its layout with it): Home on Overview, on Needs you, and with the Sidebar on the right.
    try await a2206Layout(.classic) {
        let s = try HomeScene(theme: "notion", size: webSize)
        defer { s.scene.finish() }
        #expect(AppearanceSettings.current.layout == .notion, "the Notion theme's preset")
        s.controller.showHome(nil)
        try s.shot("a2206-notion-home-overview.png")
        s.controller.showNeedsYou(nil)
        try s.shot("a2206-notion-home-needs-you.png")
        s.controller.showHome(nil)
        s.dock.change { $0.move(DockWorkShell.panelID, toDockEdge: .right) }
        try s.shot("a2206-notion-home-sidebar-right.png")
        s.controller.leaveHome(nil)
        try s.shot("a2206-notion-workspace.png")
    }
    // Graphite in the Classic layout: Home beside the old list of workspaces.
    try await a2206Layout(.classic) {
        let s = try HomeScene(theme: "graphite", size: webSize)
        defer { s.scene.finish() }
        s.controller.showHome(nil)
        try s.shot("a2206-graphite-classic-home.png")
    }
}

/// The colors of `png` in `rect` (points from the top left of the view drawn, at the scale 2 of `Snapshotter`),
/// column by column, as sRGB.
/// It reads the bytes in the color space of the picture, as `Snapshotter.color` does (the picture is opaque).
private func a2206Pixels(in png: Data, _ rect: CGRect) -> [(x: CGFloat, color: NSColor)] {
    guard let bitmap = NSBitmapImageRep(data: png) else { return [] }
    let top = CGFloat((1 << bitmap.bitsPerSample) - 1)
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    var found: [(x: CGFloat, color: NSColor)] = []
    for x in max(0, Int(rect.minX * 2))..<min(bitmap.pixelsWide, Int(rect.maxX * 2)) {
        for y in max(0, Int(rect.minY * 2))..<min(bitmap.pixelsHigh, Int(rect.maxY * 2)) {
            bitmap.getPixel(&raw, atX: x, y: y)
            var parts = (bitmap.bitmapFormat.contains(.alphaFirst) ? Array(raw[1...3]) : Array(raw[0...2])).map { CGFloat($0) / top } + [1]
            if let color = NSColor(colorSpace: bitmap.colorSpace, components: &parts, count: parts.count).usingColorSpace(.sRGB) {
                found.append((CGFloat(x) / 2, color))
            }
        }
    }
    return found
}

/// The brightest color of `png` in `rect`.
private func a2206Brightest(in png: Data, _ rect: CGRect) -> NSColor? {
    func light(_ color: NSColor) -> CGFloat { color.redComponent + color.greenComponent + color.blueComponent }
    return a2206Pixels(in: png, rect).max { light($0.color) < light($1.color) }?.color
}

/// The x (in points) of the first column of `rect` with a pixel far from `background`, nil with none.
private func firstInk(in png: Data, _ rect: CGRect, background: NSColor) -> CGFloat? {
    a2206Pixels(in: png, rect).first { !close($0.color, background, tolerance: 40) }?.x
}
