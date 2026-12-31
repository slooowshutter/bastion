import AppKit
import BastionKit
import ImageIO
import UniformTypeIdentifiers

/// Card S3201 (CONTRACTS-32.md sections 6 and 7). The Mac draws a project's icon: the small PNG that travels with
/// the project, made from a file of the project or an upload, and the face (that image, or the letter tile) at any
/// size for the Sidebar, Home, menus and the Icon block of Settings → Projects.
enum ProjectIconRender {
    /// The image that travels, from the bytes of a file or an upload: fitted inside a square of the first side of
    /// `Limits.projectIconSides` that weighs at most `Limits.projectIconMaxBytes`, centered, never cut, on a clear
    /// background. nil when macOS cannot read the bytes, when every pixel is clear (an SVG styled with CSS draws
    /// nothing), or when no side fits.
    nonisolated static func png(from data: Data) -> Data? {
        guard let source = picture(of: data) else { return nil }
        for side in Limits.projectIconSides {
            guard let png = square(source, side: side) else { return nil }
            if png.count <= Limits.projectIconMaxBytes { return png }
        }
        return nil
    }

    /// The face at `side` points: the image fitted inside a rounded square (the corner of `ProjectFace.cornerRatio`),
    /// on a tile when it could not be seen without one, or the letter tile, flat. Drawn again at each size and scale it
    /// is shown at.
    @MainActor static func image(of face: ProjectFace, side: CGFloat) -> NSImage {
        let corner = side * ProjectFace.cornerRatio
        switch face {
        case .image(let data):
            let picture = NSImage(data: data)
            let tile = picture.flatMap(tile(under:))
            return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner).addClip()
                if let tile {
                    tile.setFill()
                    rect.fill()
                }
                let box = tile == nil ? rect : rect.insetBy(dx: side / 8, dy: side / 8)
                picture?.draw(in: fit(picture?.size ?? rect.size, in: box), from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
        case .letter(let letter, let hex):
            let color = SidebarMetrics.iconColor(hex)
            let font = Theme.style.font(side * ProjectFace.letterRatio, .semibold)
            return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                color.withAlphaComponent(ProjectFace.tintAlpha).setFill()
                NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner).fill()
                let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: color])
                let width = text.size().width
                // Centered on its capital height: the descender sits below the line the letter stands on.
                let base = (rect.height - font.capHeight) / 2
                text.draw(at: NSPoint(x: rect.midX - width / 2, y: base + font.descender))
                return true
            }
        }
    }

    /// The tile under a picture that cannot be seen on the window: a dark mark with no background of its own in a dark
    /// theme gets white, a light one in a light theme black. nil for every other picture.
    @MainActor private static func tile(under picture: NSImage) -> NSColor? {
        let side = 16
        guard let window = SidebarColors.frame.usingColorSpace(.sRGB), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        picture.draw(in: fit(picture.size, in: CGRect(x: 0, y: 0, width: side, height: side)), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        func light(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var cover: CGFloat = 0, mark: CGFloat = 0
        for pixel in 0..<(side * side) {
            let at = pixel * 4
            mark += light(CGFloat(bytes[at]), CGFloat(bytes[at + 1]), CGFloat(bytes[at + 2]))
            cover += CGFloat(bytes[at + 3])
        }
        // A picture that fills its square has its own background, whatever its color.
        guard cover > 0, cover < 0.9 * 255 * CGFloat(side * side) else { return nil }
        mark /= cover
        let behind = light(window.redComponent, window.greenComponent, window.blueComponent)
        guard abs(mark - behind) < 0.25 else { return nil }
        return mark < 0.5 ? .white : .black
    }

    // MARK: Reading

    /// The picture in `data`: an SVG through `NSImage`, anything else through ImageIO from its largest frame (an
    /// ICO or an ICNS holds several sizes).
    private nonisolated static func picture(of data: Data) -> Picture? {
        if isSVG(data) {
            guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
            return .vector(image)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var best: (index: Int, pixels: Int)?
        for index in 0..<CGImageSourceGetCount(source) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
            if best == nil || width * height > best?.pixels ?? 0 { best = (index, width * height) }
        }
        guard let best, let image = CGImageSourceCreateImageAtIndex(source, best.index, nil) else { return nil }
        return .bitmap(image)
    }

    /// An SVG starts with markup and names an `svg` element near its top.
    private nonisolated static func isSVG(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        return head.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") && head.contains("<svg")
    }

    private enum Picture {
        case vector(NSImage)
        case bitmap(CGImage)

        var size: CGSize {
            switch self {
            case .vector(let image): image.size
            case .bitmap(let image): CGSize(width: image.width, height: image.height)
            }
        }
    }

    // MARK: Drawing

    /// The picture fitted inside a clear square of `side` pixels, as a PNG. nil when every pixel is clear.
    private nonisolated static func square(_ picture: Picture, side: Int) -> Data? {
        guard
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        let box = fit(picture.size, in: CGRect(x: 0, y: 0, width: side, height: side))
        switch picture {
        case .bitmap(let image):
            context.draw(image, in: box)
        case .vector(let image):
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let image = context.makeImage(), drawsSomething(context, side: side) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// True when a pixel of the context is not clear (its alpha above 2 percent).
    private nonisolated static func drawsSomething(_ context: CGContext, side: Int) -> Bool {
        guard let base = context.data else { return false }
        let bytes = base.bindMemory(to: UInt8.self, capacity: side * side * 4)
        for pixel in 0..<(side * side) where bytes[pixel * 4 + 3] > 5 {
            return true
        }
        return false
    }

    /// `size` scaled to fit inside `rect`, centered: never cut.
    private nonisolated static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}
