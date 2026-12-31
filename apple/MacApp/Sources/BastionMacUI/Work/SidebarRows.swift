import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5.1). The parts of the Sidebar, each a button of the web's
// (v11-sidebar.tsx): the search, the rows Home, Needs you and New workspace, the heading of a group, a workspace's
// row, an archived workspace's row, and the footer. Each draws its own hover, its press and its colors from the
// theme in front. A hover is a flat background and the text color, at once: nothing slides, fades or grows (the
// owner's ask, 5 Dec 2026).

private typealias M = SidebarMetrics

/// A button of the Sidebar that knows when the pointer is over it and while it is pressed. A click calls `onClick`
/// and changes nothing itself.
@MainActor
class SidebarButton: ShellButton {
    weak var dragSidebar: SidebarView?
    var onHover: ((Bool) -> Void)?
    /// The menu of a right click. `nil`: none.
    var contextMenu: (() -> NSMenu?)?
    /// The menu while it is open: a menu keeps its targets weakly.
    private var shownMenu: NSMenu?
    private(set) var isHovered = false
    var isPressed = false {
        didSet { if oldValue != isPressed { changed(animated: true) } }
    }

    init() {
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarButton is made in code")
    }

    /// The pointer came over it or left it: `animated` false when the list was made again under the pointer.
    func setHovered(_ on: Bool, animated: Bool) {
        guard on != isHovered else { return }
        isHovered = on
        changed(animated: animated)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true, animated: true)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false, animated: true)
        onHover?(false)
    }

    /// Pressed while the button tracks the mouse: AppKit's tracking runs inside `super`, the click fires there.
    override func mouseDown(with event: NSEvent) {
        if dragSidebar?.beginWorkspacePress(self, event: event) == true { return }
        isPressed = true
        super.mouseDown(with: event)
        isPressed = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragSidebar else { return super.mouseDragged(with: event) }
        dragSidebar.trackWorkspacePress(self, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragSidebar else { return super.mouseUp(with: event) }
        dragSidebar.endWorkspacePress(self, event: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        shownMenu = contextMenu?()
        return shownMenu
    }

    /// Draws the hover, the press and the colors of the theme in front. Each kind says how.
    func changed(animated: Bool) {}
}

// MARK: - The top

/// "Search in the branch" with ⇧⌘F at its right (220): the soft text on `tint` with a ring in the line color; under
/// the pointer on `press`.
@MainActor
final class SidebarSearchRow: SidebarButton {
    private let glyph = NSImageView()
    private let label = shellLabel("Search in the branch", font: SidebarColors.font(M.searchSize), color: SidebarColors.mute)
    private let keys = shellLabel("⇧⌘F", font: SidebarColors.font(M.keysSize), color: SidebarColors.faint)

    override init() {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.search)
        toolTip = "Search in every file of the branch"
        setAccessibilityLabel("Search in the branch")
        glyph.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: M.searchGlyph * ProjectIconView.point / M.glyph, weight: .regular))
        glyph.imageScaling = .scaleNone
        layer?.borderWidth = M.ring
        [glyph, label, keys].forEach(addSubview)
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarSearchRow is made in code")
    }

    override func changed(animated: Bool) {
        layer?.backgroundColor = (isHovered || isPressed ? SidebarColors.press : SidebarColors.tint).cgColor
        layer?.borderColor = SidebarColors.line.cgColor
        layer?.cornerRadius = SidebarColors.corner(M.searchHeight)
        glyph.contentTintColor = SidebarColors.mute
        label.textColor = SidebarColors.mute
        keys.textColor = SidebarColors.faint
    }

    override func layout() {
        super.layout()
        let middle = bounds.height / 2
        glyph.frame = NSRect(x: M.searchPaddingX, y: (middle - M.searchGlyph / 2).rounded(), width: M.searchGlyph, height: M.searchGlyph)
        let keysSize = fittedSize(keys)
        keys.frame = NSRect(
            x: bounds.width - M.searchPaddingX - keysSize.width, y: (middle - keysSize.height / 2).rounded(), width: keysSize.width,
            height: keysSize.height)
        let left = glyph.frame.maxX + M.searchGap
        let size = fittedSize(label)
        label.frame = NSRect(x: left, y: (middle - size.height / 2).rounded(), width: max(0, keys.frame.minX - M.searchGap - left), height: size.height)
    }
}

