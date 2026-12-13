import AppKit
import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

// Card S3201 (CONTRACTS-32.md sections 6 and 7): the image that travels, drawn by the Mac from the bytes of a file
// or an upload, and the face drawn at any size.

private let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tests/fixtures/project-icons")

private func alpha(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
    rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
}

@Test func s3201_an_svg_becomes_a_square_png_of_the_side_that_travels() throws {
    let png = try #require(ProjectIconRender.png(from: iconSVG(32, color: "#e0675f")))
    #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    #expect(png.count <= Limits.projectIconMaxBytes)
    let rep = try #require(iconBitmap(png))
    #expect(rep.pixelsWide == Limits.projectIconSides[0])
    #expect(rep.pixelsHigh == Limits.projectIconSides[0])
    let middle = try #require(rep.colorAt(x: 48, y: 48)?.usingColorSpace(.sRGB))
    #expect(middle.redComponent > 0.8 && middle.greenComponent < 0.5 && middle.alphaComponent > 0.99)
}

@Test func s3201_a_wide_image_fits_inside_the_square_and_is_never_cut() throws {
    let png = try #require(ProjectIconRender.png(from: iconPNG(200, 100)))
    let rep = try #require(iconBitmap(png))
    #expect(rep.pixelsWide == 96 && rep.pixelsHigh == 96)
    // 96 wide, 48 high, centered: clear above and below, full in the middle row, edge to edge.
    #expect(alpha(rep, 48, 5) < 0.01)
    #expect(alpha(rep, 48, 90) < 0.01)
    #expect(alpha(rep, 1, 48) > 0.99)
    #expect(alpha(rep, 94, 48) > 0.99)
}

@Test func s3201_an_ico_draws_from_its_largest_frame() throws {
    let ico = try Data(contentsOf: fixtures.appendingPathComponent("next-favicon.ico"))
    let png = try #require(ProjectIconRender.png(from: ico))
    let rep = try #require(iconBitmap(png))
    #expect(rep.pixelsWide == 96)
    // create-next-app's mark is a black disc: dark in the middle of its edge, clear in the corner.
    #expect(alpha(rep, 1, 1) < 0.05)
    #expect(alpha(rep, 48, 4) > 0.9)
}

@Test func s3201_what_draws_nothing_or_cannot_be_read_gives_no_image() throws {
    #expect(ProjectIconRender.png(from: iconCSSOnlySVG) == nil)
    let v0 = try Data(contentsOf: fixtures.appendingPathComponent("v0-icon.svg"))
    #expect(ProjectIconRender.png(from: v0) == nil)
    #expect(ProjectIconRender.png(from: Data("not an image".utf8)) == nil)
    #expect(ProjectIconRender.png(from: Data()) == nil)
}

@Test func s3201_a_heavy_image_is_drawn_again_smaller() throws {
    // Noise does not compress: at 96 pixels its PNG weighs more than the limit; drawn smaller, it fits.
    var generator = SplitMix(seed: 32)
    let side = 256
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32)!
    let bytes = try #require(rep.bitmapData)
    for index in 0..<(side * side * 4) {
        bytes[index] = index % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: generator.next())
    }
    let noise = try #require(rep.representation(using: .png, properties: [:]))
    let png = try #require(ProjectIconRender.png(from: noise))
    #expect(png.count <= Limits.projectIconMaxBytes)
    let small = try #require(iconBitmap(png))
    #expect(small.pixelsWide < Limits.projectIconSides[0])
}

@MainActor @Test func s3201_the_letter_tile_is_a_flat_tint_with_its_letter() throws {
    let image = ProjectIconRender.image(of: .letter("B", color: 0x5E9BDD), side: 40)
    #expect(image.size == NSSize(width: 40, height: 40))
    let tiff = try #require(image.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    let scale = rep.pixelsWide / 40
    // The corner is round: clear. The edge of the tile holds the color at its tint.
    #expect(alpha(rep, 0, 0) < 0.05)
    let edge = alpha(rep, 20 * scale, 2 * scale)
    #expect(abs(edge - ProjectFace.tintAlpha) < 0.08)
}

@MainActor @Test func s3201_an_image_face_is_clipped_to_the_rounded_square() throws {
    let png = try #require(ProjectIconRender.png(from: iconPNG(96, 96)))
    let image = ProjectIconRender.image(of: .image(png), side: 40)
    let tiff = try #require(image.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    let scale = rep.pixelsWide / 40
    #expect(alpha(rep, 0, 0) < 0.05)
    #expect(alpha(rep, 20 * scale, 20 * scale) > 0.99)
}

/// A small generator with a seed, so the noise is the same at each run.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
