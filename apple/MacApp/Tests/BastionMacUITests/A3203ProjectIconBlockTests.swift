import AppKit
import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

// Card A3203 (CONTRACTS-32.md 8.1): what the acceptance tests of the Icon block do not reach. Its model against a
// host that answers as the engine would (`IconHost`), its pasteboard, and the Settings window at Projects with the
// block, drawn with BlendAI's own images when this Mac has them (read only).

/// The pictures of these tests, for the review.
private let a3203Shots = URL(fileURLWithPath: "/tmp/a3203-shots")

private let blockRef = ProjectSettingsRef(hostID: "h-icons", projectID: "p-shop")

/// Holds back the first `list_project_icons` until the test lets it answer.
@MainActor
private final class A3203Gate {
    var first = true
    var release: CheckedContinuation<Void, Never>?
}

// MARK: - The model

@MainActor @Test func a3203_anOlderReadOfTheGridThatAnswersLastIsDropped() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg", 32, 32)]
    host.files["public/favicon.svg"] = iconSVG()
    let gate = A3203Gate()
    let run: ProjectIconMaker.Run = { body, hostID in
        if case .listProjectIcons = body, gate.first {
            gate.first = false
            await withCheckedContinuation { gate.release = $0 }
            var old = BNProjectIconList()
            old.icons = [foundIcon("old/logo.png", .logo, "png", 8, 8)]
            return .success(.projectIcons(old))
        }
        return await host.run(body, hostID)
    }
    let model = ProjectIconBlockModel(ref: blockRef, run: run)
    let older = Task { await model.load() }
    try await waitUntil("the first read of the grid waits", seconds: 30) { gate.release != nil }
    await model.load()
    gate.release?.resume()
    await older.value
    #expect(model.groups.map { $0.icons.map(\.path) } == [["public/favicon.svg"]])
    #expect(Set(model.files.keys) == ["public/favicon.svg"])
    #expect(!model.loading)
}

@MainActor @Test func a3203_aClickBeforeTheGridIsReadReadsItsFileFirst() async throws {
    let host = IconHost()
    host.files["assets/brand-logo.png"] = iconPNG(512, 512)
    let model = ProjectIconBlockModel(ref: blockRef, run: host.run)
    await model.pick(foundIcon("assets/brand-logo.png", .logo, "png", 512, 512))
    #expect(host.reads == ["assets/brand-logo.png"])
    let set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.image) == ("assets/brand-logo.png", "assets/brand-logo.png", ProjectIconRender.png(from: iconPNG(512, 512))))
    #expect(host.sent.allSatisfy { $0.hostID == blockRef.hostID })
}

@MainActor @Test func a3203_lookAgainTriesTheFileOfBastionJsonFirst() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg", 32, 32)]
    host.files["public/favicon.svg"] = iconSVG()
    host.files["brand/mark.svg"] = iconSVG(color: "#64b886")
    let model = ProjectIconBlockModel(ref: blockRef, run: host.run)
    var icon = BNProjectIcon()
    icon.filePick = "brand/mark.svg"
    await model.lookAgain(icon)
    let set = try #require(host.sets.last)
    #expect((set.pick, set.source, set.looked) == ("", "brand/mark.svg", true))
    #expect(set.image == ProjectIconRender.png(from: iconSVG(color: "#64b886")))
}

@MainActor @Test func a3203_lookAgainWithNothingThatDrawsSendsNoImage() async throws {
    let host = IconHost()
    host.icons = [
        foundIcon("public/icon.svg", .favicon, "svg", 180, 180, stock: true, byItself: false),
        foundIcon("assets/logo.svg", .logo, "svg", 64, 64),
    ]
    host.files["public/icon.svg"] = iconSVG()
    host.files["assets/logo.svg"] = iconCSSOnlySVG
    let model = ProjectIconBlockModel(ref: blockRef, run: host.run)
    await model.lookAgain(BNProjectIcon())
    let set = try #require(host.sets.last)
    // The stock file draws, but is never picked by itself; the logo draws nothing.
    #expect((set.pick, set.source, set.image, set.looked) == ("", "", Data(), true))
    #expect(model.problem == nil)
}

@MainActor @Test func a3203_aFileTheHostCannotGiveShowsItsMessageAndItsMark() async throws {
    let host = IconHost()
    host.icons = [foundIcon("public/favicon.svg", .favicon, "svg", 32, 32), foundIcon("public/gone.png", .favicon, "png", 32, 32)]
    host.files["public/favicon.svg"] = iconSVG()
    let model = ProjectIconBlockModel(ref: blockRef, run: host.run)
    await model.load()
    #expect(model.problem == "no file public/gone.png")
    #expect(model.undrawable == ["public/gone.png"])
    #expect(model.files.keys.sorted() == ["public/favicon.svg"])
    // "Look again" starts clean: the message goes when the host gives every file.
    host.files["public/gone.png"] = iconPNG(32, 32)
    await model.lookAgain(BNProjectIcon())
    #expect(model.problem == nil)
    #expect(model.undrawable.isEmpty)
}

