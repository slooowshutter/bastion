import AppKit

/// The active setup step owns the entire card. Keep its header and actions within the scrollable page.
@MainActor
final class GetStartedCard: FlippedView {
    static let pad = GS.columnPadX
    static let margin = GS.rowPadX
    static let height: CGFloat = 600
    static let width = GS.columnWidth + 2 * pad
    static let art = QuietHomeMetrics.chart
    private static let pixel: CGFloat = 3
    private static let pitch = pixel + SidebarMetrics.ring
    private static let colors = [Quiet.ask, Quiet.fail, NotionTone.purple.dot.rgb.color(1), Quiet.run, Quiet.done]

    private static let count = GetStartedStep.allCases.count + 1
    private var progress: Int { step?.rawValue ?? Self.count - 1 }
    var step: GetStartedStep? {
        didSet {
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
            setAccessibilityLabel("Step \(progress + 1) of \(Self.count)")
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let surface = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                   xRadius: GS.rowPadX, yRadius: GS.rowPadX)
        NSGraphicsContext.saveGraphicsState()
        surface.addClip()
        NSGradient(starting: Theme.mix(GS.text, GS.work, 0.055), ending: GS.work)?.draw(in: bounds, angle: 90)
        let pitch = Self.pitch
        let span = Int(Self.art / pitch)
        for row in 0..<(span * 3) {
            for column in 0..<(span * 3) {
                let distance = hypot(CGFloat(column), CGFloat(row)) / CGFloat(span * 3)
                guard distance < 1, (column + row).isMultiple(of: 2) else { continue }
                let stripe = min(Self.colors.count - 1, row / span + (column > span ? 0 : 1))
                let opacity = (1 - distance) * 0.55
                Self.colors[stripe].withAlphaComponent(opacity).setFill()
                NSRect(x: bounds.width - CGFloat(column + 1) * pitch, y: CGFloat(row) * pitch,
                       width: pitch / 2, height: pitch / 2).fill()
            }
        }
        let columns = max(1, Int((bounds.width - 2 * Self.pad) / pitch))
        for column in 0..<columns {
            let segment = Self.count * column / columns
            let color = Self.colors[segment % Self.colors.count]
            (segment <= progress ? color : GS.press).setFill()
            for row in 0..<2 {
                NSRect(x: Self.pad + CGFloat(column) * pitch, y: Self.pad + CGFloat(row) * pitch,
                       width: Self.pixel, height: Self.pixel).fill()
            }
        }
        GS.tokens.text.color(0.16).setStroke()
        surface.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// A small, non-interactive illustration between the instructions and the controls.
@MainActor
final class SetupIllustration: FlippedView, GSSized {
    enum Scene { case machine, project, done }
    private let scene: Scene

    init(_ scene: Scene) {
        self.scene = scene
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        switch scene {
        case .machine: GetStartedCard.art + GS.rowPadX
        case .project, .done: 2 * GetStartedCard.art + GS.rowPadX
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = scene == .done ? Quiet.done : Quiet.run
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let side = GetStartedCard.art
        NSGradient(starting: accent.withAlphaComponent(0.20), ending: accent.withAlphaComponent(0))?
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: side * 1.5, options: [])
        func symbol(_ name: String, x: CGFloat, size: CGFloat, color: NSColor) {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [color]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let rect = NSRect(x: x - image.size.width / 2, y: center.y - image.size.height / 2,
                              width: image.size.width, height: image.size.height)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        for direction: CGFloat in [-1, 1] {
            for index in 0..<12 {
                accent.withAlphaComponent(0.7 - CGFloat(index) * 0.05).setFill()
                let position = center.x + direction * (GS.pagePadX + CGFloat(index) * QuietHomeMetrics.inset)
                NSRect(x: position, y: center.y, width: 3, height: 3).fill()
            }
        }
        switch scene {
        case .machine: symbol("laptopcomputer", x: center.x, size: GS.pageTop, color: accent)
        case .project: symbol("folder.fill.badge.plus", x: center.x, size: side, color: accent)
        case .done:
            symbol("seal.fill", x: center.x, size: side, color: accent)
            symbol("checkmark", x: center.x, size: side / 2, color: GS.work)
        }
    }
}
