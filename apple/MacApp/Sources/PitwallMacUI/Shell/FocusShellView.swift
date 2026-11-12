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

    // MARK: - Build

    private func rebuild() {
        // The panel and the sheet stay where they are: a text field in them
        // keeps the keyboard when the model changes.
        for child in subviews where child !== panelView && child !== sheetView {
            child.removeFromSuperview()
        }
        railRows = []
        railDividers = []
        toolButtons = []
        tabButtons = []
        chipView = nil
        chipDot = nil
        chipLabel = nil
        drawerPanel = nil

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

        if let hostID = storedModel.headerHostID, let host = storedModel.hosts.first(where: { $0.id == hostID }) {
            let chip = FlippedView()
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
        button.onClick = { [weak self] in self?.send(.railButton) }
        rail.addSubview(button)
        railButtonView = button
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

        let divider = shellLine()
        iconBar.addSubview(divider)
        iconDivider = divider

        let search = IconButton(frame: .zero)
        search.identifier = NSUserInterfaceItemIdentifier(ShellID.search)
        search.configure(symbol: "magnifyingglass", size: Theme.Metric.toolIcon, color: Theme.Color.mute)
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
        middle.addSubview(tabBar)
        tabBarView = tabBar

        for tab in storedModel.tabs {
            guard let host = storedModel.hosts.first(where: { $0.id == tab.hostID }) else { continue }
            let button = TabButton(frame: .zero)
            button.configure(tab: tab, host: host, selected: tab.id == storedModel.selectedTabID)
            button.onClick = { [weak self] in self?.send(.selectTab(tab.id)) }
            tabBar.addSubview(button)
            tabButtons.append(button)
        }

        let add = IconButton(frame: .zero)
        add.identifier = NSUserInterfaceItemIdentifier(ShellID.addTab)
        add.configure(symbol: "plus", size: Theme.Metric.tabAddIcon, color: Theme.Color.mute)
        add.onClick = { [weak self] in self?.send(.addTab) }
        tabBar.addSubview(add)
        addButton = add

        let slot = FlippedView()
        slot.identifier = NSUserInterfaceItemIdentifier(ShellID.terminalSlot)
        middle.addSubview(slot)
        slotView = slot
        if let terminalView {
            slot.addSubview(terminalView)
        }
        if let barView {
            middle.addSubview(barView)
        }
    }

    /// Adds a view of the shell itself: under the panel and the sheet, which
    /// stay in the view over a rebuild.
    private func addBase(_ view: NSView) {
        if let lowest = panelView ?? sheetView {
            addSubview(view, positioned: .below, relativeTo: lowest)
        } else {
            addSubview(view)
        }
    }

    private func buildDrawer() {
        guard let kind = storedModel.drawer else { return }
        let panel = DrawerPanel(frame: .zero)
        panel.configure(kind: kind)
        panel.onClose = { [weak self] in self?.send(.closeDrawer) }
        addBase(panel)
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
        let rightLimit = (chipMinX ?? (width - Theme.Metric.headerPadding)) - gap
        let maxTitleWidth = rightLimit - subtitleSize.width - gap - Theme.Metric.headerTitleLeft
        let titleWidth = min(titleSize.width, max(0, maxTitleWidth))
        titleField.frame = NSRect(
            x: Theme.Metric.headerTitleLeft, y: (Theme.Metric.headerHeight - titleSize.height) / 2,
            width: titleWidth, height: titleSize.height)
        subtitleField.frame = NSRect(
            x: titleField.frame.maxX + gap, y: (Theme.Metric.headerHeight - subtitleSize.height) / 2,
            width: subtitleSize.width, height: subtitleSize.height)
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
        tabBarView.frame = NSRect(x: 0, y: barHeight, width: width, height: Theme.Metric.tabBarHeight)
        slotView.frame = NSRect(
            x: 0, y: barHeight + Theme.Metric.tabBarHeight, width: width, height: height - barHeight - Theme.Metric.tabBarHeight)

        let tabY = (Theme.Metric.tabBarHeight - Theme.Metric.tabHeight) / 2
        var x = Theme.Metric.tabBarPadding
        for button in tabButtons {
            let buttonWidth = button.measuredWidth()
            button.frame = NSRect(x: x, y: tabY, width: buttonWidth, height: Theme.Metric.tabHeight)
            x += buttonWidth + Theme.Metric.tabGap
        }
        addButton?.frame = NSRect(
            x: tabButtons.isEmpty ? Theme.Metric.tabBarPadding : x, y: tabY,
            width: Theme.Metric.tabHeight, height: Theme.Metric.tabHeight)

        if let terminalView {
            let slot = slotView.bounds
            terminalView.frame = NSRect(
                x: Theme.Metric.terminalPaddingX, y: Theme.Metric.terminalPaddingTop,
                width: slot.width - 2 * Theme.Metric.terminalPaddingX,
                height: slot.height - Theme.Metric.terminalPaddingTop - Theme.Metric.terminalPaddingBottom)
        }
    }

    private func layOutDrawer(width: CGFloat, height: CGFloat) {
        drawerPanel?.frame = NSRect(
            x: width - Theme.Metric.iconBarWidth - Theme.Metric.drawerWidth, y: Theme.Metric.headerHeight,
            width: Theme.Metric.drawerWidth, height: height - Theme.Metric.headerHeight - Theme.Metric.drawerBottomInset)
    }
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
