import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a3935Home(pairing: String = "current", created: UInt64 = 1) -> PhoneHomeValues {
    var mac = NeedsYouChiefSample.host
    mac.record.firstHostID = pairing
    mac.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .running)
    var studio = BNOrganization()
    studio.name = "Studio"
    studio.organizationID = "studio"
    mac.work.organizations = [studio]
    var project = snapshot.projects[0]
    project.kind = .git
    project.organizationID = studio.organizationID
    project.createdMs = created
    mac.work.projects = [project]
    mac.work.workspaces = snapshot.workspaces
    mac.work.chats = snapshot.chats
    let rows = PhoneRoot.drawerRows(hosts: [mac], facts: [:], now: Date())
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    home.projects = PhoneRoot.dashboardProjects([mac])
    home.organizations = PhoneHomeOrganizations([mac], rows: rows)
    return home
}

@MainActor @Test func a3935_searchPreservesOwnerProjectAndStateWithoutRetargeting() throws {
    let home = a3935Home()
    let owner = try #require(home.organizations.choices.first)
    let project = try #require(home.projects.first)
    var filter = PhoneAgentsFilter(organization: owner.id)
    filter.chooseRepository(home.organizations.repository(project))
    filter.state = .working
    func hits(_ values: PhoneHomeValues) -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: values.rows, projects: values.projects, page: .agents, organizations: values.organizations)
    }
    let initial = try #require(hits(home).first?.agents.first?.id)
    filter.query = "tie-break"
    let label = PhoneAgentFilters(home: home, filter: .constant(filter)).scope
    #expect(label.contains(owner.name) && label.contains(owner.machine))
    #expect(label.contains(project.name) && label.contains(PhoneAgentState.working.spoken))
    #expect(hits(home).first?.agents.first?.id == initial)
    let other = a3935Home(pairing: "replaced")
    let moved = a3935Home(created: 2)
    #expect(hits(other).isEmpty && hits(moved).isEmpty)
    #expect(PhoneAgentFilters(home: other, filter: .constant(filter)).scope.contains("Organization unavailable"))
    #expect(PhoneAgentFilters(home: moved, filter: .constant(filter)).scope.contains("Project unavailable"))
    filter.state = .idle
    #expect(hits(home).isEmpty)
    #expect(filter.emptyAgents(selected: owner, stale: false) == "No matching agents")
    filter.state = .working
    filter.query = ""
    #expect(filter.organization == owner.id)
    #expect(filter.repository == home.organizations.repository(project))
    #expect(hits(home).first?.agents.first?.id == initial)
}

#if os(macOS)
@MainActor @Test func a3935_searchUsesOneAccessibleRowAndClearingRestoresBothPickers() {
    let home = a3935Home()
    for type in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        func ids(_ query: String) -> Set<String> {
            var filter = PhoneAgentsFilter()
            filter.query = query
            let row = PhoneAgentFilters(home: home, filter: .constant(filter)).frame(width: 320)
            let (window, root) = PhoneSnapshot.laidOutView(of: row, dynamicTypeSize: type)
            defer { window.orderOut(nil) }
            return Set(a3012Nodes(root).compactMap(\.id))
        }
        let searching = ids("tie-break")
        #expect(searching.contains("agents.filters"))
        let ordinary = ids("")
        #expect(!ordinary.contains("agents.filters"))
        #expect(ordinary.contains("agents.project") && ordinary.contains("agents.state"))
    }
}
#endif
