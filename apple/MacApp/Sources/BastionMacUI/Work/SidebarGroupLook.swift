import AppKit
import BastionKit

private typealias M = SidebarMetrics

@MainActor
extension SidebarView {
    func showGroupLook(_ group: BNWorkspaceGroup, source: SidebarOwnerGroups, projectID: String?) {
        guard byOwner, !ownerBusy, ownerForm == nil, hostID == source.hostID, self.projectID == projectID,
              let heading = block("owner:" + group.groupID), !heading.isHidden else { return }
        var target = source
        target.look = .init(projectID: projectID, groupID: group.groupID)
        guard target.groupForLook(now: owner, projectID: projectID) == group else {
            ownerError = "Groups changed. Open the menu again."
            return
        }
        groupLook?.dismiss()
        ownerError = nil
        let picker = SidebarGroupLook(sidebar: self, source: target, group: group)
        groupLook = picker
        picker.show(at: heading)
    }
}

/// Keep the popover anchored to the Sidebar. Its heading is replaced on
/// each host update, including the update from the picker itself.
@MainActor
final class SidebarGroupLook: NSObject, NSPopoverDelegate {
    static let icons = groupSymbols.map { ($0.replacingOccurrences(of: ".", with: " ").capitalized, $0) }
    static let colors = M.namedColors.map { ($0.name, String(format: "#%06X", $0.hex)) }

    // The GroupLook grid in v11-sidebar.tsx.
    private static let width: CGFloat = 252
    private static let columns = 6
    private weak var sidebar: SidebarView?
    private let source: SidebarOwnerGroups
    private var current: BNWorkspaceGroup
    private var pending: BNWorkspaceGroup?
    private let popover = NSPopover()
    let content = SidebarLookContent()
    private weak var returnTo: SidebarLookChoice?
    private let colorLabel = shellLabel("", font: SidebarColors.font(M.headingSize), color: SidebarColors.soft)
    private let iconLabel = shellLabel("", font: SidebarColors.font(M.headingSize), color: SidebarColors.soft)
    private var choices: [SidebarLookChoice] = []

