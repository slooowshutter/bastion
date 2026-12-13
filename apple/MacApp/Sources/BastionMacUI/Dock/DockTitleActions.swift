import AppKit

@MainActor
final class DockTitleAction: HoverControl {
    enum Kind { case settings, reset }

    private let kind: Kind
    private let style: StyleModel

    init(_ kind: Kind, style: StyleModel) {
        self.kind = kind
        self.style = style
        super.init()
        identifier = NSUserInterfaceItemIdentifier(kind == .settings ? "dock.settings" : "dock.resetLayout")
        setAccessibilityLabel(kind == .settings ? "Settings" : "Reset the layout")
        toolTip = kind == .settings ? "Settings (⌘,)" : "Reset the layout"
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Keep the command center centered and the host beside its review controls.
    func place(after left: CGFloat, before right: CGFloat, allowed: Bool = true) {
        let side = DockMetrics.headerButton
        let x = right - DockMetrics.hostGap - side
        isHidden = !allowed || x < left + DockMetrics.hostGap
        frame = isHidden ? .zero : CGRect(x: x, y: (DockMetrics.titleBar - side) / 2, width: side, height: side)
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, isEnabled else { return false }
        return sendAction(action, to: target)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let active = isHovered || isHighlighted
        if active {
            tokens.text.color(isHighlighted ? tokens.pressAlpha : tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        }
        let color = active ? tokens.text.color() : Theme.List.mute
        switch kind {
        case .settings: PaletteGlyph.settings.draw(in: bounds, size: DockMetrics.branchGlyph, color: color)
        case .reset: GSGlyph.refresh.draw(in: bounds, size: DockMetrics.branchGlyph, color: color)
        }
    }
}

extension DockWindowController {
    private var titleActionAllowed: Bool {
        guard let window else { return false }
        return window.attachedSheet == nil && !root.hasSheet && !palette.isOpen
            && dock.draggedPanel == nil && dock.renaming == nil
    }

    func installTitleActions(style: StyleModel) {
        root.settingsButton.onPress = { [weak self] in
            guard let self, self.titleActionAllowed, !self.root.settingsButton.isHidden else { return }
            SettingsWindowController.show(style: style)
        }
        root.resetButton.onPress = { [weak self] in
            guard let self, self.titleActionAllowed, !self.root.resetButton.isHidden,
                !self.root.isHome, self.root.chiefHost == nil else { return }
            self.resetLayout()
        }
    }
}
