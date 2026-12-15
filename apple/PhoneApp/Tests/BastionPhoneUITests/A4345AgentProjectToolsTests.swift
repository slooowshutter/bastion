import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4345_agentToolsStayOnOneAgentProjectAndVisitWithoutExtraReads() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    var data = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    var owner = BNOrganization()
    owner.organizationID = BastionID.make()
    owner.name = "Studio"
    owner.createdMs = 1
    data.organizations = [owner]
    data.projects[0].organizationID = owner.organizationID
    data.projects[0].projectID = BastionID.make()
    data.projects[0].createdMs = 2
    data.projects[0].kind = .git
    data.workspaces[0].projectID = data.projects[0].projectID
    data.workspaces[0].createdMs = 3
    data.agents = AgentSamples.agents
    data.chats[0].agent = "claude"
    data.chats[0].createdMs = 4
    var child = data.chats[0]
    child.parentChatID = child.chatID
    child.chatID = BastionID.make()
    child.createdMs = 5
    data.chats.append(child)
    var other = data.projects[0]
    other.projectID = BastionID.make()
    data.projects.append(other)
    await setup.host.set(snapshot: data)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current agent and project") {
        model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false
    }
    let watches = await setup.host.subscribes
    let hosts = model.hosts
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let projects = PhoneRoot.dashboardProjects(hosts)
    let home = PhoneHomeValues.of(rows: rows, needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: projects, hosts: hosts)
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let selected = try #require(details.agents(row).first { $0.chat.id == child.chatID })
    let family = try #require(PhoneAgentFamily(selected.target, in: details))
    let copy = try #require(projects.first { $0.projectID == other.projectID })
    let record = setup.record.id
    let filter = PhoneAgentsFilter()
    let visit = UUID()
    func destination() -> PhoneProjectTools? {
        filter.projectTools(for: family.id, in: home, controls: controls, model: model, visit: visit)
    }
    let target = try #require(destination())
    #expect(target.agent == family.id && target.project.projectID == row.projectID)
    #expect(PhoneProjectTools(copy, in: home, model: model, visit: visit, agent: family.id) == nil)
    #expect(filter.projectTools(for: family.id, in: home, controls: controls, model: model, visit: UUID()) != target)
    var replaced = hosts
    replaced[0].work.organizations[0].createdMs += 1
    var stale = home
    stale.organizations = PhoneHomeOrganizations(replaced, rows: rows)
    #expect(filter.projectTools(for: family.id, in: stale, controls: controls, model: model, visit: visit) == nil)
    let sheet = target.sheet(in: home, model: model) { destination() == target }
    #expect(sheet.pinnedProject == target.project && sheet.retry == nil && sheet.model == nil)
    #expect(sheet.source(record) != nil && sheet.source("different") == nil)
    #expect(target.sheet(in: home, model: model) { false }.source(record) == nil)

    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    #expect(sheet.source(record) == nil)
    model.modelListsConnection[record] = generation
    #expect(sheet.source(record) != nil)
    child.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("Replaced chat") { model.hosts.first?.work.chats.contains(child) == true }
    #expect(destination() == nil && sheet.source(record) == nil)
    #expect(model.chat == nil && model.terminal == nil)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
}