    init(sidebar: SidebarView, source: SidebarOwnerGroups, group: BNWorkspaceGroup) {
        self.sidebar = sidebar
        self.source = source
        current = group
        super.init()
        content.onCancel = { [weak self] in self?.dismiss() }
        let inner = Self.width - 2 * M.inset
        let iconTop = M.inset + 3 * M.headingHeight
        colorLabel.frame = NSRect(x: M.inset, y: M.inset, width: inner, height: M.headingHeight)
        iconLabel.frame = NSRect(x: M.inset, y: iconTop - M.headingHeight, width: inner, height: M.headingHeight)
        content.addSubview(colorLabel)
        content.addSubview(iconLabel)
        for (index, pair) in (Self.colors + Self.icons).enumerated() {
            let button = SidebarLookChoice()
            button.picker = self
            button.index = index
            button.focusRingType = .exterior
            button.onClick = { [weak self] in self?.pick(index) }
            let color = index < Self.colors.count
            let key = color ? "color" : "icon"
            button.identifier = NSUserInterfaceItemIdentifier("sidebar.look.\(key)." + pair.1)
            button.toolTip = pair.0
            button.setAccessibilityLabel("\(key.capitalized) \(pair.0)")
            button.setAccessibilityRole(.radioButton)
            let slot = color ? index : index - Self.colors.count
            let columns = color ? Self.colors.count : Self.columns
            let width = inner / CGFloat(columns)
            let y = color ? M.inset + M.headingHeight : iconTop + CGFloat(slot / columns) * M.searchHeight
            button.frame = NSRect(x: M.inset + CGFloat(slot % columns) * width, y: y, width: width,
                                  height: color ? M.headingHeight : M.searchHeight)
            choices.append(button)
            content.addSubview(button)
        }
        content.frame.size = NSSize(width: Self.width, height: (choices.last?.frame.maxY ?? iconTop) + M.inset)
        content.wantsLayer = true
        content.layer?.backgroundColor = SidebarColors.frame.cgColor
        content.setAccessibilityLabel("Icon and color of \(group.name)")
        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.contentSize = content.frame.size
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    func show(at heading: NSView) {
        refresh()
        guard let sidebar, sidebar.groupLook === self, sidebar.window?.isVisible == true else { return }
        popover.show(relativeTo: heading.convert(heading.bounds, to: sidebar), of: sidebar, preferredEdge: .maxX)
    }

    func popoverDidShow(_ notification: Notification) {
        let start = choices.first { $0.state == .on } ?? choices.first
        content.window?.makeFirstResponder(start)
    }

    func popoverDidClose(_ notification: Notification) {
        if sidebar?.groupLook === self { sidebar?.groupLook = nil }
    }

    func dismiss() {
        if sidebar?.groupLook === self { sidebar?.groupLook = nil }
        if popover.isShown { popover.close() }
    }

    /// The command reply and host stream may arrive in either order. Only
    /// the stream can advance the selection or supply the next value to edit.
    func refresh() {
        guard let sidebar, sidebar.groupLook === self, sidebar.byOwner, sidebar.hostID == source.hostID,
              let actual = source.groupForLook(now: sidebar.owner, projectID: sidebar.projectID),
              actual == current || actual == pending else {
            dismiss()
            return
        }
        current = actual
        if sidebar.ownerError != nil || (!sidebar.ownerBusy && pending == actual) { pending = nil }
        let busy = sidebar.ownerBusy || pending != nil
        // Disabling a focused NSButton removes it from the responder chain.
        // Keep Escape available until the host settles the request.
        if busy, let focused = content.window?.firstResponder as? SidebarLookChoice, focused.picker === self {
            returnTo = focused
            content.window?.makeFirstResponder(content)
        }
        let selectedColor = Self.colors.first { $0.1 == actual.color.uppercased() }?.0
        let selectedIcon = Self.icons.first { $0.1 == actual.glyph }?.0
        let color = RGB(hex: actual.color)?.color() ?? SidebarColors.soft
        let progress = sidebar.ownerBusy ? "Saving…" : "Waiting for host…"
        colorLabel.stringValue = sidebar.ownerError ?? (busy ? progress : "Color · " + (selectedColor ?? (actual.color.isEmpty ? "Default" : "Custom")))
        colorLabel.textColor = sidebar.ownerError == nil ? SidebarColors.soft : SidebarColors.red
        colorLabel.toolTip = sidebar.ownerError
        iconLabel.stringValue = "Icon · " + (selectedIcon ?? (actual.glyph.isEmpty ? "Default" : "Other"))
        for (index, button) in choices.enumerated() {
            let selected: Bool
            if index < Self.colors.count {
                button.setSymbol("circle.fill", size: M.glyph, color: M.iconColor(M.namedColors[index].hex))
                selected = Self.colors[index].0 == selectedColor
            } else {
                let symbol = Self.icons[index - Self.colors.count]
                button.setSymbol(symbol.1, size: M.glyph, color: color)
                selected = symbol.0 == selectedIcon
            }
            button.isEnabled = !busy && button.image != nil
            button.state = selected ? .on : .off
            button.setAccessibilityValue(selected ? 1 : 0)
            button.changed(animated: false)
        }
        if !busy, let returnTo, content.window?.firstResponder === content {
            content.window?.makeFirstResponder(returnTo)
            self.returnTo = nil
        }
    }

    private func pick(_ index: Int) {
        refresh()
        guard let sidebar, sidebar.groupLook === self, !sidebar.ownerBusy, pending == nil, sidebar.ownerForm == nil,
              choices[index].isEnabled, choices[index].state != .on, sidebar.onOwnerChange != nil else { return }
        var changed = current
        if index < Self.colors.count { changed.color = Self.colors[index].1 }
        else { changed.glyph = Self.icons[index - Self.colors.count].1 }
        var latest = sidebar.owner
        latest.look = source.look
        sidebar.ownerError = nil
        pending = changed
        refresh()
        sidebar.sendGroup(.upsertWorkspaceGroup(.with { $0.group = changed }), in: latest)
    }

    fileprivate func move(from index: Int, key: NSEvent.SpecialKey) {
        let start = Self.colors.count
        let next: Int
        switch key {
        case .leftArrow: next = index - 1
        case .rightArrow: next = index + 1
        case .downArrow: next = index < start ? start + index * Self.columns / start : index + Self.columns
        case .upArrow:
            if index < start { return }
            next = index < start + Self.columns ? (index - start) * start / Self.columns : index - Self.columns
        default: return
        }
        if choices.indices.contains(next) { content.window?.makeFirstResponder(choices[next]) }
    }
}

@MainActor
final class SidebarLookContent: FlippedView {
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if PairOverlayKeys.isEscape(event) { onCancel?() }
        else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
private final class SidebarLookChoice: SidebarButton {
    weak var picker: SidebarGroupLook?
    var index = 0

    override var acceptsFirstResponder: Bool { true }

    override func changed(animated: Bool) {
        let selected = state == .on
        layer?.backgroundColor = (selected || isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : .clear).cgColor
        layer?.cornerRadius = M.headingGap
        layer?.borderWidth = selected ? M.ring : 0
        layer?.borderColor = SidebarColors.soft.cgColor
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: event) }
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}":
            if isEnabled, !event.isARepeat { performClick(nil) }
            return
        case "\u{1B}":
            picker?.dismiss()
            return
        default: break
        }
        switch event.specialKey {
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            if let key = event.specialKey { picker?.move(from: index, key: key) }
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { picker?.dismiss() }
}
