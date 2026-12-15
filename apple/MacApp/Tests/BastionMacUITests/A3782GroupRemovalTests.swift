import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3782_groupMenuHighlightsOnlyAvailableRemovalAndStillRequiresConfirmation() throws {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.frame = NSRect(x: 0, y: 0, width: 280, height: 640)
    sidebar.hostID = "home"
    var work = WorkState()
    work.workspaceGroups = ["First", "Design", "Last"].map { name in
        .with { $0.groupID = name.lowercased(); $0.name = name }
    }
    sidebar.owner = SidebarOwnerGroups(hostID: "home", work: work)
    sidebar.byOwner = true
    var sent: [BNCommand.OneOf_Body] = []
    sidebar.onOwnerChange = { _, command in sent.append(command) }
    sidebar.layoutSubtreeIfNeeded()
    let heading = try #require(sidebar.block("owner:design") as? SidebarOwnerHeading)
    let options = try #require(heading.subviews.first { $0.identifier?.rawValue == "sidebar.group.options.design" })
    #expect(options.isHidden)
    heading.setHovered(true, animated: false)
    #expect(!options.isHidden && options.accessibilityLabel() == "Options for Design")
    let menu = try #require(heading.contextMenu?())
    let remove = try #require(menu.item(withTitle: "Remove…"))
    let label = try #require(remove.attributedTitle)
    #expect(remove.isEnabled && label.string == remove.title)
    #expect(label.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == SidebarColors.red)
    for title in ["New workspace here", "Rename…", "Icon and color…", "Move up", "Move down"] {
        let item = try #require(menu.item(withTitle: title))
        #expect(item.isEnabled && item.attributedTitle == nil)
    }

    sidebar.ownerBusy = true
    let busy = try #require(heading.contextMenu?()?.item(withTitle: "Remove…"))
    #expect(!busy.isEnabled && busy.attributedTitle == nil)
    sidebar.ownerBusy = false
    menu.performActionForItem(at: menu.index(of: remove))
    let confirmation = try #require(sidebar.ownerForm?.accept)
    #expect(sent.isEmpty)
    work.workspaceGroups[1].createdMs += 1
    sidebar.owner = SidebarOwnerGroups(hostID: "home", work: work)
    confirmation.performClick(nil)
    #expect(sent.isEmpty && sidebar.ownerError != nil)
    sidebar.hostID = "other"
    menu.performActionForItem(at: menu.index(of: remove))
    #expect(sent.isEmpty && sidebar.ownerForm == nil)
}
