import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4407Rows(_ view: NSView) -> [AnyObject] {
    view.layoutSubtreeIfNeeded()
    var stack = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    var rows: [AnyObject] = []
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "feed.changes.commit/0" { rows.append(node) }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return rows
}

@MainActor @Test func a4407_eachCheckedCommitHasOneFullRowActionForCurrentChanges() async throws {
    let appKit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = appKit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(set, with: NSNumber(value: previous), with: key) }

    let organization = BastionID.make()
    let project = BastionID.make()
    let workspace = BastionID.make()
    let state = BNHostSnapshot.with { snapshot in
        snapshot.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        snapshot.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.kind = .git
            $0.name = "Planner"; $0.settings.baseBranch = "main"; $0.createdMs = a959NowMs - 1_000
        }]
        snapshot.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.name = "Schedule"
            $0.branch = "calendar"; $0.createdMs = a959NowMs; $0.state = .ready
        }]
    }
    let reads = Shared(0)
    try await withFixApp(snapshot: state, answer: { command in
        guard case .readBranchCommits(let request) = command.body else { return nil }
        reads.change { $0 += 1 }
        return .branchCommits(.with { reply in
            reply.target = request
            reply.base = String(repeating: "a", count: 40)
            reply.head = String(repeating: "b", count: 40)
            let sha = reply.head
            reply.commits = [.with {
                $0.sha = sha; $0.committedMs = a959NowMs; $0.subject = "Adjust dates"
                $0.files = 2; $0.linesAdded = 5; $0.linesRemoved = 3
            }]
        })
    }) { app, host in
        let id = "rec-box"
        try await a35Until("the in-memory workspace") { app.hosts[id]?.work.workspaces.first?.workspaceID == workspace }
        let panel = host.controller.feed
        panel.attach(app, visibility: { _ in true })
        app.work.show(workspaceID: workspace, onHost: id)
        panel.layout = .timeline
        panel.open()
        host.rootView.layoutSubtreeIfNeeded()
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        let feed = try #require(panel.feed)
        var actions: [DrawerKind] = []
        app.review.openDrawer = { actions.append($0) }
        try await a35Until("the Feed source") { panel.commits.current?.check != nil }
        #expect(a4407Rows(view).isEmpty)
        panel.commits.current?.check?()
        try await a35Until("the checked branch") { panel.commits.current?.report != nil }
        let firstCommit = feed.including(panel.commits.current?.report).history.first(where: \.commit)
        let event = try #require(firstCommit)
        #expect(event.commitChanges(in: nil) == nil)
        for (index, layout) in WorkspaceFeed.Layout.allCases.enumerated() {
            panel.selectActivity(.checks, in: feed.key)
            try await a35Until("Code hidden") { a4407Rows(view).isEmpty }
            panel.layout = layout
            view.frame.size = NSSize(width: index.isMultiple(of: 2) ? 320 : 720, height: 980)
            panel.selectActivity(index.isMultiple(of: 2) ? .code : .all, in: feed.key)
            try await a35Until("the commit in \(layout.rawValue)") { !a4407Rows(view).isEmpty }
            let rows = a4407Rows(view)
            try #require(rows.count == 1)
            let button = try #require(rows.first)
            #expect(button.accessibilityRole?() == NSAccessibility.Role.button)
            #expect(button.accessibilityLabel?() == "Open current workspace changes, Adjust dates")
            let frame = try #require(button.accessibilityFrame?())
            #expect(frame.width > view.bounds.width / 2)
            try #require(button.accessibilityPerformPress?() == true)
            try await a35Until("one Changes action") { actions.count >= index + 1 }
            #expect(actions == Array(repeating: .changes, count: index + 1))
        }
        let old = try #require(panel.commits.current?.changes)
        app.hosts[id]?.work.workspaces[0].branch = "other"
        old()
        panel.follow()
        try await a35Until("the old branch retired") { a4407Rows(view).isEmpty }
        #expect(actions.count == WorkspaceFeed.Layout.allCases.count && reads.value == 1)
        #expect(host.controller.window?.isVisible != true)
    }
}
