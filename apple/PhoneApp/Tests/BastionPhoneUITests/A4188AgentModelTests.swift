import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a4188Snapshot() -> BNHostSnapshot {
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].model = "lead"
    var helper = snapshot.chats[0]
    helper.chatID = "helper"
    helper.parentChatID = snapshot.chats[0].chatID
    helper.title = "Check the rules"
    helper.createdMs = 4
    helper.model = "review"
    snapshot.chats.append(helper)
    return snapshot
}

@MainActor private func a4188List(_ name: String) -> BNModelList {
    .with {
        $0.models = [
            .with { $0.id = "lead"; $0.name = "Planning" },
            .with { $0.id = "review"; $0.name = name }
        ]
    }
}

@MainActor @Test func a4188_searchShowsTheFoldedHelperOnOnlyTheRightMac() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let first = PhoneTestHost()
    let second = PhoneTestHost()
    let snapshot = a4188Snapshot()
    await first.set(snapshot: snapshot)
    await second.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let a = try await pairedRecord(id: "home", host: first, keys: keys)
    let b = try await pairedRecord(id: "office", name: "Office Mac", url: url, host: second, keys: keys)
    try folder.records.save([a, b])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == url.port ? second : first, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    model.setActive(true, chatID: nil)
    await phoneEventually("Both records current") { model.agentSource(on: a.id) != nil && model.agentSource(on: b.id) != nil }
    model.modelLists.remember(a4188List("Ridge"), host: a.id, agent: "claude")
    model.modelLists.remember(a4188List("Valley"), host: b.id, agent: "claude")
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let projects = PhoneRoot.dashboardProjects(model.hosts)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let controls = PhoneAgentControls(model)
    let details = controls.details(in: home)
    let labels = controls.treeModels(in: home, details: details)
    #expect(labels.count == 4)
    var filter = PhoneAgentsFilter()
    func results() -> [PhoneAgentsTreeRow] {
        filter.groups(rows: rows, projects: projects, page: .agents, models: labels).flatMap(\.agents)
    }
    let roots = filter.visibleAgents(results())
    #expect(roots.count == 2 && roots.allSatisfy(\.folded))
    filter.query = "vALLeY"
    let result = try #require(results().first)
    #expect(results().count == 1 && result.id.recordID == b.id && result.chat.id == "helper")
    #expect(result.parent?.id == "chat-1")
    #expect(filter.groups(rows: rows, projects: projects, page: .projects, models: labels).isEmpty)
    #if os(macOS)
    var inspected: PhoneAgentDetails.Target?
    let view = PhoneAgentsTree(items: results(), filter: .constant(filter), details: details, models: labels,
                               inspect: { inspected = $0.target }) { _, _ in Issue.record("Opened a chat") }
        .frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let id = "agent." + result.workspace.id + "." + result.chat.id
    let hit = try #require(nodes.first { $0.id == id })
    #expect(hit.object.accessibilityLabel?()?.contains("Valley") == true)
    #expect(nodes.first { $0.id == "inspect." + id }?.press() == true)
    #expect(inspected?.id == result.id && model.chat == nil)
    #endif
    filter.state = .working
    #expect(results().isEmpty)
    filter.state = nil
    filter.projectID = try #require(projects.first { $0.recordID == a.id }).id
    #expect(results().isEmpty)
    filter.query = "ridge"
    #expect(results().map(\.id.recordID) == [a.id])
    for host in [first, second] {
        #expect(await host.subscribes == ["host"])
        let requests = await host.commands.filter { if case .setPresence = $0 { false } else { true } }
        #expect(requests.isEmpty)
    }
}

@MainActor @Test func a4188_rejectsUnverifiedAndStaleModelLabels() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let snapshot = a4188Snapshot()
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current agent source") { model.agentSource(on: record) != nil }
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let agent = try #require(details.agents(row).first { $0.id.chatID == "helper" })
    func name() -> String? { controls.treeModels(in: home, details: details)[agent.id] }
    func load(_ list: BNModelList) { model.modelLists.remember(list, host: record, agent: "claude") }
    #expect(name() == nil)
    let valid = a4188List("Summit")
    load(valid)
    #expect(name() == "Summit")
    model.modelLists.markStale(host: record)
    #expect(name() == nil)
    for invalid in ["", " ", "Secret", "Review\u{202e}label"] {
        load(a4188List(invalid))
        #expect(name() == nil)
    }
    var ambiguous = valid
    ambiguous.models.append(valid.models[1])
    load(ambiguous)
    #expect(name() == nil)
    load(AgentSamples.claudeModels)
    #expect(name() == nil)
    load(valid)
    var offline = try #require(model.hosts.first)
    offline.state = .disconnected
    let disconnected = PhoneAgentDetails(home: home, hosts: [offline], sources: PhoneDrawerGroups.live(model),
                                         generations: model.modelListsConnection)
    #expect(controls.treeModels(in: home, details: disconnected).isEmpty)
    let generation = try #require(model.modelListsConnection[record])
    model.modelListsConnection[record] = generation + 1
    #expect(name() == nil)
    model.modelListsConnection[record] = generation
    #expect(name() == "Summit")
    var replacement = snapshot.chats[1]
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = replacement })
    await phoneEventually("The chat was replaced") { model.hosts.first?.work.chats.contains(replacement) == true }
    #expect(name() == nil)
    #expect(controls.treeModels(in: home, details: controls.details(in: home))[agent.id] == nil)
    model.setActive(false, chatID: nil)
    #expect(controls.treeModels(in: home, details: details).isEmpty)
}
