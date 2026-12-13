import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3194_dragHeadingsAboveBelowAndToTheEnd() throws {
    _ = NSApplication.shared
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 680), styleMask: .titled, backing: .buffered, defer: false)
    let view = SidebarView()
    window.contentView = view
    let pointer = A905Pointer(window: window)
    var work = WorkState()
    let order = ["UI", "Engine", "Voice"]
    work.workspaceGroups = order.map { id in .with { $0.groupID = id; $0.name = id } }
    work.workspaces = [("one", "UI"), ("two", "Voice"), ("done", "UI"), ("free", "")].map { id, group in
        .with { $0.workspaceID = id; $0.projectID = "p"; $0.groupID = group; $0.state = .ready }
    }
    let rows = work.workspaces.map {
        WorkspaceRow(id: $0.workspaceID, name: $0.workspaceID, branch: "main", status: .ready, detail: "", portBase: 0)
    }
    view.hostID = "host"
    view.sections = [OrganizationSection(id: "org", name: "One", projects: [
        ProjectSection(id: "p", name: "App", isGit: true, rows: rows),
    ])]
    view.progress["done"] = .with { $0.stage = .merged }
    view.archived = [ArchivedRow(id: "arch", name: "Old", date: "", state: .archived)]
    view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    #expect(view.progress["done"]?.stage == .merged)
    view.byOwner = true
    view.layoutSubtreeIfNeeded()
    var sent: [BNCommand.OneOf_Body] = []
    view.onOwnerChange = { _, command in sent.append(command) }
    let list = try #require(view.block("owner:UI")?.superview as? SidebarListView)
    func point(_ key: String, bottom: Bool = false) throws -> CGPoint {
        view.layoutSubtreeIfNeeded()
        let row = try #require(view.block(key))
        let y = bottom ? row.bounds.maxY - 2 : row.bounds.minY + 2
        return row.convert(CGPoint(x: row.bounds.midX, y: y), to: view)
    }
    func drag(_ id: String, to key: String, below: Bool = false, expect ids: [String]?, during: () -> Void = {}) throws {
        sent.removeAll()
        try pointer.press(at: point("owner:" + id), in: view)
        let end = try point(key, bottom: below)
        try pointer.move(to: end, in: view)
        try #require(view.workspacePress?.dragging == true)
        if ids != nil {
            #expect(list.insertion?.height == SidebarMetrics.insertionLine && list.dropFrame == nil)
        }
        during()
        try pointer.release(at: end, in: view)
        #expect(view.workspacePress == nil && list.insertion == nil)
        if let ids {
            #expect(sent == [.reorderWorkspaceGroups(.with { $0.groupIds = ids })])
        } else {
            #expect(sent.isEmpty, "Unexpected move of \(id) to \(key)")
        }
    }
    try drag("Voice", to: "owner:UI", expect: ["Voice", "UI", "Engine"])
    try drag("UI", to: "owner:Engine", below: true, expect: ["Engine", "UI", "Voice"])
    try drag("UI", to: "r:two", expect: ["Engine", "Voice", "UI"])
    try drag("Engine", to: "owner:", expect: ["UI", "Voice", "Engine"])
    try drag("UI", to: "owner:Engine", expect: nil)
    try drag("Voice", to: "r:done", expect: nil)
    try drag("Voice", to: "g:archived", expect: nil)
    try drag("UI", to: "owner:Voice", expect: nil) { view.cancelWorkspacePress() }
    try drag("UI", to: "owner:Voice", expect: nil) { view.ownerBusy = true }
    view.ownerBusy = false
    try drag("UI", to: "owner:Voice", expect: nil) {
        work.workspaceGroups.reverse()
        view.owner = SidebarOwnerGroups(hostID: view.hostID, work: work)
    }
    try drag("UI", to: "owner:Voice", expect: nil) { view.hostID = "another" }
    #expect(view.selectedWorkspaceID == nil)
}
