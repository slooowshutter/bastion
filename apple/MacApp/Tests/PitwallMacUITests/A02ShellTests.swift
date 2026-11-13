import AppKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A2: the Focus shell. The numbers are
// `Theme.Metric`, from `design/reference/SHEET.md`.

private let size = Theme.Metric.referenceSize
private typealias M = Theme.Metric

@MainActor
private func makeShell(drawer: DrawerKind? = nil) throws -> (FocusShellView, NSWindow) {
    var model = try Fixture.shellModel()
    model.drawer = drawer
    let shell = FocusShellView(model: model)
    return (shell, host(shell, size: size))
}

@MainActor @Test func a02_theFourAreasHaveTheSizesOfTheSheet() throws {
    let (shell, _) = try makeShell()
    let header = try #require(find(shell, ShellID.header))
    let rail = try #require(find(shell, ShellID.rail))
    let iconBar = try #require(find(shell, ShellID.iconBar))
    let middle = try #require(find(shell, ShellID.middle))

    #expect(topFrame(header, in: shell) == NSRect(x: 0, y: 0, width: size.width, height: M.headerHeight))
    #expect(topFrame(rail, in: shell) == NSRect(x: 0, y: M.headerHeight, width: M.railWidth, height: size.height - M.headerHeight))
    #expect(topFrame(iconBar, in: shell) == NSRect(x: size.width - M.iconBarWidth, y: M.headerHeight, width: M.iconBarWidth, height: size.height - M.headerHeight))
    #expect(topFrame(middle, in: shell) == NSRect(x: M.railWidth, y: M.headerHeight, width: size.width - M.railWidth - M.iconBarWidth, height: size.height - M.headerHeight))
}

@MainActor @Test func a02_theHeaderShowsTheTitleAndTheMachine() throws {
    let (shell, _) = try makeShell()
    let model = shell.model
    let title = try #require(find(shell, ShellID.title) as? NSTextField)
    let subtitle = try #require(find(shell, ShellID.subtitle) as? NSTextField)
    #expect(title.stringValue == model.title)
    #expect(subtitle.stringValue == model.subtitle)
    #expect(topFrame(title, in: shell).minX >= M.headerTitleLeft, "the title starts after the three window buttons")
    #expect(topFrame(subtitle, in: shell).minX > topFrame(title, in: shell).maxX)

    let chip = try #require(find(shell, ShellID.hostChip))
    #expect(chip.toolTip == "Home Mac")
    #expect(topFrame(chip, in: shell).maxX <= size.width - M.headerPadding + 0.5)
    #expect(topFrame(chip, in: shell).maxX > size.width - 200, "the chip is at the right of the header")

    shell.model.headerHostID = nil
    shell.layoutSubtreeIfNeeded()
    #expect(find(shell, ShellID.hostChip) == nil, "no chip with no machine")
}

@MainActor @Test func a02_theRailHasOneRowForEachItem() throws {
    let (shell, _) = try makeShell()
    let items = shell.model.rail.flatMap(\.items)
    #expect(items.count == 6)
    var lastBottom: CGFloat = M.headerHeight
    for item in items {
        let row = try #require(find(shell, ShellID.railItem(item.id)), "no row for \(item.id)")
        let frame = topFrame(row, in: shell)
        #expect(frame.width == M.railWidth)
        #expect(frame.height == M.railRowHeight)
        #expect(frame.minY >= lastBottom, "rows are from the top, in the order of the model")
        lastBottom = frame.maxY
        #expect(row.toolTip == item.label)
    }
    let first = try #require(find(shell, ShellID.railItem("w1")))
    #expect(topFrame(first, in: shell).minY == M.headerHeight + M.railTopPadding)
    // Between the two groups: 8, a line, 8.
    let lastOfGroupOne = try #require(find(shell, ShellID.railItem("w3")))
    let firstOfGroupTwo = try #require(find(shell, ShellID.railItem("w4")))
    let gap = topFrame(firstOfGroupTwo, in: shell).minY - topFrame(lastOfGroupOne, in: shell).maxY
    #expect(gap >= 2 * M.railGroupGap && gap <= 2 * M.railGroupGap + 1)

    let button = try #require(find(shell, ShellID.railButton))
    let buttonFrame = topFrame(button, in: shell)
    #expect(buttonFrame.size == NSSize(width: M.railButton, height: M.railButton))
    #expect(buttonFrame.maxY == size.height - M.railBottomPadding)
    #expect(abs(buttonFrame.midX - M.railWidth / 2) <= 0.5)
}

