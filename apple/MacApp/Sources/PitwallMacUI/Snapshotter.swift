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
    /// around it. So each terminal is drawn alone and put at its place.
    ///
    /// Card A926b. Under a view that covers it (a sheet and its scrim, the
    /// list panel), the picture of the whole window holds a stray, mirrored
    /// line of the terminal's text (SwiftTerm's own drawing there): so the
    /// terminal is drawn alone at its place there too, and the view over it
    /// is drawn alone again over the terminal's place only, as the window
    /// shows them, one over the other.
    private static func drawTerminals(under view: NSView, of root: NSView, into bitmap: NSBitmapImageRep) throws {
        if let terminal = view as? SwiftTermSurface {
            guard view !== root, !terminal.isHiddenOrHasHiddenAncestor, !terminal.bounds.isEmpty else { return }
            let frame = terminal.convert(terminal.bounds, to: root)
            let middle = NSPoint(x: frame.midX, y: frame.midY)
            // A point out of the picture is no part of it.
            guard let hit = root.hitTest(root.superview.map { root.convert(middle, to: $0) } ?? middle) else { return }
            try draw(terminal, into: bitmap, of: root, clip: frame)
            // The terminal's own views, or a view around it that takes the click for it, cover nothing.
            guard hit !== terminal, !hit.isDescendant(of: terminal), !terminal.isDescendant(of: hit) else { return }
            try draw(cover(of: terminal, hit: hit), into: bitmap, of: root, clip: frame)
            return
        }
        for child in view.subviews {
            try drawTerminals(under: child, of: root, into: bitmap)
        }
    }

    /// The view over `terminal` at the point where `hit` took a click: of
    /// the views that hold both, the child of the nearest one that holds
    /// `hit`. It is drawn after the terminal, so it is in front of it.
    private static func cover(of terminal: NSView, hit: NSView) -> NSView {
        var view = hit
        while let parent = view.superview, !terminal.isDescendant(of: parent) {
            view = parent
        }
        return view
    }

    /// Draws `view` alone at its place in the picture of `root`, only inside
    /// `clip` (in the coordinates of `root`), over what is there.
    private static func draw(_ view: NSView, into bitmap: NSBitmapImageRep, of root: NSView, clip: NSRect) throws {
        guard let part = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failed() }
        view.cacheDisplay(in: view.bounds, to: part)
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw Failed() }
        // The bitmap counts y from its bottom.
        func flipped(_ rect: NSRect) -> NSRect {
            NSRect(x: rect.minX, y: root.isFlipped ? root.bounds.height - rect.maxY : rect.minY, width: rect.width, height: rect.height)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSBezierPath(rect: flipped(clip)).addClip()
        part.draw(in: flipped(view.convert(view.bounds, to: root)), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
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
