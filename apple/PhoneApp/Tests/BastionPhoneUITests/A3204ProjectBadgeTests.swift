import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A3204 (CONTRACTS-32.md sections 6 and 8): the iPhone's Drawer and Dashboard show each project's face, the
// image the host sends with the project or its letter tile, as the Mac does.

/// A PNG of 96 by 96 pixels in one color.
private func a3204_png() -> Data {
    let side = 96
    let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.88, green: 0.4, blue: 0.37, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let image = context.makeImage()!
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}

private func a3204_host(_ projects: [BNProject]) throws -> PhoneHost {
    var snapshot = BNHostSnapshot()
    var organization = BNOrganization()
    organization.organizationID = "org-1"
    organization.name = "Personal"
    snapshot.organizations = [organization]
    snapshot.projects = projects
    snapshot.workspaces = projects.map { project in
        var space = BNWorkspace()
        space.workspaceID = "w-" + project.projectID
        space.projectID = project.projectID
        space.name = "Work on " + project.name
        space.state = .ready
        return space
    }
    var lost = BNWorkspace()
    lost.workspaceID = "w-lost"
    lost.name = "No project"
    lost.state = .ready
    snapshot.workspaces.append(lost)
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

private func a3204_project(_ id: String, _ name: String, image: Data = Data(), pick: String = "") -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = name
    project.icon.image = image
    project.icon.pick = pick
    return project
}

@MainActor @Test func a3204_eachRowCarriesItsProjectsFace() throws {
    let png = a3204_png()
    let host = try a3204_host([
        a3204_project("p-blend", "BlendAI", image: png),
        a3204_project("p-tools", "tools"),
        a3204_project("p-kobe", "kobe", image: png, pick: "letter"),
    ])
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date(timeIntervalSince1970: 1_800_000_000))
    func face(_ workspaceID: String) -> ProjectFace?? { rows.first { $0.workspace.id == workspaceID }.map(\.face) }
    #expect(face("w-p-blend") == .some(.image(png)))
    #expect(face("w-p-tools") == .some(ProjectFace.letter(of: "tools")))
    #expect(face("w-p-kobe") == .some(ProjectFace.letter(of: "kobe")))
    #expect(face("w-lost") == .some(nil))
}

#if os(macOS)
/// The badge drawn at 3×, as on the iPhone.
@MainActor
private func a3204_draw(_ face: ProjectFace?) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(content: PhoneProjectBadge(face: face, size: 30))
    renderer.scale = 3
    let image = try #require(renderer.cgImage)
    return NSBitmapImageRep(cgImage: image)
}

@MainActor @Test func a3204_theBadgeDrawsTheImageInARoundedSquare() throws {
    let rep = try a3204_draw(.image(a3204_png()))
    #expect(rep.pixelsWide == 90)
    let middle = try #require(rep.colorAt(x: 45, y: 45)?.usingColorSpace(.sRGB))
    #expect(middle.redComponent > 0.8 && middle.alphaComponent > 0.99)
    // The corner is round.
    #expect((rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05)
}

@MainActor @Test func a3204_theBadgeDrawsTheLetterTileFlat() throws {
    let face = ProjectFace.letter(of: "tools")
    let rep = try a3204_draw(face)
    guard case .letter(_, let hex) = face else { return }
    // The edge of the tile: the color at its tint, and nothing else.
    let edge = try #require(rep.colorAt(x: 45, y: 4)?.usingColorSpace(.sRGB))
    #expect(abs(edge.alphaComponent - ProjectFace.tintAlpha) < 0.08)
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    #expect(abs(edge.redComponent - red) < 0.12)
    #expect((rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05)
}
#endif
