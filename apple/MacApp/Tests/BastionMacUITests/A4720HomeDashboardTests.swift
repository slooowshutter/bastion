import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@Test func a4720_layoutArrowsWrapAndReachEveryDashboard() {
    var design = HomeDesign.briefing
    var seen = Set<HomeDesign>()
    for _ in HomeDesign.allCases {
        seen.insert(design)
        #expect(design.step(1).step(-1) == design)
        design = design.step(1)
    }
    #expect(design == .briefing)
    #expect(seen == Set(HomeDesign.allCases))
    #expect(design.step(-1) == .console)
}

@MainActor @Test func a4720_onlyTheWorkspaceChevronRevealsItsConversations() throws {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.frame = NSRect(x: 0, y: 0, width: 240, height: 800)
    sidebar.hostID = "mac"
    sidebar.byOwner = true
    let rows = ["a", "b", "empty"].map {
        WorkspaceRow(id: $0, name: $0, branch: "main", status: .ready, detail: "", portBase: 0)
    }
    sidebar.sections = [OrganizationSection(id: "org", name: "One", projects: [
        ProjectSection(id: "p", name: "App", isGit: true, rows: rows),
    ])]
    sidebar.chats = ["a": [.init(id: "one", title: "Test", dot: .working)],
                     "b": [.init(id: "two", title: "Read", dot: .idle), .init(id: "three", title: "Review", dot: .idle)]]
    var selected = ""
    var opened = ""
    sidebar.onAction = { if case .select(let id) = $0 { selected = id } }
    sidebar.onChat = { opened = $0 + "/" + $1 }
    sidebar.layoutSubtreeIfNeeded()

    func arrow(_ id: String) throws -> ShellButton {
        try #require(find(sidebar, SidebarID.conversations(id)) as? ShellButton)
    }
    let workspace = try #require(sidebar.block("r:a"))
    let button = try arrow("a")
    let point = workspace.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: workspace.superview)
    #expect(workspace.hitTest(point) === button)
    #expect(!button.isAccessibilityExpanded())
    #expect(find(sidebar, SidebarID.conversations("empty")) == nil)
    workspace.performClick(nil)
    sidebar.layoutSubtreeIfNeeded()
    #expect(selected == "a" && sidebar.block("c:a/one") == nil)
    selected = ""
    try arrow("a").performClick(nil)
    sidebar.layoutSubtreeIfNeeded()
    #expect(try arrow("a").isAccessibilityExpanded())
    #expect(selected.isEmpty && opened.isEmpty && sidebar.block("c:b/two") == nil)
    try #require(sidebar.block("c:a/one")).performClick(nil)
    #expect(selected == "a" && opened == "a/one")
    try arrow("b").performClick(nil)
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("c:b/two") != nil && sidebar.block("c:b/three") != nil)
    try arrow("a").performClick(nil)
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("c:a/one") == nil && sidebar.block("c:b/two") != nil)
    sidebar.hostID = "another"
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("c:b/two") == nil)
}

@MainActor @Test func a4720_guidedSetupKeepsConnectionsOptionalAndNavigatesOneStepAtATime() throws {
    _ = NSApplication.shared
    let view = GetStartedView(guided: true)
    var actions: [GetStartedAction] = []
    view.onAction = { actions.append($0) }
    view.layoutSubtreeIfNeeded()
    #expect(find(view, "getStarted.home") != nil)
    #expect(find(view, GetStartedID.back)?.isHidden == true)
    try #require(find(view, GetStartedID.next) as? GSButton).press()
    #expect(actions == [.next])
    for step in ["machine", "tools", "project", "done"] {
        view.show(GetStartedSample.model(step))
        view.layoutSubtreeIfNeeded()
        #expect(find(view, "getStarted.home") == nil)
        let back = try #require(find(view, GetStartedID.back) as? NSButton)
        #expect(!back.isHiddenOrHasHiddenAncestor)
        back.performClick(nil)
        #expect(actions.last == .back)
    }
    #expect(find(view, GetStartedID.tourSkip) != nil)
    #expect(HomeAccess.shared.asking == nil)
}
