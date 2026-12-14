import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3866Projects() -> PhoneHomeValues {
    var mac = NeedsYouChiefSample.host
    mac.record.firstHostID = "office"
    mac.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .running)
    mac.work.organizations = [.with { $0.organizationID = "studio"; $0.name = "Studio" }]
    var repo = snapshot.projects[0]
    repo.kind = .git
    repo.organizationID = "studio"
    repo.originURL = "git@github.com:studio/notes.git"
    var other = repo
    other.projectID = "other"
    other.name = "Calendar"
    other.originURL = "git@github.com:studio/calendar.git"
    mac.work.projects = [repo, other]
    mac.work.workspaces = snapshot.workspaces
    mac.work.chats = snapshot.chats
    let rows = PhoneRoot.drawerRows(hosts: [mac], facts: [:], now: Date())
    let machine = PhoneMachineRow(recordID: mac.id, machine: PhoneRoot.machine(of: mac.record),
                                  address: PairingAddress.text(of: mac.record.endpoint), link: PhoneMachineRow.link(of: mac))
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [machine])
    home.projects = PhoneRoot.dashboardProjects([mac])
    home.organizations = PhoneHomeOrganizations([mac], rows: rows)
    return home
}

@MainActor @Test func a3866_searchRetainsTheSelectedOrganizationAndAgentsDestination() throws {
    let home = a3866Projects()
    let owner = try #require(home.organizations.choices.first?.id)
    var filter = PhoneAgentsFilter(organization: owner)
    func groups() -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
    }
    #expect(groups().count == 2)
    filter.query = "studio/notes"
    let results = groups()
    let result = try #require(results.first)
    #expect(results.count == 1 && result.agentCount > 0)
    var agents = PhoneAgentsFilter(organization: filter.organization)
    agents.chooseRepository(home.organizations.repository(result.project))
    #expect(agents.organization == owner && agents.repository?.id == result.id)
    filter.query = ""
    #expect(groups().count == 2 && filter.organization == owner)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3866_searchLeavesScopeChoicesAndDashboardActionsAboveTheMatches() throws {
    let home = a3866Projects()
    let owner = try #require(home.organizations.choices.first?.id)
    func identifiers(_ searching: Bool) -> Set<String> {
        var filter = PhoneAgentsFilter(organization: owner)
        filter.query = searching ? "studio/notes" : ""
        let results = filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
        let dashboard = PhoneProjectDashboard(home: home, matches: results, owner: owner)
        let page = VStack {
            PhoneHomeOrganizationPicker(choices: home.organizations.choices, selection: .constant(owner), searchingProjects: searching)
            PhoneProjectDashboardTiles(data: dashboard, drill: .constant(nil), now: Date(), searchingProjects: searching)
        }
        let (window, root) = PhoneSnapshot.laidOutView(of: page.frame(width: 320), dynamicTypeSize: .large)
        defer { window.orderOut(nil) }
        return Set(a3012Nodes(root).compactMap(\.id))
    }
    let searching = identifiers(true)
    #expect(searching.contains("projects.all") && searching.contains("projects.organization.0"))
    #expect(searching.contains("projects.dashboard.count.all"))
    #expect(!searching.contains("projects.organization.summary") && !searching.contains("projects.dashboard.gallery"))
    let restored = identifiers(false)
    #expect(restored.contains("projects.organization.summary") && restored.contains("projects.dashboard.gallery"))
}
#endif
