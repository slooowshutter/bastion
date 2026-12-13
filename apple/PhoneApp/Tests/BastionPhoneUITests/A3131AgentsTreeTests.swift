import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

private func a3131Chat(_ id: String, _ title: String, parent: String = "", state: PhoneAgentState = .working) -> PhoneDrawerChat {
    PhoneDrawerChat(id: id, title: title, state: state, age: "2m", agent: "Codex", parentID: parent)
}

private func a3131Row(_ host: String = "home", project: String = "repo") -> PhoneDrawerRow {
    var space = PhoneSample.chatWorkspace
    space.id = "ws"
    space.name = "Launch page"
    return PhoneDrawerRow(
        recordID: host, workspace: space, projectID: project, chats: [
            a3131Chat("copy", "Review the copy", parent: "lead"),
            a3131Chat("lead", "Prepare the release", state: .idle),
            a3131Chat("links", "Check all links", parent: "copy", state: .needsYou),
            a3131Chat("mobile", "Check the mobile layout", parent: "lead")
        ])
}

@Test func a3131_foldNestedAgentsWithoutChangingCountsAndRevealMatches() throws {
    let row = a3131Row()
    var filter = PhoneAgentsFilter()
    func group() throws -> PhoneAgentsFilter.Group {
        try #require(filter.groups(rows: [row], projects: [], page: .agents).first)
    }
    let tree = try group().agents
    #expect(tree.map(\.chat.id) == ["lead", "copy", "links", "mobile"])
    #expect(tree.map(\.depth) == [0, 1, 2, 1])
    #expect(tree.map(\.childCount) == [2, 1, 0, 0])
    let lead = try #require(tree.first)
    let copy = try #require(tree.first { $0.chat.id == "copy" })
    filter.toggle(copy.id)
    filter.toggle(lead.id)
    let closed = try group()
    #expect(closed.agents.map(\.chat.id) == ["lead"] && closed.agents.first?.folded == true)
    #expect(closed.agentCount == 4)
    filter.toggle(lead.id)
    #expect(try group().agents.map(\.chat.id) == ["lead", "copy", "mobile"])
    filter.query = "Launch page"
    #expect(try group().agents.count == 4)
    filter.toggle(lead.id)
    filter.state = .needsYou
    let found = try group()
    #expect(found.agentCount == 1 && found.agents.first?.depth == 0)
    #expect(found.agents.first?.parent?.title == "Review the copy")
    filter.query = "links"
    #expect(try group().agents.map(\.chat.id) == ["links"])
}

@Test func a3131_duplicatesAreCountedOnceAndFoldsStayWithOneMacProjectAndWorkspace() throws {
    var row = a3131Row()
    let project = PhoneProject(recordID: row.recordID, projectID: row.projectID, name: "IDE", machine: .home)
    let duplicate = row
    row.chats = row.chats + row.chats
    row.chats.removeAll { $0.id == "links" }
    var second = a3131Row()
    second.workspace.id = "ws2"
    let rows = [row, duplicate, second, a3131Row("work"), a3131Row(project: "other")]
    var filter = PhoneAgentsFilter()
    let projects = filter.groups(rows: rows, projects: [project, project], page: .projects)
    #expect(projects.map(\.agentCount) == [8, 4, 4])
    #expect(projects.first?.rows.count == 2)
    let all = filter.groups(rows: rows, projects: [], page: .agents).flatMap(\.agents)
    #expect(all.count == 16 && Set(all.map(\.id)).count == 16)
    let lead = try #require(all.first)
    filter.toggle(lead.id)
    let after = filter.groups(rows: rows, projects: [], page: .agents)
    #expect(after.map { $0.agents.count } == [5, 4, 4])
    #expect(after.flatMap(\.agents).filter(\.folded).map(\.id) == [lead.id])
    filter.projectID = project.id
    #expect(filter.groups(rows: rows, projects: [], page: .agents).first?.agents.count == 8)
}

