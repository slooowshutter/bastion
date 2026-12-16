import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a4342_countEachChatOnceBeforeStateAndFoldingWithEffectiveFailures() throws {
    let lead = PhoneDrawerChat(id: "lead", title: "Main", state: .idle, age: "")
    var failed = PhoneDrawerChat(id: "child", title: "Review", state: .unread, age: "", parentID: lead.id)
    failed.outcome = .with { $0.status = .failed }
    var setAside = failed
    setAside.id = "seen"
    setAside.failureSetAside = true
    let row = PhoneDrawerRow(recordID: "mac", workspace: PhoneSample.chatWorkspace, projectID: "app",
                            chats: [lead, failed, setAside], fromSyncedHost: true)
    var duplicate = row
    duplicate.chats.append(PhoneDrawerChat(id: "busy", title: "Working", state: .working, age: "", parentID: lead.id))
    var filter = PhoneAgentsFilter()
    func results() -> (groups: [PhoneAgentsFilter.Group], counts: PhoneAgentsFilter.StateCounts) {
        filter.results(rows: [row, duplicate], projects: [], page: .agents, organizations: .init(), models: [:])
    }
    let root = try #require(results().groups.first?.agents.first)
    filter.toggle(root.id)
    let folded = results()
    #expect(folded.groups.first?.agents.map(\.chat.id) == [lead.id])
    #expect(folded.counts.label(nil) == "All · 4")
    #expect(folded.counts.states == [.failed: 1, .idle: 1, .unread: 1, .working: 1])
    for state in PhoneAgentState.allCases {
        filter.state = state
        let hits = results()
        let count = state == .needsYou ? 0 : 1
        #expect(hits.counts.states == folded.counts.states)
        #expect(hits.counts.label(state) == "\(state.spoken) · \(count)")
        #expect(hits.groups.flatMap(\.agents).count == count)
    }
    filter.query = "review"
    filter.state = .failed
    let matching = results()
    #expect(matching.counts.label(nil) == "All · 2")
    #expect(matching.groups.first?.agents.map(\.chat.id) == [failed.id])
    #expect(matching.groups.first?.agents.first?.parent?.id == lead.id)
}

@MainActor private func a4342Mac(_ id: String) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = id
    mac.record.firstHostID = "paired-" + id
    mac.work = WorkState()
    mac.work.organizations = [.with { $0.name = "Studio"; $0.organizationID = "team" }]
    for key in ["app", "review", "chief"] {
        let data = phoneSnapshot(workspace: key, chat: key, chatState: .running)
        var project = data.projects[0]
        project.kind = .git
        project.projectID = key
        project.organizationID = "team"
        project.chief = key == "chief"
        var space = data.workspaces[0]
        space.projectID = key
        var chat = data.chats[0]
        if key == "review" { chat.pendingApprovals = 1 }
        mac.work.projects.append(project)
        mac.work.workspaces.append(space)
        mac.work.chats.append(chat)
    }
    return mac
}

@MainActor @Test func a4342_exactOwnerAndRepositoryScopeSearchAndLastKnownCountsWithoutChief() throws {
    var live = a4342Mac("first")
    var offline = a4342Mac("second")
    offline.state = .disconnected
    offline.row = .unreachable
    let hosts = [live, offline]
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let catalog = PhoneHomeOrganizations(hosts, rows: rows)
    let projects = PhoneRoot.dashboardProjects(hosts)
    let key = PhoneAgentsTreeRow.ID(recordID: live.id, projectID: "app", workspaceID: "app", chatID: "app")
    var filter = PhoneAgentsFilter()
    func counts(_ owners: PhoneHomeOrganizations) -> PhoneAgentsFilter.StateCounts {
        filter.results(rows: rows, projects: projects, page: .agents, organizations: owners, models: [key: "Falcon"]).counts
    }
    #expect(counts(catalog).label(nil) == "All · 4 · Last known")
    #expect(counts(catalog).label(.needsYou) == "Needs you · 2 · Last known")
    filter.state = .idle
    filter.query = " falcon "
    #expect(counts(catalog).label(nil) == "All · 1")
    #expect(counts(catalog).label(.idle) == "Idle · 0")
    filter.query = ""
    let owner = try #require(catalog.choices.first { $0.id.record == live.id })
    filter.chooseOwner(owner.id)
    #expect(counts(catalog).label(nil) == "All · 2")
    let project = try #require(projects.first { $0.recordID == live.id && $0.projectID == "review" })
    filter.chooseRepository(catalog.repository(project))
    #expect(counts(catalog).states == [.needsYou: 1])
    live.record.firstHostID = "new-pairing"
    #expect(counts(PhoneHomeOrganizations([live, offline], rows: rows)).states.isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4342_narrowMenuAndCompactSearchKeepTheSelectedEmptyState() {
    let hosts = [a4342Mac("first")]
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    var home = PhoneHomeValues.of(rows: rows, needsYou: 1, machines: [])
    home.projects = PhoneRoot.dashboardProjects(hosts)
    home.organizations = PhoneHomeOrganizations(hosts, rows: rows)
    var filter = PhoneAgentsFilter(state: .failed)
    for query in ["", "tie-break"] {
        filter.query = query
        let result = filter.results(rows: rows, projects: home.projects, page: .agents, organizations: home.organizations, models: [:])
        #expect(result.groups.isEmpty && result.counts.label(.failed) == "Failed · 0")
        let controls = PhoneAgentFilters(home: home, filter: .constant(filter), counts: result.counts)
        #expect(controls.scope.contains("Failed"))
        let (window, root) = PhoneSnapshot.laidOutView(of: controls.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let ids = a3012Nodes(root).compactMap(\.id)
        #expect(ids.contains(query.isEmpty ? "agents.state" : "agents.filters"))
        #expect(filter.state == .failed)
    }
}
#endif
