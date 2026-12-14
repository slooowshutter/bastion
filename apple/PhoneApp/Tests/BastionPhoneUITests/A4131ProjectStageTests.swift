import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit

@MainActor @Test func a4131_projectRowsKeepAgeAndStageThroughReviewAndPendingChecks() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    var host = try #require(setup.model.hosts.first)
    host.work.chats[0].state = .idle
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].kind = .git
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = "git@github.com:team/board.git"
    let url = "https://github.com/team/board/pull/42"
    let workspace = host.work.workspaces[0].workspaceID
    var progress = BNWorkspaceProgress()
    progress.workspaceID = workspace
    progress.stage = .inReview
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = url },
        .with { $0.id = "ci"; $0.state = .done; $0.who = .github; $0.url = url },
        .with { $0.id = "merge"; $0.state = .notDone; $0.url = url },
    ]
    host.work.progress[workspace] = progress
    let now = Date(timeIntervalSince1970: 3600)
    let values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: [host], facts: [:], now: now),
        place: .workspace(recordID: host.id, workspaceID: workspace, chatID: host.work.chats[0].chatID),
        groupHosts: PhoneDrawerGroups.live(setup.model))
    let project = try #require(PhoneRailProject.list(values, hosts: [host]).first)
    let row = try #require(values.rows.first)
    let width: CGFloat = 320 - PhoneTheme.Metric.tap - PhoneTheme.Rail.width
    var opened: [String] = []
    let actions = PhoneDrawerActions(openWorkspace: { row, _ in opened.append(row.id) })
    func panel(_ contents: PhoneDrawerValues, project: PhoneRailProject?) -> some View {
        PhoneDrawer(values: contents, actions: actions, project: project)
            .frame(width: project == nil ? PhoneTheme.Drawer.width : width)
    }

    func check(_ contents: PhoneDrawerValues, project: PhoneRailProject?, stage: Bool, action: Bool, pending: Bool = false) throws {
        let size = project == nil ? DynamicTypeSize.large : PhoneTheme.largestTextSize
        let (window, view) = PhoneSnapshot.laidOutView(of: panel(contents, project: project), dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        let link = try #require(nodes.first { $0.id == "drawer.workspace." + host.id + "." + workspace })
        let label = try #require(link.object.accessibilityLabel?() ?? nil)
        #expect(label.contains(row.workspace.age))
        #expect(label.contains("In review") == stage)
        #expect(label.contains("Checks pending") == pending)
        let button = nodes.first { $0.id == "drawer.stageAction." + row.id }
        #expect((button != nil) == action)
        if let button {
            #expect(button.object.accessibilityLabel?()?.contains("PR #42") == true)
            let frame = try #require(button.object.accessibilityFrame?())
            let title = try #require(link.object.accessibilityFrame?())
            #expect(frame.width > 0 && title.width > 0 && frame.union(title).width <= width)
            #expect(!frame.intersects(title))
        }
        #expect(link.press())
    }

    try check(values, project: nil, stage: false, action: false)
    try check(values, project: project, stage: true, action: true)
    var older = values
    older.rows[0].workspace.ageSeconds += 3600
    let image = try PhoneSnapshot.png(drawing: panel(values, project: project), dynamicTypeSize: PhoneTheme.largestTextSize)
    #expect(try image != PhoneSnapshot.png(drawing: panel(older, project: project), dynamicTypeSize: PhoneTheme.largestTextSize))

    host.work.progress[workspace]?.left[1].state = .notDone
    var changed = values
    changed.rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: now)
    try check(changed, project: project, stage: true, action: true, pending: true)
    changed.rows[0].workspace.state = .working
    try check(changed, project: project, stage: true, action: false)
    changed = values
    changed.groupHosts = [PhoneDrawerGroups(host, machine: "Home", connection: nil)]
    try check(changed, project: project, stage: false, action: false)
    #expect(opened == Array(repeating: row.id, count: 5))
}
#endif
