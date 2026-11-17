import AppKit
import PitwallKit

// Card A2. The Focus shell: everything in the window. The look is
// `Theme.swift` and `design/reference/`. The contract of this file is the
// card and the view identifiers below.

/// The identifiers of the views of the shell. Tests find views by them, so
/// every view below must exist with exactly this identifier.
public enum ShellID {
    /// The bar at the top, `Theme.Metric.headerHeight` high.
    public static let header = "shell.header"
    /// The text field with `ShellModel.title`.
    public static let title = "shell.title"
    /// The text field with `ShellModel.subtitle`.
    public static let subtitle = "shell.subtitle"
    /// The dot and the name of the machine at the right of the header.
    public static let hostChip = "shell.hostChip"
    /// The rail at the left, `railWidth` wide.
    public static let rail = "shell.rail"
    /// The button at the bottom of the rail.
    public static let railButton = "shell.rail.button"
    /// The icon bar at the right, `iconBarWidth` wide.
    public static let iconBar = "shell.iconBar"
    /// The search button of the icon bar.
    public static let search = "shell.tool.search"
    /// The middle pane, between the rail and the icon bar.
    public static let middle = "shell.middle"
    /// The row of terminal tabs at the top of the middle pane.
    public static let tabBar = "shell.tabBar"
    /// The "+" of the tab bar.
    public static let addTab = "shell.tab.add"
    /// The area under the tab bar where the terminal view sits.
    public static let terminalSlot = "shell.terminalSlot"
    /// The drawer. It exists only while `ShellModel.drawer` is set.
    public static let drawer = "shell.drawer"
    /// The text field with the title of the drawer.
    public static let drawerTitle = "shell.drawer.title"
    /// The text field with the line in the body of the drawer.
    public static let drawerEmptyText = "shell.drawer.empty"
    /// The "x" of the drawer.
    public static let drawerClose = "shell.drawer.close"
    /// The small text after the title of the drawer (`ShellModel.drawerMeta`).
    public static let drawerMeta = "shell.drawer.meta"
    /// The mark before the subtitle (`ShellModel.subtitleSymbol`).
    public static let subtitleSymbol = "shell.subtitle.symbol"

    /// Part 6 (card A35). The body of a drawer, when its owner gave one.
    public static let drawerBody = "shell.drawer.body"
    /// The parts at the right of the header, left of the host chip.
    public static let headerRight = "shell.header.right"
    /// The view over the middle pane in the place of the chat: the editor.
    public static let cover = "shell.cover"
    /// The view over the middle pane and the drawer: the peek.
    public static let peek = "shell.peek"
    /// The count on the icon of the Changes drawer.
    public static let changesBadge = "shell.tool.changes.badge"

    /// One row of the rail.
    public static func railItem(_ id: String) -> String { "shell.rail.item.\(id)" }
    /// One button of the icon bar.
    public static func tool(_ kind: DrawerKind) -> String { "shell.tool.\(kind.rawValue)" }
    /// One terminal tab.
    public static func tab(_ id: String) -> String { "shell.tab.\(id)" }
    /// The text field of a tab with its status word. It exists only for a
    /// status other than `live`.
    public static func tabStatus(_ id: String) -> String { "shell.tab.\(id).status" }
}

/// The whole content of the window, drawn from a `ShellModel`.
@MainActor
public final class FocusShellView: NSView {
    private var storedModel: ShellModel
    private var actionHandler: (@MainActor (ShellAction) -> Void)?
    private var terminalView: NSView?

    private var headerView: NSView?
    private var titleField: NSTextField?
    private var subtitleField: NSTextField?
    private var chipView: NSView?
    private var chipDot: NSView?
    private var chipLabel: NSTextField?

    private var railView: NSView?
    private var railRows: [(item: RailItem, button: RailRowButton)] = []
    private var railDividers: [NSView] = []
    private var railButtonView: TextButton?

    private var iconBarView: NSView?
    private var toolButtons: [(kind: DrawerKind, button: ToolButton)] = []
    private var iconDivider: NSView?
    private var searchButton: IconButton?

    private var middleView: NSView?
    private var tabBarView: NSView?
    private var tabButtons: [TabButton] = []
    private var addButton: IconButton?
    private var slotView: NSView?

    private var drawerPanel: DrawerPanel?

