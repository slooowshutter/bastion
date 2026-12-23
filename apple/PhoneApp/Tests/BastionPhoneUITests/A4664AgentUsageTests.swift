import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private actor A4664Replies {
    private(set) var requests: [BNUsageQuery] = []
    private var pending: (String, PhoneTestWire)?

    func hold(_ id: String, query: BNUsageQuery, wire: PhoneTestWire) {
        requests.append(query)
        pending = (id, wire)
    }

    func finish(empty: Bool = false, unexpected: Bool = false) async throws {
        guard let (id, wire) = pending, let query = requests.last,
              let space = query.filter.first(where: { $0.key == .workspace })?.values.first,
              let chats = query.filter.first(where: { $0.key == .chat })?.values
        else { throw PhoneTestFailure("Missing usage request") }
        pending = nil
        var reply = BNHostMessage()
        reply.commandResult.commandID = id
        var report = BNUsageReport()
        if !empty {
            for (index, chat) in chats.enumerated() {
                var row = BNUsageRow()
                row.chatID = unexpected ? BastionID.make() : chat
                row.turnID = "turn"
                row.keys = [space, row.chatID + "/turn", "completed", index == 0 ? "reported" : "missing", "reported"]
                row.turns = 1
                row.tsMs = query.toMs - 1
                row.durationMs = 10
                if index == 0 { row.costReportedUsd = 1.25 }
                report.rows.append(row)
            }
        }
        reply.commandResult.usageReport = report
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct A4664Dialer: TransportDialer {
    let host: PhoneTestHost
    let replies: A4664Replies
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), replies: replies)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let replies: A4664Replies

        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command)? = message.body, case .usageQuery(let query)? = command.body else {
                try await inner.send(frame)
                return
            }
            await replies.hold(command.commandID, query: query, wire: inner.wire)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Observable private final class A4664Visit {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let model: PhoneModel
    let replies: A4664Replies
    let controls: PhoneAgentControls
    let notifier: LocalNotifier
    let record: String
    let chats: [BNChat]
    var filter = PhoneAgentsFilter()
    var covered = false
    var visible = true

    init() async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 1)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 30
        snapshot.chats[0].title = "First lead"
        var child = snapshot.chats[0]
        child.title = "Helper"
        child.parentChatID = child.chatID
        child.chatID = BastionID.make()
        child.createdMs = 4
        child.activeMs = 20
        var other = snapshot.chats[0]
        other.chatID = BastionID.make()
        other.title = "Other lead"
        other.activeMs = 10
        snapshot.chats += [child, other]
        await host.set(snapshot: snapshot)
        let replies = A4664Replies()
        let model = PhoneModel(records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
                               colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A4664Dialer(host: host, replies: replies) },
                               hasTailnet: { true }, timing: phoneTestTiming)
        let notifier = LocalNotifier(model: model, bundleIdentifier: nil, makeCenter: { nil })
        model.start()
        model.setActive(true, chatID: nil)
        notifier.sceneChanged(active: true)
        await phoneEventually("verified Mac and its agents") {
            model.agentSource(on: record.id) != nil && model.hosts.first?.work.chats.count == 3
        }
        self.folder = folder
        self.host = host
        self.model = model
        self.replies = replies
        self.controls = PhoneAgentControls(model)
        self.notifier = notifier
        self.record = record.id
        self.chats = snapshot.chats
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    func source(duplicate: Bool = false) -> PhoneAgentFleetSource {
        var rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        if duplicate { rows += rows }
        let waiting = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: Date())
        let home = PhoneHomeValues.of(rows: rows, needsYou: waiting, machines: [],
                                      projects: PhoneRoot.dashboardProjects(model.hosts), hosts: model.hosts)
        let groups = filter.groups(rows: home.rows, projects: home.projects, page: .agents, organizations: home.organizations)
        let scope = PhoneAgentInbox.Scope(filter)
        let route = PhoneAgentApproval.Route(notifier: notifier) { [self] in !covered }
        return PhoneAgentFleetSource(home: home, filter: filter, groups: groups, details: controls.details(in: home),
                                     controls: controls, route: route, visible: { [self] in visible && PhoneAgentInbox.Scope(filter) == scope })
    }

    func publish(_ chat: BNChat) async throws {
        try await host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("new agent state") { self.model.hosts.first?.work.chats.contains(chat) == true }
    }
}

@MainActor @Test func a4664_oneQueryPerMachineIncludesFoldedMembersExactlyOnce() async throws {
    let scene = try await A4664Visit()
    defer { Task { await scene.stop() } }
    let row = try #require(scene.source().groups.first?.agents.first { $0.chat.id == scene.chats[0].chatID })
    scene.filter.toggle(row.id)
    let source = scene.source()
    #expect(source.groups.flatMap(\.agents).count == 2)
    let request = try #require(source.request(in: .gmt))
    let machine = try #require(request.machines.first)
    #expect(request.machines.count == 1 && machine.families.count == 2 && !request.incomplete)
    #expect(await scene.replies.requests.isEmpty)
    let read = Task { await source.read(scene.record, request: request, current: { true }) }
    await phoneEventually("one query for two leads") { await scene.replies.requests.count == 1 }
    let sent = try #require(await scene.replies.requests.first)
    #expect(sent.filter.map(\.key) == [.workspace, .chat])
    #expect(sent.filter.map(\.values) == [[scene.chats[0].workspaceID], scene.chats.map(\.chatID)])
    try await scene.replies.finish()
    guard case .success(let report) = await read.value else { Issue.record("Expected a verified report"); return }
    #expect(report.summary.contains("3 reported turns") && report.summary.contains("30 ms"))
    #expect(report.summary.contains("Cost not reported"))
    #expect(report.summary(for: scene.chats[0].chatID, includingChildren: true)?.contains("2 reported turns") == true)
    #expect(report.summary(for: scene.chats[0].chatID, includingChildren: false)?.contains(WorkspaceSpend.reportedDollars(1.25)) == true)
    #expect(await scene.replies.requests.count == 1 && scene.model.chat == nil)
}