@MainActor @Test func a3203_aListTheHostRefusesShowsItsMessage() async {
    let run: ProjectIconMaker.Run = { _, _ in .failure(CommandFailure(message: "the main folder is gone")) }
    let model = ProjectIconBlockModel(ref: blockRef, run: run)
    await model.load()
    #expect(model.problem == "the main folder is gone")
    #expect(model.groups.isEmpty && !model.loading)
}

// MARK: - A drop and a paste

@MainActor @Test func a3203_aDropOrAPasteTakesAFileOfTheContractsTypesOrAPicture() throws {
    let board = NSPasteboard(name: NSPasteboard.Name("a3203-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    for name in ["logo.svg", "icon.PNG", "favicon.ico", "AppIcon.icns", "photo.jpeg", "logo.webp"] {
        let url = URL(fileURLWithPath: "/tmp/a3203/\(name)")
        board.clearContents()
        board.writeObjects([url as NSURL])
        #expect(ProjectIconDrop.of(board) == .file(url), "\(name)")
    }
    board.clearContents()
    board.writeObjects([URL(fileURLWithPath: "/tmp/a3203/notes.pdf") as NSURL])
    #expect(ProjectIconDrop.of(board) == nil)
    let png = iconPNG(20, 20)
    board.clearContents()
    board.setData(png, forType: .png)
    #expect(ProjectIconDrop.of(board) == .bytes(png))
    board.clearContents()
    board.setString("not a picture", forType: .string)
    #expect(ProjectIconDrop.of(board) == nil)
}

// MARK: - The page

/// BlendAI's images as the engine lists them (CONTRACTS-32.md section 3), in its order: its sizes read on this Mac
/// on 5 Dec. v0's `icon.svg` and the placeholders are stock files.
private let blendIcons: [BNFoundIcon] = [
    foundIcon("public/favicon/favicon.svg", .favicon, "svg", 256, 256),
    foundIcon("z-trash/v0-library/library/public/icon.svg", .favicon, "svg", 180, 180, stock: true, byItself: false),
    foundIcon("public/icon-192.png", .favicon, "png", 192, 192),
    foundIcon("public/favicon/apple-touch-icon.png", .favicon, "png", 180, 180),
    foundIcon("z-trash/v0-library/library/public/apple-icon.png", .favicon, "png", 180, 180),
    foundIcon("public/favicon/favicon-96x96.png", .favicon, "png", 96, 96),
    foundIcon("public/favicon/favicon.ico", .favicon, "ico", 48, 48),
    foundIcon("assets/blend-logo.svg", .logo, "svg", 464, 464),
    foundIcon("assets/blend-logo.png", .logo, "png", 464, 464),
    foundIcon("assets/blend-logo.ico", .logo, "ico", 32, 32),
    foundIcon("z-trash/v0-library/library/public/placeholder-logo.svg", .logo, "svg", 215, 48, stock: true, byItself: false),
    foundIcon("z-trash/v0-library/library/public/placeholder-logo.png", .logo, "png", 256, 144, stock: true, byItself: false),
]

/// The bytes of BlendAI's images, read only from the owner's clone; on a Mac without it, squares of Notion's colors
/// in their place (and v0's `icon.svg`, which draws nothing), so the test runs anywhere.
private func blendFiles() -> [String: Data] {
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Code/BlendAI")
    var files: [String: Data] = [:]
    for (index, icon) in blendIcons.enumerated() {
        if let data = try? Data(contentsOf: root.appendingPathComponent(icon.path)) {
            files[icon.path] = data
        } else if icon.path.hasSuffix("/icon.svg") {
            files[icon.path] = iconCSSOnlySVG
        } else {
            let hex = String(format: "#%06x", ProjectFace.colors[index % ProjectFace.colors.count])
            files[icon.path] = icon.format == "svg" ? iconSVG(color: hex) : iconPNG(64, 64)
        }
    }
    return files
}

/// The host's answers to the icons' commands, from `icons` and `files`: as `IconHost`, through a connection.
private func blendAnswer(_ icons: [BNFoundIcon], _ files: [String: Data]) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .listProjectIcons(let list)?:
            var answer = BNProjectIconList()
            answer.projectID = list.projectID
            answer.icons = list.projectID == "p-blend" ? icons : []
            return .projectIcons(answer)
        case .readProjectIconFile(let read)?:
            guard let data = files[read.path] else {
                var error = BNError()
                error.message = "no file \(read.path)"
                return .error(error)
            }
            var answer = BNProjectIconFile()
            answer.projectID = read.projectID
            answer.path = read.path
            answer.data = data
            return .projectIconFile(answer)
        default:
            return nil
        }
    }
}

/// BlendAI on the Home Mac, with the icon `pick` (empty: picked by itself, its favicon) and the image of `source`.
private func blendProject(pick: String = "", source: String, files: [String: Data]) -> BNProject {
    var project = a927Project("p-blend", "BlendAI")
    project.icon.pick = pick
    project.icon.source = source
    project.icon.image = files[source].flatMap(ProjectIconRender.png(from:)) ?? Data()
    project.icon.lookedMs = 1_764_950_000_000
    return project
}