@MainActor @Test func a02_theIconBarHasTheFourToolsAndTheSearch() throws {
    let (shell, _) = try makeShell()
    var lastBottom = M.headerHeight + M.iconBarTopPadding - M.toolGap
    for kind in DrawerKind.allCases {
        let button = try #require(find(shell, ShellID.tool(kind)) as? NSButton, "no button for \(kind)")
        let frame = topFrame(button, in: shell)
        #expect(frame.size == NSSize(width: M.toolButton, height: M.toolButton))
        #expect(frame.minY == lastBottom + M.toolGap, "\(kind) is \(M.toolGap) under the one before")
        #expect(abs(frame.midX - (size.width - M.iconBarWidth / 2)) <= 0.5)
        #expect(button.toolTip == kind.title)
        #expect(button.state == .off)
        lastBottom = frame.maxY
    }
    let search = try #require(find(shell, ShellID.search) as? NSButton)
    #expect(topFrame(search, in: shell).size == NSSize(width: M.toolButton, height: M.toolButton))
    #expect(topFrame(search, in: shell).minY > lastBottom + M.toolGap, "the search button is under the line")
}

@MainActor @Test func a02_theTabBarShowsEachTerminalWithItsMachine() throws {
    let (shell, _) = try makeShell()
    let model = shell.model
    let middle = try #require(find(shell, ShellID.middle))
    let tabBar = try #require(find(shell, ShellID.tabBar))
    #expect(topFrame(tabBar, in: shell) == NSRect(x: M.railWidth, y: M.headerHeight, width: middle.bounds.width, height: M.tabBarHeight))

    var lastRight = M.railWidth + M.tabBarPadding - M.tabGap
    for tab in model.tabs {
        let button = try #require(find(shell, ShellID.tab(tab.id)) as? NSButton, "no tab \(tab.id)")
        let frame = topFrame(button, in: shell)
        #expect(frame.height == M.tabHeight)
        #expect(frame.minX == lastRight + M.tabGap, "tab \(tab.id) is \(M.tabGap) after the one before")
        lastRight = frame.maxX
        let hostName = try #require(model.hosts.first { $0.id == tab.hostID }?.name)
        #expect(button.toolTip == "\(tab.title) on \(hostName)")
        #expect(button.state == (tab.id == model.selectedTabID ? .on : .off))
    }
    let add = try #require(find(shell, ShellID.addTab) as? NSButton)
    #expect(topFrame(add, in: shell).minX >= lastRight)

    // The status word of a tab that is not live.
    #expect(find(shell, ShellID.tabStatus("t1")) == nil, "a live tab has no status word")
    #expect((find(shell, ShellID.tabStatus("t2")) as? NSTextField)?.stringValue == "catching up")
    #expect((find(shell, ShellID.tabStatus("t3")) as? NSTextField)?.stringValue == "paused")
    #expect((find(shell, ShellID.tabStatus("t4")) as? NSTextField)?.stringValue == "ended")
    shell.model.tabs[1].status = .offline
    shell.layoutSubtreeIfNeeded()
    #expect((find(shell, ShellID.tabStatus("t2")) as? NSTextField)?.stringValue == "offline")
}

@MainActor @Test func a02_theTerminalSlotHoldsOneViewWithThePaddingsOfTheSheet() throws {
    let (shell, _) = try makeShell()
    let slot = try #require(find(shell, ShellID.terminalSlot))
    let middle = try #require(find(shell, ShellID.middle))
    let slotFrame = topFrame(slot, in: shell)
    #expect(slotFrame.minY == M.headerHeight + M.tabBarHeight)
    #expect(slotFrame.maxY == size.height)
    #expect(slotFrame.width == middle.bounds.width)

    let first = NSView()
    shell.setTerminalView(first)
    shell.layoutSubtreeIfNeeded()
    #expect(first.isDescendant(of: slot))
    let inside = topFrame(first, in: shell)
    #expect(inside.minX == slotFrame.minX + M.terminalPaddingX)
    #expect(inside.maxX == slotFrame.maxX - M.terminalPaddingX)
    #expect(inside.minY == slotFrame.minY + M.terminalPaddingTop)
    #expect(inside.maxY == slotFrame.maxY - M.terminalPaddingBottom)

    let second = NSView()
    shell.setTerminalView(second)
    #expect(first.superview == nil, "the old view leaves the slot")
    #expect(second.isDescendant(of: slot))
    shell.setTerminalView(nil)
    #expect(second.superview == nil)
}

@MainActor @Test func a02_theDrawerOpensOverTheMiddlePane() throws {
    let (shell, _) = try makeShell()
    #expect(find(shell, ShellID.drawer) == nil, "no drawer in the model, no drawer view")

    for kind in DrawerKind.allCases {
        shell.model.drawer = kind
        shell.layoutSubtreeIfNeeded()
        let drawer = try #require(find(shell, ShellID.drawer), "no drawer view for \(kind)")
        #expect(
            topFrame(drawer, in: shell)
                == NSRect(
                    x: size.width - M.iconBarWidth - M.drawerWidth, y: M.headerHeight, width: M.drawerWidth,
                    height: size.height - M.headerHeight - M.drawerBottomInset))
        #expect((find(shell, ShellID.drawerTitle) as? NSTextField)?.stringValue == kind.title)
        #expect((find(shell, ShellID.drawerEmptyText) as? NSTextField)?.stringValue == kind.emptyText)
        #expect(find(shell, ShellID.drawerClose) is NSButton)
        #expect((find(shell, ShellID.tool(kind)) as? NSButton)?.state == .on, "the icon of the open drawer is pressed")
        #expect(findAll(shell, prefix: ShellID.drawer).filter { $0.identifier?.rawValue == ShellID.drawer }.count == 1, "one drawer at a time")
    }
    let title = try #require(find(shell, ShellID.drawerTitle))
    let drawer = try #require(find(shell, ShellID.drawer))
    #expect(topFrame(title, in: shell).minX == topFrame(drawer, in: shell).minX + M.drawerTitleLeft)

    shell.model.drawer = nil
    shell.layoutSubtreeIfNeeded()
    #expect(find(shell, ShellID.drawer) == nil)
    #expect((find(shell, ShellID.tool(.terminal)) as? NSButton)?.state == .off)
}