/// Home, Needs you and New workspace (176): a glyph of 16 in a box of 20 and the words, 13.5 medium, in the soft
/// text; lit (`isActive`), in the text color on `press`; under the pointer on `tint`. Needs you has its count at
/// the right in an apricot pill, hidden at 0.
@MainActor
final class SidebarNavRow: SidebarButton {
    var isActive = false {
        didSet { if isActive != oldValue { changed(animated: false) } }
    }
    /// The count of the pill. 0 hides it.
    var count = 0 {
        didSet {
            guard count != oldValue else { return }
            pillField.stringValue = "\(count)"
            pill.isHidden = count == 0
            updateLabel()
            needsLayout = true
        }
    }

    private let words: String
    /// Part 30, card A3001. Said after the count: "Chief, 3, working". `nil`: nothing.
    var spokenState: String? {
        didSet { if spokenState != oldValue { updateLabel() } }
    }
    /// An SF Symbol in the soft text, or Chief's mark in the accent (card A3001).
    private let glyph: NSView
    private let label: NSTextField
    private let pill = FlippedView()
    private let pillField = shellLabel("", font: SidebarColors.digits(M.pillSize, .semibold), color: SidebarColors.onApricot)

    convenience init(symbol: String, title: String, id: String, countID: String? = nil) {
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: ProjectIconView.point, weight: .regular))
        image.imageScaling = .scaleNone
        self.init(glyph: image, title: title, id: id, countID: countID)
    }

    /// Part 30, card A3001: a row whose glyph is `glyph` (Chief's mark).
    init(glyph: NSView, title: String, id: String, countID: String? = nil) {
        words = title
        self.glyph = glyph
        label = shellLabel(title, font: SidebarColors.font(M.nameSize), color: SidebarColors.soft)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        pill.wantsLayer = true
        pill.isHidden = true
        pillField.alignment = .center
        pillField.identifier = countID.map { NSUserInterfaceItemIdentifier($0) }
        pill.addSubview(pillField)
        [glyph, label, pill].forEach(addSubview)
        updateLabel()
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarNavRow is made in code")
    }

    private func updateLabel() {
        setAccessibilityLabel([words, count == 0 ? nil : "\(count)", spokenState].compactMap { $0 }.joined(separator: ", "))
    }

    override func changed(animated: Bool) {
        let fill: NSColor? = isActive || isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : nil
        layer?.backgroundColor = fill?.cgColor
        layer?.cornerRadius = SidebarColors.corner(M.rowHeight)
        let color = isActive ? SidebarColors.text : SidebarColors.soft
        label.textColor = color
        (glyph as? NSImageView)?.contentTintColor = color
        // Chief's mark keeps the accent; a new theme draws it again.
        glyph.needsDisplay = true
        pill.layer?.backgroundColor = SidebarColors.apricot.cgColor
        pill.layer?.cornerRadius = M.pillHeight / 2
        pillField.textColor = SidebarColors.onApricot
        if Quiet.on {
            // A number in the color of what waits, and no plate.
            pill.layer?.backgroundColor = nil
            pillField.textColor = Quiet.ask
            pillField.font = SidebarColors.digits(M.headingSize)
        }
    }

    override func layout() {
        super.layout()
        let middle = bounds.height / 2
        glyph.frame = NSRect(x: M.rowPaddingX, y: (middle - M.iconBox / 2).rounded(), width: M.iconBox, height: M.iconBox)
        var right = bounds.width - M.rowPaddingX
        if !pill.isHidden {
            let size = fittedSize(pillField)
            let width = max(M.pillHeight, size.width + 2 * M.pillPaddingX)
            pill.frame = NSRect(x: right - width, y: (middle - M.pillHeight / 2).rounded(), width: width, height: M.pillHeight)
            pillField.frame = NSRect(x: 0, y: ((M.pillHeight - size.height) / 2).rounded(), width: width, height: size.height)
            right = pill.frame.minX - M.rowInnerGap
        }
        let left = glyph.frame.maxX + M.rowInnerGap
        let size = fittedSize(label)
        label.frame = NSRect(x: left, y: (middle - size.height / 2).rounded(), width: max(0, min(size.width, right - left)), height: size.height)
    }
}

// MARK: - The list

/// The heading of a group (256): its title in the soft text and its count in `faint`, 12, then the chevron: shown
/// under the pointer while the group is open, always while it is folded (pointing right). A click folds or opens
/// the group; under the pointer it is on `tint`, and the list's background leaves.
@MainActor
final class SidebarHeading: SidebarButton {
    let open: Bool
    private let titleField: NSTextField
    private let countField: NSTextField
    private let chevron = NSImageView()
    private var face: NSImageView?

