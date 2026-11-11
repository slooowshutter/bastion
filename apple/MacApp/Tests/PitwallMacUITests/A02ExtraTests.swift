import AppKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A2: the shell at the edges of the model and of the
// window. The acceptance tests are in `A02ShellTests.swift`.

private typealias M = Theme.Metric

@MainActor
private func shell(_ model: ShellModel, size: NSSize = Theme.Metric.referenceSize) -> FocusShellView {
    let view = FocusShellView(model: model)
    _ = host(view, size: size)
    return view
}

@MainActor @Test func a02_aModelWithNoTabsShowsOnlyTheAddButton() throws {
    var model = try Fixture.shellModel()
    model.tabs = []
    model.selectedTabID = nil
    let view = shell(model)

    for tab in try Fixture.shellModel().tabs {
        #expect(find(view, ShellID.tab(tab.id)) == nil, "no tab is drawn")
    }
    let add = try #require(find(view, ShellID.addTab) as? NSButton)
    #expect(topFrame(add, in: view).size == NSSize(width: M.tabHeight, height: M.tabHeight))
    #expect(find(view, ShellID.terminalSlot) != nil, "the slot is there with no tabs")
}

@MainActor @Test func a02_aModelWithNoRailItemsKeepsTheRailButton() throws {
    var model = try Fixture.shellModel()
    model.rail = []
    let view = shell(model)

    for item in try Fixture.shellModel().rail.flatMap(\.items) {
        #expect(find(view, ShellID.railItem(item.id)) == nil, "no row is drawn")
    }
    let button = try #require(find(view, ShellID.railButton))
    #expect(topFrame(button, in: view).size == NSSize(width: M.railButton, height: M.railButton))
    #expect(find(view, ShellID.rail) != nil)
}

@MainActor @Test func a02_theWindowAtTheMinimumSizeLaysOut() throws {
    let size = NSSize(width: M.windowMinWidth, height: M.windowMinHeight)
    let view = shell(try Fixture.shellModel(), size: size)

    let middle = try #require(find(view, ShellID.middle))
    #expect(topFrame(middle, in: view).width == size.width - M.railWidth - M.iconBarWidth)
    #expect(topFrame(middle, in: view).height == size.height - M.headerHeight)

    view.model.drawer = .terminal
    view.layoutSubtreeIfNeeded()
    let drawer = try #require(find(view, ShellID.drawer))
    let drawerFrame = topFrame(drawer, in: view)
    #expect(drawerFrame.maxX == size.width - M.iconBarWidth)
    #expect(drawerFrame.maxY == size.height - M.drawerBottomInset)
    #expect(drawerFrame.width == M.drawerWidth)
}

@MainActor @Test func a02_aLongTitleIsCutAndNeverCoversTheChip() throws {
    var model = try Fixture.shellModel()
    model.title = String(repeating: "a-very-long-workspace-name-", count: 40)
    let view = shell(model)

    let title = try #require(find(view, ShellID.title) as? NSTextField)
    let chip = try #require(find(view, ShellID.hostChip))
    let titleFrame = topFrame(title, in: view)
    let chipFrame = topFrame(chip, in: view)

    // The whole text is on the field; only the drawing is cut.
    #expect(title.stringValue == model.title)
    let full = (model.title as NSString).size(withAttributes: [.font: Theme.Font.ui(M.headerTitleSize, .medium)])
    #expect(titleFrame.width < ceil(full.width), "a long title is cut, not drawn full width")
    #expect(titleFrame.maxX < chipFrame.minX, "the title never covers the chip")

    let subtitle = try #require(find(view, ShellID.subtitle) as? NSTextField)
    #expect(topFrame(subtitle, in: view).minX > titleFrame.maxX, "the subtitle follows the cut title")
    #expect(topFrame(subtitle, in: view).maxX < chipFrame.minX, "the subtitle never covers the chip either")
}

@MainActor @Test func a02_theTabsFollowEachOtherWithTheGapOfTheSheet() throws {
    // At the reference size and at the minimum size, each tab starts
    // `tabGap` after the end of the one before. The labels are wider now, so
    // this is the check that the tab bar does not overlap.
    let sizes = [Theme.Metric.referenceSize, NSSize(width: M.windowMinWidth, height: M.windowMinHeight)]
    for size in sizes {
        let view = shell(try Fixture.shellModel(), size: size)
        let model = view.model
        var lastRight: CGFloat?
        for tab in model.tabs {
            let button = try #require(find(view, ShellID.tab(tab.id)), "no tab \(tab.id)")
            let frame = topFrame(button, in: view)
            #expect(frame.width > 0, "tab \(tab.id) has a width")
            if let lastRight {
                #expect(frame.minX == lastRight + M.tabGap, "tab \(tab.id) starts \(M.tabGap) after the one before")
            }
            lastRight = frame.maxX
        }
        let add = try #require(find(view, ShellID.addTab) as? NSButton)
        if let lastRight {
            #expect(topFrame(add, in: view).minX >= lastRight, "the + is after the last tab")
        }
    }
}
