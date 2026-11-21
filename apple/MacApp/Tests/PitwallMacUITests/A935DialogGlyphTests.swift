import AppKit
import Testing

@testable import PitwallMacUI

// Card A935, item 4: AppKit may draw an image on any thread, so the glyph
// images of the dialogs draw with no state of the main actor.

/// An image handed to another thread, which only draws it.
private final class A935Image: @unchecked Sendable {
    let image: NSImage
    init(_ image: NSImage) { self.image = image }

    /// Draws the image into a bitmap of its size at 2x on the calling
    /// thread, and counts the pixels that it inked.
    func inkedPixels() -> Int {
        let side = Int(image.size.width * 2)
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return -1 }
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        var inked = 0
        for x in 0..<side {
            for y in 0..<side where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { inked += 1 }
        }
        return inked
    }
}

@MainActor @Test func a935_aDialogGlyphDrawsOffTheMainThread() async {
    for glyph in [DialogGlyph.check, .close, .alert, .server] {
        let image = A935Image(glyph.image(size: Theme.Dialog.mark, color: .black))
        let inked = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: image.inkedPixels()) }
        }
        #expect(inked > 4, "\(glyph) draws its line on another thread")
    }
}