    convenience init(group: SidebarGroup, count: Int, open: Bool) {
        self.init(key: group.rawValue, title: group.title, count: count, open: open)
    }

    init(key: String, title: String, count: Int, open: Bool) {
        self.open = open
        titleField = shellLabel(title, font: SidebarColors.font(M.headingSize, .medium), color: SidebarColors.mute)
        countField = shellLabel("\(count)", font: SidebarColors.digits(M.headingSize, .medium), color: SidebarColors.faint)
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.group(key))
        countField.identifier = NSUserInterfaceItemIdentifier(SidebarID.groupCount(key))
        toolTip = open ? "Fold \(title)" : "Open \(title)"
        setAccessibilityLabel("\(title), \(count)")
        setAccessibilityExpanded(open)
        chevron.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: M.chevron * 0.62, weight: .bold))
        chevron.imageScaling = .scaleNone
        [titleField, countField, chevron].forEach(addSubview)
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarHeading is made in code")
    }

    /// The heading of a project: its face in the box of the icons, so its name starts where the names of its rows do.
    func showFace(_ shown: ProjectFace, id: String) {
        let view = NSImageView(image: ProjectIconRender.image(of: shown, side: M.glyph))
        view.identifier = NSUserInterfaceItemIdentifier(id)
        view.imageScaling = .scaleNone
        face = view
        addSubview(view)
    }

    override func changed(animated: Bool) {
        layer?.backgroundColor = isHovered || isPressed ? SidebarColors.tint.cgColor : nil
        layer?.cornerRadius = SidebarColors.corner(M.headingHeight)
        titleField.textColor = Quiet.on ? SidebarColors.text : SidebarColors.mute
        countField.textColor = SidebarColors.faint
        chevron.contentTintColor = SidebarColors.mute
        chevron.alphaValue = !open || isHovered ? 1 : 0
    }

    override func layout() {
        super.layout()
        let middle = bounds.height / 2
        let title = fittedSize(titleField)
        let count = fittedSize(countField)
        var left = M.headingPaddingX
        if let face {
            face.frame = NSRect(x: M.rowPaddingX, y: middle - M.iconBox / 2, width: M.iconBox, height: M.iconBox)
            left = face.frame.maxX + M.rowInnerGap
        }
        // A long name is cut, so its count and its chevron stay on the row.
        let room = bounds.width - left - 2 * M.headingGap - count.width - M.chevron - M.headingPaddingX
        titleField.frame = NSRect(
            x: left, y: (middle - title.height / 2).rounded(), width: max(0, min(title.width, room)), height: title.height)
        countField.frame = NSRect(
            x: titleField.frame.maxX + M.headingGap, y: (middle - count.height / 2).rounded(), width: count.width, height: count.height)
        chevron.frame = NSRect(x: countField.frame.maxX + M.headingGap, y: (middle - M.chevron / 2).rounded(), width: M.chevron, height: M.chevron)
    }
}

/// "Try again" and "Discard" of a failed row, "Restore" and "Delete" of an archived one, as the old list's: the
/// soft text on `tint`; under the pointer the text on `press`.
@MainActor
final class SidebarQuietButton: SidebarButton {
    private let label: String
    private let titleFont = SidebarColors.font(Theme.List.buttonSize)

    init(title: String, id: String) {
        label = title
        super.init()
        identifier = NSUserInterfaceItemIdentifier(id)
        self.title = title
        setAccessibilityLabel(title)
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarQuietButton is made in code")
    }

    var measuredWidth: CGFloat { shellTextSize(label, font: titleFont).width + 2 * Theme.List.buttonPaddingX }

    override func changed(animated: Bool) {
        layer?.backgroundColor = (isHovered || isPressed ? SidebarColors.press : SidebarColors.tint).cgColor
        layer?.cornerRadius = SidebarColors.corner(Theme.List.buttonHeight)
        attributedTitle = NSAttributedString(
            string: label, attributes: [.font: titleFont, .foregroundColor: isHovered ? SidebarColors.text : SidebarColors.soft])
    }
}

private final class SidebarReviewMark: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        DockGlyph.pullRequest.draw(in: bounds, size: bounds.width, color: SidebarColors.mute)
    }
}

