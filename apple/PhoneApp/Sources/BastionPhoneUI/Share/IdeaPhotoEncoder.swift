import CoreGraphics
import Foundation
import ImageIO
import BastionKit
import UniformTypeIdentifiers

// Card A1502 (CONTRACTS-15.md 4.2, 5.4). One photo of an idea as it goes to
// the host: JPEG, its long edge at most `Limits.ideaPhotoEdge`, at most
// `Limits.ideaPhotoMaxBytes`. The app and the share extension both use it.
// Bodies by card A1501.

/// A photo ready to send.
public struct EncodedPhoto: Equatable, Sendable {
    /// JPEG bytes.
    public var data: Data
    public var width: Int
    public var height: Int

    public init(data: Data, width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
    }
}

/// Why a photo cannot be added.
public enum IdeaPhotoError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Not an image that ImageIO reads.
    case unreadable
    /// Above the limit even at a long edge of 640.
    case tooLarge

    public var description: String {
        switch self {
        case .unreadable: "This photo could not be added."
        case .tooLarge: "This photo is too large."
        }
    }
}

public enum IdeaPhotoEncoder {
    /// From the bytes of an image file (HEIC, PNG, JPEG…): read with ImageIO
    /// as a thumbnail of `Limits.ideaPhotoEdge` with its transform applied,
    /// then JPEG at 0.8; above `Limits.ideaPhotoMaxBytes`, 0.6, then the long
    /// edge times 0.8 at each step, never below 640.
    public static func encode(_ file: Data) throws -> EncodedPhoto {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw IdeaPhotoError.unreadable
        }
        // The thumbnail decodes only what the size needs, so a 48 MP photo
        // never sits whole in the memory of the share extension.
        return try encode { edge in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: edge,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// From an image already drawn (the window of a screenshot, 4.6), by the
    /// same steps.
    public static func encode(_ image: CGImage) throws -> EncodedPhoto {
        try encode { edge in scaled(image, longEdge: edge) }
    }

    /// The long edge below which a photo is not made smaller (4.2).
    static let smallestEdge = 640

    /// The steps of 4.2, with `image(edge)` the picture at a long edge of at
    /// most `edge`.
    private static func encode(_ image: (Int) -> CGImage?) throws -> EncodedPhoto {
        guard let first = image(Limits.ideaPhotoEdge) else { throw IdeaPhotoError.unreadable }
        guard let best = jpeg(first, quality: 0.8) else { throw IdeaPhotoError.unreadable }
        if best.data.count <= Limits.ideaPhotoMaxBytes { return best }
        guard let smaller = jpeg(first, quality: 0.6) else { throw IdeaPhotoError.unreadable }
        if smaller.data.count <= Limits.ideaPhotoMaxBytes { return smaller }
        var edge = max(first.width, first.height)
        while edge > smallestEdge {
            edge = max(smallestEdge, Int(Double(edge) * 0.8))
            guard let step = image(edge), let encoded = jpeg(step, quality: 0.6) else { throw IdeaPhotoError.unreadable }
            if encoded.data.count <= Limits.ideaPhotoMaxBytes { return encoded }
        }
        throw IdeaPhotoError.tooLarge
    }

    /// JPEG of `image` at `quality`, with no metadata (no place, no camera):
    /// the picture is already turned the right way. An image with alpha is
    /// laid on white first, since JPEG has none.
    private static func jpeg(_ image: CGImage, quality: Double) -> EncodedPhoto? {
        guard let opaque = hasAlpha(image) ? scaled(image, longEdge: max(image.width, image.height)) : image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, opaque, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return EncodedPhoto(data: data as Data, width: opaque.width, height: opaque.height)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    /// `image` drawn opaque on white, its long edge at most `longEdge` (never
    /// made larger), in sRGB, 8 bits a channel.
    private static func scaled(_ image: CGImage, longEdge: Int) -> CGImage? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let ratio = min(1, Double(longEdge) / Double(long))
        let width = max(1, Int((Double(image.width) * ratio).rounded()))
        let height = max(1, Int((Double(image.height) * ratio).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)
        return context.makeImage()
    }
}
