import AppKit

/// Draws a view into a PNG with no window on the screen. Tests and
/// `PitwallApp --screenshot` use it.
@MainActor
public enum Snapshotter {
    public struct Failed: Error {}

    /// Lays `view` out at `size` points and returns it as PNG data at
    /// `scale` pixels for each point.
    public static func png(of view: NSView, size: NSSize, scale: CGFloat = 2) throws -> Data {
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        else { throw Failed() }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failed() }
        return data
    }

    /// The color of the pixel at `point`, in points from the top left of the
    /// view. For tests that check a color of the sheet.
    public static func color(in png: Data, at point: NSPoint, scale: CGFloat = 2) -> NSColor? {
        guard let bitmap = NSBitmapImageRep(data: png) else { return nil }
        return bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.sRGB)
    }
}