/// One workspace (275): its project's icon with the agent's state on the corner and its name on one line cut with
/// "…". In My groups, the review mark and "+added −removed" follow the name. The selected row is on `press`, on
/// `tint` while Home is on. Under the pointer its name is in the text color.
/// Ours, as the old list: a workspace that sets up or failed says its step on a second line, a failed one has "Try
/// again" and "Discard" under the pointer in place of its lines, one whose agent retries says "retrying", and one
/// that moves or moved has its name in `faint`.
@MainActor
final class SidebarWorkspaceRow: SidebarButton {
    static func height(_ row: WorkspaceRow) -> CGFloat {
        row.detail.isEmpty ? M.rowHeight : M.detailHeight
    }

    var onRetry: (() -> Void)?
    var onDiscard: (() -> Void)?

    let item: SidebarRow
    let icon: ProjectIconView
    let nameField: NSTextField
    private var selected: Bool
    private var homeOn: Bool
    private let readOnly: Bool
    private let detailField: NSTextField?
    private let retryChip: NSView?
    private let retryField: NSTextField?
    private let reviewMark: SidebarReviewMark?
    private var counts: [NSTextField] = []
    private var actions: [SidebarQuietButton] = []
    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 4). Chief's mark at the end of the row: filled at "Chief
    /// steers", outlined at "Chief drafts"; none at "You steer".
    let chiefMark: ChiefMarkView?

    /// `homeOn`: a place (Home, Chief's) is in front of the selected workspace, which is drawn lighter. `level`: the
    /// workspace's level when Chief drafts or steers there.
    init(item: SidebarRow, selected: Bool, homeOn: Bool, mark: AgentDot, readOnly: Bool, retrying: Bool,
         level: BNWorkspaceLevel? = nil, byOwner: Bool = false) {
        self.item = item
        self.selected = selected
        self.homeOn = homeOn
        self.readOnly = readOnly
        let row = item.row
        if let level, WorkspaceLevels.showsMark(level) {
            let view = ChiefMarkView(side: ChiefMetrics.rowMark)
            view.outlined = WorkspaceLevels.level(level) == .chiefDrafts
            view.identifier = NSUserInterfaceItemIdentifier(ChiefID.rowMark(row.id))
            view.toolTip = WorkspaceLevels.name(level)
            chiefMark = view
        } else {
            chiefMark = nil
        }
        icon = ProjectIconView(projectID: item.projectID, state: mark)
        icon.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowIcon(row.id))
        nameField = shellLabel(row.name, font: SidebarColors.font(M.nameSize), color: SidebarColors.soft)
        nameField.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowName(row.id))
        nameField.wantsLayer = true
        detailField = row.detail.isEmpty ? nil : shellLabel(row.detail, font: SidebarColors.font(M.detailSize), color: SidebarColors.faint)
        detailField?.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowDetail(row.id))
        detailField?.maximumNumberOfLines = 1
        detailField?.lineBreakMode = .byTruncatingTail
        detailField?.toolTip = row.detail
        if retrying {
            let field = shellLabel("retrying", font: SidebarColors.font(Theme.List.chipSize), color: Theme.Color.amber)
            field.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowRetrying(row.id))
            let box = FlippedView()
            box.wantsLayer = true
            box.layer?.backgroundColor = Theme.Color.amber.withAlphaComponent(Theme.Stage.washAlpha).cgColor
            box.layer?.cornerRadius = Theme.List.chipRadius
            box.toolTip = "An agent of this workspace retries a request"
            box.addSubview(field)
            retryChip = box
            retryField = field
        } else {
            retryChip = nil
            retryField = nil
        }
        var spoken = [row.name, mark == .idle ? "" : mark.label.lowercased(), retrying ? "retrying" : "", row.detail, chiefMark?.toolTip ?? ""]
        var tip = [row.name, row.branch]
        let progress = byOwner ? item.progress : nil
        if SidebarGroup.of(progress?.stage) == .inReview {
            let view = SidebarReviewMark()
            let number = item.reviewNumber
            let label = number.map { "In review, #\($0)" } ?? "In review"
            view.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowReview(row.id))
            view.toolTip = label
            tip.append(label)
            spoken.append(number.map { "In review, pull request \($0)" } ?? label)
            reviewMark = view
        } else {
            reviewMark = nil
        }
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.row(row.id))
        func count(_ value: UInt32, added: Bool) {
            let words = "\(value) \(value == 1 ? "line" : "lines") \(added ? "added" : "removed")"
            tip.append(words)
            spoken.append(words)
            guard !Quiet.on else { return }
            let text = added ? DiffCount.addedText(UInt64(value)) : "−" + DiffCount.compact(UInt64(value))
            let field = shellLabel(text, font: SidebarColors.digits(M.linesSize), color: added ? Theme.Color.add : Theme.Color.del)
            field.identifier = NSUserInterfaceItemIdentifier(added ? SidebarID.rowAdded(row.id) : SidebarID.rowRemoved(row.id))
            field.frame.size = fittedSize(field)
            counts.append(field)
            addSubview(field)
        }
        if let progress {
            if progress.hasLinesAdded { count(progress.linesAdded, added: true) }
            if progress.hasLinesRemoved { count(progress.linesRemoved, added: false) }
        }
        toolTip = tip.filter { !$0.isEmpty }.joined(separator: ", ")
        setAccessibilityLabel(spoken.filter { !$0.isEmpty }.joined(separator: ", "))
        if selected { setAccessibilitySelected(true) }
        [icon, nameField].forEach(addSubview)
        for view in [detailField, retryChip, chiefMark, reviewMark] as [NSView?] {
            if let view { addSubview(view) }
        }
        if row.status == .failed {
            let retry = SidebarQuietButton(title: "Try again", id: SidebarID.retry(row.id))
            retry.onClick = { [weak self] in self?.onRetry?() }
            let discard = SidebarQuietButton(title: "Discard", id: SidebarID.discard(row.id))
            discard.onClick = { [weak self] in self?.onDiscard?() }
            actions = [retry, discard]
            actions.forEach(addSubview)
        }
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarWorkspaceRow is made in code")
    }

    func updateSelection(selected: Bool, homeOn: Bool) {
        guard self.selected != selected || (selected && self.homeOn != homeOn) else { return }
        self.selected = selected
        self.homeOn = homeOn
        setAccessibilitySelected(selected)
        changed(animated: false)
    }

    private var disclosure: ShellButton?

    func showDisclosure(expanded: Bool, toggle: @escaping @MainActor () -> Void) {
        let button = ShellButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(SidebarID.conversations(item.row.id))
        button.setSymbol(expanded ? "chevron.down" : "chevron.right", size: M.chevron - 2, color: SidebarColors.mute)
        button.toolTip = expanded ? "Hide conversations" : "Show conversations"
        button.setAccessibilityLabel("\(expanded ? "Hide" : "Show") conversations in \(item.row.name)")
        button.setAccessibilityExpanded(expanded)
        button.focusRingType = .exterior
        button.onClick = toggle
        disclosure = button
        addSubview(button)
    }

    /// Archive stays in the context menu even when the pointer leaves the row.
    private var archiveBox: ShellButton?

    func showArchive(_ open: @escaping @MainActor () -> Void) {
        let button = ShellButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(SidebarID.rowArchive(item.row.id))
        button.setSymbol("archivebox", size: M.chevron - 1, color: SidebarColors.mute)
        button.toolTip = "Archive"
        button.setAccessibilityLabel("Archive \(item.row.name)")
        button.focusRingType = .exterior
        button.onClick = open
        archiveBox = button
        addSubview(button)
        changed(animated: false)
    }

    /// Its buttons take their own clicks; anywhere else the row takes it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = disclosure?.hitTest(convert(point, from: superview)) { return hit }
        if let archiveBox, !archiveBox.isHidden, let hit = archiveBox.hitTest(convert(point, from: superview)) { return hit }
        for button in actions where !button.isHidden && button.alphaValue > 0 {
            if let hit = button.hitTest(convert(point, from: superview)) { return hit }
        }
        return super.hitTest(point)
    }

    override func changed(animated: Bool) {
        let active = selected && (!Quiet.on || !homeOn)
        let fill: NSColor? = active ? (homeOn ? SidebarColors.tint : SidebarColors.press) : isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : nil
        layer?.backgroundColor = fill?.cgColor
        layer?.cornerRadius = SidebarColors.corner(M.rowHeight)
        nameField.textColor = readOnly ? SidebarColors.faint : active || isHovered ? SidebarColors.text : SidebarColors.soft
        archiveBox?.isHidden = !isHovered && (Quiet.on || !selected)
        for button in actions {
            button.alphaValue = isHovered ? 1 : 0
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let middle = M.rowHeight / 2
        icon.frame = NSRect(x: M.workspaceInset, y: middle - M.iconBox / 2, width: M.iconBox, height: M.iconBox)
        let left = icon.frame.maxX + M.rowInnerGap
        // Card A3001: Chief's mark ends the row; the rest sits left of it.
        var end = bounds.width - M.rowPaddingX
        if let disclosure {
            let size = Quiet.button
            disclosure.alphaValue = !Quiet.on || isHovered || disclosure.isAccessibilityExpanded() ? 1 : 0.55
            disclosure.frame = NSRect(x: bounds.width - size, y: middle - size / 2, width: size, height: size)
            end = disclosure.frame.minX
        }
        if let archiveBox, !archiveBox.isHidden {
            let right = disclosure == nil ? bounds.width : end
            archiveBox.frame = NSRect(x: right - Quiet.button, y: middle - Quiet.button / 2, width: Quiet.button, height: Quiet.button)
            end = archiveBox.frame.minX
        }
        if let chiefMark {
            chiefMark.frame = NSRect(x: end - ChiefMetrics.rowMark, y: middle - ChiefMetrics.rowMark / 2, width: ChiefMetrics.rowMark, height: ChiefMetrics.rowMark)
            end = chiefMark.frame.minX - ChiefMetrics.rowMarkGap
        }
        var right = end
        let showsActions = isHovered && !actions.isEmpty
        for button in actions.reversed() {
            let width = button.measuredWidth
            button.frame = NSRect(
                x: right - width, y: (middle - Theme.List.buttonHeight / 2).rounded(), width: width, height: Theme.List.buttonHeight)
            right -= width + Theme.List.buttonGap
        }
        right = showsActions ? right + Theme.List.buttonGap - M.rowInnerGap : end
        // Under the pointer a button takes the place of the marks: they do not move.
        let coversMarks = showsActions || (archiveBox?.isHidden == false && !selected)
        retryChip?.isHidden = coversMarks
        if let retryChip, let retryField, !coversMarks {
            let size = fittedSize(retryField)
            let width = size.width + 2 * Theme.List.chipPaddingX
            retryChip.frame = NSRect(x: right - width, y: (middle - Theme.List.chipHeight / 2).rounded(), width: width, height: Theme.List.chipHeight)
            retryField.frame = NSRect(
                x: Theme.List.chipPaddingX, y: ((Theme.List.chipHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
            right = retryChip.frame.minX - M.rowInnerGap
        }
        // Leave the name visible. Drop the counts together before losing the review mark.
        let name = fittedSize(nameField)
        let room = right - left - min(name.width, M.iconBox)
        let reviewWidth = reviewMark == nil ? 0 : M.chevron + M.rowInnerGap
        if !counts.isEmpty {
            let gap = Theme.Review.countGap
            let width = counts.reduce(CGFloat.zero) { $0 + $1.frame.width + gap } - gap
            let fits = !coversMarks && width + M.rowInnerGap + reviewWidth <= room
            for field in counts.reversed() {
                field.isHidden = !fits
                if fits {
                    field.frame.origin = NSPoint(x: right - field.frame.width, y: (middle - field.frame.height / 2).rounded())
                    right = field.frame.minX - gap
                }
            }
            if fits { right += gap - M.rowInnerGap }
        }
        if let reviewMark {
            reviewMark.isHidden = coversMarks || reviewWidth > room
            if !reviewMark.isHidden {
                reviewMark.frame = NSRect(x: right - M.chevron, y: middle - M.chevron / 2, width: M.chevron, height: M.chevron)
                right -= reviewWidth
            }
        }
        nameField.frame = NSRect(x: left, y: (middle - name.height / 2).rounded(), width: max(0, min(name.width, right - left)), height: name.height)
        if let detailField {
            let size = fittedSize(detailField)
            detailField.frame = NSRect(
                x: left, y: nameField.frame.maxY + M.detailTop, width: max(0, bounds.width - M.rowPaddingX - left), height: size.height)
        }
    }
}

/// An archived workspace, in the group "Archived": its project's icon, its name in the soft text, the day of its
/// archive at the right in `faint`; under the pointer "Restore" and "Delete" in its place, as the old list's. While
/// a restore or a delete runs the row says so and has no button; a failure is a second line in red, with both
/// buttons.
@MainActor
final class SidebarArchivedRow: SidebarButton {
    static func height(_ row: ArchivedRow) -> CGFloat {
        if case .failed = row.state { return M.detailHeight }
        return M.rowHeight
    }

    var onRestore: (() -> Void)?
    var onDelete: (() -> Void)?

    let icon: ProjectIconView
    let nameField: NSTextField
    private let metaField: NSTextField?
    private let failed: Bool
    private var actions: [SidebarQuietButton] = []

    init(row: ArchivedRow, projectID: String?) {
        icon = ProjectIconView(projectID: projectID)
        nameField = shellLabel(row.name.isEmpty ? "New workspace" : row.name, font: SidebarColors.font(M.nameSize), color: SidebarColors.soft)
        nameField.identifier = NSUserInterfaceItemIdentifier(SidebarID.archivedName(row.id))
        nameField.wantsLayer = true
        let meta: String
        switch row.state {
        case .archived: meta = row.date
        case .restoring: meta = "Restoring…"
        case .deleting: meta = "Deleting…"
        case .failed(let text): meta = text
        }
        if case .failed = row.state {
            failed = true
            metaField = shellLabel(meta, font: SidebarColors.font(M.detailSize), color: SidebarColors.red)
            metaField?.toolTip = meta
        } else {
            failed = false
            metaField = meta.isEmpty ? nil : shellLabel(meta, font: SidebarColors.font(M.linesSize), color: SidebarColors.faint)
        }
        metaField?.identifier = NSUserInterfaceItemIdentifier(SidebarID.archivedMeta(row.id))
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.archived(row.id))
        toolTip = row.name
        setAccessibilityLabel(meta.isEmpty ? row.name : "\(row.name), \(meta)")
        [icon, nameField].forEach(addSubview)
        if let metaField { addSubview(metaField) }
        switch row.state {
        case .archived, .failed:
            let restore = SidebarQuietButton(title: "Restore", id: SidebarID.restore(row.id))
            restore.onClick = { [weak self] in self?.onRestore?() }
            let delete = SidebarQuietButton(title: "Delete", id: SidebarID.delete(row.id))
            delete.onClick = { [weak self] in self?.onDelete?() }
            actions = [restore, delete]
            actions.forEach(addSubview)
        case .restoring, .deleting:
            break
        }
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarArchivedRow is made in code")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        for button in actions where !button.isHidden && button.alphaValue > 0 {
            if let hit = button.hitTest(convert(point, from: superview)) { return hit }
        }
        return super.hitTest(point)
    }

    override func changed(animated: Bool) {
        layer?.backgroundColor = (isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : nil)?.cgColor
        layer?.cornerRadius = SidebarColors.corner(M.rowHeight)
        nameField.textColor = isHovered ? SidebarColors.text : SidebarColors.soft
        for button in actions {
            button.alphaValue = isHovered ? 1 : 0
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let middle = M.rowHeight / 2
        icon.frame = NSRect(x: M.rowPaddingX, y: middle - M.iconBox / 2, width: M.iconBox, height: M.iconBox)
        let left = icon.frame.maxX + M.rowInnerGap
        var right = bounds.width - M.rowPaddingX
        let showsActions = isHovered && !actions.isEmpty
        for button in actions.reversed() {
            let width = button.measuredWidth
            button.frame = NSRect(
                x: right - width, y: (middle - Theme.List.buttonHeight / 2).rounded(), width: width, height: Theme.List.buttonHeight)
            right -= width + Theme.List.buttonGap
        }
        right = showsActions ? right + Theme.List.buttonGap - M.rowInnerGap : bounds.width - M.rowPaddingX
        if let metaField, !failed {
            metaField.isHidden = showsActions
            if !showsActions {
                let size = fittedSize(metaField)
                metaField.frame = NSRect(x: right - size.width, y: (middle - size.height / 2).rounded(), width: size.width, height: size.height)
                right = metaField.frame.minX - M.rowInnerGap
            }
        }
        let name = fittedSize(nameField)
        nameField.frame = NSRect(x: left, y: (middle - name.height / 2).rounded(), width: max(0, min(name.width, right - left)), height: name.height)
        if let metaField, failed {
            metaField.frame = NSRect(
                x: left, y: nameField.frame.maxY + M.detailTop, width: max(0, bounds.width - M.rowPaddingX - left),
                height: fittedSize(metaField).height)
        }
    }
}

// MARK: - The footer

/// The usage at the right of the footer: the words of the status bar's 5-hour item and its tooltip.
struct SidebarUsage: Equatable {
    var text: String
    var tooltip: String
}

/// The project switcher keeps the organization's initial, name and 5-hour usage in the footer.
@MainActor
final class SidebarFooter: SidebarButton {
    var face: ProjectFace? {
        didSet {
            guard face != oldValue else { return }
            mark.image = face.map { ProjectIconRender.image(of: $0, side: M.initialSide) }
            mark.isHidden = face == nil
            square.isHidden = face != nil
        }
    }

    var project = "" {
        didSet {
            guard project != oldValue else { return }
            projectField.stringValue = project
            describe()
        }
    }

    /// The organization. `nil`: there is none, and the footer hides.
    var name: String? {
        didSet {
            guard name != oldValue else { return }
            nameField.stringValue = name ?? ""
            initialField.stringValue = name?.first.map { String($0).uppercased() } ?? ""
            describe()
        }
    }
    var usage: SidebarUsage? {
        didSet {
            guard usage != oldValue else { return }
            usageField.stringValue = usage.map { "\($0.text) used" } ?? ""
            usageField.isHidden = usage == nil
            describe()
        }
    }

    private let square = FlippedView()
    let mark = NSImageView()
    private let initialField = shellLabel("", font: SidebarColors.font(M.initialSize, .semibold), color: SidebarColors.text)
    private let projectField = shellLabel("", font: SidebarColors.font(M.nameSize, .medium), color: SidebarColors.soft)
    private let chevron = NSImageView()
    let nameField = shellLabel("", font: SidebarColors.font(M.detailSize), color: SidebarColors.mute)
    private let usageField = shellLabel("", font: SidebarColors.digits(M.usageSize), color: SidebarColors.mute)

    override init() {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(SidebarID.footer)
        projectField.identifier = NSUserInterfaceItemIdentifier(SidebarID.footerProject)
        chevron.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: M.keysSize, weight: .medium))
        nameField.identifier = NSUserInterfaceItemIdentifier(SidebarID.footerName)
        usageField.identifier = NSUserInterfaceItemIdentifier(SidebarID.footerUsage)
        nameField.wantsLayer = true
        usageField.isHidden = true
        square.wantsLayer = true
        square.addSubview(initialField)
        mark.isHidden = true
        mark.setAccessibilityElement(false)
        [square, mark, projectField, nameField, usageField, chevron].forEach(addSubview)
        setAccessibilityHelp("Choose which project's workspaces to show")
        changed(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarFooter is made in code")
    }

    private func describe() {
        toolTip = usage?.tooltip ?? project
        setAccessibilityLabel([project, name, usage.map { "\($0.text) of the 5-hour window used" }].compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }

    override func changed(animated: Bool) {
        let fill: NSColor? = isPressed ? SidebarColors.press : isHovered ? SidebarColors.tint : nil
        layer?.backgroundColor = fill?.cgColor
        layer?.cornerRadius = SidebarColors.corner(M.footerHeight)
        square.layer?.backgroundColor = SidebarColors.press.cgColor
        square.layer?.cornerRadius = M.initialRadius
        initialField.textColor = SidebarColors.text
        projectField.textColor = isHovered ? SidebarColors.text : SidebarColors.soft
        chevron.contentTintColor = SidebarColors.mute
        nameField.textColor = SidebarColors.mute
        usageField.textColor = SidebarColors.mute
    }

    override func layout() {
        super.layout()
        let middle = bounds.height / 2
        let side = M.initialSide
        square.frame = NSRect(x: M.rowPaddingX, y: (middle - side / 2).rounded(), width: side, height: side)
        mark.frame = square.frame
        let initial = fittedSize(initialField)
        initialField.frame = NSRect(
            x: ((side - initial.width) / 2).rounded(), y: ((side - initial.height) / 2).rounded(), width: initial.width, height: initial.height)
        chevron.frame = NSRect(x: bounds.width - M.rowPaddingX - M.chevron, y: (middle - M.chevron / 2).rounded(),
                               width: M.chevron, height: M.chevron)
        var right = chevron.frame.minX - M.rowInnerGap
        if !usageField.isHidden {
            let size = fittedSize(usageField)
            usageField.frame = NSRect(x: right - size.width, y: (middle - size.height / 2).rounded(), width: size.width, height: size.height)
            right = usageField.frame.minX - M.rowInnerGap
        }
        let left = square.frame.maxX + M.rowInnerGap
        let title = fittedSize(projectField)
        let size = fittedSize(nameField)
        let top = (middle - (title.height + size.height) / 2).rounded()
        projectField.frame = NSRect(x: left, y: top, width: max(0, min(title.width, right - left)), height: title.height)
        nameField.frame = NSRect(x: left, y: projectField.frame.maxY, width: max(0, min(size.width, right - left)), height: size.height)
    }
}
