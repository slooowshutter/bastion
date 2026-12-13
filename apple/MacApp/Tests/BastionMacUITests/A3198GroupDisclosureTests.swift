import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3198_groupDisclosureKeepsActionsAndFollowsTheHost() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 228, height: 800)
    view.hostID = "host"
    var work = WorkState()
    let ids = ["review", "a", "b", "loose"]
    work.workspaceGroups = ["UI", "Core"].map { id in .with { $0.groupID = id; $0.name = id } }
    work.workspaces = ids.map { id in
        .with { $0.workspaceID = id; $0.projectID = "p"; $0.groupID = id == "loose" ? "" : "UI"; $0.state = .ready }
    }
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    let rows = ids.map { WorkspaceRow(id: $0, name: $0, branch: "main", status: .ready, detail: "", portBase: 0) }
    view.sections = [OrganizationSection(id: "org", name: "One", projects: [
        ProjectSection(id: "p", name: "App", isGit: true, rows: rows),
    ])]
    view.progress["review"] = .with { $0.stage = .inReview }
    view.byOwner = true
    view.layoutSubtreeIfNeeded()
    let heading = try #require(view.block("owner:UI"))
    #expect(heading.isAccessibilityExpanded())
    #expect(text(view, "sidebar.group.hint.Core") == "Drag a workspace here")
    #expect(view.block("r:a")?.toolTip?.hasSuffix(" · UI") == true)
    #expect(view.block("r:loose")?.toolTip?.hasSuffix(" · No group") == true)
    let positions = try ["r:a", "r:b", "r:review", "owner:Core", "owner:", "r:loose"].map {
        try #require(view.block($0)).frame.minY
    }
    #expect(positions == positions.sorted())
    let more = try #require(find(heading, "sidebar.group.options.UI"))
    #expect(more.isHidden)
    heading.setHovered(true, animated: false)
    heading.layoutSubtreeIfNeeded()
    let point = heading.convert(NSPoint(x: more.frame.midX, y: more.frame.midY), to: heading.superview)
    #expect(!more.isHidden && heading.hitTest(point) === more)
    #expect(heading.contextMenu?()?.item(withTitle: "Rename…") != nil)
    heading.performClick(nil)
    view.layoutSubtreeIfNeeded()
    #expect(view.block("r:a") == nil && view.block("r:loose") != nil)
    #expect(text(view, SidebarID.groupCount("owner.UI")) == "3")
    view.block("owner:")?.performClick(nil)
    view.layoutSubtreeIfNeeded()
    #expect(view.block("r:loose") == nil)
    view.projectMenu().performActionForItem(at: 2)
    view.layoutSubtreeIfNeeded()
    #expect(view.projectID == "p" && view.block("owner:Core")?.isHidden == true)
    view.hostID = "other"
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    view.layoutSubtreeIfNeeded()
    #expect(view.block("r:a") != nil && view.block("r:loose") != nil)
    #expect(view.block("owner:Core")?.isHidden == false)
}