    /// Part 2 (card A16): a bar above the tabs, a panel over the left part
    /// of the window and a sheet over all of it. Their owner makes them.
    private var barView: NSView?
    private var barHeight: CGFloat = 0
    private var panelView: NSView?
    private var panelWidth: CGFloat = 0
    private var sheetView: NSView?

    /// Part 3 (card A23): the chat of the selected workspace fills the
    /// middle pane, and its tabs are in the center of the header. Their
    /// owner makes them. While a chat is set, the tab bar and the terminal
    /// are in the Terminal drawer.
    private var chatView: NSView?
    private var headerCenterView: NSView?
    private var headerCenterWidth: CGFloat = 0
    private var subtitleSymbolView: NSImageView?
    private var tabScroll: NSScrollView?
    private var tabLine: NSView?

    /// Part 6 (card A35): the body of the open drawer, the parts at the
    /// right of the header, a view in the place of the chat (the editor),
    /// and one over the middle pane and the drawer (the peek). Their owner
    /// makes them. They stay over a rebuild, as the chat does.
    private var drawerBodyView: NSView?
    private var headerRightView: NSView?
    private var headerRightWidth: CGFloat = 0
    private var coverView: NSView?
    private var peekView: NSView?
    private var railBadge: UnreadBadgeView?
    private var changesBadge: ToolBadgeView?

    /// A click on the host chip of the header, with the chip.
    public var onHostChip: (@MainActor (NSView) -> Void)?

    /// The count beside the button of the rail: the chats that wait for
    /// the owner (CONTRACTS-6.md section 8). 0: no badge.
    public var unreadCount = 0 {
        didSet {
            guard unreadCount != oldValue else { return }
            railBadge?.count = unreadCount
            needsLayout = true
        }
    }

    /// The count on the icon of the Changes drawer: the changed files, as
    /// design 15 has it. 0: no badge.
    public var changesCount = 0 {
        didSet {
            guard changesCount != oldValue else { return }
            changesBadge?.count = changesCount
            needsLayout = true
        }
    }

    /// Builds the shell for `model`.
    public init(model: ShellModel) {
        storedModel = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.bg.cgColor
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FocusShellView is made in code")
    }

    override public var isFlipped: Bool { true }

    /// The model. A new value draws the shell again.
    public var model: ShellModel {
        get { storedModel }
        set {
            storedModel = newValue
            rebuild()
            needsLayout = true
        }
    }

    /// Called for each thing the person does. The shell changes nothing by
    /// itself: the owner changes the model.
    public var onAction: (@MainActor (ShellAction) -> Void)? {
        get { actionHandler }
        set { actionHandler = newValue }
    }

    /// Puts `view` into the terminal slot, with the paddings of
    /// `Theme.Metric`, and removes the view that was there. `nil` leaves the
    /// slot empty.
    public func setTerminalView(_ view: NSView?) {
        terminalView?.removeFromSuperview()
        terminalView = view
        if let view, let slotView {
            slotView.addSubview(view)
        }
        needsLayout = true
    }

    /// Puts `view` at the top of the middle pane, `height` points high, and
    /// moves the tab bar and the terminal down by that much. `nil` removes
    /// the bar.
    public func setBar(_ view: NSView?, height: CGFloat = 0) {
        guard barView !== view || barHeight != height else { return }
        barView?.removeFromSuperview()
        barView = view
        barHeight = view == nil ? 0 : height
        if let view, let middleView {
            middleView.addSubview(view)
        }
        needsLayout = true
    }

    /// Puts `view` over the left part of the window: right of the rail,
    /// under the header, `width` points wide, down to the bottom. `nil`
    /// removes the panel.
    public func setPanel(_ view: NSView?, width: CGFloat = 0) {
        guard panelView !== view || panelWidth != width else { return }
        panelView?.removeFromSuperview()
        panelView = view
        panelWidth = width
        if let view {
            // Under the sheet, over everything else.
            if let sheetView {
                addSubview(view, positioned: .below, relativeTo: sheetView)
            } else {
                addSubview(view)
            }
        }
        needsLayout = true
    }

    /// Puts `view` over the whole window, above every other view. `nil`
    /// removes the sheet.
    public func setSheet(_ view: NSView?) {
        guard sheetView !== view else { return }
        sheetView?.removeFromSuperview()
        sheetView = view
        if let view {
            addSubview(view)
        }
        needsLayout = true
    }

