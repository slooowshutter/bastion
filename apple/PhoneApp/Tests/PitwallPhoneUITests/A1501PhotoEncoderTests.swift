import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1501 (CONTRACTS-15.md 4.2, 4.8): the encoding of a photo of an idea,
// a large one, a tall one and a turned one (EXIF), to the limits.

/// An image of `width` by `height` made in code. `noise` from 0 to 255 adds
/// a seeded grain over a gradient, so the JPEG is as heavy as a photo (or
/// heavier); `left` and `right` colour the two halves when given.
func a1501_image(
    width: Int, height: Int, noise: Int = 0, alpha: Bool = false,
    left: (UInt8, UInt8, UInt8)? = nil, right: (UInt8, UInt8, UInt8)? = nil
) -> CGImage {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    for y in 0..<height {
        for x in 0..<width {
            let at = (y * width + x) * 4
            var colour: (UInt8, UInt8, UInt8) = (UInt8(x * 255 / max(1, width - 1)), UInt8(y * 255 / max(1, height - 1)), 128)
            if let left, x < width / 2 { colour = left }
            if let right, x >= width / 2 { colour = right }
            var grain = [0, 0, 0]
            if noise > 0 {
                for channel in 0..<3 {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    grain[channel] = Int(seed >> 33) % (noise + 1) - noise / 2
                }
            }
            pixels[at] = UInt8(clamping: Int(colour.0) + grain[0])
            pixels[at + 1] = UInt8(clamping: Int(colour.1) + grain[1])
            pixels[at + 2] = UInt8(clamping: Int(colour.2) + grain[2])
            pixels[at + 3] = alpha && x < width / 2 ? 0 : 255
        }
    }
    if alpha {
        // Premultiplied: a clear pixel holds no colour.
        for at in stride(from: 0, to: pixels.count, by: 4) where pixels[at + 3] == 0 {
            pixels[at] = 0; pixels[at + 1] = 0; pixels[at + 2] = 0
        }
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
        bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

/// The file of `image` as `type`, with `orientation` (EXIF, 1 to 8) when given.
func a1501_file(_ image: CGImage, type: UTType = .jpeg, quality: Double = 0.95, orientation: Int? = nil) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
    if let orientation { options[kCGImagePropertyOrientation] = orientation }
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

/// The photo decoded again, as the host or a screen sees it.
func a1501_decode(_ photo: EncodedPhoto) -> CGImage {
    let source = CGImageSourceCreateWithData(photo.data as CFData, nil)!
    return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}

/// The colour at `x`, `y` (from the top left) of `image`.
func a1501_pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
    var pixel = [UInt8](repeating: 0, count: 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    pixel.withUnsafeMutableBytes { bytes in
        let context = CGContext(
            data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // Moves the image so its pixel (x, y) lands on the one pixel.
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    }
    return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
}

/// Every rule of 4.2 that holds for any photo.
func a1501_checkLimits(_ photo: EncodedPhoto) {
    #expect(photo.data.count <= Limits.ideaPhotoMaxBytes)
    #expect(Array(photo.data.prefix(3)) == [0xFF, 0xD8, 0xFF])
    #expect(max(photo.width, photo.height) <= Limits.ideaPhotoEdge)
    #expect(max(photo.width, photo.height) >= 640 || max(photo.width, photo.height) < Limits.ideaPhotoEdge)
    let decoded = a1501_decode(photo)
    #expect(decoded.width == photo.width && decoded.height == photo.height)
}

@Test func a1501_aLargePhotoIsMadeSmallerUntilItFits() throws {
    // 3600 by 2400 of heavy grain: far above the limit at 2560 and at 0.6.
    let file = a1501_file(a1501_image(width: 3_600, height: 2_400, noise: 140))
    #expect(file.count > Limits.ideaPhotoMaxBytes)
    let photo = try IdeaPhotoEncoder.encode(file)
    a1501_checkLimits(photo)
    #expect(max(photo.width, photo.height) < Limits.ideaPhotoEdge)
    #expect(max(photo.width, photo.height) >= IdeaPhotoEncoder.smallestEdge)
    // The shape stays: 3 to 2.
    #expect(abs(Double(photo.width) / Double(photo.height) - 1.5) < 0.01)
}

@Test func a1501_aLargeCalmPhotoKeepsTheLongEdgeOfThePhone() throws {
    let file = a1501_file(a1501_image(width: 3_000, height: 2_250, noise: 6))
    let photo = try IdeaPhotoEncoder.encode(file)
    a1501_checkLimits(photo)
    #expect(photo.width == Limits.ideaPhotoEdge)
    #expect(photo.height == 1_920)
}

@Test func a1501_aTallPhotoHasItsHeightAtTheEdge() throws {
    let file = a1501_file(a1501_image(width: 1_200, height: 6_000), type: .png)
    let photo = try IdeaPhotoEncoder.encode(file)
    a1501_checkLimits(photo)
    #expect(photo.height == Limits.ideaPhotoEdge)
    #expect(photo.width == 512)
}

@Test func a1501_aTurnedPhotoStandsTheRightWay() throws {
    // Stored 400 by 200, red on the left, blue on the right, with EXIF 6
    // (turn a quarter clockwise to show): it shows 200 by 400, red on top.
    let stored = a1501_image(width: 400, height: 200, left: (220, 30, 30), right: (30, 30, 220))
    let photo = try IdeaPhotoEncoder.encode(a1501_file(stored, orientation: 6))
    a1501_checkLimits(photo)
    #expect(photo.width == 200 && photo.height == 400)
    let decoded = a1501_decode(photo)
    let top = a1501_pixel(decoded, 100, 60)
    let bottom = a1501_pixel(decoded, 100, 340)
    #expect(top.0 > 150 && top.2 < 90, "top is \(top)")
    #expect(bottom.2 > 150 && bottom.0 < 90, "bottom is \(bottom)")
    // No orientation is left in the file: the pixels stand already.
    let source = CGImageSourceCreateWithData(photo.data as CFData, nil)!
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
}

@Test func a1501_aSmallPhotoIsNotMadeLarger() throws {
    let photo = try IdeaPhotoEncoder.encode(a1501_file(a1501_image(width: 300, height: 200), type: .png))
    a1501_checkLimits(photo)
    #expect(photo.width == 300 && photo.height == 200)
}

@Test func a1501_aClearPartBecomesWhite() throws {
    let photo = try IdeaPhotoEncoder.encode(a1501_file(a1501_image(width: 200, height: 100, alpha: true), type: .png))
    let clear = a1501_pixel(a1501_decode(photo), 20, 50)
    #expect(clear.0 > 240 && clear.1 > 240 && clear.2 > 240, "clear part is \(clear)")
}

@Test func a1501_somethingThatIsNotAnImageIsRefused() {
    #expect(throws: IdeaPhotoError.unreadable) { try IdeaPhotoEncoder.encode(Data("not a photo".utf8)) }
    #expect(throws: IdeaPhotoError.unreadable) { try IdeaPhotoEncoder.encode(Data()) }
    #expect(IdeaPhotoError.unreadable.description == "This photo could not be added.")
    #expect(IdeaPhotoError.tooLarge.description == "This photo is too large.")
}

@Test func a1501_aWindowDrawnForAScreenshotIsEncodedTheSameWay() throws {
    // The window of an iPhone 15 Pro at 3x: under the edge, kept whole.
    let window = try IdeaPhotoEncoder.encode(a1501_image(width: 1_179, height: 2_556))
    a1501_checkLimits(window)
    #expect(window.width == 1_179 && window.height == 2_556)
    // Wider than the edge: made smaller, the shape kept.
    let wide = try IdeaPhotoEncoder.encode(a1501_image(width: 3_000, height: 1_000))
    a1501_checkLimits(wide)
    #expect(wide.width == Limits.ideaPhotoEdge && wide.height == 853)
    // Heavy: the same steps as a file.
    let heavy = try IdeaPhotoEncoder.encode(a1501_image(width: 3_000, height: 2_000, noise: 140))
    a1501_checkLimits(heavy)
    #expect(max(heavy.width, heavy.height) < Limits.ideaPhotoEdge)
}
