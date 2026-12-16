import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func a4298Chat(_ id: String, _ state: PhoneAgentState, parent: String = "") -> PhoneDrawerChat {
    PhoneDrawerChat(id: id, title: id, state: state, age: "", parentID: parent)
}

private func a4298Row(_ workspace: String, _ chats: [PhoneDrawerChat], host: String = "office", project: String = "code") -> PhoneDrawerRow {
    var space = PhoneSample.chatWorkspace
    space.id = workspace
    space.name = workspace
    return PhoneDrawerRow(recordID: host, workspace: space, projectID: project, chats: chats)
}

private func a4298Groups(_ rows: [PhoneDrawerRow], _ filter: PhoneAgentsFilter = PhoneAgentsFilter()) -> [PhoneAgentsFilter.Group] {
    filter.groups(rows: rows, projects: [], page: .agents)
}

@Test func a4298_aWaitingGrandchildMovesItsWholeFamilyAndSectionWithoutChangingSiblingOrder() throws {
    let branch = a4298Row("branch", [
        a4298Chat("working", .working), a4298Chat("lead", .idle),
        a4298Chat("a", .idle, parent: "lead"), a4298Chat("b", .idle, parent: "lead"),
        a4298Chat("wait", .needsYou, parent: "b"), a4298Chat("second", .working)
    ])
    let rows = [
        a4298Row("branch", [a4298Chat("lead", .failed)], host: "home"),
        a4298Row("detached", [a4298Chat("unassigned", .idle)], project: ""),
        branch, a4298Row("other", [a4298Chat("lead", .failed)]),
        a4298Row("similar", [a4298Chat("lead", .failed)], host: "studio")
    ]
    let matches = a4298Groups(rows)
    let shown = PhoneAgentsOrder().showing(matches, in: rows).groups
    #expect(shown.map(\.id) == ["office/code", "home/code", "studio/code", "office/"])
    let group = try #require(shown.first)
    #expect(group.agents.map(\.chat.id) == ["lead", "a", "b", "wait", "lead", "working", "second"])
    #expect(group.agents.map(\.depth) == [0, 1, 1, 2, 0, 0, 0])
    #expect(group.agents.filter { $0.chat.id == "lead" }.map(\.workspace.workspace.id) == ["branch", "other"])
    #expect(group.agentCount == 7 && group.rows == matches.first(where: { $0.id == group.id })?.rows)
    #expect(matches.map(\.id) == ["home/code", "office/", "office/code", "studio/code"])
    #expect(Set(shown.flatMap(\.agents).map(\.id)).count == 10)
}

@Test func a4298_whileOpenLatestDataUsesTheOldPositionsAndAppendsNewArrivalsByUrgency() throws {
    let rows = [
        a4298Row("one", [a4298Chat("quiet", .idle), a4298Chat("first", .needsYou)]),
        a4298Row("two", [a4298Chat("next", .failed)], project: "docs")
    ]
    let visit = PhoneAgentsOrder().showing(a4298Groups(rows), in: rows).order
    let changed = [
        a4298Row("three", [a4298Chat("new", .idle)], host: "home"),
        a4298Row("two", [a4298Chat("next", .needsYou)], project: "docs"),
        a4298Row("one", [a4298Chat("later", .idle), a4298Chat("quiet", .working),
                         a4298Chat("first", .idle), a4298Chat("check", .failed)]),
        a4298Row("four", [a4298Chat("active", .working)], host: "other")
    ]
    let matches = a4298Groups(changed)
    let updated = visit.showing(matches, in: changed)
    #expect(updated.groups.map(\.id) == ["office/code", "office/docs", "other/code", "home/code"])
    let first = try #require(updated.groups.first)
    #expect(first.agents.map(\.chat.id) == ["first", "quiet", "check", "later"])
    #expect(first.agents.first?.chat.state == .idle)
    #expect(updated.order.showing(matches, in: changed).order == updated.order)
    let fresh = PhoneAgentsOrder().showing(matches, in: changed)
    #expect(fresh.groups.map(\.id) == ["office/docs", "office/code", "other/code", "home/code"])
    let changedGroup = try #require(fresh.groups.first { $0.id == "office/code" })
    #expect(changedGroup.agents.map(\.chat.id) == ["check", "quiet", "later", "first"])
    let withoutFirst = changed.filter { $0.workspace.id != "one" }
    let removed = updated.order.showing(a4298Groups(withoutFirst), in: withoutFirst)
    #expect(removed.order.showing(matches, in: changed).groups.last?.id == "office/code")
}

@Test func a4298_filterAndFoldsRetainPositionsAndRankOnlyMatchingDescendants() throws {
    let rows = [a4298Row("one", [
        a4298Chat("match", .working), a4298Chat("match leader", .idle),
        a4298Chat("hidden", .needsYou, parent: "match leader")
    ])]
    let initial = PhoneAgentsOrder().showing(a4298Groups(rows), in: rows)
    let root = try #require(initial.groups.first?.agents.first)
    #expect(root.chat.id == "match leader")
    var filter = PhoneAgentsFilter()
    filter.toggle(root.id)
    let folded = initial.order.showing(a4298Groups(rows, filter), in: rows)
    #expect(folded.groups.first?.agents.map(\.chat.id) == ["match leader", "match"])
    #expect(folded.groups.first?.agentCount == 3)
    filter.query = "hidden"
    let result = folded.order.showing(a4298Groups(rows, filter), in: rows)
    #expect(result.groups.first?.agents.first?.parent?.id == "match leader")
    #expect(result.groups.first?.agents.first?.depth == 0)
    #expect(result.order.showing(a4298Groups(rows), in: rows).groups.first?.agents.first?.id == root.id)
    filter.query = "match"
    let scoped = PhoneAgentsOrder().showing(a4298Groups(rows, filter), in: rows)
    #expect(scoped.groups.first?.agents.map(\.chat.id) == ["match", "match leader"])
}

@MainActor @Test func a4298_ownerRevealsQuietChildrenOnlyOnItsMacAndChiefRemainsOutsideTheGroups() throws {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "home"
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "owner"
    host.work.organizations = [.with {
        $0.organizationID = "owner"
        $0.name = "Studio"
    }]
    host.work.chief = ChiefState()
    host.work.projects = snapshot.projects + [ChiefSamples.project()]
    host.work.workspaces = snapshot.workspaces + [ChiefSamples.workspace()]
    var child = snapshot.chats[0]
    child.parentChatID = child.chatID
    child.chatID = "assistant"
    host.work.chats = snapshot.chats + [child] + ChiefSamples.threads()
    var other = host
    other.record.id = "other"
    other.record.firstHostID = "office"
    let hosts = [host, other]
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let catalog = PhoneHomeOrganizations(hosts, rows: rows)
    let projects = PhoneRoot.dashboardProjects(hosts)
    var filter = PhoneAgentsFilter()
    func displayed() -> [PhoneAgentsTreeRow] {
        let matches = filter.groups(rows: rows, projects: projects, page: .agents, organizations: catalog)
        return PhoneAgentsOrder().showing(matches, in: rows).groups.flatMap { filter.visibleAgents($0.agents) }
    }
    #expect(displayed().count == 2 && displayed().allSatisfy(\.folded))
    let owner = try #require(catalog.choices.first { $0.id.record == host.id })
    filter.chooseOwner(owner.id)
    #expect(displayed().map(\.chat.id) == ["chat-1", "assistant"])
    #expect(displayed().allSatisfy { $0.id.recordID == host.id })
    filter.chooseOwner(nil)
    #expect(displayed().count == 2)
}