    /// Puts `view` over the middle pane, under the bar of `setBar`: the
    /// chat. The tab bar and the terminal then move into the Terminal
    /// drawer. `nil` removes it: the terminals are in the middle again.
    public func setChat(_ view: NSView?) {
        guard chatView !== view else { return }
        chatView?.removeFromSuperview()
        chatView = view
        if let view {
            // Over the middle pane, under the drawer, the panel and the sheet.
            insert(view, below: [coverView, drawerPanel, peekView, panelView, sheetView])
        }
        // The tab bar and the terminal change their place.
        rebuild()
    }

    /// True while a chat fills the middle pane.
    public var showsChat: Bool { chatView != nil }

    /// Puts `view` in the center of the header, `width` points wide when
    /// the header has that much room: the chat tabs. `nil` removes it.
    public func setHeaderCenter(_ view: NSView?, width: CGFloat = 0) {
        guard headerCenterView !== view || headerCenterWidth != width else { return }
        if headerCenterView !== view {
            headerCenterView?.removeFromSuperview()
            headerCenterView = view
            if let view {
                insert(view, below: [headerRightView, chatView, coverView, drawerPanel, peekView, panelView, sheetView])
            }
        }
        headerCenterWidth = view == nil ? 0 : width
        needsLayout = true
    }

    /// Puts `view` into the body of the open drawer, under its head, in
    /// place of the line of text. `nil`: the drawer shows its line again.
    /// The view stays for the next drawer too: its owner changes it when
    /// the drawer changes.
    public func setDrawerBody(_ view: NSView?) {
        guard drawerBodyView !== view else { return }
        drawerBodyView?.removeFromSuperview()
        drawerBodyView = view
        drawerPanel?.setBody(view)
        needsLayout = true
    }

    /// Puts `view` at the right of the header, left of the host chip,
    /// `width` points wide: the state of the workspace. `nil` removes it.
    public func setHeaderRight(_ view: NSView?, width: CGFloat = 0) {
        guard headerRightView !== view || headerRightWidth != width else { return }
        if headerRightView !== view {
            headerRightView?.removeFromSuperview()
            headerRightView = view
            if let view { insert(view, below: [chatView, coverView, drawerPanel, peekView, panelView, sheetView]) }
        }
        headerRightWidth = view == nil ? 0 : width
        needsLayout = true
    }

    /// Puts `view` over the middle pane, in the place of the chat and under
    /// the drawer: the editor. `nil` removes it.
    public func setCover(_ view: NSView?) {
        guard coverView !== view else { return }
        coverView?.removeFromSuperview()
        coverView = view
        if let view { insert(view, below: [drawerPanel, peekView, panelView, sheetView]) }
        needsLayout = true
    }

    /// Puts `view` over the middle pane and the drawer: the peek. `nil`
    /// removes it.
    public func setPeek(_ view: NSView?) {
        guard peekView !== view else { return }
        peekView?.removeFromSuperview()
        peekView = view
        if let view { insert(view, below: [panelView, sheetView]) }
        needsLayout = true
    }

    /// Adds `view` under the first of `above` that exists, else on top.
    private func insert(_ view: NSView, below above: [NSView?]) {
        if let first = above.compactMap({ $0 }).first {
            addSubview(view, positioned: .below, relativeTo: first)
        } else {
            addSubview(view)
        }
    }

    // MARK: - Build

    private func rebuild() {
        // The panel, the sheet, the chat and the chat tabs stay where they
        // are: a text field in them keeps the keyboard when the model changes.
        // A drawer of the same kind stays too (not the Terminal drawer,
        // whose tabs are built again): the filter of the Files drawer keeps
        // the keyboard, and a list keeps its scroll place.
        let keptDrawer = drawerPanel.flatMap { $0.kind == storedModel.drawer && $0.kind != .terminal ? $0 : nil }
        let kept = [panelView, sheetView, chatView, headerCenterView, headerRightView, coverView, peekView, keptDrawer]
        for child in subviews where !kept.contains(where: { $0 === child }) {
            child.removeFromSuperview()
        }
        // In the drawer the tab bar scrolls: its buttons are not children
        // of the shell, so they go with their row.
        tabBarView?.removeFromSuperview()
        slotView?.removeFromSuperview()
        tabScroll = nil
        tabLine = nil
        subtitleSymbolView = nil
        railRows = []
        railDividers = []
        toolButtons = []
        tabButtons = []
        chipView = nil
        chipDot = nil
        chipLabel = nil
        drawerPanel = keptDrawer
        railBadge = nil
        changesBadge = nil

        buildHeader()
        buildRail()
        buildIconBar()
        buildMiddle()
        buildDrawer()

        needsLayout = true
        needsDisplay = true
    }

