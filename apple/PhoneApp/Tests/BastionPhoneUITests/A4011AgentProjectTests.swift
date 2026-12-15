import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4011_projectActionFollowsOneProjectAndOneVerifiedVisit() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.projects[0].name = "A project with a long name on two different Macs"
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    var other = snapshot.projects[0]
    other.projectID = "another"
    snapshot.projects.append(other)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") { model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let row = try #require(rows.first)
    var projects = PhoneRoot.dashboardProjects(model.hosts)
    let project = try #require(projects.first { $0.projectID == row.projectID })
    var copy = project
    copy.recordID = "another Mac"
    projects.append(copy)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let home = PhoneHomeValues.of(rows: rows, needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: projects, hosts: model.hosts)
    let agent = try #require(controls.details(in: home).agents(row).first)
    let search = PhoneAgentsFilter(state: .working, query: "Tie-break")
    func current(_ visit: PhoneHomeValues) -> PhoneHomeOrganizations.Repository? {
        search.currentProject(for: agent.target, in: visit, details: controls.details(in: visit), controls: controls)
    }
    let destination = try #require(current(home))
    #expect(destination.id == project.id && destination.created == 1)
    var scope = PhoneAgentsFilter()
    scope.chooseRepository(destination)
    let shown = scope.groups(rows: rows, projects: projects, page: .projects, organizations: home.organizations)
    #expect(shown.map(\.id) == [project.id])
    #expect(shown.first?.rows == [row])
    var duplicate = home
    duplicate.projects.append(project)
    #expect(current(duplicate) == nil)
    var missing = home
    missing.projects.removeAll { $0.id == project.id }
    #expect(current(missing) == nil)
    var offline = home
    offline.organizations = PhoneHomeOrganizations()
    #expect(current(offline) == nil)
    #if os(macOS)
    var presses = 0
    let context = PhoneAgentContext(agent: agent, model: controls.modelLabel(agent)) {
        if current(home) == destination { presses += 1 }
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: context.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "inspect.project.open" })
    #expect(button.object.accessibilityLabel?() == "Project")
    // SwiftUI exposes the AXValue selector without adopting NSAccessibilityProtocol.
    let element = try #require(button.object as? NSObject)
    let key = NSSelectorFromString("accessibilityValue")
    let spoken = element.responds(to: key) ? element.perform(key)?.takeUnretainedValue() as? String : nil
    #expect(spoken == project.name)
    #expect(button.press() && presses == 1)
    #endif
    let id = row.recordID
    let generation = model.modelListsConnection[id]
    model.modelListsConnection[id, default: 0] += 1
    #expect(current(home) == nil)
    #if os(macOS)
    #expect(button.press() && presses == 1)
    #endif
    model.modelListsConnection[id] = generation
    #expect(current(home) == destination)
    var replaced = snapshot.projects[0]
    replaced.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = replaced })
    await phoneEventually("A replacement with the same name") { model.hosts.first?.work.projects.contains(replaced) == true }
    #expect(current(home) == nil)
    #expect(model.chat == nil && model.terminal == nil)
    #expect(await setup.host.subscribes == watches)
}