/// Notion's light colors, put on the Notion theme as the owner would on the Theme page: every theme of the app is dark.
private let notionLight = ThemeCustom(colors: [
    .window: RGB(red: 0xF7, green: 0xF7, blue: 0xF5), .sheet: RGB(red: 0xFF, green: 0xFF, blue: 0xFF), .raised: RGB(red: 0xFF, green: 0xFF, blue: 0xFF),
    .text: RGB(red: 0x37, green: 0x35, blue: 0x2F), .soft: RGB(red: 0x78, green: 0x77, blue: 0x74), .accent: RGB(red: 0x23, green: 0x83, blue: 0xE2),
])

/// The Settings window at Projects on `source`, in `theme` with `custom` on it, never on the screen.
@MainActor
private final class A3203Window {
    let suite = "a3203-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController

    init(source: ProjectsSource, theme: String, custom: ThemeCustom? = nil) throws {
        _ = NSApplication.shared
        let savedAppearance = AppearanceSettings.current
        AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
        defer { AppearanceSettings.current = savedAppearance }
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
        let groups = SettingsPage.groups.map { $0.map { $0.id == .projects ? SettingsPage.projectsPage(source: source) : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .projects
        layout()
    }

    func layout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    func finish() {
        controller.window?.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window, tall enough for the block and the first rows under it, as a PNG in `/tmp/a3203-shots/`.
    @discardableResult
    func shot(_ name: String, height: CGFloat = 1500) throws -> Data {
        layout()
        try FileManager.default.createDirectory(at: a3203Shots, withIntermediateDirectories: true)
        let png = try controller.picture(size: NSSize(width: SettingsMetrics.width, height: height))
        try png.write(to: a3203Shots.appendingPathComponent(name))
        return png
    }
}

/// Waits until the host was asked for the grid and for each of its files, then lets the block draw them.
@MainActor
private func a3203Read(_ host: A927Host, _ window: A3203Window, files: Int) async throws {
    try await waitUntil("the block read the grid and its files", seconds: 30) {
        await host.commands.count { if case .readProjectIconFile? = $0.body { true } else { false } } >= files
    }
    for _ in 0..<20 {
        window.layout()
        try await Task.sleep(for: .milliseconds(25))
    }
}

@MainActor @Test func a3203_thePageReadsTheGridOfTheProjectShownAndPicksNothing() async throws {
    let files = blendFiles()
    let rig = A927Rig(project: blendProject(source: "public/favicon/favicon.svg", files: files))
    let host = try await rig.connect()
    defer { Task { await rig.stop() } }
    await host.set(answer: blendAnswer(blendIcons, files))
    let window = try A3203Window(source: rig.source, theme: "notion")
    defer { window.finish() }
    try await a3203Read(host, window, files: blendIcons.count)
    let commands = await host.commands
    let lists = commands.compactMap { if case .listProjectIcons(let list)? = $0.body { list.projectID } else { nil } }
    #expect(lists == ["p-blend"])
    let reads = commands.compactMap { if case .readProjectIconFile(let read)? = $0.body { read.path } else { nil } }
    // In the order shown: the favicons, then the SVGs, the PNGs and the others.
    #expect(reads == ProjectIconBlockModel.groups(of: blendIcons).flatMap { $0.icons.map(\.path) })
    #expect(!commands.contains { if case .setProjectIcon? = $0.body { true } else { false } })
}

@MainActor @Test func a3203_aMachineThatIsNotConnectedIsNotAsked() async throws {
    let files = blendFiles()
    let rig = A927Rig(project: blendProject(source: "public/favicon/favicon.svg", files: files))
    let host = try await rig.connect()
    defer { Task { await rig.stop() } }
    await host.set(answer: blendAnswer(blendIcons, files))
    rig.connected = []
    let window = try A3203Window(source: rig.source, theme: "notion")
    defer { window.finish() }
    for _ in 0..<10 {
        window.layout()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(await host.commands.isEmpty)
    try window.shot("a3203-not-connected-notion.png", height: 900)
}

@MainActor @Test func a3203_theBlockDrawsInDarkAndLight() async throws {
    let files = blendFiles()
    let cases: [(name: String, theme: String, custom: ThemeCustom?, pick: String, source: String)] = [
        ("a3203-by-itself-dark.png", "notion", nil, "", "public/favicon/favicon.svg"),
        ("a3203-by-itself-light.png", "notion", notionLight, "", "public/favicon/favicon.svg"),
        ("a3203-picked-dark.png", "graphite", nil, "assets/blend-logo.svg", "assets/blend-logo.svg"),
        ("a3203-letter-light.png", "notion", notionLight, "letter", ""),
    ]
    for shown in cases {
        let rig = A927Rig(project: blendProject(pick: shown.pick, source: shown.source, files: files))
        let host = try await rig.connect()
        await host.set(answer: blendAnswer(blendIcons, files))
        let window = try A3203Window(source: rig.source, theme: shown.theme, custom: shown.custom)
        try await a3203Read(host, window, files: blendIcons.count)
        let png = try window.shot(shown.name)
        #expect(inkShare(of: png, background: window.style.tokens.sheet.color()) > 0.02, "\(shown.name)")
        window.finish()
        await rig.stop()
    }
}
