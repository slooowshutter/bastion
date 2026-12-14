import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3640Mac(_ id: String) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = id
    mac.record.firstHostID = "pair-" + id
    var owner = BNOrganization()
    owner.name = "Personal"
    owner.organizationID = "personal"
    var empty = BNOrganization()
    empty.name = "Studio"
    empty.organizationID = "studio"
    mac.work.organizations = [owner, empty]
    let snapshot = phoneSnapshot(chatState: .running)
    var project = snapshot.projects[0]
    project.kind = .git
    project.organizationID = owner.organizationID
    var other = project
    other.projectID = "another"
    other.organizationID = empty.organizationID
    mac.work.projects = [project, other]
    mac.work.workspaces = snapshot.workspaces
    mac.work.chats = snapshot.chats
    return mac
}

@MainActor private func a3640Home(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    home.projects = PhoneRoot.dashboardProjects(hosts)
    home.organizations = PhoneHomeOrganizations(hosts, rows: rows)
    return home
}

@MainActor @Test func a3640_sameNamesDistinctMacsOwnerAndRepositoryFiltersKeepTheirScope() throws {
    let home = a3640Home([a3640Mac("first"), a3640Mac("second")])
    let catalog = home.organizations
    let first = try #require(catalog.choices.first)
    let empty = try #require(catalog.choices.first { $0.name == "Studio" })
    var filter = PhoneAgentsFilter()
    func groups() -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: home.rows, projects: home.projects, page: .agents, organizations: catalog)
    }
    #expect(groups().count == 2 && filter.repositories(in: home).count == 4)
    filter.chooseOwner(first.id)
    #expect(filter.repositories(in: home).map(\.id) == ["first/proj-1"])
    let project = try #require(groups().first?.project)
    let key = try #require(groups().first?.agents.first?.id)
    #expect(filter.summary(groups(), selected: first, stale: false) == "Personal · Home Mac (1) · 1 agent in 1 workspace")
    let second = try #require(home.projects.first { $0.recordID == "second" })
    filter.chooseRepository(catalog.repository(second))
    #expect(filter.projectID == nil)
    filter.chooseRepository(catalog.repository(project))
    #expect(groups().map(\.id) == [project.id] && filter.organization == first.id)
    filter.chooseRepository(nil)
    #expect(filter.organization == first.id && filter.projectID == nil)
    filter.state = .idle
    #expect(groups().isEmpty && filter.emptyAgents(selected: first, stale: false) == "No matching agents")
    filter.state = .working
    filter.query = "tie-break"
    filter.toggle(key)
    #expect(groups().map(\.id) == [project.id] && filter.folded[key] == true)
    filter.chooseOwner(empty.id)
    #expect(filter.state == .working && filter.query == "tie-break" && filter.folded.isEmpty)
    #expect(groups().isEmpty && filter.emptyAgents(selected: empty, stale: false) == "No matching agents")
    filter.state = nil
    filter.query = ""
    #expect(filter.emptyAgents(selected: empty, stale: false) == "No agents in Studio")
    filter.chooseOwner(nil)
    #expect(groups().count == 2)
}

@MainActor @Test func a3640_replacedMovedAndRemovedProjectsDoNotRetargetAndOfflineIsLastKnown() throws {
    var mac = a3640Mac("first")
    let initial = a3640Home([mac])
    let choice = try #require(initial.organizations.choices.first)
    var filter = PhoneAgentsFilter(organization: choice.id)
    let project = try #require(filter.repositories(in: initial).first)
    func groups(_ home: PhoneHomeValues) -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: home.rows, projects: home.projects, page: .agents, organizations: home.organizations)
    }
    mac.record.firstHostID = "different"
    let replaced = a3640Home([mac])
    #expect(groups(replaced).isEmpty && filter.repositories(in: replaced).isEmpty)
    #expect(filter.emptyAgents(selected: nil, stale: false) == "Organization unavailable")
    filter.chooseOwner(nil)
    filter.chooseRepository(initial.organizations.repository(project))
    #expect(groups(replaced).isEmpty && groups(initial).count == 1)
    mac = a3640Mac("first")
    mac.work.projects[0].organizationID = "studio"
    #expect(groups(a3640Home([mac])).isEmpty)
    mac = a3640Mac("first")
    mac.work.projects[0].createdMs += 1
    #expect(groups(a3640Home([mac])).isEmpty)
    mac.work.projects.removeFirst()
    #expect(groups(a3640Home([mac])).isEmpty)
    mac = a3640Mac("first")
    mac.state = .disconnected
    mac.row = .unreachable
    let offline = a3640Home([mac])
    let old = try #require(offline.organizations.choices.first)
    #expect(!old.online && groups(offline).count == 1)
    filter.chooseOwner(old.id)
    #expect(filter.summary(groups(offline), selected: old, stale: false).contains("Last known"))
    let empty = try #require(offline.organizations.choices.last)
    filter.chooseOwner(empty.id)
    #expect(filter.emptyAgents(selected: empty, stale: false) == "No last known agents in Studio")
    filter.chooseOwner(nil)
    #expect(filter.emptyAgents(selected: nil, stale: true) == "No last known agents")
}

@MainActor @Test func a3640_rowTapRechecksIdentityEvenWhenTwoAgentsShareAName() throws {
    var mac = a3640Mac("first")
    var reviewer = BNAgent()
    reviewer.agentID = "review-1"
    reviewer.name = "Review"
    var replacement = reviewer
    replacement.agentID = "review-2"
    mac.work.agents = [reviewer, replacement]
    mac.work.chats[0].agent = reviewer.agentID
    let row = try #require(a3640Home([mac]).rows.first)
    let chat = try #require(row.chats.first)
    #expect(chat.agent == "Review" && PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac, mac]))
    mac.work.agents.append(reviewer)
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    mac.work.agents.removeLast()
    mac.work.chats[0].agent = replacement.agentID
    #expect(a3640Home([mac]).rows.first?.chats.first?.agent == chat.agent)
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    mac.work.chats[0].agent = reviewer.agentID
    mac.work.chats[0].parentChatID = "other"
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    mac.work.chats[0].parentChatID = ""
    mac.work.chats[0].createdMs += 1
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    mac.work.chats[0].createdMs = chat.createdMs
    mac.work.chats.append(mac.work.chats[0])
    #expect(!PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [mac]))
    mac.work.workspaces[0].createdMs += 1
    #expect(!PhoneRoot.canOpenAgent(row, chatID: nil, in: [mac]))
}

#if os(macOS)
import AppKit

@MainActor @Test func a3640_accessiblePickerInAgentsKeepsCountsAtLargestType() throws {
    let home = a3640Home([a3640Mac("first")])
    var filter = PhoneAgentsFilter()
    let groups = filter.groups(rows: home.rows, projects: home.projects, page: .agents, organizations: home.organizations)
    let summary = filter.summary(groups, selected: nil, stale: false)
    let picker = PhoneHomeOrganizationPicker(
        choices: home.organizations.choices, selection: Binding(get: { filter.organization }, set: { filter.chooseOwner($0) }),
        agents: summary)
    let (window, view) = PhoneSnapshot.laidOutView(
        of: picker.frame(width: 284, height: 480), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let button = try #require(nodes.first { $0.id == "projects.organization.0" })
    #expect(button.object.accessibilityLabel?()?.contains("Home Mac") == true)
    #expect(button.press())
    #expect(filter.organization == home.organizations.choices.first?.id)
    #expect(nodes.contains { $0.id == "agents.summary" })
    #expect(!nodes.contains { $0.id == "projects.organization.summary" })
}
#endif
