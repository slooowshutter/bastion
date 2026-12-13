import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3559Host(_ id: String) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = id
    mac.record.firstHostID = "pairing-" + id
    mac.record.name = "Home Mac"
    var personal = BNOrganization()
    personal.organizationID = "personal"
    personal.name = "Personal"
    personal.accounts = [.with { $0.accountID = "one"; $0.agent = "codex"; $0.name = "Review" }]
    var empty = BNOrganization()
    empty.organizationID = "another"
    empty.name = personal.name
    mac.work.organizations = [personal, empty]
    let snapshot = phoneSnapshot(chatState: .running)
    var project = snapshot.projects[0]
    project.kind = .git
    project.organizationID = personal.organizationID
    project.originURL = "git@github.com:team/mono.git"
    var folder = BNProject()
    folder.projectID = "folder"
    folder.name = "Local files"
    folder.kind = .folder
    folder.organizationID = personal.organizationID
    folder.originURL = "https://github.com/wrong/folder.git"
    mac.work.projects = [project, folder]
    mac.work.workspaces = snapshot.workspaces
    mac.work.chats = snapshot.chats
    return mac
}

@MainActor private func a3559Home(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    return PhoneHomeValues.of(
        rows: rows, needsYou: NeedsYouValues.of(hosts: hosts, facts: [:], answers: .init(), now: Date()), machines: [],
        projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
}

@MainActor @Test func a3559_namesDoNotJoinProjectsOrWorkspacesAcrossMacs() throws {
    let a = a3559Host("first")
    let b = a3559Host("second")
    let home = a3559Home([a, b])
    let catalog = home.organizations
    #expect(Set(catalog.choices.map(\.id)).count == 4)
    #expect(Set(catalog.choices.map { $0.name + " " + $0.machine }).count == 4)
    let first = try #require(catalog.choices.first)
    #expect(first.summary == "1 repository · 1 folder · 1 workspace")
    #expect(first.accounts == ["Codex · Review"])
    var filter = PhoneAgentsFilter(organization: first.id)
    func groups(_ page: PhoneAgentsPage = .projects) -> [PhoneAgentsFilter.Group] {
        filter.groups(rows: home.rows, projects: home.projects, page: page, organizations: catalog)
    }
    let visible = groups()
    #expect(visible.count == 2 && visible.allSatisfy { $0.project.recordID == a.id })
    #expect(visible.compactMap { catalog[$0.project]?.label } == ["team/mono", "Folder"])
    filter.query = "team/mono"
    #expect(groups().count == 1)
    let project = try #require(groups().first)
    let row = try #require(project.rows.first)
    #expect(catalog.current(row, in: [a, b]))
    #expect(PhoneRoot.canOpenAgent(row, chatID: "chat-1", in: [a, b]))
    filter.query = "standings"
    #expect(groups().map(\.id) == [project.id])
    filter = PhoneAgentsFilter(projectID: project.id, organization: first.id)
    #expect(groups(.agents).first?.agents.first?.chat.id == "chat-1")
    let other = try #require(home.projects.first { $0.recordID == b.id && $0.projectID == project.project.projectID })
    filter.projectID = other.id
    #expect(filter.organization == nil && groups(.agents).first?.project.recordID == b.id)
    let empty = catalog.choices[1]
    #expect(empty.summary == "0 repositories · 0 workspaces" && empty.accounts.isEmpty)
    filter = PhoneAgentsFilter(organization: empty.id)
    #expect(groups().isEmpty)
}

@MainActor @Test func a3559_unmatchedEmptyAndAmbiguousRecordsRemainInAllWithoutRetargeting() throws {
    var host = a3559Host("first")
    let original = a3559Home([host])
    let row = try #require(original.rows.first)
    let old = try #require(original.organizations.choices.first)
    var detached = host.work.workspaces[0]
    detached.workspaceID = "unmatched"
    detached.projectID = "missing"
    host.work.workspaces.append(detached)
    host.work.projects[0].organizationID = "another"
    #expect(!original.organizations.current(row, in: [host]))
    host.work.organizations.append(host.work.organizations[1])
    host.work.projects[0].originURL = "https://example@github.com/team/private.git"
    let edited = a3559Home([host])
    #expect(edited.organizations.choices.map(\.id) == [old.id])
    let all = PhoneAgentsFilter().groups(
        rows: edited.rows, projects: edited.projects, page: .projects, organizations: edited.organizations)
    #expect(all.count == 3 && all.last?.project.name == "Other workspaces")
    #expect(all.compactMap { edited.organizations[$0.project]?.label } == ["Repository", "Folder"])
    #expect(!String(describing: edited.organizations).contains("private.git"))
    #expect(PhoneAgentsFilter(organization: old.id).groups(
        rows: edited.rows, projects: edited.projects, page: .projects, organizations: edited.organizations
    ).map(\.project.projectID) == ["folder"])
    let ambiguous = a3559Home([host, host])
    #expect(ambiguous.organizations.choices.isEmpty && !original.organizations.current(row, in: [host, host]))
    host = a3559Host("first")
    host.record.firstHostID = "different"
    #expect(!original.organizations.current(row, in: [host]))
    let new = a3559Home([host])
    #expect(PhoneAgentsFilter(organization: old.id).groups(
        rows: new.rows, projects: new.projects, page: .projects, organizations: new.organizations).isEmpty)
    host = a3559Host("first")
    host.work.projects.append(host.work.projects[0])
    #expect(!original.organizations.current(row, in: [host]))
}

@MainActor @Test func a3559_onlyKnownProjectsAreCountedAndOfflineKeepsNoAccountOrRemote() throws {
    var mac = a3559Host("first")
    var chief = mac.work.projects[0]
    chief.chief = true
    chief.projectID = "chief"
    mac.work.projects.append(chief)
    var archived = mac.work.workspaces[0]
    archived.workspaceID = "old"
    archived.state = .archived
    mac.work.workspaces.append(archived)
    let original = a3559Home([mac])
    let row = try #require(original.rows.first)
    mac.row = .unreachable
    mac.state = .disconnected
    let offline = a3559Home([mac])
    let first = try #require(offline.organizations.choices.first)
    #expect(!first.online && first.accounts.isEmpty)
    #expect(first.summary == "1 repository · 1 folder · 1 workspace")
    #expect(offline.projects.compactMap { offline.organizations[$0]?.label } == ["Repository", "Folder"])
    #expect(!original.organizations.current(row, in: [mac]))
}

#if os(macOS)
import AppKit

@MainActor @Test func a3559_compactOrganizationChoicesHaveRealAccessibleActions() throws {
    let choices = a3559Home([a3559Host("first"), a3559Host("second")]).organizations.choices
    var selection: PhoneHomeOrganizations.ID?
    let picker = PhoneHomeOrganizationPicker(
        choices: choices, selection: Binding(get: { selection }, set: { selection = $0 }))
    let (window, view) = PhoneSnapshot.laidOutView(
        of: picker.frame(width: PhoneTheme.Drawer.width, height: 480), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let item = try #require(nodes.first { $0.id == "projects.organization.0" })
    #expect(item.press())
    #expect(selection == choices.first?.id)
    let all = try #require(nodes.first { $0.id == "projects.all" })
    #expect(all.press())
    #expect(selection == nil)
}
#endif