@MainActor @Test func a02_everyClickBecomesAnAction() throws {
    let (shell, window) = try makeShell(drawer: .files)
    _ = window
    var actions: [ShellAction] = []
    shell.onAction = { actions.append($0) }
    let modelBefore = shell.model

    func click(_ id: String) throws {
        let control = try #require(find(shell, id) as? NSControl, "\(id) is not a control")
        control.performClick(nil)
    }
    try click(ShellID.tab("t3"))
    try click(ShellID.addTab)
    try click(ShellID.tool(.checks))
    try click(ShellID.tool(.files))
    try click(ShellID.drawerClose)
    try click(ShellID.railItem("w2"))
    try click(ShellID.railButton)
    try click(ShellID.search)

    #expect(
        actions == [
            .selectTab("t3"), .addTab, .toggleDrawer(.checks), .toggleDrawer(.files), .closeDrawer, .selectRailItem("w2"), .railButton, .search,
        ])
    #expect(shell.model == modelBefore, "the shell never changes its own model")
}

@MainActor @Test func a02_aNewModelDrawsTheShellAgain() throws {
    let (shell, _) = try makeShell()
    shell.model.selectedTabID = "t2"
    shell.model.title = "another name"
    shell.model.tabs.removeLast()
    shell.model.rail = [RailGroup(items: [RailItem(id: "only", label: "one", colorHex: "#6ea8ff", selected: true, pulses: false)])]
    shell.layoutSubtreeIfNeeded()

    #expect((find(shell, ShellID.tab("t2")) as? NSButton)?.state == .on)
    #expect((find(shell, ShellID.tab("t1")) as? NSButton)?.state == .off)
    #expect(find(shell, ShellID.tab("t4")) == nil, "a tab that left the model leaves the bar")
    #expect((find(shell, ShellID.title) as? NSTextField)?.stringValue == "another name")
    #expect(find(shell, ShellID.railItem("w1")) == nil)
    #expect(find(shell, ShellID.railItem("only")) != nil)
}

@MainActor @Test func a02_theColorsAreTheColorsOfTheSheet() throws {
    let (shell, _) = try makeShell(drawer: .terminal)
    let png = try Snapshotter.png(of: shell, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a02-drawer-terminal.png"))

    // The rail, beside a dot: the black of the window.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 38, y: 300)), Theme.Color.bg))
    // The header, between the title and the chip.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: size.width / 2, y: 6)), Theme.Color.bg))
    // The body of the drawer, near its bottom: the surface color.
    let drawerX = size.width - M.iconBarWidth - M.drawerWidth / 2
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: drawerX, y: size.height - M.drawerBottomInset - 30)), Theme.Color.surface))
    // Under the drawer: the window again.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: drawerX, y: size.height - 3)), Theme.Color.bg))

    let (plain, _) = try makeShell()
    try Snapshotter.png(of: plain, size: size).write(to: shotsDir.appendingPathComponent("a02-shell.png"))
}

@MainActor @Test func a02_noLabelIsCutOff() throws {
    // At the reference size every text of the fixture fits. A text field that is narrower than its text shows "…".
    let (shell, _) = try makeShell(drawer: .terminal)
    func labels(_ view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? [] + view.subviews.flatMap(labels)
    }
    let all = labels(shell).filter { !$0.stringValue.isEmpty && !$0.isHidden }
    #expect(all.count >= 12, "the shell has at least a title, a subtitle, a chip, tab texts and the drawer texts")
    for label in all {
        let needed = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 100)).width ?? 0
        #expect(label.frame.width >= needed - 0.5, "the text \"\(label.stringValue)\" needs \(needed) points and has \(label.frame.width)")
    }
}

@MainActor @Test func a02_theWindowIsTheWindowOfTheSheet() throws {
    _ = NSApplication.shared
    let shell = FocusShellView(model: try Fixture.shellModel())
    let controller = FocusWindowController(shell: shell)
    let window = try #require(controller.window)
    #expect(window.minSize == NSSize(width: M.windowMinWidth, height: M.windowMinHeight))
    #expect(window.titlebarAppearsTransparent)
    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(window.styleMask.contains(.resizable))
    #expect(window.titleVisibility == .hidden)
    #expect(close(window.backgroundColor, Theme.Color.bg))
    #expect(shell.window === window)
    #expect(shell.frame.size == window.contentLayoutRect.size || shell.frame.size == window.frame.size, "the shell fills the window, also under the title bar")
}
