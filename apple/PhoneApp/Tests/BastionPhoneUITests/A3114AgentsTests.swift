import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3114Host(_ name: String = "Home") -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = name
    host.record.name = name
    let snapshot = phoneSnapshot(chatState: .running)
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    var child = BNChat()
    child.workspaceID = "ws-1"
    child.chatID = "child"
    child.parentChatID = "chat-1"
    child.title = "Résumé review"
    child.state = .running
    host.work.chats.append(child)
    return host
}

@MainActor @Test func a3114_filtersByHostProjectStateAndQueryAndFindsHiddenParent() throws {
    let a = a3114Host()
    var b = a3114Host("Work")
    b.work.chats[0].title = "Home must not see this"
    b.work.chats[1].state = .idle
    let rows = PhoneRoot.drawerRows(hosts: [b, a], facts: [:], now: Date())
    let projects = PhoneRoot.dashboardProjects([b, a])
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    #expect(home.summary == "3 agents are working.")
    let id = try #require(projects.first { $0.recordID == a.id }?.id)
    var filter = PhoneAgentsFilter(projectID: id, state: .working, query: " resume ")
    let groups = filter.groups(rows: rows, projects: projects, page: .agents)
    #expect(groups.count == 1 && groups.first?.agentCount == 1)
    let row = try #require(groups.first?.rows.first)
    let child = try #require(row.chats.first)
    #expect(row.recordID == a.id && child.id == "child")
    #expect(home.parentTitle(of: child, in: row) == "Tie-break rule")
    filter.state = .idle
    #expect(filter.groups(rows: rows, projects: projects, page: .agents).isEmpty)
    filter.projectID = nil
    #expect(filter.groups(rows: rows, projects: projects, page: .agents).first?.project.recordID == b.id)
    filter.state = nil
    for query in ["Work", "bastion", "Standings", "bern/", child.agent] {
        filter.query = query
        #expect(!filter.groups(rows: rows, projects: projects, page: .agents).isEmpty)
    }
}

@MainActor @Test func a3114_checkAgainAtTapAfterRemovalMoveArchiveOrReplacementHost() throws {
    var a = a3114Host()
    let b = a3114Host("Work")
    let row = try #require(PhoneRoot.drawerRows(hosts: [a], facts: [:], now: Date()).first)
    #expect(PhoneRoot.canOpenAgent(row, chatID: "child", in: [a, b]))
    #expect(!PhoneRoot.canOpenAgent(row, chatID: "child", in: [b]))
    a.work.chats[1].workspaceID = "moved"
    #expect(!PhoneRoot.canOpenAgent(row, chatID: "child", in: [a, b]))
    a.work.chats.removeAll()
    #expect(!PhoneRoot.canOpenAgent(row, chatID: "chat-1", in: [a, b]))
    #expect(PhoneRoot.canOpenAgent(row, chatID: nil, in: [a, b]))
    a.work.workspaces[0].state = .archived
    #expect(!PhoneRoot.canOpenAgent(row, chatID: nil, in: [a, b]))
}

@MainActor @Test func a3114_projectsKeepEmptyFoldersAndUnassignedWorkButHideChief() throws {
    var host = a3114Host()
    let row = try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
    host.work.chief = ChiefState()
    host.work.projects[0].chief = true
    #expect(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).isEmpty)
    #expect(!PhoneRoot.canOpenAgent(row, chatID: "child", in: [host]))
    #expect(PhoneRoot.dashboardProjects([host]).isEmpty)
    host.work.projects[0].chief = false
    host.work.projects[0].kind = .folder
    host.work.projects[0].projectID = "new-folder"
    let projects = PhoneRoot.dashboardProjects([host])
    let groups = PhoneAgentsFilter().groups(rows: [row], projects: projects, page: .projects)
    #expect(groups.map(\.agentCount) == [0, 2])
    #expect(groups.first?.project.projectID == "new-folder")
    #expect(groups.last?.rows.first?.id == row.id)
    #expect(PhoneAgentsFilter(query: "missing").groups(rows: [row], projects: projects, page: .projects).isEmpty)
}
