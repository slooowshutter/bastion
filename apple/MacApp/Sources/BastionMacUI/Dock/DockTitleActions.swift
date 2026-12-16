import AppKit
import BastionKit

@MainActor
final class DockTitleAction: HoverControl {
    enum Kind { case settings, reset, terminal, tools }

    fileprivate struct PanelTarget: Equatable {
        let host: String
        let workspace: String
        let created: UInt64
        let panel: String
        let view: ObjectIdentifier
        let group: DockGroup
        let maximized: String?
        let visible: Bool
    }

    private let kind: Kind
    private let style: StyleModel
    private var displayed: PanelTarget?
    private var pressed: PanelTarget?

    init(_ kind: Kind, style: StyleModel) {
        self.kind = kind
        self.style = style
        super.init()
        switch kind {
        case .settings, .reset:
            identifier = NSUserInterfaceItemIdentifier(kind == .settings ? "dock.settings" : "dock.resetLayout")
            setAccessibilityLabel(kind == .settings ? "Settings" : "Reset the layout")
            toolTip = kind == .settings ? "Settings (⌘,)" : "Reset the layout"
        case .terminal, .tools:
            identifier = NSUserInterfaceItemIdentifier(kind == .terminal ? "dock.terminal" : "dock.tools")
            focusRingType = .exterior
        }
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

    fileprivate func placePanel(_ target: PanelTarget?, after left: CGFloat, before right: CGFloat) {
        place(after: left, before: right, allowed: target != nil)
        let next = isHidden ? nil : target
        guard next != displayed else { return }
        displayed = next
        needsDisplay = true
        guard let next else {
            onPress = nil
            return
        }
        let name = kind == .terminal ? "terminal" : "tools"
        let label = "\(next.visible ? "Hide" : "Show") the \(name)"
        setAccessibilityLabel(label)
        toolTip = kind == .terminal ? "\(label) group" : "\(label) group (⌥⌘B)"
        setAccessibilityHelp(toolTip)
        onPress = { [weak self] in _ = self?.toggle(next) }
    }

    override func mouseDown(with event: NSEvent) {
        // AppKit can process dock or workspace changes while it tracks the mouse.
        if displayed != nil, (window?.firstResponder as? NSTextView)?.isFieldEditor == true { return }
        pressed = displayed
        defer { pressed = nil }
        super.mouseDown(with: event)
    }

    private func toggle(_ target: PanelTarget) -> Bool {
        guard displayed == target, pressed == nil || pressed == target,
              !isHiddenOrHasHiddenAncestor, isEnabled, alphaValue > 0, !bounds.isEmpty,
              let window, let owner = window.windowController as? DockWindowController, owner.window === window,
              window.contentView === owner.root, superview === owner.root, owner.root.bounds.contains(frame),
              !window.isMiniaturized, !window.isVisible || window.isKeyWindow, NSApp.modalWindow == nil,
              !PageCover.isCovered(self), owner.titleActionAllowed,
              owner.panelTarget(for: self, in: owner.panelWorkspace) == target else { return false }
        if let text = window.firstResponder as? NSTextView, text.isFieldEditor || text.hasMarkedText() || (text.isEditable && text.isRichText) {
            return false
        }
        if let panel = owner.workShell?.view.list as? WorkPanelView,
           panel.sidebar.workspacePress != nil || panel.sidebar.ownerForm != nil ||
           panel.sidebar.renamer.field != nil || panel.list.renamer.field != nil { return false }
        return owner.dock.toggleGroup(holding: target.panel)
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, isEnabled else { return false }
        if let displayed { return toggle(displayed) }
        return sendAction(action, to: target)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let active = isHovered || isHighlighted || displayed?.visible == true
        if active {
            tokens.text.color(isHighlighted ? tokens.pressAlpha : tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        }
        let color = active ? tokens.text.color() : Theme.List.mute
        switch kind {
        case .settings: PaletteGlyph.settings.draw(in: bounds, size: DockMetrics.branchGlyph, color: color)
        case .reset: GSGlyph.refresh.draw(in: bounds, size: DockMetrics.branchGlyph, color: color)
        case .terminal: StatusBarLook.drawSymbol("terminal", in: bounds, color: color)
        case .tools: StatusBarLook.drawSymbol("sidebar.right", in: bounds, color: color)
        }
    }
}

extension DockWindowController {
    fileprivate var titleActionAllowed: Bool {
        guard let window else { return false }
        return window.attachedSheet == nil && !root.hasSheet && !palette.isOpen
            && dock.draggedPanel == nil && dock.renaming == nil
    }

    fileprivate var panelWorkspace: WorkSelection? {
        guard !root.resetButton.isHidden, !root.isHome, root.chiefHost == nil, root.isBranch,
              AppearanceSettings.current.layout == .notion, let work, work.chiefWorkspace == nil,
              let selection = work.selected, !selection.hostID.isEmpty, !selection.workspace.workspaceID.isEmpty,
              selection.project?.chief != true, root.title == WorkspaceHeader.title(selection.workspace),
              root.branch == selection.workspace.branch else { return nil }
        return selection
    }

    fileprivate func panelTarget(for button: DockTitleAction, in selection: WorkSelection?) -> DockTitleAction.PanelTarget? {
        guard let selection, dock.model.groups.count > 1,
              button === root.toolsButton || button === root.terminalButton else { return nil }
        let id = button === root.toolsButton ? toolsPanel : terminalPanel
        guard let id, let panel = dock.panel(id), let group = dock.model.group(holding: id) else { return nil }
        let visible = dock.placement.rect(of: group.id) != nil
        guard !visible || dock.placement.groups.count > 1 else { return nil }
        return .init(host: selection.hostID, workspace: selection.workspace.workspaceID, created: selection.workspace.createdMs,
                     panel: id, view: ObjectIdentifier(panel.view), group: group, maximized: dock.model.maximized, visible: visible)
    }

    func placeGroupActions() {
        let selection = panelWorkspace
        let left = root.commandCenter.isHidden ? root.bounds.midX : root.commandCenter.frame.maxX
        let right = root.resetButton.frame.minX
        root.toolsButton.placePanel(panelTarget(for: root.toolsButton, in: selection), after: left, before: right)
        root.terminalButton.placePanel(panelTarget(for: root.terminalButton, in: selection), after: left,
                                       before: root.toolsButton.isHidden ? right : root.toolsButton.frame.minX)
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
