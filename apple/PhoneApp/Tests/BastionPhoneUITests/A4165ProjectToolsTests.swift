import Foundation
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4165_projectToolsCheckTheSamePairingOwnerAndVisitForEverySnapshot() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot()
    var owner = BNOrganization()
    owner.organizationID = BastionID.make()
    owner.name = "Studio"
    owner.createdMs = 1
    snapshot.organizations = [owner]
    snapshot.projects[0].organizationID = owner.organizationID
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].createdMs = 2
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current project") {
        model.hosts.first?.work.projects.first == snapshot.projects.first && model.hosts.first?.catchingUp == false
    }
    let watches = await setup.host.subscribes
    let hosts = model.hosts
    let projects = PhoneRoot.dashboardProjects(hosts)
    let project = try #require(projects.first)
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let home = PhoneHomeValues.of(rows: [], needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: projects, hosts: hosts)
    let visit = UUID()
    func destination(_ displayed: PhoneHomeValues) -> PhoneProjectTools? {
        PhoneProjectTools(project, in: displayed, model: model, visit: visit)
    }
    let target = try #require(destination(home))
    #expect(PhoneProjectTools(project, in: home, model: model, visit: UUID()) != target)
    let sheet = target.sheet(in: home, model: model) { true }
    let record = project.recordID
    #expect(sheet.retry == nil && sheet.model == nil)
    #expect(sheet.machines == machines && sheet.pinnedProject == project)
    #expect(sheet.source("another") == nil)
    #expect(target.sheet(in: home, model: model) { false }.source(record) == nil)
    guard case .connected(_, let servers)? = sheet.source(record) else {
        Issue.record("An empty snapshot should still open")
        return
    }
    #expect(servers.isEmpty)
    var duplicate = home
    duplicate.projects.append(project)
    #expect(destination(duplicate) == nil)
    var offline = home
    offline.machines[0].link = .connecting
    #expect(destination(offline) == nil)
    var replaced = hosts
    replaced[0].record.firstHostID = BastionID.make()
    var wrong = home
    wrong.organizations = PhoneHomeOrganizations(replaced)
    #expect(destination(wrong) == nil)
    replaced = hosts
    replaced[0].work.projects[0].createdMs += 1
    wrong.organizations = PhoneHomeOrganizations(replaced)
    #expect(destination(wrong) == nil)
    var server = BNMcpServer()
    server.serverID = BastionID.make()
    server.name = "docs"
    server.state = .failed
    server.enabled = true
    server.transport = .http
    try await setup.host.pushHostEvent(.with { $0.mcpServerUpserted = server })
    await phoneEventually("Server status arrives on the existing stream") {
        model.hosts.first?.toolServers?[server.serverID]?.state == .failed
    }
    guard case .connected(_, let current)? = sheet.source(record) else {
        Issue.record("A status change must preserve the project")
        return
    }
    #expect(current.map(\.name) == ["docs"])
    #if os(macOS)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let ids = a3012Nodes(root).compactMap(\.id)
    #expect(ids.contains("project.tools.scope") && ids.contains("tools.done"))
    #expect(!ids.contains("tools.machine") && !ids.contains(where: { $0.hasPrefix("tools.retry.") }))
    #endif
    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    #expect(sheet.source(record) == nil)
    model.modelListsConnection[record] = generation
    #expect(destination(home) == target)
    owner.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("Organization replaced") { model.hosts.first?.work.organizations.first == owner }
    #expect(sheet.source(record) == nil)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
}