@Test func a3131_cyclesAndMissingParentsStayReachableWithoutFalseLinks() throws {
    var row = a3131Row()
    row.chats = [
        a3131Chat("child", "Child", parent: "a"), a3131Chat("a", "One", parent: "b"),
        a3131Chat("b", "Two", parent: "c"), a3131Chat("c", "Three", parent: "a"),
        a3131Chat("self", "Self", parent: "self"), a3131Chat("lost", "Lost", parent: "lead")
    ]
    let rows = [a3131Row("other"), a3131Row(project: "other"), row]
    let tree = try #require(PhoneAgentsFilter().groups(rows: rows, projects: [], page: .agents).last).agents
    #expect(Set(tree.map(\.chat.id)) == Set(row.chats.map(\.id)) && tree.count == row.chats.count)
    #expect(tree.filter { $0.depth == 0 }.map(\.chat.id) == ["a", "self", "lost"])
    #expect(tree.first { $0.chat.id == "child" }?.parent?.title == "One")
    for root in tree where root.depth == 0 { #expect(root.parent == nil) }
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    for chat in row.chats where chat.id == "lost" || chat.id == "self" {
        #expect(home.parentTitle(of: chat, in: row) == nil)
    }
}

@MainActor
@Test func a3131_parentAndChildOpenOnlyInTheCurrentProjectAndNeverChief() throws {
    var host = NeedsYouChiefSample.host
    host.work.chief = ChiefState()
    let snapshot = phoneSnapshot()
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats + [.with { $0.workspaceID = "ws-1"; $0.chatID = "child"; $0.parentChatID = "chat-1" }]
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    let tree = PhoneAgentsFilter().groups(rows: rows, projects: [], page: .agents).flatMap(\.agents)
    let child = try #require(tree.first { $0.chat.id == "child" })
    let parent = try #require(child.parent)
    #expect(PhoneRoot.canOpenAgent(child.workspace, chatID: parent.id, in: [host]))
    #expect(PhoneRoot.canOpenAgent(child.workspace, chatID: child.chat.id, in: [host]))
    host.work.workspaces[0].projectID = "different"
    #expect(!PhoneRoot.canOpenAgent(child.workspace, chatID: child.chat.id, in: [host]))
    host.work.workspaces = snapshot.workspaces
    host.work.projects[0].chief = true
    #expect(!PhoneRoot.canOpenAgent(child.workspace, chatID: parent.id, in: [host]))
    #expect(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).isEmpty)
    #expect(PhoneRoot.dashboardProjects([host]).isEmpty)
}

#if os(macOS)
import AppKit

private struct A3131Sample: View {
    let row: PhoneDrawerRow
    let open: @MainActor (PhoneDrawerRow, String) -> Void
    @State private var filter = PhoneAgentsFilter()

    var body: some View {
        let groups = filter.groups(rows: [row], projects: [], page: .agents)
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                PhoneAgentsTree(items: groups.flatMap(\.agents), filter: $filter, open: open)
            }
            .padding(PhoneTheme.Metric.side)
        }
        .background(PhoneTheme.Color.surface)
    }
}

@MainActor
@Test func a3131_agentParentAndFoldAreSeparateButtonsAtBothTextSizes() async throws {
    let row = a3131Row()
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var selected: [String] = []
        let screen = A3131Sample(row: row) { source, chatID in
            selected.append(source.id + "." + chatID)
        }
        .frame(width: size == .large ? PhoneSnapshot.points.width : 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        func button(_ id: String) -> A3012Node? {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).first { $0.id == "agent." + id }
        }
        if let folder = ProcessInfo.processInfo.environment["A3131_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            try png.write(to: path.appendingPathComponent(size == .large ? "normal.png" : "large.png"))
        }
        try #require(button("home/ws.copy") != nil)
        try #require(button("fold.home/ws.lead")?.press() == true)
        await phoneEventually("child folded") { button("home/ws.copy") == nil }
        #expect(selected.isEmpty)
        try #require(button("fold.home/ws.lead")?.press() == true)
        await phoneEventually("child expanded") { button("home/ws.copy") != nil }
        try #require(button("parent.home/ws.copy")?.press() == true)
        try #require(button("home/ws.copy")?.press() == true)
        #expect(selected == ["home/ws.lead", "home/ws.copy"])
    }
}
#endif
