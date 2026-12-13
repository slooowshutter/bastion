import AppKit
import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

// Card A3202 (CONTRACTS-32.md 5.1 and 8): the face of each project in the Sidebar, Home and the menus, and the Mac's
// look by itself. The Sidebar is the fixture's dock window in the Notion layout, never on the screen.

private let hostID = "h-icons"

private func iconProject(_ id: String, _ name: String, pick: String = "", source: String = "", image: Data = Data(), looked: UInt64 = 0, filePick: String = "") -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = name
    project.icon.pick = pick
    project.icon.source = source
    project.icon.image = image
    project.icon.lookedMs = looked
    project.icon.filePick = filePick
    return project
}

private func iconHosts(_ projects: [BNProject], hostID: String = hostID) -> [WorkHost] {
    var work = WorkState()
    work.projects = projects
    return [WorkHost(chip: HostChip(id: hostID, name: "the 14", shortName: "14", colorHex: "#4ade80"), work: work)]
}

/// The fixture's dock window in the Notion layout, in settings and folds of its own; the app's back after.
@MainActor
private func withSidebar(_ body: (A905Scene, WorkController, SidebarView) throws -> Void) throws {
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
    let work = try #require(scene.controller.work)
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    scene.root.layoutSubtreeIfNeeded()
    try body(scene, work, panel.sidebar)
}

// MARK: - The faces

@MainActor @Test func a3202_aRowShowsTheFaceOfItsProject() throws {
    try withSidebar { scene, work, sidebar in
        let hosts = work.hosts()
        let fitfight = try #require(hosts.flatMap(\.work.projects).first { $0.projectID == "p-fitfight" })
        let row = try #require(find(sidebar, SidebarID.row(Fixture.chatWorkspaceID)) as? SidebarWorkspaceRow)
        #expect(row.icon.face == ProjectFace.letter(of: fitfight.name))
        #expect(ProjectFaces.face(of: "p-fitfight") == ProjectFace.letter(of: fitfight.name))
        #expect(ProjectFaces.face(of: "p-nobody") == nil)
        #expect(ProjectFaces.face(of: nil) == nil)

        // The host sends an image: every row of the project shows it at the next render.
        let png = try #require(ProjectIconRender.png(from: iconSVG()))
        work.hosts = {
            hosts.map { host in
                var state = host.work
                state.projects = state.projects.map { project in
                    var project = project
                    if project.projectID == "p-fitfight" { project.icon.image = png }
                    return project
                }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        scene.controller.workShell?.render()
        scene.root.layoutSubtreeIfNeeded()
        let drawn = try #require(find(sidebar, SidebarID.row(Fixture.chatWorkspaceID)) as? SidebarWorkspaceRow)
        #expect(drawn.icon.face == .image(png))
        #expect(ProjectFaces.face(of: "p-fitfight") == .image(png))
    }
}

@MainActor @Test func a3202_theFacesFollowTheHosts() {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    ProjectFaces.update(iconHosts([iconProject("p-a", "alpha", image: png), iconProject("p-b", "Beta", pick: "letter", image: png)]))
    #expect(ProjectFaces.face(of: "p-a") == .image(png))
    #expect(ProjectFaces.face(of: "p-b") == ProjectFace.letter(of: "Beta"))
    ProjectFaces.update(iconHosts([iconProject("p-b", "Beta")]))
    #expect(ProjectFaces.face(of: "p-a") == nil)
    ProjectFaces.update([])
}

@MainActor @Test func a3202_anUnknownProjectKeepsThePageGlyph() {
    ProjectFaces.update([])
    let view = ProjectIconView(projectID: nil)
    #expect(view.face == nil)
    let unknown = ProjectIconView(projectID: "p-not-on-any-host")
    #expect(unknown.face == nil)
}

// MARK: - The look by itself

@MainActor
private func look(_ host: IconHost, _ projects: [BNProject], connected: Bool = true) async -> ProjectIconMaker {
    let maker = ProjectIconMaker(run: host.run)
    maker.check(iconHosts(projects), isConnected: { _ in connected })
    await maker.settled()
    return maker
}

@MainActor @Test func a3202_aNewProjectGetsTheFirstFoundIconThatDraws() async throws {
    let host = IconHost()
    host.icons = [
        foundIcon("public/icon.svg", .favicon, "svg", 180, 180, stock: true, byItself: false),
        foundIcon("app/icon.svg", .favicon, "svg", 180, 180),
        foundIcon("public/favicon.svg", .favicon, "svg", 32, 32),
        foundIcon("assets/logo.png", .logo, "png", 512, 512),
    ]
    host.files = [
        "public/icon.svg": iconSVG(color: "#000000"),
        "app/icon.svg": iconCSSOnlySVG,
        "public/favicon.svg": iconSVG(color: "#e0675f"),
        "assets/logo.png": iconPNG(512, 512),
    ]
    _ = await look(host, [iconProject("p-shop", "shop")])
    // The stock file is never read; the CSS-only SVG draws nothing; the favicon wins.
    #expect(host.lists == 1)
    #expect(host.reads == ["app/icon.svg", "public/favicon.svg"])
    let set = try #require(host.sets.first)
    #expect(host.sets.count == 1)
    #expect(set.projectID == "p-shop")
    #expect((set.pick, set.source, set.looked) == ("", "public/favicon.svg", true))
    #expect(set.image == ProjectIconRender.png(from: iconSVG(color: "#e0675f")))
    #expect(host.sent.allSatisfy { $0.hostID == hostID })
}

@MainActor @Test func a3202_theProjectFilesPickComesFirst() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg", 32, 32)]
    host.files = ["public/favicon.svg": iconSVG(), "brand/mark.png": iconPNG(64, 64)]
    _ = await look(host, [iconProject("p-shop", "shop", filePick: "brand/mark.png")])
    #expect(host.reads.first == "brand/mark.png")
    #expect(host.sets.first?.source == "brand/mark.png")
    // Looked already, but the file names another one than the image's: look again.
    let again = IconHost()
    again.icons = host.icons
    again.files = host.files
    _ = await look(again, [iconProject("p-shop", "shop", source: "public/favicon.svg", image: Data([1]), looked: 5, filePick: "brand/mark.png")])
    #expect(again.sets.first?.source == "brand/mark.png")
}

@MainActor @Test func a3202_nothingThatDrawsSendsTheLetter() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.ico", .favicon, "ico", 0, 0), foundIcon("app/icon.svg", .favicon, "svg")]
    host.files = ["public/favicon.ico": Data("broken".utf8), "app/icon.svg": iconCSSOnlySVG]
    _ = await look(host, [iconProject("p-tools", "tools")])
    let set = try #require(host.sets.first)
    #expect((set.pick, set.source, set.image, set.looked) == ("", "", Data(), true))
    // Nothing found at all: the same.
    let empty = IconHost()
    _ = await look(empty, [iconProject("p-notes", "notes")])
    #expect(empty.sets.map(\.source) == [""])
}