    private func buildHeader() {
        let header = FlippedView()
        header.identifier = NSUserInterfaceItemIdentifier(ShellID.header)
        addBase(header)
        headerView = header

        let title = shellLabel(storedModel.title, font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium), color: Theme.Color.text)
        title.identifier = NSUserInterfaceItemIdentifier(ShellID.title)
        header.addSubview(title)
        titleField = title

        let subtitle = shellLabel(storedModel.subtitle, font: Theme.Font.mono(Theme.Metric.headerMetaSize), color: Theme.Color.mute)
        subtitle.identifier = NSUserInterfaceItemIdentifier(ShellID.subtitle)
        header.addSubview(subtitle)
        subtitleField = subtitle

        if let name = storedModel.subtitleSymbol, !storedModel.subtitle.isEmpty,
            let image = name == ShellModel.branchSymbol
                ? ShellMark.branch.image(size: 14, color: Theme.Color.mute, lineWidth: 2)
                : NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Metric.headerMetaSize, weight: .regular))
        {
            let symbol = NSImageView(image: image)
            symbol.identifier = NSUserInterfaceItemIdentifier(ShellID.subtitleSymbol)
            symbol.contentTintColor = Theme.Color.mute
            header.addSubview(symbol)
            subtitleSymbolView = symbol
        }

        if let hostID = storedModel.headerHostID, let host = storedModel.hosts.first(where: { $0.id == hostID }) {
            let chip = HostChipView()
            chip.onClick = { [weak self, weak chip] in
                guard let self, let chip else { return }
                self.onHostChip?(chip)
            }
            chip.identifier = NSUserInterfaceItemIdentifier(ShellID.hostChip)
            chip.toolTip = host.name

            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = (NSColor(hexString: host.colorHex) ?? Theme.Color.mute).cgColor
            dot.layer?.cornerRadius = Theme.Metric.tabDot / 2
            chip.addSubview(dot)
            chipDot = dot

            let name = shellLabel(host.name, font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.soft)
            chip.addSubview(name)
            chipLabel = name

            header.addSubview(chip)
            chipView = chip
        }
    }

    private func buildRail() {
        let rail = FlippedView()
        rail.identifier = NSUserInterfaceItemIdentifier(ShellID.rail)
        addBase(rail)
        railView = rail

        for item in storedModel.rail.flatMap(\.items) {
            let row = RailRowButton(frame: .zero)
            row.configure(item: item)
            row.onClick = { [weak self] in self?.send(.selectRailItem(item.id)) }
            rail.addSubview(row)
            railRows.append((item, row))
        }

        if storedModel.rail.count > 1 {
            for _ in 0..<(storedModel.rail.count - 1) {
                let line = shellLine()
                rail.addSubview(line)
                railDividers.append(line)
            }
        }

        let button = TextButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(ShellID.railButton)
        button.configure(text: storedModel.railButtonLabel)
        // The letter alone says nothing (the owner could not find the list,
        // 12 Nov): a tooltip and a name for accessibility.
        button.toolTip = "Workspaces (⇧⌘L)"
        button.setAccessibilityLabel("Workspaces")
        button.setAccessibilityRole(.button)
        button.onClick = { [weak self] in self?.send(.railButton) }
        rail.addSubview(button)
        railButtonView = button

        let badge = UnreadBadgeView(count: unreadCount)
        rail.addSubview(badge)
        railBadge = badge
    }

    private func buildIconBar() {
        let iconBar = FlippedView()
        iconBar.identifier = NSUserInterfaceItemIdentifier(ShellID.iconBar)
        addBase(iconBar)
        iconBarView = iconBar

        for kind in DrawerKind.allCases {
            let button = ToolButton(frame: .zero)
            button.configure(kind: kind, isOpen: storedModel.drawer == kind)
            button.onClick = { [weak self] in self?.send(.toggleDrawer(kind)) }
            iconBar.addSubview(button)
            toolButtons.append((kind, button))
        }
        let badge = ToolBadgeView(count: changesCount)
        badge.identifier = NSUserInterfaceItemIdentifier(ShellID.changesBadge)
        iconBar.addSubview(badge)
        changesBadge = badge

        let divider = shellLine()
        iconBar.addSubview(divider)
        iconDivider = divider

        let search = IconButton(frame: .zero)
        search.identifier = NSUserInterfaceItemIdentifier(ShellID.search)
        search.toolTip = "Search in all files"
        search.image = ShellMark.search.image(size: Theme.Metric.toolIcon, color: Theme.Color.mute)
        search.imagePosition = .imageOnly
        search.imageScaling = .scaleNone
        search.onClick = { [weak self] in self?.send(.search) }
        iconBar.addSubview(search)
        searchButton = search
    }

    private func buildMiddle() {
        let middle = FlippedView()
        middle.identifier = NSUserInterfaceItemIdentifier(ShellID.middle)
        addBase(middle)
        middleView = middle

        let tabBar = FlippedView()
        tabBar.identifier = NSUserInterfaceItemIdentifier(ShellID.tabBar)
        tabBarView = tabBar
        // In the drawer the row is narrow: tabs that do not fit scroll sideways.
        var tabHolder: NSView = tabBar
        if showsChat {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasHorizontalScroller = false
            scroll.hasVerticalScroller = false
            scroll.verticalScrollElasticity = .none
            let content = FlippedView()
            scroll.documentView = content
            tabBar.addSubview(scroll)
            tabScroll = scroll
            tabHolder = content
        }

        for tab in storedModel.tabs {
            guard let host = storedModel.hosts.first(where: { $0.id == tab.hostID }) else { continue }
            let button = TabButton(frame: .zero)
            button.configure(tab: tab, host: host, selected: tab.id == storedModel.selectedTabID)
            button.onClick = { [weak self] in self?.send(.selectTab(tab.id)) }
            tabHolder.addSubview(button)
            tabButtons.append(button)
        }

        let add = IconButton(frame: .zero)
        add.identifier = NSUserInterfaceItemIdentifier(ShellID.addTab)
        add.toolTip = "New terminal"
        add.configure(symbol: "plus", size: Theme.Metric.tabAddIcon, color: Theme.Color.mute)
        add.onClick = { [weak self] in self?.send(.addTab) }
        tabHolder.addSubview(add)
        addButton = add

        let slot = TerminalSlotView()
        slot.identifier = NSUserInterfaceItemIdentifier(ShellID.terminalSlot)
        slotView = slot
        if let terminalView {
            slot.addSubview(terminalView)
        }
        // With a chat, `buildDrawer` puts the two into the Terminal drawer.
        if !showsChat {
            middle.addSubview(tabBar)
            middle.addSubview(slot)
        }
        if let barView {
            middle.addSubview(barView)
        }
    }

    /// Adds a view of the shell itself: under the panel and the sheet, which
    /// stay in the view over a rebuild.
    private func addBase(_ view: NSView) {
        insert(view, below: [headerCenterView, headerRightView, chatView, coverView, drawerPanel, peekView, panelView, sheetView])
    }

    private func buildDrawer() {
        guard let kind = storedModel.drawer else { return }
        if let kept = drawerPanel {
            kept.configure(kind: kind, meta: storedModel.drawerMeta ?? "")
            kept.setBody(drawerBodyView)
            kept.needsLayout = true
            return
        }
        let panel = DrawerPanel(frame: .zero)
        panel.configure(kind: kind, meta: storedModel.drawerMeta ?? "")
        panel.setBody(drawerBodyView)
        panel.onClose = { [weak self] in self?.send(.closeDrawer) }
        if kind == .terminal, showsChat, let tabBarView, let slotView {
            let line = shellLine()
            tabLine = line
            panel.setTerminals(tabBar: tabBarView, line: line, slot: slotView, isEmpty: storedModel.tabs.isEmpty)
        }
        // Over the chat and the editor, under the peek, the panel and the sheet.
        insert(panel, below: [peekView, panelView, sheetView])
        drawerPanel = panel
    }

    private func send(_ action: ShellAction) {
        actionHandler?(action)
    }

    // MARK: - Layout

    override public func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        headerView?.frame = NSRect(x: 0, y: 0, width: width, height: Theme.Metric.headerHeight)
        railView?.frame = NSRect(x: 0, y: Theme.Metric.headerHeight, width: Theme.Metric.railWidth, height: height - Theme.Metric.headerHeight)
        iconBarView?.frame = NSRect(
            x: width - Theme.Metric.iconBarWidth, y: Theme.Metric.headerHeight,
            width: Theme.Metric.iconBarWidth, height: height - Theme.Metric.headerHeight)
        middleView?.frame = NSRect(
            x: Theme.Metric.railWidth, y: Theme.Metric.headerHeight,
            width: width - Theme.Metric.railWidth - Theme.Metric.iconBarWidth,
            height: height - Theme.Metric.headerHeight)

        layOutHeader(width: width)
        layOutRail(height: height)
        layOutIconBar()
        layOutMiddle()
        layOutDrawer(width: width, height: height)
        if let middle = middleView?.frame {
            let pane = NSRect(x: middle.minX, y: middle.minY + barHeight, width: middle.width, height: max(0, middle.height - barHeight))
            chatView?.frame = pane
            coverView?.frame = pane
            peekView?.frame = pane
        }

        panelView?.frame = NSRect(
            x: Theme.Metric.railWidth, y: Theme.Metric.headerHeight,
            width: min(panelWidth, max(0, width - Theme.Metric.railWidth)), height: height - Theme.Metric.headerHeight)
        sheetView?.frame = bounds
    }

    private func layOutHeader(width: CGFloat) {
        guard let titleField, let subtitleField else { return }
        let titleSize = fittedSize(titleField)
        let subtitleSize = fittedSize(subtitleField)

        var chipMinX: CGFloat?
        if let chipView, let chipDot, let chipLabel {
            let nameSize = fittedSize(chipLabel)
            let dot = Theme.Metric.tabDot
            let gap: CGFloat = 6
            let chipWidth = dot + gap + nameSize.width
            let chipHeight = max(dot, nameSize.height)
            let chipX = width - Theme.Metric.headerPadding - chipWidth
            let chipY = (Theme.Metric.headerHeight - chipHeight) / 2
            chipView.frame = NSRect(x: chipX, y: chipY, width: chipWidth, height: chipHeight)
            chipDot.frame = NSRect(x: 0, y: (chipHeight - dot) / 2, width: dot, height: dot)
            chipLabel.frame = NSRect(x: dot + gap, y: (chipHeight - nameSize.height) / 2, width: nameSize.width, height: nameSize.height)
            chipMinX = chipX
        }

        let gap: CGFloat = 12
        var rightLimit = (chipMinX ?? (width - Theme.Metric.headerPadding)) - gap
        // The state of the workspace (card A35) is left of the chip. It
        // never takes the room of the title: with little room it is cut
        // from its left, and its owner drops parts.
        if let headerRightView {
            let room = max(0, rightLimit - (Theme.Metric.headerTitleLeft + 160 + 2 * gap))
            let partsWidth = min(headerRightWidth, room)
            let partsHeight = min(max(headerRightView.fittingSize.height, Theme.Review.chipHeight), Theme.Metric.headerHeight)
            headerRightView.frame = NSRect(
                x: rightLimit - partsWidth, y: ((Theme.Metric.headerHeight - partsHeight) / 2).rounded(), width: partsWidth,
                height: partsHeight)
            if partsWidth > 0 { rightLimit = headerRightView.frame.minX - gap }
        }
        // The chat tabs are in the center of the window, between the title
        // and the chip. With little room they are narrower and scroll.
        if let headerCenterView {
            let left = Theme.Metric.headerTitleLeft + min(titleSize.width, 160) + 2 * gap
            let room = max(0, min(rightLimit - gap, width - left) - left)
            let centerWidth = min(headerCenterWidth, room)
            let centerHeight = min(headerCenterView.fittingSize.height, Theme.Metric.headerHeight)
            headerCenterView.frame = NSRect(
                x: ((width - centerWidth) / 2).rounded(), y: ((Theme.Metric.headerHeight - centerHeight) / 2).rounded(),
                width: centerWidth, height: centerHeight)
            rightLimit = headerCenterView.frame.minX - 2 * gap
        }
        let symbolSize = subtitleSymbolView?.fittingSize ?? .zero
        let symbolSpace = subtitleSymbolView == nil ? 0 : symbolSize.width + 6
        let maxTitleWidth = rightLimit - (headerCenterView == nil ? subtitleSize.width + symbolSpace + gap : 0) - Theme.Metric.headerTitleLeft
        let titleWidth = min(titleSize.width, max(0, maxTitleWidth))
        titleField.frame = NSRect(
            x: Theme.Metric.headerTitleLeft, y: (Theme.Metric.headerHeight - titleSize.height) / 2,
            width: titleWidth, height: titleSize.height)
        let subtitleX = titleField.frame.maxX + gap + symbolSpace
        // Beside the chat tabs the subtitle is cut with "…" when it is too long.
        let subtitleWidth = headerCenterView == nil ? subtitleSize.width : max(0, min(subtitleSize.width, rightLimit - subtitleX))
        subtitleField.frame = NSRect(
            x: subtitleX, y: (Theme.Metric.headerHeight - subtitleSize.height) / 2,
            width: subtitleWidth, height: subtitleSize.height)
        subtitleField.isHidden = subtitleWidth < 24 && headerCenterView != nil
        if let subtitleSymbolView {
            subtitleSymbolView.frame = NSRect(
                x: titleField.frame.maxX + gap, y: ((Theme.Metric.headerHeight - symbolSize.height) / 2).rounded(),
                width: symbolSize.width, height: symbolSize.height)
            subtitleSymbolView.isHidden = subtitleField.isHidden
        }
    }

    private func layOutRail(height: CGFloat) {
        guard let railButtonView else { return }
        var y = Theme.Metric.railTopPadding
        var rowIndex = 0
        for (groupIndex, group) in storedModel.rail.enumerated() {
            for _ in group.items {
                guard rowIndex < railRows.count else { break }
                railRows[rowIndex].button.frame = NSRect(
                    x: 0, y: y, width: Theme.Metric.railWidth, height: Theme.Metric.railRowHeight)
                y += Theme.Metric.railRowHeight
                rowIndex += 1
            }
            if groupIndex < storedModel.rail.count - 1, groupIndex < railDividers.count {
                y += Theme.Metric.railGroupGap
                railDividers[groupIndex].frame = NSRect(x: 0, y: y, width: Theme.Metric.railWidth, height: 1)
                y += 1 + Theme.Metric.railGroupGap
            }
        }
        let railHeight = height - Theme.Metric.headerHeight
        railButtonView.frame = NSRect(
            x: (Theme.Metric.railWidth - Theme.Metric.railButton) / 2,
            y: railHeight - Theme.Metric.railBottomPadding - Theme.Metric.railButton,
            width: Theme.Metric.railButton, height: Theme.Metric.railButton)
        if let railBadge {
            // On the top right corner of the button, as design 15 puts a
            // count on an icon (line 1018).
            let size = railBadge.intrinsicContentSize
            railBadge.frame = NSRect(
                x: min(railButtonView.frame.maxX - size.width / 2, Theme.Metric.railWidth - size.width),
                y: railButtonView.frame.minY - size.height / 2 + 1, width: size.width, height: size.height)
        }
    }

    private func layOutIconBar() {
        guard let iconDivider, let searchButton else { return }
        var y = Theme.Metric.iconBarTopPadding
        for (_, button) in toolButtons {
            button.frame = NSRect(
                x: (Theme.Metric.iconBarWidth - Theme.Metric.toolButton) / 2, y: y,
                width: Theme.Metric.toolButton, height: Theme.Metric.toolButton)
            y += Theme.Metric.toolButton + Theme.Metric.toolGap
        }
        if let changesBadge, let changes = toolButtons.first(where: { $0.kind == .changes })?.button {
            let size = changesBadge.intrinsicContentSize
            changesBadge.frame = NSRect(
                x: min(changes.frame.maxX + 4 - size.width, Theme.Metric.iconBarWidth - size.width), y: changes.frame.minY - 4,
                width: size.width, height: size.height)
        }
        let afterLast = y - Theme.Metric.toolGap
        iconDivider.frame = NSRect(
            x: (Theme.Metric.iconBarWidth - Theme.Metric.toolDividerWidth) / 2, y: afterLast + 8,
            width: Theme.Metric.toolDividerWidth, height: 1)
        searchButton.frame = NSRect(
            x: (Theme.Metric.iconBarWidth - Theme.Metric.toolButton) / 2, y: iconDivider.frame.maxY + 8,
            width: Theme.Metric.toolButton, height: Theme.Metric.toolButton)
    }

    private func layOutMiddle() {
        guard let middleView, let tabBarView, let slotView else { return }
        let width = middleView.bounds.width
        let height = middleView.bounds.height
        barView?.frame = NSRect(x: 0, y: 0, width: width, height: barHeight)
        if !showsChat {
            tabBarView.frame = NSRect(x: 0, y: barHeight, width: width, height: Theme.Metric.tabBarHeight)
            slotView.frame = NSRect(
                x: 0, y: barHeight + Theme.Metric.tabBarHeight, width: width, height: height - barHeight - Theme.Metric.tabBarHeight)
        }
        layOutTabs()
    }

    /// The tabs in their row, and the terminal in its slot. With a chat the
    /// drawer gave the two their frames, and the tabs are at the top of
    /// their row, as the design has them (line 742).
    private func layOutTabs() {
        guard let tabBarView, let slotView else { return }
        let tabY = showsChat ? 1 : (Theme.Metric.tabBarHeight - Theme.Metric.tabHeight) / 2
        var x = Theme.Metric.tabBarPadding
        var selectedFrame: NSRect?
        for button in tabButtons {
            let buttonWidth = button.measuredWidth()
            button.frame = NSRect(x: x, y: tabY, width: buttonWidth, height: Theme.Metric.tabHeight)
            if button.state == .on { selectedFrame = button.frame }
            x += buttonWidth + Theme.Metric.tabGap
        }
        addButton?.frame = NSRect(
            x: tabButtons.isEmpty ? Theme.Metric.tabBarPadding : x, y: tabY,
            width: Theme.Metric.tabHeight, height: Theme.Metric.tabHeight)
        if let tabScroll, let content = tabScroll.documentView {
            tabScroll.frame = tabBarView.bounds
            let end = (addButton?.frame.maxX ?? x) + Theme.Metric.tabBarPadding
            content.frame = NSRect(x: 0, y: 0, width: max(end, tabBarView.bounds.width), height: tabBarView.bounds.height)
            if let selectedFrame {
                content.scrollToVisible(selectedFrame.insetBy(dx: -Theme.Metric.tabBarPadding, dy: 0))
            }
        }

        if let terminalView {
            let slot = slotView.bounds
            terminalView.frame = NSRect(
                x: Theme.Metric.terminalPaddingX, y: Theme.Metric.terminalPaddingTop,
                width: max(0, slot.width - 2 * Theme.Metric.terminalPaddingX),
                height: max(0, slot.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom))
        }
    }

    private func layOutDrawer(width: CGFloat, height: CGFloat) {
        drawerPanel?.frame = NSRect(
            x: width - Theme.Metric.iconBarWidth - Theme.Metric.drawerWidth, y: Theme.Metric.headerHeight,
            width: Theme.Metric.drawerWidth, height: height - Theme.Metric.headerHeight - Theme.Metric.drawerBottomInset)
        if showsChat, drawerPanel != nil, tabBarView?.superview != nil {
            // The drawer places the tab row and the slot. Then the tabs go in.
            drawerPanel?.layoutSubtreeIfNeeded()
            layOutTabs()
        }
    }
}

