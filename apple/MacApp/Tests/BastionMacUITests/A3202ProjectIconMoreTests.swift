import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A3202: what its acceptance tests do not reach. The look by itself after a reset and past a file the host
// cannot give, and the faces in the menu of New workspace.

private func a3202Hosts(_ project: BNProject) -> [WorkHost] {
    var work = WorkState()
    work.projects = [project]
    return [WorkHost(chip: HostChip(id: "h-more", name: "the 14", shortName: "14", colorHex: "#4ade80"), work: work)]
}

private func a3202Project(_ icon: BNProjectIcon = BNProjectIcon()) -> BNProject {
    var project = BNProject()
    project.projectID = "p-shop"
    project.name = "shop"
    project.icon = icon
    return project
}

@MainActor @Test func a3202_aResetAfterALookIsLookedAtAgain() async {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg")]
    host.files = ["public/favicon.svg": iconSVG()]
    let maker = ProjectIconMaker(run: host.run)
    let fresh = a3202Project()
    maker.check(a3202Hosts(fresh), isConnected: { _ in true })
    await maker.settled()
    // The host publishes the look's result: nothing to do.
    var looked = BNProjectIcon()
    looked.source = "public/favicon.svg"
    looked.image = Data([1])
    looked.lookedMs = 9
    maker.check(a3202Hosts(a3202Project(looked)), isConnected: { _ in true })
    await maker.settled()
    #expect(host.sets.count == 1)
    // The owner resets: the project is as it was at the first look, and a Mac looks again.
    maker.check(a3202Hosts(fresh), isConnected: { _ in true })
    await maker.settled()
    #expect(host.sets.count == 2)
}

@MainActor @Test func a3202_aFileTheHostDoesNotGiveIsPassedOver() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg")]
    host.files = ["public/favicon.svg": iconSVG()]
    let maker = ProjectIconMaker(run: host.run)
    var icon = BNProjectIcon()
    icon.filePick = "brand/gone.svg"
    maker.check(a3202Hosts(a3202Project(icon)), isConnected: { _ in true })
    await maker.settled()
    #expect(host.reads == ["brand/gone.svg", "public/favicon.svg"])
    let set = try #require(host.sets.first)
    #expect((set.source, set.looked) == ("public/favicon.svg", true))
}

@MainActor @Test func a3202_theMenuOfNewWorkspaceShowsTheFaces() throws {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    settings.layout = .notion
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
    }
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let sidebar = try #require((scene.controller.workShell?.view.list as? WorkPanelView)?.sidebar)
    scene.root.layoutSubtreeIfNeeded()
    let menu = sidebar.newWorkspaceMenu()
    let item = try #require(menu.items.first { $0.representedObject as? String == "p-fitfight" })
    #expect(item.image?.size == NSSize(width: SidebarMetrics.glyph, height: SidebarMetrics.glyph))
    #expect(ProjectFaces.face(of: "p-fitfight") == ProjectFace.letter(of: "fitfight"))
}
