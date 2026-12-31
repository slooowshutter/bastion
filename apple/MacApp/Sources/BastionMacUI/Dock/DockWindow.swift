import AppKit
import OSLog
import BastionKit

private let dockLogger = Logger(subsystem: "bastion", category: "dock")

/// The content of the dock's window: a title bar as the web's header (the
/// workspace's name, the branch with its glyph, and at its right the state
/// of the workspace from the review), and the dock under it. Card A932:
/// under the dock, the status bar while a source feeds it.
@MainActor
final class DockRootView: NSView {
    let dock: DockView
    private let style: StyleModel
    /// The name and the branch of the workspace that the title bar shows.
    private(set) var title: String
    private(set) var branch: String
    /// Card A911. False when the second part of the title is no branch (the
    /// folder of a terminal of no workspace): it has no branch glyph then.
    private(set) var isBranch = true
    /// Card A919. After the branch, in `mute`: the project's name and the
    /// workspace's port ("web :3000"). Empty: nothing.
    private(set) var detail = ""
    /// Card A911. The machine of what the window shows, at the right of the
    /// title bar, before the review's state.
    let hostChip: DockHostChipView
    /// Card A908. The review's state of the workspace, and its width.
    private(set) var headerRight: NSView?
    /// Card A932. The status bar under the dock, while a source feeds it.
    private(set) var statusBar: StatusBarView?
    /// Card A725. The banner of a host newer than this app, under the title
    /// bar, while the window shows such a host.
    private(set) var newerHost: DockNewerHostView?
    /// Card A1901. The line of many chats that retry, under the title bar
    /// (and under the banner of a newer host).
    private(set) var retryBanner: DockRetryBannerView?
    weak var feed: WorkspaceFeedPanel?
    weak var data: DataController? {
        didSet { updateDataButton() }
    }

    func updateDataButton() {
        guard let button = data?.button else { return }
        button.isHidden = isPlace || button.title.isEmpty
        needsLayout = true
        needsDisplay = true
    }

    private var headerRightWidth: CGFloat = 0
    /// Part 22, card A2206. The house at the right of the title bar, left of
    /// the host chip and the review's state, in a window that has Home.
    let homeButton: HomeButtonView
    let projectButton: DockProjectButton
    let commandCenter: DockCommandCenter
    let settingsButton: DockTitleAction
    let resetButton: DockTitleAction
    let sidebarButton: DockTitleAction
    let terminalButton: DockTitleAction
    let toolsButton: DockTitleAction
    /// Part 22, card A2206 (CONTRACTS-22.md 6.2 rule 4). While Home is on, the
    /// title bar says "Home" with the house in place of the workspace's name
    /// and branch; what belongs to the workspace (the review's state, the
    /// host chip) hides, and comes back as it was.
    var isHome = false {
        didSet {
            guard isHome != oldValue else { return }
            if !isHome, let model = (window?.windowController as? DockWindowController)?.dashboard?.model, model.titleProject != nil {
                model.titleProject = nil
            }
            homeButton.isOn = isHome
            homeButton.say(HomeText.button(homeOn: isHome, workspace: title))
            placeChanged()
        }
    }
    /// Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 2). While Chief's place is on, the title bar says "Chief" with
    /// its mark, and then the name of the host, in place of the workspace's name, branch and project; what belongs to
    /// a workspace (the review's state, the host chip) hides as for Home. `nil`: the place is off. "": no host.
    var chiefHost: String? {
        didSet {
            guard chiefHost != oldValue else { return }
            placeChanged()
        }
    }
    /// True while Home or Chief's place covers the workspace in the title bar.
    private var isPlace: Bool { isHome || chiefHost != nil }
    /// The review's state was on the screen when a place came: it shows again when the place goes.
    private var headerRightHidByHome = false

    /// Home or Chief's place came or went: the title bar's parts of the workspace hide or come back.
    private func placeChanged() {
        commandCenter.endLink()
        window?.title = windowTitle
        if isPlace, !headerRightHidByHome {
            headerRightHidByHome = headerRight.map { !$0.isHidden } ?? false
            headerRight?.isHidden = true
        } else if !isPlace, headerRightHidByHome {
            headerRight?.isHidden = false
            headerRightHidByHome = false
        }
        updateDataButton()
        if isPlace, data?.model.isRunning == true { data?.model.stop() }
        hostChip.isHidden = isPlace || hostChip.host == nil
        needsLayout = true
        needsDisplay = true
    }

    /// The window's own title: Home's, Chief's, or the workspace's name.
    private var windowTitle: String {
        isHome ? HomeText.title : chiefHost != nil ? ChiefText.title : title
    }
    /// Called after each layout, when the window may have changed its size.
    var onLayout: (() -> Void)?
    /// Card A922. A key with Command, before the views under it see it: the
    /// keys of the command bar (⌘P, ⇧⌘P) and of Search (⇧⌘F, card A923).
    /// True when it took the key.
    var keyEquivalent: ((NSEvent) -> Bool)?

    init(title: String, branch: String, dock: DockView, style: StyleModel) {
        self.title = title
        self.branch = branch
        self.dock = dock
        self.style = style
        hostChip = DockHostChipView(style: style)
        homeButton = HomeButtonView(style: style)
        projectButton = DockProjectButton(style: style)
        commandCenter = DockCommandCenter(style: style)
        settingsButton = DockTitleAction(.settings, style: style)
        resetButton = DockTitleAction(.reset, style: style)
        sidebarButton = DockTitleAction(.sidebar, style: style)
        terminalButton = DockTitleAction(.terminal, style: style)
        toolsButton = DockTitleAction(.tools, style: style)
        super.init(frame: .zero)
        addSubview(dock)
        hostChip.isHidden = true
        addSubview(hostChip, positioned: .above, relativeTo: dock)
        homeButton.isHidden = true
        addSubview(homeButton, positioned: .above, relativeTo: dock)
        addSubview(projectButton, positioned: .above, relativeTo: dock)
        addSubview(commandCenter, positioned: .above, relativeTo: dock)
        addSubview(settingsButton, positioned: .above, relativeTo: dock)
        addSubview(resetButton, positioned: .above, relativeTo: dock)
        addSubview(sidebarButton, positioned: .above, relativeTo: dock)
        addSubview(terminalButton, positioned: .above, relativeTo: dock)
        addSubview(toolsButton, positioned: .above, relativeTo: dock)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: AppearanceSettings.layoutDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if subview is PaletteCardView || hasSheet || commandCenter.linkHighlight?.superview.map({ PageCover.isCovered($0) }) == true {
            commandCenter.endLink()
            refreshFileTitle()
        }
    }

