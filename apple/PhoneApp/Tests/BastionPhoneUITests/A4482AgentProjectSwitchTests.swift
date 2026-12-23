import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4482Mac(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.firstHostID = "paired-" + id
    host.work = WorkState()
    host.work.organizations = [.with { $0.name = "Studio"; $0.organizationID = "studio"; $0.createdMs = 1 }]
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "studio"
    snapshot.projects[0].createdMs = 2
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    return host
}

@MainActor private func a4482Home(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    home.projects = PhoneRoot.dashboardProjects(hosts)
    home.organizations = PhoneHomeOrganizations(hosts, rows: rows)
    return home
}

@MainActor @Test func a4482_switchPreservesTheExactProjectAndClearsOnlyTransientFilters() throws {
    let home = a4482Home([a4482Mac("one"), a4482Mac("two")])
    let project = try #require(home.projects.first { $0.recordID == "two" })
    let choice = home.organizations.repository(project)
    var filter = PhoneAgentsFilter()
    func groups(_ page: PhoneAgentsPage) -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: home.rows, projects: home.projects, page: page, organizations: home.organizations)
    }
    filter.chooseRepository(choice)
    let id = try #require(groups(.agents).first?.agents.first?.id)
    filter.query = "no match"
    filter.state = .failed
    filter.toggle(id)
    #expect(groups(.agents).isEmpty)
    #expect(filter.emptyAgents(selected: nil, stale: false, home: home) == "No matching agents")
    filter = filter.switchedPage()
    #expect(filter.query.isEmpty && filter.state == nil && filter.folded.isEmpty)
    #expect(groups(.projects).map(\.id) == [project.id])
    filter.query = "no match"
    #expect(groups(.projects).isEmpty)
    filter = filter.switchedPage()
    let agents = groups(.agents)
    #expect(agents.map(\.id) == [project.id])
    #expect(filter.summary(agents, selected: nil, stale: false, home: home) == "bastion · Home Mac (2) · 1 agent in 1 workspace")
    #expect(PhoneAgentFilters(home: home, filter: .constant(filter)).scope == "bastion · Home Mac (2)")
    filter.chooseOwner(nil)
    #expect(filter.switchedPage().repository == nil && groups(.agents).count == 2)
    filter.chooseOwner(choice.owner)
    filter.chooseRepository(choice)
    filter = filter.switchedPage()
    #expect(filter.organization == choice.owner && filter.repository == choice)
    filter.chooseRepository(nil)
    #expect(filter.switchedPage().organization == choice.owner && filter.switchedPage().repository == nil)
}

@MainActor @Test func a4482_anIDAloneCannotCarryAProjectIntoAnotherView() throws {
    var host = a4482Mac("one")
    host.work.projects[0].createdMs = 0
    let home = a4482Home([host])
    let project = try #require(home.projects.first)
    let owner = try #require(home.organizations.choices.first)
    var filter = PhoneAgentsFilter(organization: owner.id)
    filter.chooseRepository(home.organizations.repository(project))
    #expect(filter.repository != nil)
    let next = filter.switchedPage()
    #expect(next.organization == owner.id && next.repository == nil && next.projectID == nil)
    filter.projectID = "unverified"
    #expect(filter.switchedPage().projectID == nil)
}

@MainActor @Test func a4482_offlineEmptyAndReplacedProjectsDoNotDriftToTheOtherMac() throws {
    var host = a4482Mac("one")
    host.work.chats = []
    let other = a4482Mac("two")
    let initial = a4482Home([host, other])
    let project = try #require(initial.projects.first { $0.recordID == host.id })
    var filter = PhoneAgentsFilter()
    filter.chooseRepository(initial.organizations.repository(project))
    filter = filter.switchedPage()
    #expect(filter.summary([], selected: nil, stale: false, home: initial) == "bastion · Home Mac (1) · 0 agents in 0 workspaces")
    #expect(filter.emptyAgents(selected: nil, stale: false, home: initial) == "No agents in bastion")
    host.state = .disconnected
    host.row = .unreachable
    let offline = a4482Home([host, other])
    #expect(filter.switchedPage().selectedProject(in: offline)?.id == project.id)
    #expect(filter.summary([], selected: nil, stale: false, home: offline).hasPrefix("Last known · bastion · Home Mac (1)"))
    #expect(filter.emptyAgents(selected: nil, stale: false, home: offline) == "No last known agents in bastion")

    var paired = a4482Mac("one")
    paired.record.firstHostID = "different"
    var replaced = a4482Mac("one")
    replaced.work.projects[0].createdMs += 1
    var moved = a4482Mac("one")
    moved.work.organizations[0].createdMs += 1
    for hosts in [[paired, other], [replaced, other], [moved, other], [other]] {
        let current = a4482Home(hosts)
        for page in PhoneAgentsPage.allCases {
            filter = filter.switchedPage()
            #expect(filter.selectedProject(in: current) == nil)
            #expect(filter.summary([], selected: nil, stale: false, home: current) == "Project unavailable")
            let groups = filter.groups(rows: current.rows, projects: current.projects, page: page, organizations: current.organizations)
            #expect(groups.isEmpty)
        }
    }
}
