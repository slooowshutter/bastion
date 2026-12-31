import BastionKit
import CoreGraphics
import Foundation

/// One shared desktop. RGB555 halves the raw traffic and fits a 5K screen
/// within the app's single-image budget.
struct VNCDisplay {
    static let pixelBytes = MemoryLayout<UInt16>.size
    static let format = Data([
        0, 0, 0, 0, 16, 15, 0, 1, 0, 31, 0, 31, 0, 31, 10, 5, 0, 0, 0, 0,
    ])

    struct Rect {
        let x: Int
        let y: Int
        let width: Int
        let height: Int

        var rowBytes: Int { width * pixelBytes }
        var count: Int { rowBytes * height }
    }

    let width: Int
    let height: Int
    private(set) var pixels: Data

    init(width: Int, height: Int) throws {
        guard UInt16(exactly: width) != nil, UInt16(exactly: height) != nil, width > 0, height > 0 else {
            throw VNC.Failure.invalidMessage
        }
        let count = width * height * Self.pixelBytes
        guard count <= Limits.attachmentMaxBytes else { throw VNC.Failure.tooLarge }
        self.width = width
        self.height = height
        pixels = Data(count: count)
    }

    func check(_ rect: Rect) throws {
        guard rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0,
              rect.width <= width - rect.x, rect.height <= height - rect.y else {
            throw VNC.Failure.invalidMessage
        }
    }

    private func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * Self.pixelBytes }

    mutating func draw(_ bytes: Data, in rect: Rect) throws {
        try check(rect)
        guard bytes.count == rect.count else { throw VNC.Failure.invalidMessage }
        if bytes.count == pixels.count {
            pixels = bytes
            return
        }
        for row in 0..<rect.height {
            let start = bytes.startIndex + row * rect.rowBytes
            let dest = offset(rect.x, rect.y + row)
            pixels.replaceSubrange(dest..<(dest + rect.rowBytes), with: bytes[start..<(start + rect.rowBytes)])
        }
    }

    mutating func copy(x: Int, y: Int, to rect: Rect) throws {
        try check(rect)
        try check(Rect(x: x, y: y, width: rect.width, height: rect.height))
        // A window can overlap its previous position.
        var bytes = Data()
        bytes.reserveCapacity(rect.count)
        for row in 0..<rect.height {
            let start = offset(x, y + row)
            bytes.append(pixels[start..<(start + rect.rowBytes)])
        }
        try draw(bytes, in: rect)
    }

    func image() throws -> CGImage {
        let info = CGBitmapInfo.byteOrder16Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 5, bitsPerPixel: 16,
                                  bytesPerRow: width * Self.pixelBytes, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { throw VNC.Failure.invalidMessage }
        return image
    }
}
