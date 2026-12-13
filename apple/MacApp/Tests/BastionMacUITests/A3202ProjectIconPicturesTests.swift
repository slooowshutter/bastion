import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A3202: pictures of the Sidebar and Home in the Notion layout, as `BastionApp --fixture --theme notion --home`
// draws them, in a window that is never shown: Dark (the Notion theme) and Light (the Notion theme with Notion's
// light colors, in a style of the test's own), with the fixture's letter tiles, then with two projects that have an
// image. Into `.build/shots/a3202-<look>-<faces>.png`, with the Sidebar alone and the faces at 16 and 20 points
// beside them, for the review.

/// Notion's light colors: every theme of the app is dark.
private let a3202Light: [ColorKey: RGB] = [
    .window: a3202RGB(0xF7F7F5), .sheet: a3202RGB(0xFFFFFF), .raised: a3202RGB(0xFFFFFF), .text: a3202RGB(0x37352F),
    .soft: a3202RGB(0x787774), .accent: a3202RGB(0x2383E2),
]

private func a3202RGB(_ hex: UInt32) -> RGB {
    RGB(red: UInt8((hex >> 16) & 0xFF), green: UInt8((hex >> 8) & 0xFF), blue: UInt8(hex & 0xFF))
}

/// Two favicons as a project would have them: a blue square with a white bolt, a red square with a white flag.
private let a3202Fitfight = Data(
    ##"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><rect width="32" height="32" rx="7" fill="#2563eb"/><path d="M18 5 8 18h7l-2 9 10-13h-7z" fill="#fff"/></svg>"##.utf8)
private let a3202Pitlane = Data(
    ##"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><rect width="32" height="32" rx="7" fill="#e10600"/><path d="M10 7v18" stroke="#fff" stroke-width="2.4" stroke-linecap="round"/><path d="M11 8h12l-3 4.5 3 4.5H11z" fill="#fff"/></svg>"##.utf8)

/// The window at the web's size, its Sidebar's rectangle, and the faces at 16 and 20 on the Sidebar's color.
@MainActor
private func a3202Shot(_ dock: DockWindowController, _ name: String) throws -> Data {
    let content = try #require(dock.window?.contentView)
    content.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: content, size: content.bounds.size)
    try png.write(to: shotsDir.appendingPathComponent("a3202-\(name).png"))
    let sidebar = try #require((dock.workShell?.view.list as? WorkPanelView)?.sidebar)
    let rect = sidebar.convert(sidebar.bounds, to: content)
    // The PNG's rows go down from the top; the content view's go up.
    let crop = CGRect(x: rect.minX * 2, y: (content.bounds.height - rect.maxY) * 2, width: rect.width * 2, height: min(rect.height, 520) * 2)
    let full = try #require(NSBitmapImageRep(data: png)?.cgImage?.cropping(to: crop))
    try #require(NSBitmapImageRep(cgImage: full).representation(using: .png, properties: [:]))
        .write(to: shotsDir.appendingPathComponent("a3202-\(name)-sidebar.png"))
    return png
}

/// Each face of `projects` at 16 and 20 points, at 4 pixels a point, on the Sidebar's color of the theme in front.
@MainActor
private func a3202Faces(_ projects: [BNProject], _ name: String) throws {
    let sides: [CGFloat] = [16, 20]
    let gap: CGFloat = 12
    let size = NSSize(width: gap + CGFloat(projects.count) * (sides.reduce(0, +) + 3 * gap), height: 20 + 2 * gap)
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 4), pixelsHigh: Int(size.height * 4), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    SidebarColors.frame.setFill()
    NSRect(origin: .zero, size: size).fill()
    var x = gap
    for project in projects {
        let face = try #require(ProjectFace.of(project))
        for side in sides {
            ProjectIconRender.image(of: face, side: side).draw(in: NSRect(x: x, y: gap + (20 - side) / 2, width: side, height: side))
            x += side + gap
        }
        x += gap
    }
    NSGraphicsContext.restoreGraphicsState()
    try #require(rep.representation(using: .png, properties: [:])).write(to: shotsDir.appendingPathComponent("a3202-\(name)-faces.png"))
}

@MainActor
private func a3202Pictures(light: Bool) throws -> (letters: Data, images: Data) {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let suite = "a3202-\(UUID().uuidString)"
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
        UserDefaults.standard.removePersistentDomain(forName: suite)
        Theme.style = Theme.defaultStyle
    }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    if light { style.setCustom(ThemeCustom(colors: a3202Light), for: "notion") }
    // The Notion theme puts the Notion layout in front, in the test's settings.
    style.select("notion")
    let look = light ? "light" : "dark"
    let dock = try Fixture.dockWindow(style: style)
    dock.window?.setContentSize(Theme.Metric.referenceSize)
    dock.attachDashboardSample()
    dock.showSidebarSample()
    dock.showHomeSample("overview")
    let work = try #require(dock.work)
    let letters = try a3202Shot(dock, "\(look)-letters")

    // Two projects found an image, as the Mac's look sends it: the host publishes them, the next render shows them.
    let images = ["p-fitfight": try #require(ProjectIconRender.png(from: a3202Fitfight)), "p-pitlane": try #require(ProjectIconRender.png(from: a3202Pitlane))]
    let hosts = work.hosts
    work.hosts = {
        hosts().map { host in
            var state = host.work
            state.projects = state.projects.map { project in
                var project = project
                if let image = images[project.projectID] {
                    project.icon.source = "public/favicon.svg"
                    project.icon.image = image
                    project.icon.lookedMs = 1
                }
                return project
            }
            return WorkHost(chip: host.chip, work: state)
        }
    }
    dock.workShell?.render()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    let shown = try a3202Shot(dock, "\(look)-images")
    try a3202Faces(work.hosts().flatMap(\.work.projects), look)
    #expect(ProjectFaces.face(of: "p-pitlane") == images["p-pitlane"].map(ProjectFace.image))
    #expect(ProjectFaces.face(of: "p-ide") == ProjectFace.letter(of: "ide"))
    return (letters, shown)
}

@MainActor @Test func a3202_picturesOfTheSidebarAndHomeDarkAndLight() throws {
    let dark = try a3202Pictures(light: false)
    let light = try a3202Pictures(light: true)
    // Each picture is another one: the images came, and the light window is not the dark one.
    #expect(Set([dark.letters, dark.images, light.letters, light.images]).count == 4)
}
