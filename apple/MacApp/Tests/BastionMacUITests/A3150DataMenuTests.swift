import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3150Open(_ menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.data })
    #expect(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3150_dataFollowsHomeOnlyInFullWindows() throws {
    let panel = DockPanel(id: "note", title: "Note", view: NSView())
    let layout = DockLayout.standard(left: [], middle: [panel.id], right: [], bottom: [])
    let bare = try A905Scene(theme: "graphite", panels: [panel], layout: layout)
    defer { bare.finish() }
    bare.controller.attach(DashboardController(style: bare.style, defaults: MemoryDefaults()))
    let group = try #require(bare.dock.groupView(try bare.groupID(holding: panel.id)))
    #expect(group.plusMenu().items.contains { $0.identifier == DockPlusID.home })
    #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.data })

    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let groups = try scene.dock.model.groups.map { group in try #require(scene.dock.groupView(group.id)) }
    #expect(!groups.isEmpty)
    for group in groups {
        #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.data })
    }
    scene.controller.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
    for group in groups {
        let menu = group.plusMenu()
        let home = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.home })
        let data = try #require(menu.items.firstIndex { $0.identifier == DockPlusID.data })
        #expect(menu.items.filter { $0.identifier == DockPlusID.data }.count == 1)
        #expect(data == home + 1)
        #expect(menu.items[data].title == "Data" && menu.items[data].image != nil)
    }
}

@MainActor @Test func a3150_openRestoresTheSameDataTabWithoutRunningAnything() async throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let controller = scene.controller
    controller.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
    let data = try #require(controller.data)
    data.model.request = { _ in
        Issue.record("Opening Data must not send a database command")
        throw DataModel.unexpected
    }
    let tools = try scene.groupID(holding: "changes")
    let before = dock.model.panels
    controller.showHome(nil)
    try a3150Open(try #require(dock.groupView(tools)).plusMenu())
    #expect(!controller.home.isOn && !data.model.browsing)
    let id = DataController.panelID
    let group = try #require(dock.model.group(holding: id))
    let view = try #require(dock.panel(id)?.view)
    #expect(group.active == id && group.id != tools)
    #expect(dock.model.panels.filter { $0 != id } == before)
    data.model.search = "SQLite"
    let other = try #require(group.tabs.first { $0 != id })
    dock.change { $0.activate(other); $0.maximize(tools) }
    #expect(dock.model.maximized == tools)
    try a3150Open(try #require(dock.groupView(tools)).plusMenu())
    await Task.yield()
    #expect(dock.model.maximized == nil && dock.model.group(holding: id) == group)
    #expect(dock.model.panels.filter { $0 == id }.count == 1)
    #expect(dock.panel(id)?.view === view && data.model.search == "SQLite")
    #expect(!data.model.isRunning && !data.model.busy)
}

@MainActor @Test func a3150_staleMenuCannotBypassASheetOrSwitchControllersOrWindows() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let other = try A905Scene(theme: "graphite")
    defer { other.finish() }
    let controller = scene.controller
    controller.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: "changes")))
    let menu = group.plusMenu()
    let before = scene.dock.model
    let elsewhere = other.dock.model
    let shell = try #require(controller.workShell)
    shell.setSheet(NSView())
    try a3150Open(menu)
    #expect(scene.dock.model == before)
    shell.setSheet(nil)
    controller.root.data = other.controller.data
    #expect(!group.plusMenu().items.contains { $0.identifier == DockPlusID.data })
    try a3150Open(menu)
    #expect(scene.dock.model == before && other.dock.model == elsewhere)
    controller.root.data = controller.data
    other.root.addSubview(group)
    try a3150Open(menu)
    #expect(scene.dock.model == before && other.dock.model == elsewhere)
}