@MainActor @Test func a3202_aProjectThatNeedsNoLookIsLeftAlone() async {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg")]
    host.files = ["public/favicon.svg": iconSVG()]
    _ = await look(host, [
        iconProject("p-picked", "picked", pick: "upload", source: "upload", image: Data([1])),
        iconProject("p-letter", "letter", pick: "letter"),
        iconProject("p-looked", "looked", source: "public/favicon.svg", image: Data([1]), looked: 7),
        iconProject("p-looked-none", "none", looked: 7),
    ])
    #expect(host.sent.isEmpty)
    // A host that is not connected is not asked.
    let away = IconHost()
    _ = await look(away, [iconProject("p-new", "new")], connected: false)
    #expect(away.sent.isEmpty)
}

@MainActor @Test func a3202_aLookRunsOncePerProjectAndConnection() async {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg")]
    host.files = ["public/favicon.svg": iconSVG()]
    let projects = [iconProject("p-shop", "shop")]
    let maker = ProjectIconMaker(run: host.run)
    // The host has not published the new icon yet: a second check starts nothing.
    maker.check(iconHosts(projects), isConnected: { _ in true })
    maker.check(iconHosts(projects), isConnected: { _ in true })
    await maker.settled()
    maker.check(iconHosts(projects), isConnected: { _ in true })
    await maker.settled()
    #expect(host.lists == 1)
    #expect(host.sets.count == 1)
}

@MainActor @Test func a3202_aFailedLookWaitsForTheNextConnection() async {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg")]
    host.files = ["public/favicon.svg": iconSVG()]
    host.refuse = "no connection to this host"
    let projects = [iconProject("p-shop", "shop")]
    let maker = ProjectIconMaker(run: host.run)
    maker.check(iconHosts(projects), isConnected: { _ in true })
    await maker.settled()
    #expect(host.sets.count == 1)
    // Still connected: not again.
    maker.check(iconHosts(projects), isConnected: { _ in true })
    await maker.settled()
    #expect(host.sets.count == 1)
    // Seen away, then back: again.
    host.refuse = nil
    maker.check(iconHosts(projects), isConnected: { _ in false })
    maker.check(iconHosts(projects), isConnected: { _ in true })
    await maker.settled()
    #expect(host.sets.count == 2)
}