/// Card A907: design 15's shell is a window of the chat as it is.
extension FocusShellView: ChatHost {}

/// Card A910: design 15's shell is a window of the work as it is, with the
/// list as a panel that opens and closes.
extension FocusShellView: WorkShell {}

/// Card A908: design 15's shell is a window of the review as it is, with
/// one drawer at a time.
extension FocusShellView: ReviewHost {
    public var shownDrawers: [DrawerKind] { model.drawer.map { [$0] } ?? [] }

    public func setDrawerBody(_ view: NSView?, of kind: DrawerKind) {
        setDrawerBody(view)
    }

    public func setCover(_ view: NSView?, path: String?) {
        setCover(view)
    }
}

/// Card A911: design 15's shell is a window of the app as it is.
extension FocusShellView: AppHost {
    public var shownSheet: NSView? { sheetView }
}

/// The window of the app: the shell fills it, also under the title bar.
@MainActor
public final class FocusWindowController: NSWindowController {
    /// A window with a clear title bar over the content, the three window
    /// buttons at the left of the header, the background `Theme.Color.bg`,
    /// the minimum size of `Theme.Metric`, and `shell` as its content.
    public init(shell: FocusShellView) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Theme.Metric.referenceSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = Theme.Color.bg
        window.minSize = NSSize(width: Theme.Metric.windowMinWidth, height: Theme.Metric.windowMinHeight)
        window.isReleasedWhenClosed = false
        window.contentView = shell
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FocusWindowController is made in code")
    }
}
