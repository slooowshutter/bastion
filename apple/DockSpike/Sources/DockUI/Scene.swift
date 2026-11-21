import AppKit
import DockModel
import PitwallKit

/// The window's content: a title bar like the web's header, and the dock
/// under it.
@MainActor
public final class SpikeRootView: NSView {
    public let dock: DockView
    private var lights: [NSButton] = []

    public init(dock: DockView) {
        self.dock = dock
        super.init(frame: .zero)
        addSubview(dock)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override public var isFlipped: Bool { true }

    /// Puts the window's three buttons in the title bar. A window on the
    /// screen has its own; an offscreen one, drawn into a picture, has none.
    /// They draw grey there, as for a window that is not in front.
    public func addLights() {
        let mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { NSWindow.standardWindowButton($0, for: mask) }
        lights.forEach(addSubview)
        needsLayout = true
    }

    override public func layout() {
        super.layout()
        dock.frame = CGRect(x: 0, y: Metrics.titleBar, width: bounds.width, height: bounds.height - Metrics.titleBar)
        for (index, light) in lights.enumerated() {
            let size = light.fittingSize
            light.frame = CGRect(x: Metrics.lightsLead + CGFloat(index) * Metrics.lightsSpacing, y: ((Metrics.titleBar - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let style = dock.style
        style.window.color().setFill()
        bounds.fill()
        let title = NSAttributedString(string: "Standings tie-break", attributes: [.font: style.font(Metrics.windowTitle, .semibold), .foregroundColor: style.text.color()])
        let branch = NSAttributedString(string: "bern/standings-tie-break", attributes: [.font: style.font(Metrics.branchFont), .foregroundColor: style.soft.color()])
        let size = title.size()
        title.draw(at: CGPoint(x: Metrics.titleLead, y: ((Metrics.titleBar - size.height) / 2).rounded()))
        let glyph = CGRect(x: Metrics.titleLead + ceil(size.width) + Metrics.titleSpacing, y: (Metrics.titleBar - Metrics.branchGlyph) / 2, width: Metrics.branchGlyph, height: Metrics.branchGlyph)
        Glyph.branch.draw(in: glyph, size: Metrics.branchGlyph, color: style.soft.color())
        branch.draw(at: CGPoint(x: glyph.maxX + Metrics.branchSpacing, y: ((Metrics.titleBar - branch.size().height) / 2).rounded()))
    }
}

/// A dock in a window that is never on the screen, for tests and pictures.
@MainActor
public final class DockScene {
    public struct Failed: Error, CustomStringConvertible {
        public let description: String
    }

    public let window: NSWindow
    public let root: SpikeRootView
    public var dock: DockView { root.dock }

    /// The default layout unless `layout` is given, at `size` points.
    public init(theme: String, size: CGSize = CGSize(width: 1512, height: 945), layout: Layout? = nil) {
        let style = StyleTokens.of(theme)
        let dock = DockView(layout: Layout(), style: style)
        root = SpikeRootView(dock: dock)
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.contentView = root
        root.addLights()
        root.layoutSubtreeIfNeeded()
        dock.change { $0 = layout ?? Panels.standard(size: dock.rootRect.size, gap: style.groupGap) }
        root.layoutSubtreeIfNeeded()
    }

    /// The middle of the tab of `panel`, in the dock.
    public func tab(_ panel: String) throws -> CGPoint {
        guard let group = dock.model.group(holding: panel), let index = group.tabs.firstIndex(of: panel) else { throw Failed(description: "\(panel) is not open") }
        let rect = dock.tabRects(of: group.id)[index]
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    /// The room of the group that holds `panel`, in the dock.
    public func group(holding panel: String) throws -> CGRect {
        guard let id = dock.model.group(holding: panel)?.id, let rect = dock.placement.rect(of: id) else { throw Failed(description: "\(panel) is not shown") }
        return rect
    }

    /// The window drawn into a PNG, at `scale` pixels a point, as the app's
    /// `Snapshotter` does.
    public func png(scale: CGFloat = 2) throws -> Data {
        root.layoutSubtreeIfNeeded()
        let size = root.bounds.size
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw Failed(description: "no bitmap of \(size)") }
        bitmap.size = size
        root.cacheDisplay(in: root.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failed(description: "no PNG") }
        return data
    }
}

/// Sends real mouse and key events to the views of a window as the window
/// would, with no screen and no real pointer: a press goes to the view under
/// it, and the drags and the release to that same view.
@MainActor
public final class Pointer {
    private let window: NSWindow
    private var pressed: NSView?

    public init(window: NSWindow) {
        self.window = window
    }

    private func event(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, clicks: Int) throws -> NSEvent {
        let location = view.convert(point, to: nil)
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)
        else { throw DockScene.Failed(description: "no \(type) event") }
        return event
    }

    /// The pointer moves over `point` with no button down.
    public func hover(at point: CGPoint, in view: NSView) throws {
        let moved = try event(.mouseMoved, at: point, in: view, clicks: 0)
        window.contentView?.superview?.hitTest(moved.locationInWindow)?.mouseMoved(with: moved)
    }

    /// `point` is in the coordinates of `view`, here and below.
    public func press(at point: CGPoint, in view: NSView, clicks: Int = 1) throws {
        let down = try event(.leftMouseDown, at: point, in: view, clicks: clicks)
        guard let hit = window.contentView?.superview?.hitTest(down.locationInWindow) else { throw DockScene.Failed(description: "nothing at \(point)") }
        pressed = hit
        hit.mouseDown(with: down)
    }

    public func move(to point: CGPoint, in view: NSView) throws {
        pressed?.mouseDragged(with: try event(.leftMouseDragged, at: point, in: view, clicks: 1))
    }

    public func release(at point: CGPoint, in view: NSView, clicks: Int = 1) throws {
        pressed?.mouseUp(with: try event(.leftMouseUp, at: point, in: view, clicks: clicks))
        pressed = nil
    }

    /// Presses at `from`, moves to `to` in `steps` drags, and releases there
    /// unless `drop` is false.
    public func drag(from: CGPoint, to: CGPoint, in view: NSView, steps: Int = 8, drop: Bool = true) throws {
        try press(at: from, in: view)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            try move(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), in: view)
        }
        if drop { try release(at: to, in: view) }
    }

    public func doubleClick(at point: CGPoint, in view: NSView) throws {
        try press(at: point, in: view)
        try release(at: point, in: view)
        try press(at: point, in: view, clicks: 2)
        try release(at: point, in: view, clicks: 2)
    }

    /// The Escape key, sent to the first responder.
    public func escape() throws {
        guard let key = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
        else { throw DockScene.Failed(description: "no key event") }
        window.firstResponder?.keyDown(with: key)
    }
}
