import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3146Pick(_ id: NSUserInterfaceItemIdentifier, in menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { $0.identifier == id })
    #expect(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3146_homeOfferedOnlyWithTheWindowsDashboardInEveryGroup() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let groups = try scene.dock.model.groups.map { group in try #require(scene.dock.groupView(group.id)) }
    #expect(!groups.isEmpty)
    for group in groups {
        let menu = group.plusMenu()
        #expect(!menu.items.contains { $0.identifier == DockPlusID.home || $0.identifier == DockPlusID.dashboard })
    }
    let dashboard = DashboardController(style: scene.style, defaults: MemoryDefaults())
    scene.controller.attach(dashboard)
    for group in groups {
        let menu = group.plusMenu()
        let terminal = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.newTerminal })
        let tab = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.dashboard })
        let home = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.home })
        #expect(tab == terminal + 1 && home == tab + 1)
        #expect(menu.items[home].title == "Home" && menu.items[home].image != nil)
        #expect(menu.items[home].keyEquivalent.isEmpty)
        #expect(menu.items.filter { $0.identifier == DockPlusID.home }.count == 1)
    }
}

@MainActor @Test func a3146_homeOpensOverviewOverTheSameWorkspaceFromVisibleAndHiddenNeedsYou() async throws {
    for layout: PageLayout in [.classic, .notion] {
        try await a2206Layout(layout) {
            let scene = try A905Scene(theme: "graphite")
            defer { scene.finish() }
            let controller = scene.controller
            let dashboard = DashboardController(style: scene.style, defaults: MemoryDefaults())
            controller.attach(dashboard)
            controller.showSidebarSample()
            let tools = try #require(scene.dock.groupView(try scene.groupID(holding: "changes")))
            let sidebar = try #require(scene.dock.groupView(try scene.groupID(holding: DockWorkShell.panelID)))
            let selection = try #require(controller.work?.selected)
            let before = scene.dock.model
            controller.showNeedsYou(nil)
            controller.leaveHome(nil)
            #expect(!controller.home.isOn && dashboard.model.page == .needsYou)
            try a3146Pick(DockPlusID.home, in: tools.plusMenu())
            #expect(controller.home.isOn && dashboard.model.page == .overview)
            #expect(scene.dock.model == before && !dashboard.isOpen)
            #expect(controller.home.stage.content === dashboard.view)
            controller.showNeedsYou(nil)
            try a3146Pick(DockPlusID.home, in: sidebar.plusMenu())
            #expect(controller.home.isOn && dashboard.model.page == .overview)
            #expect(scene.dock.model == before && !dashboard.isOpen)
            #expect(controller.work?.selected?.workspace.workspaceID == selection.workspace.workspaceID)
            #expect(controller.work?.selected?.hostID == selection.hostID)
            if layout == .notion { Attachment.record(try scene.png(), named: "a3146-home.png") }

            try a3146Pick(DockPlusID.dashboard, in: tools.plusMenu())
            #expect(!controller.home.isOn && dashboard.view.superview === tools)
            dashboard.model.page = .needsYou
            let withTab = scene.dock.model
            try a3146Pick(DockPlusID.home, in: sidebar.plusMenu())
            #expect(controller.home.stage.content === dashboard.view && dashboard.model.page == .overview)
            #expect(scene.dock.model == withTab && withTab.panels.filter { $0 == DashboardController.panelID }.count == 1)
            controller.leaveHome(nil)
            #expect(dashboard.view.superview === tools)
        }
    }
}

@MainActor @Test func a3146_openMenuCannotTakeAViewFromAnotherWindowOrBypassASheet() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let other = try A905Scene(theme: "graphite")
    defer { other.finish() }
    let dashboard = DashboardController(style: scene.style, defaults: MemoryDefaults())
    scene.controller.attach(dashboard)
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: "changes")))
    let menu = group.plusMenu()
    let shell = try #require(scene.controller.workShell)
    shell.setSheet(NSView())
    try a3146Pick(DockPlusID.home, in: menu)
    #expect(!scene.controller.home.isOn)
    shell.setSheet(nil)

    other.controller.attach(dashboard)
    other.controller.showNeedsYou(nil)
    #expect(dashboard.view.window === other.window)
    #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.home })
    try a3146Pick(DockPlusID.home, in: menu)
    #expect(!scene.controller.home.isOn && other.controller.home.isOn)
    #expect(dashboard.model.page == .needsYou && dashboard.view.window === other.window)
    other.controller.leaveHome(nil)
}