    override func willRemoveSubview(_ subview: NSView) {
        if subview is PaletteCardView || hasSheet { refreshFileTitle() }
        super.willRemoveSubview(subview)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification] {
            if let window { center.removeObserver(self, name: name, object: window) }
            if let newWindow { center.addObserver(self, selector: #selector(sheetChanged(_:)), name: name, object: newWindow) }
        }
    }

    @objc private func sheetChanged(_ note: Notification) { refreshFileTitle() }

    func refreshFileTitle() {
        if AppearanceSettings.current.layout == .notion {
            setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: DockMetrics.titleBar))
        }
    }

    @objc private func styleChanged(_ note: Notification) {
        projectButton.needsDisplay = true
        commandCenter.needsDisplay = true
        commandCenter.linkHighlight?.update(accent: style.tokens.accent)
        settingsButton.needsDisplay = true
        resetButton.needsDisplay = true
        sidebarButton.needsDisplay = true
        terminalButton.needsDisplay = true
        toolsButton.needsDisplay = true
        needsLayout = true
        needsDisplay = true
    }

    /// Card A910. Names another workspace: a choice in the list of
    /// workspaces. The window takes its name too. Card A911: `isBranch`
    /// false, the second part is no branch and has no glyph. Card A919:
    /// `detail`, the project and the port (`detail(of:)`).
    func show(title: String, branch: String, isBranch: Bool = true, detail: String = "") {
        feed?.follow()
        data?.follow()
        // A different host or workspace may have exactly the same title, branch and project name.
        defer {
            projectButton.follow(self)
            if AppearanceSettings.current.layout == .notion { needsLayout = true }
        }
        guard title != self.title || branch != self.branch || isBranch != self.isBranch || detail != self.detail else { return }
        commandCenter.endLink()
        self.title = title
        self.branch = branch
        self.isBranch = isBranch
        self.detail = detail
        setAccessibilityHelp([title, branch, detail].filter { !$0.isEmpty }.joined(separator: " · "))
        window?.title = windowTitle
        homeButton.say(HomeText.button(homeOn: isHome, workspace: title))
        needsLayout = true
        needsDisplay = true
    }

    /// Card A919. What the title bar says after the branch: the name of the
    /// project of the workspace, and its port when it has one, as design
    /// 15's "web :3000". "" with neither, and with no workspace.
    static func detail(of selection: WorkSelection?) -> String {
        guard let selection else { return "" }
        var parts: [String] = []
        if let name = selection.project?.name, !name.isEmpty { parts.append(name) }
        if selection.workspace.portBase != 0 { parts.append(":\(selection.workspace.portBase)") }
        return parts.joined(separator: " ")
    }

    /// Card A911. Shows the chip of `host` at the right of the title bar.
    /// `nil` removes it.
    func setHost(_ host: HostChip?) {
        guard host != hostChip.host else { return }
        commandCenter.endLink()
        hostChip.host = host
        hostChip.isHidden = host == nil || isPlace
        needsLayout = true
    }

    /// Card A908. Puts the state of the workspace (the pull request and its
    /// button, the counts of the diff, "Behind", the port links) at the
    /// right of the title bar, `width` points wide, as the web's "Create
    /// PR". `nil` removes it.
    func setHeaderRight(_ view: NSView?, width: CGFloat) {
        guard headerRight !== view || headerRightWidth != width else { return }
        if headerRight !== view {
            headerRight?.removeFromSuperview()
            headerRight = view
            // Under the dock's sheets, which go on top of every view.
            if let view { addSubview(view, positioned: .above, relativeTo: dock) }
            // Card A2206: one that comes while Home is on waits for Home to go (card A3001: or Chief's place).
            if isPlace, let view {
                headerRightHidByHome = !view.isHidden
                view.isHidden = true
            }
        }
        headerRightWidth = view == nil ? 0 : width
        needsLayout = true
    }

    /// Card A932. Shows the bar of `source` along the bottom, under the
    /// dock. `nil` removes it: the dock goes down to the bottom again.
    func setStatusBar(_ source: (any StatusBarSource)?) {
        guard statusBar?.source !== source else { return }
        statusBar?.source.changed = nil
        statusBar?.removeFromSuperview()
        statusBar = source.map(StatusBarView.init(source:))
        // Under the sheets and the command bar, which go on top of every view.
        if let statusBar { addSubview(statusBar, positioned: .above, relativeTo: dock) }
        needsLayout = true
    }

    /// Card A725. Shows the banner with `text` under the title bar; `nil`
    /// removes it, and the dock goes up again. `onClose`: its close button.
    func setNewerHost(_ text: String?, onClose: @escaping @MainActor () -> Void) {
        guard let text else {
            guard let banner = newerHost else { return }
            banner.removeFromSuperview()
            newerHost = nil
            needsLayout = true
            return
        }
        let banner = newerHost ?? DockNewerHostView(style: style)
        if newerHost == nil {
            newerHost = banner
            // Under the dock's sheets and the command bar, which go on top of every view.
            addSubview(banner, positioned: .above, relativeTo: dock)
            needsLayout = true
        }
        banner.text = text
        banner.onClose = onClose
    }

    /// Card A1901. Shows the line of many chats that retry with `text`
    /// (`RetryLine.banner(retrying:)`); `nil` removes it, and the dock goes
    /// up again. `onOpenStatus`: its link to Anthropic's status page.
    func setRetryBanner(_ text: String?, onOpenStatus: @escaping @MainActor () -> Void) {
        guard let text else {
            guard let banner = retryBanner else { return }
            banner.removeFromSuperview()
            retryBanner = nil
            needsLayout = true
            return
        }
        let banner = retryBanner ?? DockRetryBannerView(style: style)
        if retryBanner == nil {
            retryBanner = banner
            // Under the dock's sheets and the command bar, which go on top of every view.
            addSubview(banner, positioned: .above, relativeTo: dock)
            needsLayout = true
        }
        banner.text = text
        banner.onOpenStatus = onOpenStatus
    }

    /// Card A922. True while a sheet covers the window (a sheet is put over
    /// the whole content): the command bar does not open over it.
    var hasSheet: Bool {
        subviews.contains { $0 !== dock && !($0 is any DockRootOverlay) && !$0.isHidden && $0.frame == bounds }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalent?(event) == true { return true }
        // Give editors their own bindings before using ⌘B for the Sidebar.
        if super.performKeyEquivalent(with: event) { return true }
        guard let controller = window?.windowController as? DockWindowController else { return false }
        return controller.sidebarKey(event) || controller.toolsKey(event)
    }

    // MARK: The quiet design

    /// The buttons of the top row, made at the first layout of the quiet design.
    @MainActor
    private struct QuietButtons {
        let sidebar = QuietIcon("sidebar.left", id: "quiet.sidebar", help: "Show or hide the Sidebar (⌘B)")
        let search = QuietIcon("magnifyingglass", id: "quiet.search", help: "Search files, commands and settings (⌘P)")
        let panel = QuietIcon("sidebar.right", id: "quiet.panel", help: "Show or hide the workspace panel (⌥⌘B)")
        let blocks = QuietIcon("slider.horizontal.3", id: "quiet.blocks", help: "Choose what this panel shows")
        let settings = QuietIcon("gearshape", id: "quiet.settings", help: "Settings (⌘,)")
        var all: [QuietIcon] { [sidebar, search, panel, blocks, settings] }
    }

    private lazy var quiet: QuietButtons = {
        let buttons = QuietButtons()
        for button in buttons.all { addSubview(button, positioned: .above, relativeTo: dock) }
        buttons.sidebar.onPress = { [weak self] in _ = self?.dock.toggleGroup(holding: DockWorkShell.panelID) }
        buttons.search.onPress = { [weak self] in (self?.window?.windowController as? DockWindowController)?.openPalette() }
        buttons.panel.onPress = { [weak self] in _ = self?.dock.toggleGroup(holding: DockReviewHost.panelID(.changes)) }
        buttons.settings.onPress = { [weak self] in
            guard let self else { return }
            SettingsWindowController.show(style: self.style)
        }
        buttons.blocks.onPress = { [weak self, weak button = buttons.blocks] in
            guard let self, let button else { return }
            (self.dock.overviewView as? WorkspaceOverview)?.showBlocks(from: button)
        }
        return buttons
    }()

    /// The groups whose bar lies in the top row, from left to right.
    private var quietTopGroups: [(id: String, rect: CGRect)] {
        dock.placement.groups.map { ($0.id, $0.rect) }.filter { $0.rect.minY < 1 }.sorted { $0.rect.minX < $1.rect.minX }
    }

    /// The group whose bar ends with the state of the workspace: the one of the chats, else the one left of the
    /// tools, else the last.
    private var quietMainGroup: String? {
        let top = quietTopGroups
        let tools = dock.overviewGroup?.id
        let sidebar = dock.model.group(holding: DockWorkShell.panelID)?.id
        let main = top.filter { $0.id != tools && $0.id != sidebar }
        let chats = main.first { place in dock.model.group(place.id)?.tabs.contains { $0.hasPrefix("chat:") } == true }
        return (chats ?? main.last ?? top.last)?.id
    }

    /// The quiet design has no title bar: the bars of the top groups are the window's top row. The Sidebar's
    /// holds the lights, sidebar and search buttons, the chats' ends with the state of the workspace, and the banners
    /// of a host lie under the dock.
    private func layoutQuiet() {
        let bar = statusBar?.height ?? 0
        let banner = newerHost == nil ? 0 : DockNewerHostView.height
        let retry = retryBanner == nil ? 0 : DockRetryBannerView.height
        let height = max(0, bounds.height - bar - banner - retry)
        let frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        if dock.frame != frame {
            dock.frame = frame
            // The top controls and Home both use the column edges of the resized dock.
            dock.layoutSubtreeIfNeeded()
        }
        newerHost?.frame = CGRect(x: 0, y: height, width: bounds.width, height: banner)
        retryBanner?.frame = CGRect(x: 0, y: height + banner, width: bounds.width, height: retry)
        statusBar?.frame = CGRect(x: 0, y: bounds.height - bar, width: bounds.width, height: bar)
        for case let overlay as any DockRootOverlay in subviews { overlay.place(in: bounds) }
        // What the title bar held that has a place elsewhere now: the Sidebar names the workspace, the
        // search is a button, Settings is in the Sidebar's foot.
        for view in [projectButton, commandCenter, resetButton, settingsButton, sidebarButton, terminalButton, toolsButton] as [NSView] {
            view.isHidden = true
            view.frame = .zero
        }
        let side = Quiet.button
        let y = ((Quiet.bar - DockMetrics.line - side) / 2).rounded()
        let top = quietTopGroups
        let sidebarGroup = dock.model.group(holding: DockWorkShell.panelID)?.id
        let sidebarRect = top.first { $0.id == sidebarGroup }?.rect
        let sidebarLeads = sidebarRect.map { $0.minX < 1 } ?? false
        let owner = window?.windowController as? DockWindowController

        // The left end: the lights, the Sidebar's button, the search, and Home when no Sidebar offers it.
        var x = Quiet.lights
        quiet.sidebar.isHidden = sidebarGroup == nil || dock.model.groups.count < 2
        quiet.sidebar.isOn = false
        if !quiet.sidebar.isHidden {
            quiet.sidebar.frame = CGRect(x: x, y: y, width: side, height: side)
            x += side + 2
        }
        quiet.search.frame = CGRect(x: x, y: y, width: side, height: side)
        x += side + 2
        homeButton.isHidden = owner?.dashboard == nil || sidebarLeads
        if !homeButton.isHidden {
            homeButton.frame = CGRect(x: x, y: y, width: side, height: side)
            x += side + 2
        }
        let lead = x + 4
        // Settings: at the end of the Sidebar's foot, which lies over the line of a setup while there is one.
        quiet.settings.isHidden = sidebarRect == nil
        if let sidebarRect {
            let foot = SidebarMetrics.footerHeight
            let end = height - (owner?.workShell?.view.foot ?? 0) - SidebarMetrics.inset
            quiet.settings.frame = CGRect(
                x: sidebarRect.maxX - side - 8, y: (end - foot + (foot - side) / 2).rounded(), width: side, height: side)
        }

        // The right end of the chats' bar: the state of the workspace, its machine, its data, and the
        // button of the workspace panel.
        let tools = dock.overviewGroup
        let toolsRect = tools.flatMap { dock.placement.rect(of: $0.id) }
        let main = quietMainGroup
        let mainRect = top.first { $0.id == main }?.rect
        var right = (mainRect?.maxX ?? bounds.width) - 8
        let start = right
        // With no chat the overview is all there is: nothing to hide it for, and its own button has the end of the bar.
        let alone = tools != nil && main == tools?.id
        if alone { right -= side + 4 }
        quiet.panel.isHidden = isPlace || tools == nil || dock.model.groups.count < 2 || alone
        quiet.panel.isOn = false
        if !quiet.panel.isHidden {
            quiet.panel.frame = CGRect(x: right - side, y: y, width: side, height: side)
            right = quiet.panel.frame.minX - 4
        }
        if let button = data?.button, !button.isHidden {
            let width = button.fittingSize.width + DockMetrics.hostPaddingX
            button.frame = CGRect(x: right - width, y: y, width: width, height: side)
            right = button.frame.minX - 4
        }
        if !hostChip.isHidden {
            let size = hostChip.intrinsicContentSize
            hostChip.frame = CGRect(x: right - size.width, y: ((Quiet.bar - DockMetrics.line - size.height) / 2).rounded(), width: size.width, height: size.height)
            right = hostChip.frame.minX - 4
        }
        // The overview keeps the review's state in its foot while it shows: the bar is for the tabs.
        let overview = dock.overviewView as? WorkspaceOverview
        // A layout follows each change of the window's parts (the status bar, the review's state): read again.
        overview?.refresh()
        let covers = !isPlace && toolsRect != nil && tools.map { dock.coversWithOverview($0.id) } == true
        if let headerRight, covers, overview?.hosts(headerRight, width: headerRightWidth) == true {
            overview?.needsLayout = true
        } else if let headerRight {
            if headerRight.superview !== self { addSubview(headerRight, positioned: .above, relativeTo: dock) }
            // It never takes more than half of its bar: the tabs keep the rest.
            let room = max(0, (mainRect?.width ?? bounds.width) / 2)
            let width = min(headerRightWidth, room)
            let tall = min(max(headerRight.fittingSize.height, side), Quiet.bar - DockMetrics.line)
            headerRight.frame = CGRect(x: right - width, y: ((Quiet.bar - DockMetrics.line - tall) / 2).rounded(), width: width, height: tall)
            if width > 0, !isPlace, !headerRight.isHidden { right = headerRight.frame.minX - 4 }
        }
        let trail = main.map { (group: $0, width: start - right + 8 + 4) }

        // The overview's bar: what it shows, and at its end the choice of its blocks.
        quiet.blocks.isHidden = isPlace || toolsRect == nil || tools.map { dock.coversWithOverview($0.id) } != true || toolsRect.map { $0.minY < 1 } != true
        if let toolsRect, !quiet.blocks.isHidden {
            quiet.blocks.frame = CGRect(x: toolsRect.maxX - side - 8, y: y, width: side, height: side)
        }
        let name = isPlace ? "" : title
        dock.setTopRow(lead: lead, trail: trail, title: (name, isPlace ? "" : detail))
        onLayout?()
    }

    override func layout() {
        super.layout()
        if Quiet.on {
            layoutQuiet()
            return
        }
        let bar = statusBar?.height ?? 0
        let banner = newerHost == nil ? 0 : DockNewerHostView.height
        newerHost?.frame = CGRect(x: 0, y: DockMetrics.titleBar, width: bounds.width, height: banner)
        let retry = retryBanner == nil ? 0 : DockRetryBannerView.height
        retryBanner?.frame = CGRect(x: 0, y: DockMetrics.titleBar + banner, width: bounds.width, height: retry)
        let top = DockMetrics.titleBar + banner + retry
        dock.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top - bar))
        statusBar?.frame = CGRect(x: 0, y: dock.frame.maxY, width: bounds.width, height: bar)
        // Card A922. The command bar and its confirmation place themselves over everything.
        for case let overlay as any DockRootOverlay in subviews { overlay.place(in: bounds) }
        var right = bounds.width - DockMetrics.titleTrail
        if let headerRight {
            // In the right half: the title and the branch keep the left one.
            let width = min(headerRightWidth, max(0, bounds.width / 2 - DockMetrics.titleTrail))
            let height = min(max(headerRight.fittingSize.height, DockMetrics.headerButton), DockMetrics.titleBar)
            headerRight.frame = CGRect(
                x: bounds.width - DockMetrics.titleTrail - width, y: ((DockMetrics.titleBar - height) / 2).rounded(), width: width, height: height)
            if width > 0, !isPlace { right = headerRight.frame.minX - DockMetrics.hostGap }
        }
        if !hostChip.isHidden {
            let size = hostChip.intrinsicContentSize
            hostChip.frame = CGRect(
                x: right - size.width, y: ((DockMetrics.titleBar - size.height) / 2).rounded(), width: size.width, height: size.height)
            right = hostChip.frame.minX - DockMetrics.hostGap
        }
        // Keep Home, the host and its review actions together. Home stands alone when open.
        let side = DockMetrics.headerButton
        homeButton.frame = CGRect(x: right - side, y: ((DockMetrics.titleBar - side) / 2).rounded(), width: side, height: side)
        if let button = data?.button, !button.isHidden {
            if !homeButton.isHidden { right = homeButton.frame.minX - DockMetrics.hostGap }
            let width = button.fittingSize.width + DockMetrics.hostPaddingX
            button.frame = CGRect(x: right - width, y: homeButton.frame.minY, width: width, height: side)
        }
        let mark = isHome ? HomeMetrics.glyph : ChiefMetrics.titleMark
        let titleRoom = isPlace ? mark + HomeMetrics.titleGap + ceil(nameText(style.tokens, windowTitle).size().width) : DockMetrics.windowTitle
        let left = DockMetrics.titleLead + titleRoom + DockMetrics.titleSpacing
        let previous = commandCenter.frame
        commandCenter.place(center: bounds.midX, after: left, before: controlsStart - DockMetrics.titleSpacing)
        let afterSearch = commandCenter.isHidden ? bounds.midX : commandCenter.frame.maxX
        settingsButton.place(after: afterSearch, before: controlsStart)
        resetButton.place(after: afterSearch, before: settingsButton.frame.minX, allowed: !isPlace && !settingsButton.isHidden)
        (window?.windowController as? DockWindowController)?.placeGroupActions()
        projectButton.place(detail: trailingDetailRect, end: titleTextEnd)
        if previous != commandCenter.frame { needsDisplay = true }
        onLayout?()
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds
    /// already, for the review's pull request in the title bar.
    func applyColors() {
        func bars(in view: NSView) -> [PullRequestBarView] {
            (view as? PullRequestBarView).map { [$0] } ?? view.subviews.flatMap(bars(in:))
        }
        if let headerRight {
            for bar in bars(in: headerRight) { bar.applyColors() }
        }
        statusBar?.applyColors()
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        tokens.window.color().setFill()
        bounds.fill()
        // The quiet design: the dock's bars are the top row, and they draw the lights of a picture.
        if Quiet.on { return }
        // A window on the screen has its own buttons there. A picture of it
        // has none: it gets the web's three lights.
        if window?.isVisible != true { Self.drawWindowButtons() }
        drawWindowTitle(tokens)
    }

    static func drawWindowButtons(bar: CGFloat = DockMetrics.titleBar) {
        for (index, color) in DockMetrics.lights.enumerated() {
            let x = DockMetrics.lightsLead + CGFloat(index) * DockMetrics.lightsSpacing
            color.color().setFill()
            NSBezierPath(
                ovalIn: CGRect(
                    x: x, y: (bar - DockMetrics.lightsSize) / 2, width: DockMetrics.lightsSize, height: DockMetrics.lightsSize)
            ).fill()
        }
    }

    private func drawWindowTitle(_ tokens: StyleTokens) {
        if isHome {
            drawHome(tokens)
            return
        }
        if let host = chiefHost {
            drawChief(tokens, host: host)
            return
        }
        let name = nameText(tokens)
        let nameSize = name.size()
        let end = titleTextEnd
        let start = DockMetrics.titleLead + projectButton.leadingWidth
        drawTitlePart(name, x: start, end: end)
        let file = fileTitle
        let offset = file?.width ?? 0
        if let file {
            let gap = DockMetrics.branchSpacing
            let slash = start + ceil(nameSize.width) + gap
            let side = DockMetrics.fileGlyph
            let box = CGRect(x: slash + ceil(file.slash.size().width) + gap, y: (DockMetrics.titleBar - side) / 2, width: side, height: side)
            drawTitlePart(file.slash, x: slash, end: end)
            ReviewGlyph.file(file.name.string).draw(in: box, size: side, stroke: DockMetrics.fileGlyphStroke, color: tokens.soft.color())
            drawTitlePart(file.name, x: box.maxX + gap, end: end)
        }
        if !branch.isEmpty {
            var x = start + ceil(nameSize.width) + offset + DockMetrics.titleSpacing
            if isBranch {
                guard x + DockMetrics.branchGlyph + DockMetrics.branchSpacing + DockMetrics.branchFont <= end else { return }
                let glyph = CGRect(
                    x: x, y: (DockMetrics.titleBar - DockMetrics.branchGlyph) / 2, width: DockMetrics.branchGlyph, height: DockMetrics.branchGlyph)
                DockGlyph.branch.draw(in: glyph, size: DockMetrics.branchGlyph, color: tokens.soft.color())
                x = glyph.maxX + DockMetrics.branchSpacing
            }
            drawTitlePart(branchText(tokens), x: x, end: end)
        }
        if !projectButton.isHidden {
            projectButton.drawSeparators(portOffset: offset)
        } else if let rect = trailingDetailRect?.offsetBy(dx: offset, dy: 0) {
            // A long one is cut with "…" before the chips at the right.
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            NSAttributedString(
                string: detail, attributes: [.font: tokens.font(DockMetrics.branchFont), .foregroundColor: Theme.List.mute, .paragraphStyle: paragraph]
            ).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func nameText(_ tokens: StyleTokens, _ text: String? = nil) -> NSAttributedString {
        let size = DockMetrics.windowTitle
        return NSAttributedString(
            string: text ?? title,
            attributes: [.font: tokens.font(size, .semibold), .foregroundColor: tokens.text.color(), .kern: DockMetrics.titleTracking * size])
    }

    // Resolve the same visible file for drawing and VoiceOver. A split, tab or
    // workspace can change without changing the workspace title.
    private var fileTitle: (name: NSAttributedString, slash: NSAttributedString, width: CGFloat)? {
        guard AppearanceSettings.current.layout == .notion, !isPlace, isBranch,
              projectButton.isHidden || projectButton.leadingWidth > 0,
              let window, let owner = window.windowController as? DockWindowController,
              owner.root === self, owner.window === window, window.contentView === self,
              !owner.palette.isOpen, let current = owner.work?.selected, current.workspace.state == .ready,
              title.utf8.elementsEqual(WorkspaceHeader.title(current.workspace).utf8),
              branch.utf8.elementsEqual(current.workspace.branch.utf8),
              detail.utf8.elementsEqual(Self.detail(of: current).utf8),
              let host = owner.reviewHost, let file = owner.review?.titleFilename(for: current, in: host) else { return nil }
        let tokens = style.tokens
        let slash = PaletteText.line("/", tokens.font(DockMetrics.branchFont), Theme.List.mute)
        let name = nameText(tokens, file)
        let width = ceil(slash.size().width) + DockMetrics.fileGlyph + ceil(name.size().width) + 3 * DockMetrics.branchSpacing
        let suffix = projectButton.isHidden ? ceil(detailTextSize.width) : projectButton.portWidth
        guard afterBranchX + projectButton.leadingWidth + width + suffix <= titleTextEnd else { return nil }
        return (name, slash, width)
    }

    override func accessibilityHelp() -> String? {
        guard let file = fileTitle else { return super.accessibilityHelp() }
        return [title, file.name.string, branch, detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Card A2206. The title of Home: the house in `soft`, then "Home" as a workspace's name is drawn (the web's 1643).
    private func drawHome(_ tokens: StyleTokens) {
        let size = HomeMetrics.glyph
        let glyph = CGRect(x: DockMetrics.titleLead, y: (DockMetrics.titleBar - size) / 2, width: size, height: size)
        HomeGlyph.draw(in: glyph, size: size, color: tokens.soft.color())
        let name = nameText(tokens, HomeText.title)
        name.draw(at: CGPoint(x: glyph.maxX + HomeMetrics.titleGap, y: ((DockMetrics.titleBar - name.size().height) / 2).rounded()))
    }

    /// Part 30, card A3001. The title of Chief's place: Chief's mark in the accent, "Chief" as a workspace's name is
    /// drawn, and the host's name where the branch goes, in `soft` with no branch glyph.
    private func drawChief(_ tokens: StyleTokens, host: String) {
        let side = ChiefMetrics.titleMark
        let mark = CGRect(x: DockMetrics.titleLead, y: ((DockMetrics.titleBar - side) / 2).rounded(), width: side, height: side)
        ChiefMarkView.draw(in: mark, color: tokens.accent.color())
        let name = nameText(tokens, ChiefText.title)
        let nameSize = name.size()
        name.draw(at: CGPoint(x: mark.maxX + HomeMetrics.titleGap, y: ((DockMetrics.titleBar - nameSize.height) / 2).rounded()))
        guard !host.isEmpty else { return }
        let text = NSAttributedString(string: host, attributes: [.font: tokens.font(DockMetrics.branchFont), .foregroundColor: tokens.soft.color()])
        let x = mark.maxX + HomeMetrics.titleGap + ceil(nameSize.width) + DockMetrics.titleSpacing
        drawTitlePart(text, x: x, end: titleTextEnd)
    }

    private func branchText(_ tokens: StyleTokens) -> NSAttributedString {
        NSAttributedString(string: branch, attributes: [.font: tokens.font(DockMetrics.branchFont), .foregroundColor: tokens.soft.color()])
    }

    private var controlsStart: CGFloat {
        var right = bounds.width - DockMetrics.titleTrail
        for view in [data?.button, homeButton, hostChip, headerRight].compactMap({ $0 }) where !view.isHidden && view.frame.width > 0 {
            right = min(right, view.frame.minX)
        }
        return right
    }

    /// The leftmost visible control takes priority over all workspace labels.
    var titleTextEnd: CGFloat {
        let buttons: [NSView] = [commandCenter, sidebarButton, terminalButton, toolsButton]
        let right = buttons.first { !$0.isHidden }?.frame.minX ?? controlsStart
        return max(DockMetrics.titleLead, right - DockMetrics.titleSpacing)
    }

    private func drawTitlePart(_ text: NSAttributedString, x: CGFloat, end: CGFloat) {
        let size = text.size()
        let width = end - x
        guard width > 0 else { return }
        let origin = CGPoint(x: x, y: ((DockMetrics.titleBar - size.height) / 2).rounded())
        if size.width <= width {
            text.draw(at: origin)
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let line = NSMutableAttributedString(attributedString: text)
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
            line.draw(with: CGRect(origin: origin, size: CGSize(width: width, height: ceil(size.height))),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    var detailRect: CGRect? {
        guard !isPlace, !detail.isEmpty else { return nil }
        return projectButton.leadingWidth > 0 ? projectButton.frame : trailingDetailRect?.offsetBy(dx: fileTitle?.width ?? 0, dy: 0)
    }

    private var afterBranchX: CGFloat {
        let tokens = style.tokens
        var x = DockMetrics.titleLead + ceil(nameText(tokens).size().width) + DockMetrics.titleSpacing
        if !branch.isEmpty {
            if isBranch { x += DockMetrics.branchGlyph + DockMetrics.branchSpacing }
            x += ceil(branchText(tokens).size().width) + DockMetrics.titleSpacing
        }
        return x
    }

    private var detailTextSize: CGSize {
        NSAttributedString(string: detail, attributes: [.font: style.tokens.font(DockMetrics.branchFont)]).size()
    }

    /// Reserve the full branch and detail before fitting any file breadcrumb.
    private var trailingDetailRect: CGRect? {
        guard !detail.isEmpty, !isPlace else { return nil }
        let x = afterBranchX
        let size = detailTextSize
        let width = min(ceil(size.width), titleTextEnd - x)
        guard width > 0 else { return nil }
        return CGRect(x: x, y: ((DockMetrics.titleBar - size.height) / 2).rounded(), width: width, height: ceil(size.height))
    }
}

/// Card A911. The chip of a machine in the title bar: a dot in its color
/// and its name, as design 15's host chip. A click opens its menu
/// (`onClick`, under the chip). Card A916: a quiet button of the web's
/// header, `hostPaddingX` at each side, `tint` under the pointer.
@MainActor
final class DockHostChipView: NSView {
    static let id = "dock.hostChip"
    var host: HostChip? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
            setAccessibilityLabel(host?.name)
            toolTip = host?.name
        }
    }
    var onClick: (@MainActor (NSView) -> Void)?
    private let style: StyleModel

    init(style: StyleModel) {
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private var name: NSAttributedString {
        let tokens = style.tokens
        return NSAttributedString(string: host?.name ?? "", attributes: [.font: tokens.font(DockMetrics.branchFont), .foregroundColor: tokens.soft.color()])
    }

    override var intrinsicContentSize: NSSize {
        let text = name.size()
        return NSSize(
            width: 2 * DockMetrics.hostPaddingX + DockMetrics.hostDot + DockMetrics.branchSpacing + ceil(text.width),
            height: max(DockMetrics.headerButton, ceil(text.height)))
    }

    private var hovered = false {
        didSet { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let host else { return }
        let tokens = style.tokens
        if hovered {
            tokens.text.color(tokens.tintAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: DockMetrics.headerButtonRadius, yRadius: DockMetrics.headerButtonRadius).fill()
        }
        (NSColor(hexString: host.colorHex) ?? tokens.soft.color()).setFill()
        let x = DockMetrics.hostPaddingX
        NSBezierPath(ovalIn: CGRect(x: x, y: (bounds.height - DockMetrics.hostDot) / 2, width: DockMetrics.hostDot, height: DockMetrics.hostDot)).fill()
        let text = name
        text.draw(at: CGPoint(x: x + DockMetrics.hostDot + DockMetrics.branchSpacing, y: ((bounds.height - text.size().height) / 2).rounded()))
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(self)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?(self)
        return true
    }
}

/// The window of Graphite Dock (v11): the title bar and the dock, in the
/// theme in front. Its content fills the whole window under a clear title
/// bar, with the window's buttons in the middle of the dock's title bar.
/// It puts its theme in `Theme.style` when it is made and at each change,
/// and the views take their colors from there (cards A907, A921).
@MainActor
public final class DockWindowController: NSWindowController {
    public let dock: DockView
    let root: DockRootView
    private let style: StyleModel
    private let workspaceID: String
    /// The chat whose panes sit in the chat tabs (cards A907, A924). The
    /// window keeps it, and gives its panes the colors of each new theme.
    public internal(set) var chat: ChatController?
    var projectTab: DockProjectTab?
    /// The review whose views sit in the tabs Changes, Files and Checks
    /// (card A908). The window keeps it; its host gets the colors of each
    /// new theme.
    public internal(set) var review: ReviewController? {
        didSet {
            if review != nil, data == nil, search != nil { attachData(sample: false) }
        }
    }

    private(set) lazy var feed: WorkspaceFeedPanel = {
        let panel = WorkspaceFeedPanel(owner: self)
        root.feed = panel
        return panel
    }()

    var dataHistoryURL: URL?
    private(set) var data: DataController?

    func attachData(sample: Bool) {
        guard data == nil else { return }
        data = DataController(owner: self, sample: sample)
        root.data = data
    }

    var reviewHost: DockReviewHost? {
        didSet {
            // Card A922. The command bar keeps the files opened in this run, and the list of the files it waits for.
            reviewHost?.onShowFile = { [weak self] path in self?.palette.fileShown(path) }
            reviewHost?.onRender = { [weak self] in self?.palette.reviewChanged() }
        }
    }
    /// The work whose list is the tab Workspaces (card A910). The window
    /// keeps it; its shell gets the colors of each new theme. Card A3001:
    /// a thread shown by its workspace shows Chief's place.
    public internal(set) var work: WorkController? {
        didSet { work?.chiefAsked = { [weak self] in self?.chief.show() } }
    }
    var workShell: DockWorkShell?
    /// Card A922. The command bar of this window (⌘P, ⇧⌘P).
    public internal(set) lazy var palette = PaletteController(owner: self, style: style)
    /// Card A922. The commands of the app that the bar offers besides the
    /// window's own: the usage, the archive, the agents, the next unread chat.
    public var paletteActions = PaletteActions()
    /// Card A923. The tab Search of this window. The window keeps it, and
    /// gives it the colors of each new theme.
    public internal(set) var search: SearchController?
    /// Card A955. The Dashboard's tab of this window, `nil` until its owner
    /// attaches one (`attachDashboard`). It follows the theme by itself.
    private(set) var dashboard: DashboardController?
    /// Part 22, card A2206. Home, the place right of the Sidebar
    /// (CONTRACTS-22.md 6): this window answers `HomeActions`.
    private(set) lazy var home = HomePlace(owner: self, style: style)
    /// Part 30, card A3000. Chief's place (CONTRACTS-30.md 10.2): this window
    /// answers `ChiefActions`. Card A3001: Chief's workspace in front, with a
    /// title of its own (`Chief/ChiefPlace.swift`).
    private(set) lazy var chief = ChiefPlace(owner: self, style: style)
    /// Card A3000. The fixture's Chief (`Fixture/ChiefFixture.swift`): `nil`
    /// in the app, whose hosts say what they hold of Chief.
    var chiefSample: ChiefFixture?
    /// Card A932. What the status bar along the bottom shows. `nil` (the
    /// app until its model feeds one): no bar, and the dock to the bottom.
    var statusBar: (any StatusBarSource)? {
        get { root.statusBar?.source }
        set { root.setStatusBar(newValue) }
    }

    /// `layout` is the first layout and the one "Reset the layout" goes back
    /// to. `workspaceID` names the saved layout (`keepLayout(in:)`).
    public init(title: String, branch: String, workspaceID: String, panels: [DockPanel], layout: DockLayout, style: StyleModel) {
        Theme.style = style.tokens
        self.style = style
        self.workspaceID = workspaceID
        dock = DockView(panels: panels, layout: layout, style: style)
        root = DockRootView(title: title, branch: branch, dock: dock, style: style)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Theme.Metric.referenceSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = style.tokens.controlAppearance
        window.backgroundColor = style.tokens.window.color()
        window.minSize = NSSize(width: Theme.Metric.windowMinWidth, height: Theme.Metric.windowMinHeight)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.center()
        super.init(window: window)
        installTitleActions(style: style)
        root.commandCenter.target = self
        root.commandCenter.action = #selector(openFiles)
        root.onLayout = { [weak self] in self?.placeButtons() }
        root.keyEquivalent = { [weak self] event in
            guard let self else { return false }
            return self.palette.keyEquivalent(event) || self.searchKey(event) || self.home.key(event)
        }
        // Card A2206. Home follows the Sidebar when the groups move; card A3001: so does Chief's place.
        dock.onPlace.append { [weak self] in
            self?.home.placed()
            self?.chief.placed()
            self?.placeGroupActions()
        }
        if Quiet.on { dock.overviewView = WorkspaceOverview(owner: self) }
        root.layoutSubtreeIfNeeded()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    @objc private func styleChanged(_ note: Notification) {
        Theme.style = style.tokens
        window?.appearance = style.tokens.controlAppearance
        window?.backgroundColor = style.tokens.window.color()
        // Card A924: the pane of each chat in front, and the spare ones.
        chat?.applyColors()
        reviewHost?.applyColors()
        workShell?.applyColors()
        search?.view.applyColors()
        data?.applyColors()
        projectTab?.refresh()
        root.applyColors()
    }

    /// Goes back to the default layout (the Dev menu's "Reset the layout").
    public func resetLayout() {
        dock.reset()
    }

    /// Card A955. Gives this window the Dashboard's tab, read from its work
    /// and its chats: the "+" of each group, the command bar and the menu
    /// "Dashboard" then open it. Once; again changes nothing.
    public func attachDashboard() {
        guard dashboard == nil else { return }
        attach(DashboardController(style: style))
    }

    func attach(_ dashboard: DashboardController) {
        guard self.dashboard == nil else { return }
        self.dashboard = dashboard
        dashboard.model.needsYou.sidebar = { [weak self] in
            guard let panel = self?.workShell?.view.list as? WorkPanelView, !panel.sidebar.isHidden else { return nil }
            return panel.sidebar
        }
        dashboard.join(self)
        root.projectButton.follow(root)
        // Card A2206. Home shows the Dashboard: the house comes with it.
        root.homeButton.isHidden = false
        root.homeButton.onClick = { [weak self] in self?.home.toggle() }
        root.needsLayout = true
    }

    /// Card A955. The Dashboard's tab comes forward on `page` (the page it
    /// keeps when `nil`), opened in the chats' group when it was closed, as
    /// the web's `openDashboardTab`. `alone`: its group fills the window (a
    /// picture of the tab, as `--dashboard` takes it). An open command bar
    /// closes first; nothing while a sheet covers the window.
    public func openDashboard(page: DashboardPageID? = nil, alone: Bool = false) {
        guard let dashboard, !root.hasSheet else { return }
        if palette.isOpen { palette.close() }
        dock.setGroup(holding: DashboardController.panelID, visible: true)
        dashboard.open(page: page)
        if alone, dock.model.maximized == nil, let group = dock.model.group(holding: DashboardController.panelID)?.id {
            dock.change { $0.maximize(group) }
        }
        root.layoutSubtreeIfNeeded()
    }

    @objc private func openFiles() { openPalette() }

    /// Card A922. Opens the command bar with `text` in its field: "" finds a
    /// file, ">" lists the commands (⌘P and ⇧⌘P, "Go to File…" and
    /// "Command Bar…"). `animated` false draws it in place at once.
    public func openPalette(_ text: String = "", animated: Bool = true) {
        palette.open(text, animated: animated)
    }

    /// Card A923. ⇧⌘F, "Find in Files" and the bar's "Search: Find in
    /// files": the tab Search comes forward (opened beside the review's
    /// tabs when it was closed) with the text of its field selected. An open
    /// bar closes first. Nothing while a sheet covers the window.
    public func showSearch() {
        guard let search, !root.hasSheet else { return }
        if palette.isOpen { palette.close() }
        // Card A2206: the search is the workspace's, behind Home; card A3001: and not Chief's.
        home.leave()
        chief.leave()
        dock.setGroup(holding: SearchController.panelID, visible: true)
        dock.setOverview(false)
        search.show()
    }

    /// ⇧⌘F. False for any other key.
    private func searchKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "f",
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift], search != nil, !root.hasSheet
        else { return false }
        showSearch()
        return true
    }

    /// Shows the layout that `store` saved for this workspace, if a sound one
    /// is there, and saves each change into it from now on. A save that fails
    /// is logged with its cause.
    public func keepLayout(in store: DockStore) {
        if let saved = store.load(workspace: workspaceID) {
            // Card A955: a layout that holds the Dashboard's tab shows it.
            dashboard?.keep(for: saved)
            dock.use(saved)
        }
        let workspace = workspaceID
        dock.onChange = { layout in
            do {
                try store.save(layout, workspace: workspace)
            } catch {
                dockLogger.error("The layout of \(workspace, privacy: .public) was not saved: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The title bar grows to the dock's, and the window's buttons sit in its
    /// middle where the web draws its lights. AppKit lays the title bar out
    /// again on a resize, so this runs after each layout.
    private func placeButtons() {
        guard let window, !window.styleMask.contains(.fullScreen), let close = window.standardWindowButton(.closeButton),
            let container = close.superview?.superview
        else { return }
        let bar = Quiet.on ? Quiet.bar - DockMetrics.line : DockMetrics.titleBar
        var frame = container.frame
        frame.size.height = bar
        frame.origin.y = window.frame.height - bar
        container.frame = frame
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, kind) in kinds.enumerated() {
            guard let button = window.standardWindowButton(kind), let parent = button.superview else { continue }
            // The middle of the web's light, in the window's coordinates (y from the bottom).
            let middle = CGPoint(
                x: DockMetrics.lightsLead + DockMetrics.lightsSize / 2 + CGFloat(index) * DockMetrics.lightsSpacing,
                y: window.frame.height - bar / 2)
            let local = parent.convert(middle, from: nil)
            let size = button.frame.size
            button.setFrameOrigin(CGPoint(x: (local.x - size.width / 2).rounded(), y: (local.y - size.height / 2).rounded()))
        }
    }
}

/// Part 22, card A2206 (CONTRACTS-22.md 6.1). The window answers what its
/// views ask about Home, through the responder chain.
extension DockWindowController: HomeActions, HomePageActions {
    @objc func showHome(_ sender: Any?) {
        // Card A3000. Home and Chief's place share their room.
        chief.leave()
        home.show(page: .overview)
        // The quiet design has no word "Overview" to leave Projects or Artifacts with: Home's row does it.
        if Quiet.on, let model = dashboard?.model { DashboardPageFocus.page(.overview).open(in: model) { model.page = $0 } }
    }

    /// The quiet design: every page of Home but Overview and Needs you, which have their own rows, in a menu beside
    /// the Sidebar's "More".
    @objc func showHomePages(_ sender: Any?) {
        guard let row = sender as? NSView, let model = dashboard?.model else { return }
        let menu = NSMenu()
        let front = home.isOn ? DashboardPageFocus.selected(in: model) : nil
        for (index, word) in DashboardPageFocus.words.enumerated() {
            guard let id = word.pageID, word != .page(.overview), word != .page(.needsYou) else { continue }
            let item = NSMenuItem(title: word.title ?? DashboardPage.of(id).title, action: #selector(openHomePage(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = word == front ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: row.bounds.maxX + 6, y: 0), in: row)
    }

    @objc private func openHomePage(_ item: NSMenuItem) {
        let words = DashboardPageFocus.words
        guard words.indices.contains(item.tag), let model = dashboard?.model else { return }
        let word = words[item.tag]
        chief.leave()
        home.show(page: word.pageID)
        word.open(in: model) { model.page = $0 }
    }

    @objc func showNeedsYou(_ sender: Any?) {
        chief.leave()
        home.show(page: .needsYou)
    }

    @objc func leaveHome(_ sender: Any?) {
        home.leave()
        // Card A3000. The owner picked a workspace or the search: Chief's place goes too.
        chief.leave()
    }
}

/// Part 30, card A3000 (CONTRACTS-30.md 10.1 point 4). The window answers
/// what its views ask about Chief, through the responder chain. Card A3001
/// builds the place and card A3004 the page: these answers stay.
extension DockWindowController: ChiefActions {
    /// The Sidebar's row "Chief" and the command bar's "Chief": the place shows, or comes forward (card A3001).
    @objc func showChief(_ sender: Any?) {
        chief.show()
    }

    @objc func showPlan(_ sender: Any?) {
        guard let dashboard, !root.hasSheet else { return }
        chief.leave()
        // The page shows where the Dashboard shows now: in Home while it is on, else in its tab.
        if home.isOn { home.show(page: .plans) } else { openDashboard(page: .plans) }
        if let planID = ChiefAsk.planID(of: sender) { DashboardPlansFront.show(planID, in: dashboard.model) }
    }
}
