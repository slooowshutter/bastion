import AppKit
import BastionKit

private typealias M = SidebarMetrics

/// The fixed grouping picker and the owner's group menus share the same heading.
@MainActor
final class SidebarOwnerHeading: SidebarButton {
    private let iconView = NSImageView()
    private let label: NSTextField
    private let countField: NSTextField
    private let more = NSImageView()
    private let create = ShellButton(frame: .zero)
    var newWorkspaceMenu: (() -> NSMenu?)?
    private let picker: Bool
    let groupID: String
    let count: Int?

    init(name: String = "Workspaces", count: Int? = nil, icon: NSImage? = nil, id: String = "") {
        picker = count == nil
        groupID = id
        self.count = count
        label = shellLabel(name, font: SidebarColors.font(M.headingSize, .medium), color: SidebarColors.mute)
        countField = shellLabel(count.map(String.init) ?? "", font: SidebarColors.digits(M.headingSize, .medium), color: SidebarColors.faint)
        super.init()
        iconView.image = icon
        more.image = NSImage(systemSymbolName: picker ? "chevron.down" : "ellipsis", accessibilityDescription: nil)
        [iconView, label, countField, more].forEach(addSubview)
        identifier = NSUserInterfaceItemIdentifier(picker ? "sidebar.groupBy" : SidebarID.group("owner." + id))
        if let count {
            countField.identifier = NSUserInterfaceItemIdentifier(SidebarID.groupCount("owner." + id))
            toolTip = name
            setAccessibilityLabel("\(name), \(count)")
            more.isHidden = id.isEmpty
            isEnabled = !id.isEmpty
            if !id.isEmpty {
                create.identifier = NSUserInterfaceItemIdentifier("sidebar.group.create." + id)
                create.toolTip = "New workspace in " + name
                create.setAccessibilityLabel(create.toolTip)
                create.setSymbol("plus", size: M.headingSize, color: SidebarColors.soft)
                create.onClick = { [weak self] in
                    guard let self, let menu = newWorkspaceMenu?() else { return }
                    menu.popUp(positioning: nil, at: NSPoint(x: create.frame.minX, y: bounds.height), in: self)
                }
                addSubview(create)
            }
        }
        onClick = { [weak self] in
            guard let self, let menu = self.contextMenu?() else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: M.headingPaddingX, y: self.bounds.height), in: self)
        }
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SidebarOwnerHeading is made in code") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if !create.isHidden, create.superview != nil, create.frame.contains(convert(point, from: superview)) {
            return create
        }
        return hit
    }

    func showGrouping(byOwner: Bool, busy: Bool) {
        let detail = busy ? "Saving…" : byOwner ? "My groups" : "Status"
        guard countField.stringValue != detail else { return }
        countField.stringValue = detail
        toolTip = "Group workspaces by status or my groups"
        setAccessibilityLabel("Group workspaces, \(detail)")
        needsLayout = true
    }

    func showDropHint(_ show: Bool) {
        guard count == 0 else { return }
        let value = show ? "Drop here" : "0"
        guard countField.stringValue != value else { return }
        countField.stringValue = value
        needsLayout = true
    }

    override func changed(animated: Bool) {
        layer?.backgroundColor = isEnabled && (isHovered || isPressed) ? SidebarColors.tint.cgColor : nil
        layer?.cornerRadius = SidebarColors.corner(M.headingHeight)
        label.textColor = picker ? SidebarColors.faint : SidebarColors.mute
        countField.textColor = picker ? SidebarColors.soft : SidebarColors.faint
        more.contentTintColor = SidebarColors.mute
        create.isHidden = !isHovered
        create.contentTintColor = SidebarColors.soft
        needsLayout = true
    }

    override func layout() {
        super.layout()
        func place(_ view: NSView, _ x: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            view.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: max(0, width), height: height)
        }
        let left = M.headingPaddingX
        let right = bounds.width - M.headingPaddingX
        place(more, right - M.chevron, M.chevron, M.chevron)
        place(iconView, left, M.iconBox, M.iconBox)
        let start = iconView.image == nil ? left : iconView.frame.maxX + M.headingGap
        let labelSize = fittedSize(label)
        let countSize = fittedSize(countField)
        let actions = more.frame.minX - M.headingGap
        place(create, actions - M.iconBox, M.iconBox, bounds.height)
        let end = more.isHidden ? right : create.isHidden ? actions : create.frame.minX - M.headingGap
        let last = end - countSize.width
        place(label, start, min(labelSize.width, last - M.headingGap - start), labelSize.height)
        place(countField, picker ? last : label.frame.maxX + M.headingGap, countSize.width, countSize.height)
    }
}

/// A confirmation never shares a button with the menu item that opened it.
@MainActor
final class SidebarOwnerForm: FlippedView {
    let name: NSTextField
    let rename: DockRenameField?
    let renameID: String?
    let cancel = SidebarQuietButton(title: "Cancel", id: "sidebar.group.cancel")
    let accept: SidebarQuietButton
    private let note: NSTextField
    var height: CGFloat { M.rowHeight * 2 + (note.isHidden ? 0 : M.detailSize + M.headingGap) }

    init(group: BNWorkspaceGroup?, removing: Bool) {
        renameID = removing ? nil : group?.groupID
        if let group, !removing {
            let field = DockRenameField(text: group.name, tokens: Theme.style, font: SidebarColors.font(M.nameSize), placeholder: "Group name")
            name = field.field
            rename = field
        } else {
            name = NSTextField()
            rename = nil
        }
        accept = SidebarQuietButton(title: removing ? "Remove" : group == nil ? "Create" : "Save", id: "sidebar.group.save")
        note = shellLabel("All workspaces will be kept.", font: SidebarColors.font(M.detailSize), color: SidebarColors.soft)
        super.init(frame: .zero)
        note.isHidden = !removing
        name.font = SidebarColors.font(M.nameSize)
        name.identifier = NSUserInterfaceItemIdentifier("sidebar.group.name")
        name.placeholderString = "Group name"
        name.setAccessibilityLabel("Group name")
        name.stringValue = group?.name ?? ""
        if let rename {
            addSubview(rename)
            rename.onEnd = { [weak self] commit in
                guard let self else { return }
                if commit { accept.onClick?() }
                else { cancel.onClick?() }
            }
            return
        }
        if removing, let group {
            name.isEditable = false
            name.isSelectable = false
            name.isBordered = false
            name.drawsBackground = false
            name.textColor = SidebarColors.text
            name.lineBreakMode = .byTruncatingTail
            name.stringValue = "Remove “\(group.name)”?"
            name.toolTip = name.stringValue
        } else {
            name.usesSingleLineMode = true
            name.target = accept
            name.action = #selector(NSButton.performClick(_:))
        }
        [name, note, cancel, accept].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SidebarOwnerForm is made in code") }

    override func layout() {
        super.layout()
        if let rename {
            rename.frame = bounds
            rename.tokens = Theme.style
            return
        }
        let width = max(0, bounds.width - 2 * M.headingPaddingX)
        let fieldHeight = fittedSize(name).height
        name.frame = NSRect(x: M.headingPaddingX, y: (M.rowHeight - fieldHeight) / 2, width: width, height: fieldHeight)
        note.frame = NSRect(x: M.headingPaddingX, y: M.rowHeight, width: width, height: fittedSize(note).height)
        var x = name.frame.maxX
        for button in [accept, cancel] {
            let height = Theme.List.buttonHeight
            x -= button.measuredWidth
            button.frame = NSRect(x: x, y: bounds.height - (M.rowHeight + height) / 2, width: button.measuredWidth, height: height)
            x -= M.headingGap
        }
    }
}
