import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

private func a3141Row(_ host: String = "home", workspace: String = "ws") -> PhoneDrawerRow {
    var space = PhoneSample.chatWorkspace
    space.id = workspace
    space.name = "Launch"
    return PhoneDrawerRow(recordID: host, workspace: space, projectID: "repo", chats: [
        PhoneDrawerChat(id: "lead", title: "Release", state: .idle, age: "2m"),
        PhoneDrawerChat(id: "test", title: "Review tests", state: .idle, age: "2m", parentID: "lead"),
        PhoneDrawerChat(id: "links", title: "Review links", state: .idle, age: "2m", parentID: "test"),
        PhoneDrawerChat(id: "copy", title: "Review copy", state: .idle, age: "2m", parentID: "lead")
    ])
}

private func a3141Visible(_ rows: [PhoneDrawerRow], _ filter: PhoneAgentsFilter = PhoneAgentsFilter()) -> [PhoneAgentsTreeRow] {
    filter.groups(rows: rows, projects: [], page: .agents).flatMap { filter.visibleAgents($0.agents) }
}

@Test func a3141_idleFoldsAreNestedAndIsolatedAcrossHostsAndWorkspaces() throws {
    let rows = [a3141Row(), a3141Row(), a3141Row(workspace: "other"), a3141Row("office")]
    var filter = PhoneAgentsFilter()
    let groups = filter.groups(rows: rows, projects: [], page: .agents)
    #expect(groups.map(\.agentCount) == [8, 4])
    let initial = a3141Visible(rows)
    #expect(initial.count == 3 && initial.allSatisfy { $0.folded && $0.childCount == 2 })
    let lead = try #require(initial.first)
    filter.toggle(lead.id, initiallyFolded: lead.folded)
    let open = a3141Visible(rows, filter)
    #expect(open.map(\.chat.id) == ["lead", "test", "copy", "lead", "lead"])
    let test = try #require(open.first { $0.chat.id == "test" })
    #expect(test.folded && test.childCount == 1)
    filter.toggle(test.id, initiallyFolded: test.folded)
    #expect(a3141Visible(rows, filter).map(\.depth) == [0, 1, 2, 1, 0, 0])
    filter.toggle(lead.id)
    #expect(a3141Visible(rows, filter).count == 3)
    filter.toggle(lead.id)
    #expect(a3141Visible(rows, filter).count == 6)
}

@Test func a3141_searchAndFiltersRevealOnlyMatchingRows() throws {
    let rows = [a3141Row()]
    var filter = PhoneAgentsFilter(query: "review")
    #expect(a3141Visible(rows, filter).map(\.chat.id) == ["test", "links", "copy"])
    filter.query = "Links"
    let child = try #require(a3141Visible(rows, filter).first)
    #expect(child.depth == 0 && child.parent?.id == "test")
    filter.query = "  "
    #expect(a3141Visible(rows, filter).count == 1)
    filter.state = .idle
    #expect(a3141Visible(rows, filter).count == 4)
    filter.state = nil
    filter.projectID = try #require(filter.groups(rows: rows, projects: [], page: .agents).first?.id)
    #expect(a3141Visible(rows, filter).count == 4)
}

@MainActor @Test func a3141_approvalKeepsItsPathOpenUntilResolved() throws {
    var host = NeedsYouChiefSample.host
    let snapshot = phoneSnapshot()
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats + [.with {
        $0.chatID = "child"
        $0.workspaceID = "ws-1"
        $0.parentChatID = "chat-1"
        $0.state = .idle
        $0.pendingApprovals = 1
    }]
    let child = try #require(a3141Visible(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())).last)
    #expect(child.depth == 1 && child.chat.state == .needsYou)
    host.work.chats[1].pendingApprovals = 0
    #expect(a3141Visible(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())).count == 1)
}

@Test func a3141_cyclesDuplicatesAndDeepPathsStayReachable() {
    var row = a3141Row()
    row.chats[0].parentID = "links"
    row.chats.append(row.chats[0])
    #expect(a3141Visible([row]).count == 1)
    row.chats[2].state = .working
    #expect(a3141Visible([row]).map(\.chat.id) == ["lead", "test", "links", "copy"])
    row.chats = (0..<4096).map { index in
        PhoneDrawerChat(id: String(index), title: "Chat", state: .idle, age: "", parentID: String(index - 1))
    }
    row.chats[row.chats.count - 1].state = .working
    #expect(a3141Visible([row]).count == row.chats.count)
}

#if os(macOS)
@MainActor @Observable private final class A3141Source {
    var row = a3141Row()
    var selected: [String] = []
}

private struct A3141Browser: View {
    let source: A3141Source
    @State private var filter = PhoneAgentsFilter()

    var body: some View {
        let groups = filter.groups(rows: [source.row], projects: [], page: .agents)
        VStack {
            PhoneAgentsTree(items: groups.flatMap(\.agents), filter: $filter) { row, id in
                source.selected.append(row.id + "." + id)
            }
        }
    }
}

@MainActor @Test func a3141_browserRerendersThenOpensAnIdleChildOnlyAfterExpansion() async throws {
    let source = A3141Source()
    let (window, view) = PhoneSnapshot.laidOutView(of: A3141Browser(source: source), dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    func button(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "agent." + id }
    }
    #expect(button("home/ws.links") == nil)
    source.row.chats[2].state = .working
    await phoneEventually("running descendant is visible") { button("home/ws.links") != nil }
    source.row.chats[2].state = .idle
    await phoneEventually("idle again") { button("home/ws.test") == nil }
    try #require(button("fold.home/ws.lead")?.press() == true)
    await phoneEventually("first branch expanded") { button("home/ws.test") != nil }
    #expect(button("home/ws.links") == nil)
    try #require(button("fold.home/ws.test")?.press() == true)
    await phoneEventually("nested branch expanded") { button("home/ws.links") != nil }
    try #require(button("home/ws.links")?.press() == true)
    #expect(source.selected == ["home/ws.links"])
}
#endif
