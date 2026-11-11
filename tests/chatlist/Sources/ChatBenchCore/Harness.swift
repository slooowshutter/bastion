import AppKit

/// What the tests and the bench share: a window for a candidate, and checks on a snapshot.
@MainActor
public enum Harness {
    public static let size = NSSize(width: 900, height: 700)

    /// A window with the view of the candidate. It is not shown: the caller decides.
    public static func window(for candidate: some ChatListCandidate) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Pitwall chat list test \(type(of: candidate).name)"
        let view = candidate.view
        view.frame = NSRect(origin: .zero, size: size)
        view.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(view)
        return window
    }

    /// How many different colors a snapshot has, of at most 64 sampled rows.
    /// An empty view has one or two.
    public static func colorCount(_ image: NSBitmapImageRep) -> Int {
        var colors = Set<UInt32>()
        let step = max(1, image.pixelsHigh / 64)
        for y in stride(from: 0, to: image.pixelsHigh, by: step) {
            for x in 0..<image.pixelsWide {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let r = UInt32(color.redComponent * 255), g = UInt32(color.greenComponent * 255), b = UInt32(color.blueComponent * 255)
                colors.insert(r << 16 | g << 8 | b)
            }
        }
        return colors.count
    }

    public static func png(_ image: NSBitmapImageRep, to url: URL) throws {
        guard let data = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
    }
}