@MainActor @Test func a4664_searchCountsWholeMatchingLeadsAndNeverPromotesAnOrphan() async throws {
    let scene = try await A4664Visit()
    defer { Task { await scene.stop() } }
    let duplicate = scene.source(duplicate: true)
    #expect(duplicate.request(in: .gmt)?.machines.isEmpty == true)
    scene.filter.query = "Helper"
    let child = try #require(scene.source().request(in: .gmt))
    #expect(child.machines.isEmpty && child.incomplete)
    scene.filter.query = "First lead"
    let source = scene.source()
    let request = try #require(source.request(in: .gmt))
    let machine = try #require(request.machines.first)
    #expect(machine.families.map(\.request.query.chatIDs) == [scene.chats.prefix(2).map(\.chatID)])
    let otherZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    #expect(!source.valid(request, in: otherZone))
    scene.covered = true
    #expect(await source.read(scene.record, request: request, current: { true }) == nil)
    scene.covered = false
    scene.filter.state = .working
    #expect(await source.read(scene.record, request: request, current: { true }) == nil)
    scene.filter.state = nil
    #expect(await source.read(scene.record, request: request, current: { false }) == nil)
    #expect(await scene.replies.requests.isEmpty)
}

@MainActor @Test(arguments: ["lost", "family", "session", "filter", "dismiss", "covered", "unexpected", "empty"])
func a4664_everyHeldReportBelongsToTheOriginalVisit(_ event: String) async throws {
    let scene = try await A4664Visit()
    defer { Task { await scene.stop() } }
    let source = scene.source()
    let request = try #require(source.request(in: .gmt))
    try #require(request.machines.count == 1)
    let read = Task { await source.read(scene.record, request: request, current: { true }) }
    await phoneEventually("held report") { await scene.replies.requests.count == 1 }
    switch event {
    case "lost": scene.model.modelListsConnection[scene.record, default: 0] += 1
    case "family":
        var extra = scene.chats[1]
        extra.chatID = BastionID.make()
        try await scene.publish(extra)
    case "session":
        var changed = scene.chats[1]
        changed.nativeSessionID = "another-session"
        try await scene.publish(changed)
    case "filter": scene.filter.query = "Other"
    case "dismiss": scene.visible = false
    case "covered": scene.covered = true
    default: break
    }
    try await scene.replies.finish(empty: event == "empty", unexpected: event == "unexpected")
    let result = await read.value
    switch event {
    case "unexpected":
        guard case .failure(let error) = result else { Issue.record("Accepted an unrelated row"); return }
        #expect(error.message.contains("complete usage report"))
    case "empty":
        guard case .success(let report) = result else { Issue.record("Missing empty report"); return }
        #expect(report.summary == "No turns reported today.")
    default: #expect(result == nil)
    }
    #expect(await scene.replies.requests.count == 1)
}

#if os(macOS)
@MainActor @Test func a4664_mountedUsageIsExplicitAndDropsThePreviousSelection() async throws {
    let scene = try await A4664Visit()
    defer { Task { await scene.stop() } }
    scene.filter.query = "First lead"
    let source = scene.source()
    let button = PhoneAgentFleetUsage(source: source)
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
    let (panel, bar) = PhoneSnapshot.laidOutView(of: button, dynamicTypeSize: .large)
    defer { panel.close() }
    await phoneEventually("check button without an automatic read") {
        a3012Nodes(bar).contains { $0.id == "agents.usage" && $0.object.isAccessibilityEnabled?() == true }
    }
    #expect(await scene.replies.requests.isEmpty)
    let request = try #require(source.request(in: .gmt))
    var closed = false
    let view = PhoneAgentFleetReportView(source: source, request: request, current: { scene.visible }, close: { closed = true })
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
        .frame(width: PhoneTheme.Drawer.width, height: 900)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: .large)
    defer { window.close() }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "agents.usage." + id }
    }
    await phoneEventually("one explicit visit") { await scene.replies.requests.count == 1 }
    let family = "family." + scene.chats[0].chatID
    #expect(node(family) == nil)
    try await scene.replies.finish()
    await phoneEventually("measured family") { node(family) != nil }
    let total = node(family)?.object.accessibilityLabel?() ?? ""
    let helper = node("own." + scene.chats[1].chatID)?.object.accessibilityLabel?() ?? ""
    #expect(total.contains("2 reported turns"))
    #expect(helper.contains("Cost not reported"))
    scene.visible = false
    await phoneEventually("clear stale results") { closed && node(family) == nil }
    #expect(await scene.replies.requests.count == 1)
    #expect(!window.isVisible && !panel.isVisible)
}
#endif
