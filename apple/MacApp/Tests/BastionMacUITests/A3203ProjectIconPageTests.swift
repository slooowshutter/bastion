import AppKit
import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

// Card A3203 (CONTRACTS-32.md 8.1): the Icon block of Settings → Projects. Its model is driven against a host that
// answers as the engine would (`IconHost`), so no connection is needed.

private let ref = ProjectSettingsRef(hostID: "h-icons", projectID: "p-shop")

private func grid() -> [BNFoundIcon] {
    [
        foundIcon("public/icon.svg", .favicon, "svg", 180, 180, stock: true, byItself: false),
        foundIcon("public/favicon.svg", .favicon, "svg", 32, 32),
        foundIcon("app/favicon.ico", .favicon, "ico", 256, 256, stock: true, byItself: false),
        foundIcon("ios/AppIcon.appiconset/icon-1024.png", .appIcon, "png", 1024, 1024),
        foundIcon("assets/AppIcon.icns", .appIcon, "icns", 1024, 1024),
        foundIcon("public/logo.svg", .logo, "svg", 64, 64),
        foundIcon("assets/brand-logo.png", .logo, "png", 512, 512),
        foundIcon("assets/logo.webp", .logo, "webp", 0, 0),
        foundIcon("assets/logo-wide.svg", .logo, "svg", 400, 100, byItself: false),
    ]
}

@MainActor
private func host() -> IconHost {
    let host = IconHost()
    host.icons = grid()
    for icon in host.icons { host.files[icon.path] = iconSVG(color: "#5e9bdd") }
    host.files["public/icon.svg"] = iconCSSOnlySVG
    host.files["assets/brand-logo.png"] = iconPNG(512, 512)
    return host
}

@Test func a3203_theGridHasFourGroupsInTheirOrder() {
    let groups = ProjectIconBlockModel.groups(of: grid())
    #expect(groups.map(\.group) == [.favicons, .svg, .png, .other])
    #expect(groups.map { $0.icons.map(\.path) } == [
        ["public/icon.svg", "public/favicon.svg", "app/favicon.ico"],
        ["public/logo.svg", "assets/logo-wide.svg"],
        ["ios/AppIcon.appiconset/icon-1024.png", "assets/brand-logo.png"],
        ["assets/AppIcon.icns", "assets/logo.webp"],
    ])
    // A group with no image is not shown.
    #expect(ProjectIconBlockModel.groups(of: [foundIcon("a/logo.png", .logo, "png", 8, 8)]).map(\.group) == [.png])
    #expect(ProjectIconBlockModel.groups(of: []).isEmpty)
    #expect(ProjectIconBlockModel.Group.allCases.map(\.rawValue) == ["Favicons", "SVG", "PNG", "Other"])
}

@Test func a3203_eachCellSaysItsFormatItsSizeAndATemplate() {
    #expect(ProjectIconBlockModel.caption(of: foundIcon("public/favicon.svg", .favicon, "svg", 0, 0)) == "SVG")
    #expect(ProjectIconBlockModel.caption(of: foundIcon("i.png", .appIcon, "png", 1024, 1024)) == "PNG · 1024×1024")
    #expect(ProjectIconBlockModel.caption(of: foundIcon("app/favicon.ico", .favicon, "ico", 256, 256, stock: true, byItself: false)) == "ICO · 256×256 · Template")
    #expect(ProjectIconBlockModel.caption(of: foundIcon("a.jpeg", .logo, "jpeg", 400, 100)) == "JPEG · 400×100")
}

@Test func a3203_theLineSaysWhereTheIconComesFrom() {
    var icon = BNProjectIcon()
    #expect(ProjectIconBlockModel.line(of: icon) == "Looking…")
    icon.lookedMs = 5
    #expect(ProjectIconBlockModel.line(of: icon) == "Nothing found: the letter")
    icon.source = "public/favicon.svg"
    icon.image = Data([1])
    #expect(ProjectIconBlockModel.line(of: icon) == "Picked by itself · public/favicon.svg")
    icon.pick = "upload"
    icon.source = "upload"
    #expect(ProjectIconBlockModel.line(of: icon) == "Your upload")
    icon.pick = "letter"
    #expect(ProjectIconBlockModel.line(of: icon) == "The letter")
    icon.pick = "assets/logo.svg"
    icon.source = "assets/logo.svg"
    #expect(ProjectIconBlockModel.line(of: icon) == "assets/logo.svg")
}

@MainActor @Test func a3203_loadReadsTheGridAndEachFile() async {
    let host = host()
    let model = ProjectIconBlockModel(ref: ref, run: host.run)
    await model.load()
    #expect(!model.loading)
    #expect(model.problem == nil)
    #expect(model.groups.map(\.group) == [.favicons, .svg, .png, .other])
    #expect(Set(model.files.keys) == Set(grid().map(\.path)))
    #expect(model.undrawable == ["public/icon.svg"])
    // Opening the page picks nothing.
    #expect(host.sets.isEmpty)
    #expect(host.sent.allSatisfy { $0.hostID == ref.hostID })
}

@MainActor @Test func a3203_aClickPicksTheImageAtOnce() async throws {
    let host = host()
    let model = ProjectIconBlockModel(ref: ref, run: host.run)
    await model.load()
    let logo = try #require(grid().first { $0.path == "assets/brand-logo.png" })
    await model.pick(logo)
    let set = try #require(host.sets.last)
    #expect((set.projectID, set.pick, set.source, set.looked) == ("p-shop", "assets/brand-logo.png", "assets/brand-logo.png", false))
    #expect(set.image == ProjectIconRender.png(from: iconPNG(512, 512)))
    #expect(model.problem == nil)
    // A file that does not draw sends nothing.
    let count = host.sets.count
    let stock = try #require(grid().first { $0.path == "public/icon.svg" })
    await model.pick(stock)
    #expect(host.sets.count == count)
    #expect(model.problem == "macOS cannot draw this file")
}

@MainActor @Test func a3203_anUploadTheLetterAndReset() async throws {
    let host = host()
    let model = ProjectIconBlockModel(ref: ref, run: host.run)
    await model.upload(iconPNG(300, 120))
    var set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.looked) == ("upload", "upload", false))
    #expect(set.image == ProjectIconRender.png(from: iconPNG(300, 120)))
    await model.upload(Data("not an image".utf8))
    #expect(host.sets.count == 1)
    #expect(model.problem == "macOS cannot draw this file")
    await model.useLetter()
    set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.image, set.looked) == ("letter", "", Data(), false))
    #expect(model.problem == nil)
    await model.reset()
    set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.image, set.looked) == ("", "", Data(), false))
}

@MainActor @Test func a3203_lookAgainPicksByItselfOnlyWithNoPick() async throws {
    let host = host()
    let model = ProjectIconBlockModel(ref: ref, run: host.run)
    var icon = BNProjectIcon()
    icon.lookedMs = 3
    await model.lookAgain(icon)
    // The stock file is skipped; the first that draws wins.
    let set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.looked) == ("", "public/favicon.svg", true))
    #expect(host.lists == 1)
    // With a pick of the owner: the grid only.
    icon.pick = "upload"
    await model.lookAgain(icon)
    #expect(host.sets.count == 1)
    #expect(host.lists == 2)
}

@MainActor @Test func a3203_theHostsRefusalShowsUnderTheBlock() async throws {
    let host = host()
    host.refuse = "the images of this host are too heavy together"
    let model = ProjectIconBlockModel(ref: ref, run: host.run)
    await model.upload(iconPNG(64, 64))
    #expect(model.problem == "the images of this host are too heavy together")
}
