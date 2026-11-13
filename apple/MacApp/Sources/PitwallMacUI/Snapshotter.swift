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
        try drawTerminals(under: view, of: view, into: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failed() }
        return data
    }

    /// A terminal that sits deep in the views (in the Terminal drawer) draws
    /// nothing into a picture of the whole window: SwiftTerm draws its text
    /// only when the picture is of the terminal itself or of the view just
    /// around it. So each terminal is drawn alone and put at its place. One
    /// that another view covers (a sheet, the list panel) is left out.
    private static func drawTerminals(under view: NSView, of root: NSView, into bitmap: NSBitmapImageRep) throws {
        if let terminal = view as? SwiftTermSurface {
            guard view !== root, !terminal.isHiddenOrHasHiddenAncestor, !terminal.bounds.isEmpty else { return }
            let frame = terminal.convert(terminal.bounds, to: root)
            let middle = NSPoint(x: frame.midX, y: frame.midY)
            let hit = root.hitTest(root.superview.map { root.convert(middle, to: $0) } ?? middle)
            guard hit === terminal || hit?.isDescendant(of: terminal) == true else { return }
            guard let part = terminal.bitmapImageRepForCachingDisplay(in: terminal.bounds) else { throw Failed() }
            terminal.cacheDisplay(in: terminal.bounds, to: part)
            guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw Failed() }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            // The bitmap counts y from its bottom.
            let y = root.isFlipped ? root.bounds.height - frame.maxY : frame.minY
            part.draw(in: NSRect(x: frame.minX, y: y, width: frame.width, height: frame.height))
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        for child in view.subviews {
            try drawTerminals(under: child, of: root, into: bitmap)
        }
    }

    /// The color of the pixel at `point`, in points from the top left of the
    /// view. For tests that check a color of the sheet.
    ///
    /// It reads the bytes of the pixel in the color space of the picture.
    /// `colorAt` is not used: it tags the bytes of a decoded PNG as Generic
    /// RGB, and the change to sRGB then makes a dark gray brighter by about
    /// 5/255 (found by card A29).
    public static func color(in png: Data, at point: NSPoint, scale: CGFloat = 2) -> NSColor? {
        guard let bitmap = NSBitmapImageRep(data: png) else { return nil }
        let x = Int(point.x * scale)
        let y = Int(point.y * scale)
        guard (0..<bitmap.pixelsWide).contains(x), (0..<bitmap.pixelsHigh).contains(y) else { return nil }
        var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&raw, atX: x, y: y)
        let top = CGFloat((1 << bitmap.bitsPerSample) - 1)
        var parts = raw.map { CGFloat($0) / top }
        if bitmap.hasAlpha {
            // NSColor wants the alpha last and not multiplied in.
            if bitmap.bitmapFormat.contains(.alphaFirst) { parts.append(parts.removeFirst()) }
            let alpha = parts[parts.count - 1]
            if !bitmap.bitmapFormat.contains(.alphaNonpremultiplied), alpha > 0 {
                for index in 0..<(parts.count - 1) { parts[index] = min(1, parts[index] / alpha) }
            }
        }
        return NSColor(colorSpace: bitmap.colorSpace, components: &parts, count: parts.count).usingColorSpace(.sRGB)
    }
}
