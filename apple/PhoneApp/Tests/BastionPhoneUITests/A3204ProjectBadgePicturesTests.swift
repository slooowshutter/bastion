import Foundation
import ImageIO
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A3204: what the acceptance tests do not reach, and the pictures of the Drawer and the Dashboard with the
// faces of a host where two projects have an image and two have none.

/// A PNG of 96 by 96 pixels, as a Mac sends it (`PROJECT_ICON_SIDE`), drawn by `draw` on a clear square.
private func a3204_icon(_ draw: (CGContext, CGFloat) -> Void) throws -> Data {
    let side = 96
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    draw(context, CGFloat(side))
    let image = try #require(context.makeImage())
    let out = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return out as Data
}

/// An app icon: a square of its own color to the edges, three white rings that cross.
private func a3204_blendIcon() throws -> Data {
    try a3204_icon { context, side in
        context.setFillColor(CGColor(srgbRed: 0.31, green: 0.27, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(side * 0.07)
        let radius = side * 0.2
        for (x, y) in [(0.38, 0.58), (0.62, 0.58), (0.5, 0.38)] {
            context.strokeEllipse(in: CGRect(x: side * x - radius, y: side * y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

/// A favicon on a clear square: a red disc with a white bolt.
private func a3204_fitfightIcon() throws -> Data {
    try a3204_icon { context, side in
        context.setFillColor(CGColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1))
        context.fillEllipse(in: CGRect(x: side * 0.08, y: side * 0.08, width: side * 0.84, height: side * 0.84))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        let bolt: [(CGFloat, CGFloat)] = [(0.55, 0.8), (0.33, 0.47), (0.48, 0.47), (0.43, 0.2), (0.67, 0.55), (0.52, 0.55)]
        context.move(to: CGPoint(x: side * bolt[0].0, y: side * bolt[0].1))
        for (x, y) in bolt.dropFirst() { context.addLine(to: CGPoint(x: side * x, y: side * y)) }
        context.closePath()
        context.fillPath()
    }
}

private func a3204_project(_ id: String, _ name: String, image: Data = Data()) -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = name
    project.icon.image = image
    return project
}

/// A host with `projects` and, for each workspace, its ID, project and name.
private func a3204_host(_ projects: [BNProject], _ workspaces: [(String, String, String)]) throws -> PhoneHost {
    var snapshot = BNHostSnapshot()
    var organization = BNOrganization()
    organization.organizationID = "org-1"
    organization.name = "Personal"
    snapshot.organizations = [organization]
    snapshot.projects = projects
    snapshot.workspaces = workspaces.map { id, projectID, name in
        var space = BNWorkspace()
        space.workspaceID = id
        space.projectID = projectID
        space.name = name
        space.state = .ready
        return space
    }
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: "h1", name: "the 14", shortName: "14", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d-1")
    var reset = BNHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    return PhoneHost(record: record, state: .ready, row: nil, host: host, work: work, catchingUp: false)
}

@MainActor @Test func a3204_aProjectTheHostDoesNotListHasNoFace() throws {
    let host = try a3204_host([a3204_project("p-kept", "kept")], [("w-kept", "p-kept", "Kept"), ("w-gone", "p-gone", "Gone")])
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date(timeIntervalSince1970: 1_800_000_000))
    #expect(rows.first { $0.workspace.id == "w-kept" }?.face == ProjectFace.letter(of: "kept"))
    let gone = try #require(rows.first { $0.workspace.id == "w-gone" })
    #expect(gone.face == nil)
    #expect(gone.projectID == "p-gone")
}

@MainActor @Test func a3204_theSampleRowsWearLetterTiles() {
    for row in PhoneDrawerSample.rows {
        guard case .letter? = row.face else {
            Issue.record("\(row.workspace.id) has no letter tile")
            continue
        }
    }
    let ide = PhoneDrawerSample.rows.first { $0.workspace.id == "ws-ide" }
    #expect(ide?.face == ProjectFace.letter(of: "ide"))
    #expect(ide?.projectID == "p-ide")
}

#if os(macOS)
@MainActor
private func a3204_rep(_ view: some View, scale: CGFloat = 3) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
}

@MainActor @Test func a3204_anImageThatDoesNotDecodeShowsThePage() throws {
    // Bytes that are no image draw the quiet tile of an unknown project, not an empty square.
    let rep = try a3204_rep(PhoneProjectBadge(face: .image(Data("no image".utf8)), size: 30).environment(\.colorScheme, .light))
    let edge = try #require(rep.colorAt(x: 45, y: 4)?.usingColorSpace(.sRGB))
    #expect(abs(edge.alphaComponent - ProjectFace.tintAlpha) < 0.08)
    #expect((rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05)
}

@MainActor @Test func a3204_aClearImageKeepsItsClear() throws {
    // A favicon on a clear square gets no background of its own: its corners stay clear.
    let rep = try a3204_rep(PhoneProjectBadge(face: .image(try a3204_fitfightIcon()), size: 30))
    #expect((rep.colorAt(x: 6, y: 6)?.alphaComponent ?? 1) < 0.05)
    let middle = try #require(rep.colorAt(x: 30, y: 60)?.usingColorSpace(.sRGB))
    #expect(middle.redComponent > 0.85 && middle.alphaComponent > 0.99)
}

/// The rows of the pictures: two projects with an image, two with their letter, and a workspace of no project.
@MainActor
private func a3204_pictureRows() throws -> [PhoneDrawerRow] {
    let host = try a3204_host(
        [
            a3204_project("p-blend", "Blend", image: try a3204_blendIcon()),
            a3204_project("p-fitfight", "fitfight", image: try a3204_fitfightIcon()),
            a3204_project("p-tools", "tools"),
            a3204_project("p-kobe", "kobe"),
        ],
        [
            ("w-tie", "p-fitfight", "Standings tie-break"),
            ("w-ide", "p-blend", "Model picker in the composer"),
            ("w-kobe", "p-kobe", "Kobe stats page"),
            ("w-lint", "p-tools", "Lint rules for the CLI"),
            ("w-strava", "p-fitfight", "Strava sync"),
            ("w-notes", "", "Scratch notes"),
        ])
    let looks: [String: (PhoneAgentState, String, Int, BNWorkspaceStage?)] = [
        "w-tie": (.needsYou, "Wants to run a command", 5, .building),
        "w-ide": (.working, "Running the scoring tests", 120, .building),
        "w-kobe": (.working, "Drawing the season chart", 180, .building),
        "w-lint": (.unread, "The three rules pass on every file.", 3_600, .readyForPr),
        "w-strava": (.idle, "The sync keeps to the terms now.", 5 * 3_600, .readyToMerge),
        "w-notes": (.failed, "Stopped: the usage limit is reached", 2 * 86_400, .inReview),
    ]
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date(timeIntervalSince1970: 1_800_000_000))
    return rows.map { row in
        var row = row
        if let look = looks[row.workspace.id] {
            row.workspace.state = look.0
            row.workspace.detail = look.1
            row.workspace.ageSeconds = look.2
            row.stage = look.3
        }
        return row
    }
    .sorted { ($0.workspace.ageSeconds, $0.workspace.id) < ($1.workspace.ageSeconds, $1.workspace.id) }
}

@MainActor @Test func a3204_pictures_of_the_drawer_and_the_dashboard() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".context/a3204")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let rows = try a3204_pictureRows()
    #expect(rows.filter { if case .image? = $0.face { true } else { false } }.count == 3)
    #expect(rows.contains { $0.face == nil })
    let drawer = PhoneDrawerValues(
        rows: rows, place: .dashboard, needsYou: 1, accountName: "Personal", accountDetail: "Claude account b · Max 20x", usage: 0.21,
        machines: PhoneSample.machines)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 1, machines: PhoneSample.machines)
    #expect(home.ship.count == 2 && home.working.count == 2)
    let saved = PhoneSnapshot.colorScheme
    defer { PhoneSnapshot.colorScheme = saved }
    for scheme in [ColorScheme.dark, .light] {
        let name = scheme == .dark ? "dark" : "light"
        PhoneSnapshot.colorScheme = scheme
        let screens: [(String, AnyView)] = [
            (
                "drawer",
                AnyView(
                    PhoneDrawerShell(open: .constant(true)) {
                        PhoneHomeScreen(values: home).environment(\.phoneDrawerMenu, {})
                    } drawer: {
                        PhoneDrawer(values: drawer, actions: PhoneDrawerActions())
                    })
            ),
            ("dashboard", AnyView(PhoneHomeScreen(values: home).environment(\.phoneDrawerMenu, {}))),
        ]
        for (screen, view) in screens {
            // The whole screen, its scroll view laid out in a window that is never shown.
            let png = try PhoneSnapshot.png(drawing: view)
            try png.write(to: folder.appendingPathComponent("\(screen)-\(name).png"))
            #expect(png.count > 20_000)
        }
        // The sample of `--screen`, each of its projects in its letter tile.
        for screen in [PhoneScreen.drawer, .home] {
            try PhoneSnapshot.png(of: screen).write(to: folder.appendingPathComponent("sample-\(screen)-\(name).png"))
        }
        // The faces alone at 3×, each look on the drawer and on a card, through `ImageRenderer`.
        let faces: [ProjectFace?] = rows.map(\.face).reduce(into: []) { kept, face in
            if !kept.contains(face) { kept.append(face) }
        }
        let strip = VStack(spacing: 0) {
            ForEach([PhoneTheme.Color.drawer, PhoneTheme.Color.surface].indices, id: \.self) { index in
                HStack(spacing: 18) {
                    ForEach(faces.indices, id: \.self) { place in
                        PhoneProjectBadge(face: faces[place], size: 30, state: place == 1 ? .working : place == 3 ? .needsYou : .idle)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .background([PhoneTheme.Color.drawer, PhoneTheme.Color.surface][index])
            }
        }
        .frame(width: 402)
        .environment(\.phoneStillPicture, true)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: strip)
        renderer.scale = 3
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("faces-\(name).png"))
        #expect(png.count > 5_000)
    }
}
#endif
