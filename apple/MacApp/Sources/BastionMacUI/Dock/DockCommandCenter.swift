import AppKit
import BastionKit

/// A3155. The title bar's button for the files palette. The window owns ⌘P
/// even when there is too little space to show the button.
@MainActor
final class DockCommandCenter: NSButton {
    private let style: StyleModel
    private let keys = ["⌘P"]
    private var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    init(style: StyleModel) {
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("dock.commandCenter")
        isBordered = false
        title = "Search files, commands and settings"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        toolTip = "Go to a file, or type > for commands and settings (⌘P)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHidden else { return false }
        return sendAction(action, to: target)
    }

    private var labelX: CGFloat { DockMetrics.tabPadding + DockMetrics.branchGlyph + DockMetrics.tabSpacing }
    private var keysInset: CGFloat { DockMetrics.hostGap + PaletteText.keysWidth(keys) }

    func place(center: CGFloat, after left: CGFloat, before right: CGFloat) {
        let side = DockMetrics.headerButton
        // The web uses min(400px, 30vw). Keep both halves the same width
        // when host and review controls need some of that space.
        let room = min(400, 0.30 * center * 2, 2 * min(center - left, right - center))
        let label = PaletteText.line(title, style.tokens.font(DockMetrics.branchFont), Theme.List.mute)
        let full = labelX + PaletteText.width(label) + DockMetrics.tabSpacing + keysInset
        let width = room >= full ? floor(room) : side
        isHidden = room < side
        frame = isHidden ? .zero : CGRect(x: center - width / 2, y: (DockMetrics.titleBar - side) / 2, width: width, height: side)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let active = hovered || isHighlighted
        let color = active ? tokens.soft.color() : Theme.List.mute
        tokens.text.color(active ? tokens.pressAlpha : tokens.tintAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        let compact = bounds.width == DockMetrics.headerButton
        let glyph = compact ? bounds : CGRect(x: DockMetrics.tabPadding, y: 0, width: DockMetrics.branchGlyph, height: bounds.height)
        PaletteGlyph.search.draw(in: glyph, size: DockMetrics.branchGlyph, color: color)
        guard !compact else { return }
        let keyX = bounds.maxX - keysInset
        let label = PaletteText.line(title, tokens.font(DockMetrics.branchFont), color)
        PaletteText.draw(label, x: labelX, midY: bounds.midY, width: keyX - DockMetrics.tabSpacing - labelX)
        PaletteText.drawKeys(keys, quiet: true, x: keyX, midY: bounds.midY, tokens: tokens)
    }
}
